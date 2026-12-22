package com.vpn.fortivavpn.service

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * What each door carried since the core started, whoever read the counters
 * (clients #590): the app's reads, the keeper's while the app is away, and
 * the session readings all reset them.
 */
class DoorTallyTest {
    private fun reading(vararg doors: Pair<Int, Long>): Map<Int, SessionMeter.Bytes> =
        doors.associate { (index, down) -> index to SessionMeter.Bytes(up = 100L, down = down) }

    @Test
    fun everyReadAddsWhatItTookToItsDoor() {
        val tally = DoorTally()
        // The app reads, then the keeper reads 50 times while the app is
        // away, then the app again.
        tally.add(reading(0 to 4_000L, 1 to 60_000L))
        repeat(50) { tally.add(reading(1 to 20_000_000L)) }
        tally.add(reading(1 to 100_000L))

        assertEquals(4_000L, tally.down(0))
        assertEquals(60_000L + 50 * 20_000_000L + 100_000L, tally.down(1))
        assertEquals(0L, tally.down(2))
    }

    @Test
    fun theCountsOfTheTrafficAnswerGoToTheirDoors() {
        val tally = DoorTally()
        tally.add(SessionMeter.parseTraffic("proxy@1,downlink,700;proxy@1,uplink,30;direct,downlink,900;"))
        tally.add(SessionMeter.parseTraffic("proxy@1,downlink,300;proxy@2,downlink,5;"))

        assertEquals(1_000L, tally.down(1))
        assertEquals(5L, tally.down(2))
    }

    @Test
    fun aNewCoreStartsFromNothing() {
        val tally = DoorTally()
        tally.add(reading(1 to 2_000_000L))
        tally.clear()

        assertEquals(0L, tally.down(1))
    }
}
