package com.vpn.fortivavpn.service

import android.util.Log
import com.vpn.fortivavpn.AppConfig
import com.vpn.fortivavpn.dto.ConfigResult
import com.vpn.fortivavpn.handler.LocalPorts

/**
 * The configs the tunnel starts its core with, in this order
 * (V2RayServiceManager.startCore):
 *
 * 1. The config as built: the door group when the app sent standby doors,
 *    the one door otherwise, each door with the backend's outbound when the
 *    last connect gave it one (handler/DoorOutbounds.kt).
 * 2. When the core will not start with it and it dials a door with the
 *    backend's outbound: the same doors built again from their links.
 * 3. When a door group still does not start: the one door, from its link.
 *
 * The backend's outbounds and the door group are both newer than the one
 * door's link, so neither may cost the user the connection the link gives.
 *
 * A config the core refused because a local port it listens on was in use
 * is built again on other ports and tried once more, before the next
 * config of the order. The doors were not the problem, so the user keeps
 * the config they would have had. This happens at most [PORT_RETRIES]
 * times in one start (handler/LocalPorts.kt).
 */
object CoreStart {
    /** The config the core started with, and whether it is the door group. */
    class Started(val result: ConfigResult, val grouped: Boolean)

    /** How many times one start builds a config again on new ports. */
    const val PORT_RETRIES = 2

    /**
     * The first config [run] starts, in the order above, or null when none
     * does. [first] is the config as built, and [grouped] whether it is the
     * door group. [build] builds a config again: the group when given
     * grouped true, the one door when given false, with the backend's
     * outbounds when given doorOutbounds true and from the links alone
     * when given false. [portInUse] says whether the core refused the last
     * config because a local port was in use. [build] then has to choose
     * new ports.
     */
    fun firstThatStarts(
        first: ConfigResult,
        grouped: Boolean,
        run: (String) -> Boolean,
        build: (grouped: Boolean, doorOutbounds: Boolean) -> ConfigResult,
        portInUse: () -> Boolean = { false },
    ): Started? {
        var retries = PORT_RETRIES

        // One config of the order: [built], and the same config built again
        // while the core refuses it over a port and retries are left.
        fun attempt(built: ConfigResult, group: Boolean, doorOutbounds: Boolean): ConfigResult? {
            var result = built
            while (result.status) {
                if (run(result.content)) return result
                if (retries == 0 || !portInUse()) return null
                retries--
                // Not logged: the app's log lines go out with connection
                // reports (MainActivity.coreLogTail).
                result = build(group, doorOutbounds)
            }
            return null
        }

        attempt(first, grouped, first.doorOutbounds)?.let { return Started(it, grouped) }
        if (first.doorOutbounds) {
            Log.w(AppConfig.TAG, "[core] the backend's door outbounds did not start; connecting through the links")
            attempt(build(grouped, false), grouped, false)?.let { return Started(it, grouped) }
        }
        if (grouped) {
            // A group that did not start with the backend's outbounds was
            // tried without them above, so the one door goes from its link.
            Log.w(AppConfig.TAG, "[core] the door group did not start; connecting through one door")
            attempt(build(false, false), false, false)?.let { return Started(it, false) }
        }
        return null
    }

    /**
     * [firstThatStarts] as V2RayServiceManager.startCore runs it. [ports]
     * holds the ports of this start, with those of [first] in it.
     * [lastError] is why the last [run] failed, as a StartFailure word.
     * [config] builds a config as [firstThatStarts]'s build does, on the
     * ports stored last (LocalPorts).
     *
     * Each config after [first] is built on ports chosen again just before
     * it, because a core whose start failed can still hold the ports it
     * opened. When the core refused the last config over a port in use,
     * this start does not take that config's ports again, and the same
     * config is built again on other ports.
     */
    fun firstOnFreePorts(
        first: ConfigResult,
        grouped: Boolean,
        run: (String) -> Boolean,
        ports: LocalPorts.Tries,
        lastError: () -> String?,
        config: (grouped: Boolean, doorOutbounds: Boolean) -> ConfigResult,
    ): Started? {
        val portInUse = { lastError() == StartFailure.PORT_IN_USE }
        return firstThatStarts(
            first,
            grouped,
            run,
            build = { group, doorOutbounds ->
                ports.next(refused = portInUse())
                config(group, doorOutbounds)
            },
            portInUse = portInUse,
        )
    }
}
