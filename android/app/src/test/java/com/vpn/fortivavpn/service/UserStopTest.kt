package com.vpn.fortivavpn.service

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * A stop from the notification, the quick settings tile or the widget is
 * the person's own (V2RayVpnService.REASON_USER_STOP). It said nothing, and
 * the app filed each one as a drop with no known cause.
 */
class UserStopTest {
    private val second = 1_000_000_000L

    @Test
    fun theTileAndTheWidgetSendTheirTimeAndTheReason() {
        val content = StopTimes.content(100 * second, V2RayVpnService.REASON_USER_STOP)
        assertEquals(100 * second, StopTimes.parse(content))
        assertEquals("user_stop", StopTimes.reason(content))
    }

    @Test
    fun theNotificationSendsTheReasonWithNoTime() {
        // Its intent is made once, so it carries no time (StopTimes).
        val content = StopTimes.content(0, V2RayVpnService.REASON_USER_STOP)
        assertEquals(0L, StopTimes.parse(content))
        assertEquals("user_stop", StopTimes.reason(content))
    }

    @Test
    fun theAppsOwnStopSaysNoReason() {
        val content = StopTimes.content(100 * second)
        assertEquals("${100 * second}", content)
        assertEquals(100 * second, StopTimes.parse(content))
        assertEquals("", StopTimes.reason(content))
        assertEquals("", StopTimes.reason(null))
    }

    @Test
    fun thePersonsStopIsTheReasonTheAppHears() {
        // Even moments after a network loss, which would otherwise explain it.
        val now = 500L * 1000
        assertEquals(
            "user_stop",
            V2RayVpnService.teardownReason(V2RayVpnService.REASON_USER_STOP, networkLostAt = now - 1000, now = now),
        )
    }

    @Test
    fun withNoStopReasonALostNetworkOrNothingExplainsIt() {
        val now = 500L * 1000
        assertEquals("network_lost", V2RayVpnService.teardownReason(null, networkLostAt = now - 1000, now = now))
        assertEquals("", V2RayVpnService.teardownReason(null, networkLostAt = 0L, now = now))
        assertEquals("", V2RayVpnService.teardownReason(null, networkLostAt = now - 60_000, now = now))
    }
}
