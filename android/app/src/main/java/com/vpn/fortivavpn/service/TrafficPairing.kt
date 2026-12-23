// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

package com.vpn.fortivavpn.service

import com.vpn.fortivavpn.AppConfig

/**
 * Pairs the tunnel's traffic answers with the questions they answer, in the
 * app's main process (TrafficQuestions does the broadcasts).
 *
 * The app asks the tunnel's process for its counters with a broadcast, and
 * the answer comes back as another. Before the questions had numbers, the
 * next answer that came was handed to whichever question waited then. On
 * Samsung phones on Android 16 and 17 the answers often come late (issue
 * #696). A heartbeat then took the answer to an earlier read, which has no
 * session block. Its own answer held the block, which had already closed
 * the meter's interval, and found nobody waiting, so the block and its
 * bytes were dropped.
 *
 * Now each question has a number ([ask]), and the tunnel sends it back with
 * the answer ([answered]):
 *
 * - An answer goes only to the question with its number.
 * - An answer for an older question, or for none, is kept. Its bytes are
 *   added to the next answer handed out, so no byte is lost.
 * - The session block goes only to a heartbeat (a beat question). A block
 *   that comes with any other answer is kept and goes with the next
 *   heartbeat's answer, merged with that answer's own block ([mergeBlocks]).
 * - When a question's wait ends ([timedOut]) and answers are kept, the
 *   question gets those instead of nothing.
 * - What is kept stays with its own tunnel. It is dropped when the tunnel's
 *   process says a tunnel started or stopped ([heard]), and on the app's
 *   own connect ([forget]).
 *
 * On a phone whose answers come in time, every answer finds its own
 * question, nothing is kept, and every answer is handed out as the tunnel
 * sent it.
 *
 * Pure logic with no Android calls, so tests can drive it. Not thread safe:
 * the app uses it from its main thread only.
 */
class TrafficPairing {
    /** A question that waits for its answer. */
    private class Waiting(val beat: Boolean, val answer: (Map<String, Any?>?) -> Unit)

    private var lastNumber = 0L
    private val waiting = HashMap<Long, Waiting>()

    /**
     * Answers no question took yet, merged: their bytes added up, and the
     * other facts (the door, the door group, the backup network) from the
     * newest. Never holds a session block.
     */
    private var keptAnswer: Map<String, Any?>? = null

    /** Session blocks no heartbeat took yet, merged ([mergeBlocks]). */
    private var keptBlock: Map<String, Any?>? = null

    /** How many answers [keptAnswer] holds. */
    var keptAnswers = 0
        private set

    /** Whether a session block waits for the next heartbeat. */
    val blockKept: Boolean get() = keptBlock != null

    /**
     * A new question, which [answer] hears about exactly once: with its own
     * answer, with kept answers when its wait ends, or with null. [beat]
     * says a heartbeat asks, which alone takes the session block. Returns
     * the number to send with the question. Numbers start at 1, so an
     * answer without one (0) is for no question.
     */
    fun ask(beat: Boolean, answer: (Map<String, Any?>?) -> Unit): Long {
        val number = ++lastNumber
        waiting[number] = Waiting(beat, answer)
        return number
    }

    /**
     * The tunnel's answer to question [number], read with StatsPayload.parse
     * ([stats] is null when it could not be read). True when the question
     * with that number took it, false when it was kept or dropped.
     */
    fun answered(number: Long, stats: Map<String, Any?>?): Boolean {
        val question = waiting.remove(number)
        if (question == null) {
            keep(stats)
            return false
        }
        // Its own answer came and could not be read: no other answer is
        // coming for it, so it gets what is kept, or null.
        question.answer(if (stats == null) takeKept(question.beat) else handOut(stats, question.beat))
        return true
    }

    /**
     * Question [number]'s wait ended. It gets the answers kept for nobody,
     * or null when there are none. A heartbeat also takes the kept block.
     * A kept block alone is not an answer: a heartbeat would then report no
     * bytes for a time the tunnel may have carried some, so the block waits
     * for the next heartbeat. Its own answer, when it comes, is kept.
     */
    fun timedOut(number: Long) {
        val question = waiting.remove(number) ?: return
        question.answer(takeKept(question.beat))
    }

    /**
     * The asker no longer listens for question [number], for example because
     * a newer question of its own replaced it. It hears null, and what is
     * kept stays for the next question.
     */
    fun dropped(number: Long) {
        waiting.remove(number)?.answer?.invoke(null)
    }

    /**
     * Drops what is kept. The app calls this for a new connect, where the
     * Dart side also starts its count of the bytes again. It drops only what
     * is kept at that moment: an answer of the tunnel before can still come
     * after it, and [heard] drops that one.
     */
    fun forget() {
        keptAnswer = null
        keptBlock = null
        keptAnswers = 0
    }

