// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

package com.vpn.fortivavpn.service

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import com.vpn.fortivavpn.AppConfig
import com.vpn.fortivavpn.util.MessageUtil

/**
 * The app's traffic questions to the tunnel's process and their answers,
 * for both askers in the app's main process: the app's engine (AppEngine)
 * and the keeper (KeeperJobService). The tunnel's counters reset on every
 * read, so each question gets a number and only its own answer
 * (TrafficPairing, which also says what happens to a late answer).
 *
 * One receiver takes every answer, once. Before the questions had numbers
 * each asker had its own receiver, so an answer reached both when both were
 * registered. This one is registered with the first question and stays for
 * the life of the process, so an answer that comes after its asker is gone
 * is still kept. It also hears every start and stop of the tunnel after
 * that, and nothing can be kept before the first question.
 *
 * Main thread only.
 */
object TrafficQuestions {
    /**
     * How long a question waits for its answer. A broadcast each way takes
     * milliseconds on most phones. On some it takes seconds (TrafficPairing),
     * and the answer is then kept for a later question.
     */
    private const val WAIT_MS = 3000L

    /**
     * The latest a wait may end after the Dart side asked. Dart gives up
     * after 5 s (VpnService._statsTimeout, KeeperChannel.tunnelStats), and
     * kept answers handed to it after that would be lost. The reads made
     * before a question (AppEngine.tunnelStats) can take most of that time.
     */
    private const val CALLER_WAIT_MS = 4500L

    /** Send times kept for the log line of a late answer. */
    private const val SENT_TIMES = 32

    private val pairing = TrafficPairing()
    private val main = Handler(Looper.getMainLooper())
    private var receiverRegistered = false

    /** When each recent question was sent, on SystemClock.elapsedRealtime. */
    private val sentAt = object : LinkedHashMap<Long, Long>() {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Long, Long>?): Boolean =
            size > SENT_TIMES
    }

    /**
     * Takes the answers, and the tunnel's start and stop messages, which
     * drop what is kept (TrafficPairing.heard).
     *
     * The tunnel's process sends both as plain broadcasts on one action, and
     * Android hands plain broadcasts from one process to one receiver in the
     * order they were sent, also when it holds them. So every answer of a
     * tunnel comes before its stop message. A mark such as
     * FLAG_RECEIVER_FOREGROUND on some of these messages and not on the
     * others would let them pass the others (MessageUtil.sendMsg).
     */
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val key = intent?.getIntExtra("key", 0) ?: return
            if (key == AppConfig.MSG_STATS_UPDATE) {
                received(intent)
                return
            }
            if (pairing.heard(key)) {
                Log.i(AppConfig.TAG, "[traffic] a tunnel started or stopped: kept answers dropped")
            }
        }
    }

    /**
     * Asks the tunnel for its counters. [kind] is the question's content:
     * AppConfig.TRAFFIC_BEAT, AppConfig.TRAFFIC_KEEPER,
     * AppConfig.TRAFFIC_VERIFY or "" (see AppConfig.MSG_MEASURE_TRAFFIC).
     * [askedAt] is when the Dart side asked, on SystemClock.elapsedRealtime.
     * [answer] hears exactly once: with the answer as StatsPayload.parse
     * reads it, with kept answers, or with null. Returns the question's
     * number, for [drop], or 0 when it was not asked.
     */
    fun ask(context: Context, kind: String, askedAt: Long, answer: (Map<String, Any?>?) -> Unit): Long {
        val now = SystemClock.elapsedRealtime()
        val left = askedAt + CALLER_WAIT_MS - now
        if (left <= 0L) {
            // The reads before the question took all of Dart's wait, so it
            // has given up. Not asked: the counters wait in the tunnel, and
            // what is kept waits here, for the next question.
            answer(null)
            return 0L
        }
        register(context.applicationContext)
        val beat = kind == AppConfig.TRAFFIC_BEAT || kind == AppConfig.TRAFFIC_KEEPER
        val number = pairing.ask(beat, answer)
        sentAt[number] = now
        main.postDelayed({ pairing.timedOut(number) }, minOf(WAIT_MS, left))
        MessageUtil.sendMsg2Service(
            context,
            AppConfig.MSG_MEASURE_TRAFFIC,
            kind,
            mapOf(AppConfig.TRAFFIC_NUMBER to number),
        )
        return number
    }

    /** The asker stopped listening for question [number] (TrafficPairing.dropped). */
    fun drop(number: Long) = pairing.dropped(number)

    /**
     * A new connect: what is kept belongs to the tunnel before it
     * (TrafficPairing.forget). An answer of that tunnel that comes later is
     * dropped at its stop message (receiver).
     */
    fun forget() = pairing.forget()

    private fun received(intent: Intent) {
        val receivedAt = SystemClock.elapsedRealtime()
        val number = intent.getLongExtra(AppConfig.TRAFFIC_NUMBER, 0L)
        val stats = StatsPayload.parse(intent.getStringExtra("content"))
        val asked = sentAt.remove(number)
        if (pairing.answered(number, stats)) return
        // How long each broadcast took, for a device test (adb logcat). On
        // the clock both processes share. Counts and times only.
        val gotAt = intent.getLongExtra(AppConfig.TRAFFIC_GOT_AT, 0L)
        val answeredAt = intent.getLongExtra(AppConfig.TRAFFIC_SENT_AT, 0L)
        val toTunnel = if (asked != null && gotAt > 0L) "${gotAt - asked} ms" else "?"
        val toApp = if (answeredAt > 0L) "${receivedAt - answeredAt} ms" else "?"
        val fate = if (stats == null) "could not be read" else "is kept (${pairing.keptAnswers} kept)"
        Log.i(
            AppConfig.TAG,
            "[traffic] answer $number found no question waiting and $fate: to the tunnel $toTunnel, back $toApp",
        )
    }

    private fun register(context: Context) {
        if (receiverRegistered) return
        val filter = IntentFilter(AppConfig.BROADCAST_ACTION_ACTIVITY)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(receiver, filter)
        }
        receiverRegistered = true
    }
}
