package com.vpn.fortivavpn.service

/**
 * What the output monitor of one tun2socks process does once that process
 * has ended (V2RayVpnService.startTun2socks).
 */
object Tun2socksWatch {

    /**
     * Whether tun2socks is started again after [ended] exited: only while
     * the tunnel is up and [ended] is still the service's current process.
     * When a new start has replaced it, the new start runs its own process
     * and its own monitor, and a restart here would put a second tun2socks
     * beside it.
     */
    fun restart(tunnelUp: Boolean, ended: Process, current: Process?): Boolean =
        tunnelUp && ended === current
}
