package com.vpn.fortivavpn.handler

import android.content.Context
import android.net.NetworkCapabilities
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.junit.Assert.assertEquals
import org.junit.Test
import org.mockito.Mockito.mock
import org.mockito.Mockito.verify
import org.mockito.Mockito.verifyNoMoreInteractions
import org.mockito.Mockito.`when`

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

    /** Capabilities with internet and [transports], as Android reports them. */
    private fun caps(vararg transports: Int): NetworkCapabilities {
        val caps = mock(NetworkCapabilities::class.java)
        `when`(caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)).thenReturn(true)
        for (transport in transports) `when`(caps.hasTransport(transport)).thenReturn(true)
        return caps
    }

    @Test
    fun noNetworkIsNone() {
        assertEquals(listOf("none"), NetworkTypes.of(null))
    }

    @Test
    fun theCapabilitiesReadAsThePluginReadsThem() {
        assertEquals(listOf("wifi"), NetworkTypes.of(caps(NetworkCapabilities.TRANSPORT_WIFI)))
        // Wi-Fi Aware is wifi, as in connectivity_plus.
        assertEquals(listOf("wifi"), NetworkTypes.of(caps(NetworkCapabilities.TRANSPORT_WIFI_AWARE)))
        assertEquals(
            listOf("vpn", "mobile"),
            NetworkTypes.of(caps(NetworkCapabilities.TRANSPORT_VPN, NetworkCapabilities.TRANSPORT_CELLULAR)),
        )
        assertEquals(listOf("other"), NetworkTypes.of(caps()))
        // Transports without internet are none.
        val noInternet = mock(NetworkCapabilities::class.java)
        `when`(noInternet.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)).thenReturn(true)
        assertEquals(listOf("none"), NetworkTypes.of(noInternet))
    }

    @Test
    fun theBackgroundEnginesTunnelChannelAnswersNothingButNetworkTypes() {
        // The keeper's and the message checks' engines. Not implemented is
        // what Dart heard there before, with no handler at all.
        val context = mock(Context::class.java)
        `when`(context.applicationContext).thenReturn(context)
        val handler = NetworkTypes.onlyNetworkTypes(context)
        for (method in listOf("connect", "getStatus", "tunnelStats", "localSocks")) {
            val result = mock(MethodChannel.Result::class.java)
            handler.onMethodCall(MethodCall(method, null), result)
            verify(result).notImplemented()
            verifyNoMoreInteractions(result)
        }
    }
}