    /**
     * Another message of the tunnel's process, by its "key", on the channel
     * its answers use. When a tunnel stopped (AppConfig.MSG_STATE_STOP_SUCCESS)
     * or started (AppConfig.MSG_STATE_START_SUCCESS), what is kept is
     * dropped ([forget]). True when something was dropped.
     *
     * These messages come in the order the tunnel's process sent them
     * (TrafficQuestions), so every answer the tunnel before sent has come by
     * its stop message, however long Android held it. The start message
     * also covers a tunnel before that sent no stop message. An answer the
     * new tunnel sent before its start message is dropped with them. It can
     * only hold what the tunnel carried while it started.
     *
     * Every start and stop sends these messages, so this also covers the
     * starts that skip the app's connect: the quick settings tile, the
     * widget, always-on and Android's restart of the service.
     */
    fun heard(key: Int): Boolean {
        if (key != AppConfig.MSG_STATE_START_SUCCESS && key != AppConfig.MSG_STATE_STOP_SUCCESS) return false
        val had = keptAnswer != null || keptBlock != null
        forget()
        return had
    }

    private fun keep(stats: Map<String, Any?>?) {
        if (stats == null) return
        keptAnswer = mergeAnswers(keptAnswer, stats)
        keptBlock = mergeBlocks(keptBlock, block(stats))
        keptAnswers++
    }

    /** [stats] for a question, with the kept answers and, for a heartbeat, the kept block. */
    private fun handOut(stats: Map<String, Any?>, beat: Boolean): Map<String, Any?> {
        val out = mergeAnswers(keptAnswer, stats)
        keptAnswer = null
        keptAnswers = 0
        val block = mergeBlocks(keptBlock, block(stats))
        if (!beat) {
            keptBlock = block
            return out
        }
        keptBlock = null
        return if (block == null) out else out + (SESSION to block)
    }

    private fun takeKept(beat: Boolean): Map<String, Any?>? {
        val kept = keptAnswer ?: return null
        keptAnswer = null
        keptAnswers = 0
        if (!beat) return kept
        val block = keptBlock ?: return kept
        keptBlock = null
        return kept + (SESSION to block)
    }

    companion object {
        const val SESSION = "session"
        private const val UP = "bytes_up"
        private const val DOWN = "bytes_down"

        /** Block fields that count something in the interval, so two intervals add up. */
        private val ADDED = listOf("interval_ms", "samples", "busy_samples", "stalls", "stall_ms")

        /** The per-door bytes of the interval, `[index, up, down]` each, added per door. */
        private const val DOORS = "doors"

        @Suppress("UNCHECKED_CAST")
        private fun block(stats: Map<String, Any?>): Map<String, Any?>? =
            stats[SESSION] as? Map<String, Any?>

        private fun whole(value: Any?): Long? = (value as? Number)?.toLong()

        /**
         * Two answers as one, [older] first: the bytes added up, and every
         * other fact from [newer], or from [older] where [newer] has none.
         * Never holds a session block.
         */
        fun mergeAnswers(older: Map<String, Any?>?, newer: Map<String, Any?>): Map<String, Any?> {
            val out = LinkedHashMap<String, Any?>()
            older?.let { out.putAll(it) }
            out.putAll(newer)
            out.remove(SESSION)
            out[UP] = (whole(older?.get(UP)) ?: 0L) + (whole(newer[UP]) ?: 0L)
            out[DOWN] = (whole(older?.get(DOWN)) ?: 0L) + (whole(newer[DOWN]) ?: 0L)
            return out
        }

        /**
         * Two session blocks (SessionMeter.report) as one for the time both
         * cover, [older] first. The meter closes an interval with each
         * block, so the two intervals follow each other:
         *
         * - `interval_ms`, `samples`, `busy_samples`, `stalls`, `stall_ms`
         *   and the bytes of each door in `doors` are added.
         * - Everything else comes from [newer]: `up_total`, `down_total` and
         *   `first_down_ms`, which count from the core's start, and the two
         *   speeds, which cannot be added.
         *
         * So the backend reads the merged block as it reads any other.
         */
        fun mergeBlocks(older: Map<String, Any?>?, newer: Map<String, Any?>?): Map<String, Any?>? {
            if (older == null) return newer
            if (newer == null) return older
            val out = LinkedHashMap<String, Any?>(newer)
            for (key in ADDED) {
                val a = whole(older[key])
                val b = whole(newer[key])
                if (a != null || b != null) out[key] = (a ?: 0L) + (b ?: 0L)
            }
            if (DOORS in older || DOORS in newer) out[DOORS] = mergeDoors(older[DOORS], newer[DOORS])
            return out
        }

        private fun mergeDoors(older: Any?, newer: Any?): List<List<Long>> {
            val bytes = sortedMapOf<Long, LongArray>()
            for (list in listOf(older, newer)) {
                for (entry in list as? List<*> ?: continue) {
                    val parts = entry as? List<*> ?: continue
                    val index = whole(parts.getOrNull(0)) ?: continue
                    val sum = bytes.getOrPut(index) { LongArray(2) }
                    sum[0] += whole(parts.getOrNull(1)) ?: 0L
                    sum[1] += whole(parts.getOrNull(2)) ?: 0L
                }
            }
            return bytes.map { (index, sum) -> listOf(index, sum[0], sum[1]) }
        }
    }
}
