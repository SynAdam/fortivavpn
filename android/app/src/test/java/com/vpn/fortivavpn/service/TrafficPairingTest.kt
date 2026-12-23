package com.vpn.fortivavpn.service

import com.vpn.fortivavpn.AppConfig
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The app's traffic questions and the tunnel's answers (issue #696): an
 * answer goes only to the question with its number, a late one is kept and
 * its bytes go with the next answer, a session block goes only to a
 * heartbeat, a wait that ends with kept answers hands them out, and what is
 * kept never reaches the heartbeats of a later tunnel.
 *
 * The answers are maps as StatsPayload.parse makes them.
 */
class TrafficPairingTest {
    private lateinit var pairing: TrafficPairing

    /** One question's asker: what it heard, each time it heard. */
    private class Asker {
        val heard = mutableListOf<Map<String, Any?>?>()
        val answer: (Map<String, Any?>?) -> Unit = { heard.add(it) }

        /** The one thing it heard. */
        val only: Map<String, Any?>?
            get() {
                assertEquals("heard once", 1, heard.size)
                return heard[0]
            }
    }

    private fun answer(up: Long, down: Long, session: Map<String, Any?>? = null, door: Int? = null) =
        buildMap<String, Any?> {
            put("bytes_up", up)
            put("bytes_down", down)
            if (door != null) put("door_index", door)
            if (session != null) put("session", session)
        }

    private fun block(
        intervalMs: Long,
        samples: Long,
        downTotal: Long,
        doors: List<List<Long>>,
        stalls: Long = 0L,
        stallMs: Long = 0L,
        busy: Long = 0L,
        medKbps: Long? = null,
    ): Map<String, Any?> = linkedMapOf(
        "interval_ms" to intervalMs,
        "up_total" to downTotal / 10,
        "down_total" to downTotal,
        "samples" to samples,
        "busy_samples" to busy,
        "tput_med_kbps" to medKbps,
        "tput_p90_kbps" to medKbps?.times(2),
        "stalls" to stalls,
        "stall_ms" to stallMs,
        "first_down_ms" to 900L,
        "doors" to doors,
    )

    @Before
    fun setUp() {
        pairing = TrafficPairing()
    }

    @Test
    fun aLateAnswerIsNotHandedToTheQuestionAfterIt() {
        // The stall watch's read gets no answer in time, then the heartbeat
        // asks, and the stall read's answer comes while the heartbeat waits.
        val stall = Asker()
        val beat = Asker()
        val stallNumber = pairing.ask(beat = false, answer = stall.answer)
        pairing.timedOut(stallNumber)
        val beatNumber = pairing.ask(beat = true, answer = beat.answer)

        assertFalse(pairing.answered(stallNumber, answer(10L, 100L)))
        assertTrue("the heartbeat still waits for its own answer", beat.heard.isEmpty())

        val session = block(300_000L, 60L, 5_000L, listOf(listOf(0L, 20L, 200L)))
        assertTrue(pairing.answered(beatNumber, answer(20L, 200L, session)))

        assertNull(stall.only)
        val got = beat.only!!
        // Its own block, and the late answer's bytes added to its own.
        assertEquals(session, got["session"])
        assertEquals(30L, got["bytes_up"])
        assertEquals(300L, got["bytes_down"])
    }

    @Test
    fun anAnswerForNoQuestionIsKeptAndItsBytesGoWithTheNextAnswer() {
        assertFalse(pairing.answered(41L, answer(7L, 70L, door = 0)))
        assertFalse(pairing.answered(42L, answer(3L, 30L, door = 1)))
        val asker = Asker()
        val number = pairing.ask(beat = false, answer = asker.answer)
        assertTrue(pairing.answered(number, answer(1L, 10L, door = 2)))

        assertEquals(answer(11L, 110L, door = 2), asker.only)

        // Handed once: the next answer is its own alone.
        val next = Asker()
        val after = pairing.ask(beat = false, answer = next.answer)
        pairing.answered(after, answer(5L, 50L))
        assertEquals(answer(5L, 50L), next.only)
    }

    @Test
    fun aBlockThatComesWithAnotherReadsAnswerGoesWithTheNextHeartbeat() {
        // A heartbeat's answer comes late and is kept, block and all. The
        // stall watch's next read gets its bytes but not its block. The next
        // heartbeat gets that block merged with its own.
        val first = Asker()
        val firstNumber = pairing.ask(beat = true, answer = first.answer)
        pairing.timedOut(firstNumber)
        val older = block(
            intervalMs = 300_000L,
            samples = 60L,
            downTotal = 4_000L,
            doors = listOf(listOf(0L, 5L, 50L), listOf(1L, 1L, 10L)),
            stalls = 1L,
            stallMs = 9_000L,
            busy = 4L,
            medKbps = 800L,
        )
        assertFalse(pairing.answered(firstNumber, answer(6L, 60L, older)))

        val stall = Asker()
        val stallNumber = pairing.ask(beat = false, answer = stall.answer)
        pairing.answered(stallNumber, answer(2L, 20L))
        assertEquals(answer(8L, 80L), stall.only)

        val beat = Asker()
        val beatNumber = pairing.ask(beat = true, answer = beat.answer)
        val newer = block(
            intervalMs = 290_000L,
            samples = 58L,
            downTotal = 5_000L,
            doors = listOf(listOf(1L, 2L, 20L), listOf(2L, 3L, 30L)),
            stalls = 0L,
            stallMs = 0L,
            busy = 2L,
            medKbps = 300L,
        )
        pairing.answered(beatNumber, answer(4L, 40L, newer))

        assertNull(first.only)
        val got = beat.only!!
        assertEquals(4L, got["bytes_up"])
        assertEquals(40L, got["bytes_down"])
        @Suppress("UNCHECKED_CAST")
        val merged = got["session"] as Map<String, Any?>
        // Counts of the two intervals added.
        assertEquals(590_000L, merged["interval_ms"])
        assertEquals(118L, merged["samples"])
        assertEquals(6L, merged["busy_samples"])
        assertEquals(1L, merged["stalls"])
        assertEquals(9_000L, merged["stall_ms"])
        assertEquals(
            listOf(listOf(0L, 5L, 50L), listOf(1L, 3L, 30L), listOf(2L, 3L, 30L)),
            merged["doors"],
        )
        // Totals since the core started, and the speeds, from the newer block.
        assertEquals(5_000L, merged["down_total"])
        assertEquals(500L, merged["up_total"])
        assertEquals(900L, merged["first_down_ms"])
        assertEquals(300L, merged["tput_med_kbps"])
        assertEquals(600L, merged["tput_p90_kbps"])
    }

    @Test
    fun aWaitThatEndsWithKeptAnswersHandsThemOutInsteadOfNothing() {
        // Nothing kept: the wait ends with null, as before.
        val empty = Asker()
        pairing.timedOut(pairing.ask(beat = true, answer = empty.answer))
        assertNull(empty.only)

        // A heartbeat's late answer is kept. The next read's wait ends too:
        // it gets the kept bytes, and the block stays for a heartbeat.
        val session = block(300_000L, 60L, 5_000L, listOf(listOf(0L, 9L, 90L)))
        pairing.answered(1L, answer(9L, 90L, session, door = 0))
        val stall = Asker()
        pairing.timedOut(pairing.ask(beat = false, answer = stall.answer))
        assertEquals(answer(9L, 90L, door = 0), stall.only)

        // The next late answer is kept, and a heartbeat whose wait ends
        // takes its bytes and the kept block.
        pairing.answered(2L, answer(1L, 10L, door = 0))
        val beat = Asker()
        val beatNumber = pairing.ask(beat = true, answer = beat.answer)
        pairing.timedOut(beatNumber)
        assertEquals(answer(1L, 10L, session, door = 0), beat.only)

        // Its own answer, when it comes, is kept for the next question.
        assertFalse(pairing.answered(beatNumber, answer(2L, 20L)))
        assertEquals(1, beat.heard.size)
        val next = Asker()
        pairing.timedOut(pairing.ask(beat = false, answer = next.answer))
        assertEquals(answer(2L, 20L), next.only)
    }

    @Test
    fun aKeptBlockAloneIsNoAnswer() {
        // The block waits while another read took the bytes it came with.
        val session = block(300_000L, 60L, 5_000L, listOf(listOf(0L, 9L, 90L)))
        pairing.answered(0L, answer(9L, 90L, session))
        val stall = Asker()
        pairing.answered(pairing.ask(beat = false, answer = stall.answer), answer(1L, 10L))
        assertEquals(answer(10L, 100L), stall.only)

        // A heartbeat whose wait ends with only the block gets nothing, so it
        // reports no bytes it does not have, and the block waits on.
        val skipped = Asker()
        pairing.timedOut(pairing.ask(beat = true, answer = skipped.answer))
        assertNull(skipped.only)

        val beat = Asker()
        pairing.answered(pairing.ask(beat = true, answer = beat.answer), answer(3L, 30L))
        assertEquals(answer(3L, 30L, session), beat.only)
    }

    @Test
    fun aDroppedQuestionHearsNothingAndItsLateAnswerIsKept() {
        val replaced = Asker()
        val replacedNumber = pairing.ask(beat = false, answer = replaced.answer)
        pairing.dropped(replacedNumber)
        assertNull(replaced.only)

        val asker = Asker()
        val number = pairing.ask(beat = false, answer = asker.answer)
        assertFalse(pairing.answered(replacedNumber, answer(4L, 40L)))
        assertTrue(asker.heard.isEmpty())
        pairing.answered(number, answer(1L, 10L))
        assertEquals(answer(5L, 50L), asker.only)
        assertEquals(1, replaced.heard.size)
    }

    @Test
    fun anUnreadableAnswerIsNeverZeroBytes() {
        // For no question: nothing is kept.
        assertFalse(pairing.answered(9L, null))
        val first = Asker()
        pairing.timedOut(pairing.ask(beat = false, answer = first.answer))
        assertNull(first.only)

        // For its own question: no other answer is coming, so it gets what
        // is kept, or null.
        val second = Asker()
        pairing.answered(pairing.ask(beat = false, answer = second.answer), null)
        assertNull(second.only)
        pairing.answered(70L, answer(6L, 60L))
        val third = Asker()
        pairing.answered(pairing.ask(beat = false, answer = third.answer), null)
        assertEquals(answer(6L, 60L), third.only)
    }

    @Test
    fun aNewConnectDropsWhatIsKept() {
        // Kept from the tunnel before: the next question gets the bytes, and
        // the block waits for a heartbeat.
        pairing.answered(0L, answer(9L, 90L, block(300_000L, 60L, 5_000L, emptyList())))
        val before = Asker()
        pairing.timedOut(pairing.ask(beat = false, answer = before.answer))
        assertEquals(answer(9L, 90L), before.only)

        // Another answer is kept, then the app connects again.
        pairing.answered(0L, answer(4L, 40L))
        pairing.forget()

        val beat = Asker()
        pairing.timedOut(pairing.ask(beat = true, answer = beat.answer))
        assertNull(beat.only)
        val next = Asker()
        pairing.answered(pairing.ask(beat = true, answer = next.answer), answer(1L, 10L))
        assertEquals(answer(1L, 10L), next.only)
    }

    @Test
    fun anAnswerOfTheTunnelBeforeThatComesAfterTheConnectIsDropped() {
        // A heartbeat of the old tunnel waits in vain, then the app connects
        // again, for example after a stall. The old tunnel's answer comes
        // after that, with 2 MB and a block of 310 s with two stalls.
        val old = Asker()
        val oldNumber = pairing.ask(beat = true, answer = old.answer)
        pairing.timedOut(oldNumber)
        pairing.forget()
        val oldBlock = block(
            intervalMs = 310_000L,
            samples = 62L,
            downTotal = 9_000_000L,
            doors = listOf(listOf(0L, 5_000L, 2_000_000L)),
            stalls = 2L,
            stallMs = 20_000L,
        )
        assertFalse(pairing.answered(oldNumber, answer(5_000L, 2_000_000L, oldBlock)))

        // The old tunnel's stop message comes after its answers, and the new
        // tunnel's start message after that.
        assertTrue("the stop drops the late answer", pairing.heard(AppConfig.MSG_STATE_STOP_SUCCESS))
        assertFalse("nothing left for the start", pairing.heard(AppConfig.MSG_STATE_START_SUCCESS))
        assertEquals(0, pairing.keptAnswers)
        assertFalse(pairing.blockKept)

        // The new tunnel's first heartbeat gets its own answer alone: no
        // bytes of the old tunnel, and no stalls or doors of the old block.
        val beat = Asker()
        val newBlock = block(20_000L, 4L, 0L, listOf(listOf(0L, 0L, 0L)))
        pairing.answered(pairing.ask(beat = true, answer = beat.answer), answer(0L, 0L, newBlock))
        assertNull(old.only)
        assertEquals(answer(0L, 0L, newBlock), beat.only)
    }

    @Test
    fun aTunnelStartOrStopWithoutTheAppsConnectDropsWhatIsKept() {
        // The tile, the widget and always-on start a tunnel without the
        // app's connect, so only the tunnel's own messages say so.
        for (key in listOf(AppConfig.MSG_STATE_STOP_SUCCESS, AppConfig.MSG_STATE_START_SUCCESS)) {
            val session = block(300_000L, 60L, 5_000L, listOf(listOf(1L, 9L, 90L)))
            assertFalse(pairing.answered(0L, answer(9L, 90L, session, door = 1)))
            assertTrue(pairing.heard(key))

            // A wait that ends finds nothing kept, and the next heartbeat
            // gets its own answer alone.
            val skipped = Asker()
            pairing.timedOut(pairing.ask(beat = true, answer = skipped.answer))
            assertNull(skipped.only)
            val beat = Asker()
            pairing.answered(pairing.ask(beat = true, answer = beat.answer), answer(1L, 10L, door = 0))
            assertEquals(answer(1L, 10L, door = 0), beat.only)
        }

        // A block kept from another read's answer is dropped too.
        val session = block(300_000L, 60L, 5_000L, emptyList())
        val stall = Asker()
        pairing.answered(pairing.ask(beat = false, answer = stall.answer), answer(2L, 20L, session))
        assertEquals(answer(2L, 20L), stall.only)
        assertTrue(pairing.blockKept)
        assertTrue(pairing.heard(AppConfig.MSG_STATE_STOP_SUCCESS))
        val beat = Asker()
        pairing.answered(pairing.ask(beat = true, answer = beat.answer), answer(3L, 30L))
        assertEquals(answer(3L, 30L), beat.only)
    }

    @Test
    fun theTunnelsOtherMessagesLeaveWhatIsKept() {
        // The answer to the app's status question says the tunnel runs on.
        val session = block(300_000L, 60L, 5_000L, emptyList())
        pairing.answered(0L, answer(4L, 40L, session))
        assertFalse(pairing.heard(AppConfig.MSG_STATE_RUNNING))
        assertFalse(pairing.heard(AppConfig.MSG_MEASURE_DELAY_SUCCESS))
        assertFalse(pairing.heard(AppConfig.MSG_STATE_START_FAILURE))

        val beat = Asker()
        pairing.answered(pairing.ask(beat = true, answer = beat.answer), answer(1L, 10L))
        assertEquals(answer(5L, 50L, session), beat.only)
    }

    @Test
    fun twoAskersInFlightEachGetTheirOwnAnswerAsTheTunnelSentIt() {
        // The keeper and the app's engine both wait, and the answers come in
        // the other order, each in time: each is handed unchanged.
        val keeper = Asker()
        val app = Asker()
        val keeperNumber = pairing.ask(beat = true, answer = keeper.answer)
        val appNumber = pairing.ask(beat = false, answer = app.answer)
        val keeperBlock = block(300_000L, 60L, 5_000L, listOf(listOf(0L, 1L, 10L)))

        assertTrue(pairing.answered(appNumber, answer(2L, 20L)))
        assertTrue(pairing.answered(keeperNumber, answer(1L, 10L, keeperBlock)))

        assertEquals(answer(2L, 20L), app.only)
        assertEquals(answer(1L, 10L, keeperBlock), keeper.only)
    }
}
