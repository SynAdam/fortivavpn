package com.vpn.fortivavpn.handler

import com.vpn.fortivavpn.AppConfig
import com.vpn.fortivavpn.util.Utils
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket

/**
 * The local ports the core listens on: its SOCKS port, and its DNS port
 * when the local DNS setting is on.
 *
 * Each try of the core takes the preferred port when it is free, and
 * another free port when it is not. The preferred ports are the settings,
 * or 10808 and 10853. Other VPN apps can listen on those same two: they
 * are the defaults of the open source client this app's Android side
 * comes from. A core of our own can hold one too: a core whose start
 * failed after it opened its ports keeps them open in the tunnel's process
 * (libv2ray closes nothing on "startup failed"). Before, every start then
 * failed with "address already in use" while the port stayed held
 * (StartFailure.PORT_IN_USE).
 *
 * [Tries] stores the ports in the settings store, which the app's main
 * process reads too, before the config of each try is built. The config,
 * tun2socks and every check through the SOCKS port read them from there
 * (SettingsManager.getSocksPort and getLocalDnsPort), so they all use the
 * same ports. They stay stored after the core stops. A knock on the port
 * after a stop then finds nothing, rather than another app that listens
 * on the preferred port.
 */
object LocalPorts {
    data class Ports(val socks: Int, val dns: Int)

    /** How many ports the system is asked for before the preferred one is kept. */
    internal const val ANY_TRIES = 8

    /** The SOCKS port the core listens on: the last one [Tries] stored, else the preferred one. */
    fun socks(): Int = stored(AppConfig.PREF_CORE_SOCKS_PORT) ?: preferredSocks()

    /** The local DNS port, the same way as [socks]. */
    fun dns(): Int = stored(AppConfig.PREF_CORE_DNS_PORT) ?: preferredDns()

    fun preferredSocks(): Int =
        valid(Utils.parseInt(MmkvManager.decodeSettingsString(AppConfig.PREF_SOCKS_PORT), -1))
            ?: AppConfig.PORT_SOCKS.toInt()

    fun preferredDns(): Int =
        valid(Utils.parseInt(MmkvManager.decodeSettingsString(AppConfig.PREF_LOCAL_DNS_PORT), -1))
            ?: AppConfig.PORT_LOCAL_DNS.toInt()

    /**
     * The ports of one start of the core, across the tries CoreStart makes.
     * Made before the first config is built, with the ports of the first
     * try in [ports]. [reserved] holds ports something else is about to
     * listen on: the backup network's proxy.
     */
    class Tries internal constructor(
        reserved: Set<Int>,
        private val free: (Int) -> Boolean,
        private val any: () -> Int?,
    ) {
        constructor(reserved: Set<Int>) : this(reserved, LocalPorts::isFree, LocalPorts::anyPort)

        private val avoid = reserved.toMutableSet()

        var ports: Ports = LocalPorts.choose(avoid, free, any)
            private set

        /**
         * The ports for the next try, chosen as for the first: the
         * preferred ones when free, else others. [refused] means the core
         * could not listen on the ports of the last try, so this start does
         * not take them again, even when they look free.
         */
        fun next(refused: Boolean): Ports {
            if (refused) {
                avoid.add(ports.socks)
                avoid.add(ports.dns)
            }
            ports = LocalPorts.choose(avoid, free, any)
            return ports
        }
    }

    /**
     * The ports for the next try of the core, stored for every reader.
     * [avoid] holds ports that must not be taken. A port that cannot be
     * moved keeps its preferred value, as before.
     */
    internal fun choose(avoid: Set<Int>, free: (Int) -> Boolean, any: () -> Int?): Ports {
        val preferred = Ports(preferredSocks(), preferredDns())
        val dnsOn = MmkvManager.decodeSettingsBool(AppConfig.PREF_LOCAL_DNS_ENABLED)
        val ports = pick(preferred, dnsOn, avoid, free, any)
        // Nothing is logged here. The app's log lines go out with
        // connection reports (MainActivity.coreLogTail), and a line that
        // says a port moved would say that another app holds our port.
        try {
            MmkvManager.encodeSettings(AppConfig.PREF_CORE_SOCKS_PORT, ports.socks.toString())
            MmkvManager.encodeSettings(AppConfig.PREF_CORE_DNS_PORT, ports.dns.toString())
        } catch (_: Exception) {
            // Every reader then reads the ports stored before, the config
            // included, so they still agree with each other.
        }
        return ports
    }

    /**
     * [choose] without the store: [free] says whether a port can be
     * listened on now, and [any] gives a port the system has free, or null.
     * The DNS port is only looked at when the local DNS setting is on
     * ([dnsOn]), because nothing listens on it otherwise. It never takes
     * the SOCKS port.
     */
    internal fun pick(
        preferred: Ports,
        dnsOn: Boolean,
        avoid: Set<Int>,
        free: (Int) -> Boolean,
        any: () -> Int?,
    ): Ports {
        val socks = one(preferred.socks, avoid, free, any) ?: preferred.socks
        val dns = if (dnsOn) one(preferred.dns, avoid + socks, free, any) ?: preferred.dns else preferred.dns
        return Ports(socks, dns)
    }

    /** [preferred] when it is free and not in [avoid], else another free port, else null. */
    internal fun one(preferred: Int, avoid: Set<Int>, free: (Int) -> Boolean, any: () -> Int?): Int? {
        if (preferred !in avoid && free(preferred)) return preferred
        repeat(ANY_TRIES) {
            val port = any() ?: return null
            if (port != preferred && port !in avoid && free(port)) return port
        }
        return null
    }

    /**
     * Whether the core could listen on [port] now: TCP and UDP on loopback,
     * where its SOCKS and DNS inbounds listen (V2rayConfigManager). The SOCKS
     * inbound carries UDP on the same port, so both must be free.
     * The TCP probe reuses the address as the core's listener does, so a
     * closed connection that lingers on the port does not count as in use.
     */
    internal fun isFree(port: Int): Boolean {
        if (port !in 1..65535) return false
        val address = InetSocketAddress(InetAddress.getByName(AppConfig.LOOPBACK), port)
        return try {
            val tcp = ServerSocket()
            try {
                tcp.reuseAddress = true
                tcp.bind(address)
            } finally {
                tcp.close()
            }
            val udp = DatagramSocket(null)
            try {
                udp.bind(address)
            } finally {
                udp.close()
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    /** A TCP port on loopback that the system has free now, or null. */
    private fun anyPort(): Int? = try {
        val socket = ServerSocket()
        try {
            socket.bind(InetSocketAddress(InetAddress.getByName(AppConfig.LOOPBACK), 0))
            socket.localPort
        } finally {
            socket.close()
        }
    } catch (_: Exception) {
        null
    }

    private fun stored(key: String): Int? = try {
        valid(MmkvManager.decodeSettingsString(key)?.toIntOrNull())
    } catch (_: Exception) {
        null
    }

    private fun valid(port: Int?): Int? = port?.takeIf { it in 1..65535 }
}
