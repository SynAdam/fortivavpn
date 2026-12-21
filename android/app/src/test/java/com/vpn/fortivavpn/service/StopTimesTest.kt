package com.vpn.fortivavpn.service

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Which starts a stop ends, by the times the app keeps for both
 * (StopTimes). A Disconnect tapped on a slow phone before the tunnel's
 * process listened for it was lost, and the start then came up.
 */
class StopTimesTest {
    private val second = 1_000_000_000L

    @Test
    fun aStopAskedAfterTheStartStopsItUnheard() {
        val askedAt = 100 * second
        assertTrue(StopTimes.stopped(askedAt, stoppedAt = askedAt + 1, now = askedAt + 2 * second))
    }

    @Test
    fun theStopBeforeAStartDoesNotStopIt() {
        // startContextService stops the old tunnel, waits 500 ms and asks.
        val stoppedAt = 100 * second
        assertFalse(StopTimes.stopped(stoppedAt + second / 2, stoppedAt, now = stoppedAt + second))
    }

    @Test
    fun aStopAtTheSameTimeDoesNotStopTheStart() {
        val at = 100 * second
        assertFalse(StopTimes.stopped(at, stoppedAt = at, now = at + second))
    }

    @Test
    fun aStartFromAndroidIsNeverStoppedByAKeptTime() {
        // Always-on and Android's restart carry no time.
        assertFalse(StopTimes.stopped(askedAt = 0, stoppedAt = 100 * second, now = 200 * second))
    }

    @Test
    fun aStopFromBeforeThePhoneRestartedIsIgnored() {
        // The clock starts at zero again, so the old time is later than now.
        assertFalse(StopTimes.stopped(askedAt = 5 * second, stoppedAt = 9_000 * second, now = 6 * second))
    }

    @Test
    fun noStopKeptStopsNothing() {
        assertFalse(StopTimes.stopped(askedAt = 5 * second, stoppedAt = 0, now = 6 * second))
    }

    @Test
    fun aHeardStopAskedAfterTheNewestStartEndsIt() {
        assertTrue(StopTimes.endsNewest(at = 101 * second, askedAt = 100 * second))
    }

    @Test
    fun aLateStopAskedBeforeTheNewestStartLeavesIt() {
        // The connect's own stop, reaching the tunnel's process after the
        // start it came before.
        assertFalse(StopTimes.endsNewest(at = 100 * second, askedAt = 100 * second + second / 2))
    }

    @Test
    fun aStopWithNoTimeEndsTheNewestStart() {
        // The notification's Stop button sends no time.
        assertTrue(StopTimes.endsNewest(at = 0, askedAt = 100 * second))
    }

    @Test
    fun aHeardStopEndsAStartFromAndroid() {
        assertTrue(StopTimes.endsNewest(at = 100 * second, askedAt = 0))
    }

    @Test
    fun aStopsBroadcastCarriesItsTime() {
        assertEquals(123456789L, StopTimes.parse("123456789"))
        assertEquals(0L, StopTimes.parse(""))
        assertEquals(0L, StopTimes.parse(null))
        assertEquals(0L, StopTimes.parse("-5"))
        assertEquals(0L, StopTimes.parse("soon"))
    }
}
