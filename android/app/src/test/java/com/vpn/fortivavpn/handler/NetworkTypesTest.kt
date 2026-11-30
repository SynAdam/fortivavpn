package com.vpn.fortivavpn.handler

import org.junit.Assert.assertEquals
import org.junit.Test

class NetworkTypesTest {
    private fun names(
        internet: Boolean = true,
        wifi: Boolean = false,
        ethernet: Boolean = false,
        vpn: Boolean = false,
        cellular: Boolean = false,
        bluetooth: Boolean = false,
        satellite: Boolean = false,
    ) = NetworkTypes.names(internet, wifi, ethernet, vpn, cellular, bluetooth, satellite)

    @Test
    fun aNetworkWithoutInternetIsNone() {
        assertEquals(listOf("none"), names(internet = false))
        // Its transports do not count, as in connectivity_plus.
        assertEquals(listOf("none"), names(internet = false, wifi = true, cellular = true))
    }

    @Test
    fun eachTransportIsNamedInThePluginsOrder() {
        assertEquals(listOf("wifi"), names(wifi = true))
        assertEquals(listOf("mobile"), names(cellular = true))
        assertEquals(listOf("ethernet"), names(ethernet = true))
        assertEquals(listOf("bluetooth"), names(bluetooth = true))
        assertEquals(listOf("satellite"), names(satellite = true))
        // Another app's VPN over mobile data: the app's callers skip "vpn".
        assertEquals(listOf("vpn", "mobile"), names(vpn = true, cellular = true))
        assertEquals(
            listOf("wifi", "ethernet", "vpn", "mobile", "bluetooth", "satellite"),
            names(wifi = true, ethernet = true, vpn = true, cellular = true, bluetooth = true, satellite = true),
        )
    }

    @Test
    fun internetWithNoKnownTransportIsOther() {
        assertEquals(listOf("other"), names())
    }
}
