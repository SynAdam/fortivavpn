package com.vpn.fortivavpn.handler

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import com.vpn.fortivavpn.util.OffMain
import io.flutter.plugin.common.MethodChannel

/**
 * The phone's network types, in the words connectivity_plus's
 * checkConnectivity answers with (its Connectivity.getCapabilitiesList),
 * for the tunnel channel's "networkTypes" (MainActivity) and the app's
 * network change stream (NetworkWatch).
 *
 * The app reads them itself because connectivity_plus reads them on the
 * main thread, and that read is a binder call that has taken longer than
 * Android's 5 second limit (OffMain). Kept apart from the Android calls so
 * the mapping can be tested without a device.
 */
object NetworkTypes {

    /**
     * "none" for a network without internet, or no network at all.
     * Otherwise each transport the network has, in the plugin's order, and
     * "other" when it has none of them.
     */
    fun names(
        internet: Boolean,
        wifi: Boolean,
        ethernet: Boolean,
        vpn: Boolean,
        cellular: Boolean,
        bluetooth: Boolean,
        satellite: Boolean,
    ): List<String> {
        if (!internet) return listOf("none")
        val out = buildList {
            if (wifi) add("wifi")
            if (ethernet) add("ethernet")
            if (vpn) add("vpn")
            if (cellular) add("mobile")
            if (bluetooth) add("bluetooth")
            if (satellite) add("satellite")
        }
        return out.ifEmpty { listOf("other") }
    }

    /** [names] for a network with [caps], or for none when null. */
    fun of(caps: NetworkCapabilities?): List<String> {
        fun has(transport: Int) = caps?.hasTransport(transport) == true
        return names(
            internet = caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true,
            wifi = has(NetworkCapabilities.TRANSPORT_WIFI) || has(NetworkCapabilities.TRANSPORT_WIFI_AWARE),
            ethernet = has(NetworkCapabilities.TRANSPORT_ETHERNET),
            vpn = has(NetworkCapabilities.TRANSPORT_VPN),
            cellular = has(NetworkCapabilities.TRANSPORT_CELLULAR),
            bluetooth = has(NetworkCapabilities.TRANSPORT_BLUETOOTH),
            satellite = Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM &&
                has(NetworkCapabilities.TRANSPORT_SATELLITE),
        )
    }

    /**
     * What connectivity_plus's checkConnectivity answers, for the active
     * network. Binder calls: call it off the main thread.
     */
    fun read(context: Context): List<String> {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        return of(cm.activeNetwork?.let { cm.getNetworkCapabilities(it) })
    }

    /**
     * A handler for the tunnel channel ("fortiva/tunnel") of the engines
     * that have no MainActivity: the keeper's and the message checks'. It
     * answers only "networkTypes", off the main thread. Every other call
     * answers not implemented, which Dart hears as the
     * MissingPluginException those engines got with no handler at all.
     *
     * Without it, NetworkTypes.check in Dart fell back to connectivity_plus
     * there, which reads on the main thread. Each keeper run reports its
     * events with the network type.
     */
    fun onlyNetworkTypes(context: Context): MethodChannel.MethodCallHandler {
        val app = context.applicationContext
        return MethodChannel.MethodCallHandler { call, result ->
            if (call.method == "networkTypes") {
                OffMain.reads.answer(result) { read(app) }
            } else {
                result.notImplemented()
            }
        }
    }

    /** The channel MainActivity and the handler above answer on. */
    const val TUNNEL_CHANNEL = "fortiva/tunnel"
}
