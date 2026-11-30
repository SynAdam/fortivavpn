package com.vpn.fortivavpn.handler

/**
 * The phone's network types, in the words connectivity_plus's
 * checkConnectivity answers with (its Connectivity.getCapabilitiesList),
 * for the tunnel channel's "networkTypes" (MainActivity.networkTypes).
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
}
