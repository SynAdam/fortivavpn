package com.vpn.fortivavpn.service

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** When an empty answer of the core's counters is 0, and when it is no reading. */
class CounterReadsTest {
    private val reads = CounterReads()

    @Test
    fun nothingCountedYetIsZeroForAFailedVerifyAlone() {
        reads.started(counting = true)
        for (empty in listOf("", null)) {
            assertTrue(reads.took(empty).isEmpty())
            assertTrue(reads.answers(verify = true))
            assertFalse(reads.answers(verify = false))
        }
    }

    /** What the app is then handed: 0 bytes, and the door in use. */
    @Test
    fun theZeroReachesTheAppWithTheDoor() {
        reads.started(counting = true)
        val doors = reads.took("")
        val payload = StatsPayload.encodePlain(
            doors.values.sumOf { it.up },
            doors.values.sumOf { it.down },
            1,
            "{}",
        )
        val stats = StatsPayload.parse(payload)
        assertEquals(0L, stats?.get("bytes_down"))
        assertEquals(1, stats?.get("door_index"))
    }

    @Test
    fun onceAByteWasCountedEveryQuestionIsAnswered() {
        reads.started(counting = true)
        assertEquals(264L, reads.took("proxy,downlink,264;").getValue(0).down)
        assertTrue(reads.answers(verify = true))
        assertTrue(reads.answers(verify = false))
        assertTrue(reads.took("").isEmpty())
        assertTrue(reads.answers(verify = false))
    }

    @Test
    fun aReadThatFailedIsNeverZero() {
        reads.started(counting = true)
        assertFalse("not read yet", reads.answers(verify = true))
        reads.failed()
        assertFalse(reads.answers(verify = true))
        reads.took("")
        assertTrue(reads.answers(verify = true))
        reads.failed()
        assertFalse(reads.answers(verify = true))
    }

    /** A custom config is run as it came, and may not count at all. */
    @Test
    fun aCoreThatMayNotCountIsNeverZero() {
        reads.started(counting = false)
        reads.took("")
        assertFalse(reads.answers(verify = true))
        reads.took("proxy,downlink,5;")
        assertTrue(reads.answers(verify = true))
    }

    @Test
    fun aNewCoreStartsAgain() {
        reads.started(counting = true)
        reads.took("proxy,downlink,5;")
        reads.started(counting = true)
        assertFalse(reads.answers(verify = false))
        assertFalse(reads.answers(verify = true))
    }
}
