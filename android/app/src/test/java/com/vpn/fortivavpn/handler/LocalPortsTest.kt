package com.vpn.fortivavpn.handler

import com.vpn.fortivavpn.AppConfig
import com.vpn.fortivavpn.handler.LocalPorts.Ports
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket

/**
 * How the core's local ports are chosen at each try (LocalPorts): the
 * preferred ones while they are free, other free ones when they are not,
 * and the same ports for the config, tun2socks and the app's checks.
 */
class LocalPortsTest {
    private lateinit var rig: ConfigRig

    @Before
    fun setUp() {
        rig = ConfigRig()
    }

    @After
    fun tearDown() {
        rig.close()
    }

    private val preferred = Ports(10808, 10853)

    /** Ports the system hands out, in order, and how many were asked for. */
    private class System(vararg ports: Int) {
        private val left = ports.toMutableList()
        var asked = 0

        fun any(): Int? {
            asked++
            return left.removeFirstOrNull()
        }
    }

    @Test
    fun freePreferredPortsAreKeptAndNoOtherIsAskedFor() {
        val system = System(40123)
        assertEquals(preferred, LocalPorts.pick(preferred, true, emptySet(), { true }, system::any))
        assertEquals(0, system.asked)
    }

    @Test
    fun aHeldSocksPortMovesAndTheDnsPortStays() {
        val system = System(40123)
        val ports = LocalPorts.pick(preferred, true, emptySet(), { it != 10808 }, system::any)
        assertEquals(Ports(40123, 10853), ports)
    }

    @Test
    fun aHeldDnsPortMovesOnlyWhenLocalDnsIsOn() {
        val held: (Int) -> Boolean = { it != 10853 }
        assertEquals(Ports(10808, 40123), LocalPorts.pick(preferred, true, emptySet(), held, System(40123)::any))
        // Nothing listens on the DNS port with the setting off.
        val system = System(40123)
        assertEquals(preferred, LocalPorts.pick(preferred, false, emptySet(), held, system::any))
        assertEquals(0, system.asked)
    }

    @Test
    fun aPortToAvoidIsNotTakenEvenWhenFree() {
        val ports = LocalPorts.pick(preferred, false, setOf(10808, 40123), { true }, System(40123, 40124)::any)
        assertEquals(Ports(40124, 10853), ports)
    }

    @Test
    fun theDnsPortNeverTakesTheSocksPort() {
        val ports = LocalPorts.pick(preferred, true, emptySet(), { it > 20000 }, System(40123, 40123, 40124)::any)
        assertEquals(Ports(40123, 40124), ports)
    }

    @Test
    fun aPortTheSystemGivesIsCheckedForUdpToo() {
        // 40123 is free for TCP, which is how the system picked it, but
        // something holds its UDP side.
        val free: (Int) -> Boolean = { it != 10808 && it != 40123 }
        assertEquals(40124, LocalPorts.one(10808, emptySet(), free, System(40123, 40124)::any))
    }

    @Test
    fun withNoFreePortThePreferredOneIsKeptAsBefore() {
        assertEquals(preferred, LocalPorts.pick(preferred, true, emptySet(), { false }, System()::any))
        val busy = System(*IntArray(LocalPorts.ANY_TRIES + 1) { 40000 + it })
        assertEquals(preferred, LocalPorts.pick(preferred, false, emptySet(), { false }, busy::any))
        assertEquals(LocalPorts.ANY_TRIES, busy.asked)
    }

    @Test
    fun aPortHeldOnLoopbackIsNotFreeForTcpOrForUdp() {
        val loopback = InetAddress.getByName(AppConfig.LOOPBACK)
        val tcp = ServerSocket().apply { bind(InetSocketAddress(loopback, 0)) }
        val port = tcp.localPort
        assertFalse(LocalPorts.isFree(port))
        tcp.close()
        assertTrue(LocalPorts.isFree(port))

        val udp = DatagramSocket(InetSocketAddress(loopback, 0))
        val udpPort = udp.localPort
        try {
            assertFalse(LocalPorts.isFree(udpPort))
        } finally {
            udp.close()
        }
        assertFalse(LocalPorts.isFree(0))
        assertFalse(LocalPorts.isFree(70000))
    }

    @Test
    fun everyReaderGetsThePortsOfTheLastTry() {
        // Before any start, the preferred ones, as before.
        assertEquals(10808, SettingsManager.getSocksPort())
        assertEquals(10853, SettingsManager.getLocalDnsPort())

        val held = mutableSetOf(10808)
        val system = System(40123, 40124, 40125)
        val tries = LocalPorts.Tries(emptySet(), { it !in held }, system::any)
        assertEquals(Ports(40123, 10853), tries.ports)
        assertEquals(40123, SettingsManager.getSocksPort())
        assertEquals(10853, SettingsManager.getLocalDnsPort())
        // The core's SOCKS inbound is built on the same port.
        rig.door("door-0", DoorConfigsTest.GROUPS.getValue("four doors").links[0]!!)
        val config = V2rayConfigManager.getV2rayConfig(rig.context, "door-0")
        assertTrue(config.content.contains("\"port\": 40123"))
        assertFalse(config.content.contains("10808"))

        // A try the core refused over a port does not take that port again,
        // though it looks free now.
        assertEquals(Ports(40124, 10853), tries.next(refused = true))
        assertEquals(40124, SettingsManager.getSocksPort())
        // A try refused for another reason starts from the preferred port
        // again, which is still held.
        assertEquals(Ports(40125, 10853), tries.next(refused = false))
        assertEquals(3, system.asked)
        // The preferred port is taken again once it is free, at the next
        // start, or at the next try of a start that did not refuse it.
        held.clear()
        assertEquals(preferred, LocalPorts.Tries(emptySet(), { it !in held }, system::any).ports)
        assertEquals(10808, SettingsManager.getSocksPort())
        assertEquals(3, system.asked)
    }

    @Test
    fun theBackupNetworksPortIsNeverTaken() {
        val tries = LocalPorts.Tries(setOf(40123), { it != 10808 }, System(40123, 40124)::any)
        assertEquals(40124, tries.ports.socks)
    }

    @Test
    fun aBadStoredPortFallsBackToThePreferredOne() {
        MmkvManager.encodeSettings(AppConfig.PREF_CORE_SOCKS_PORT, "70000")
        assertEquals(10808, SettingsManager.getSocksPort())
        MmkvManager.encodeSettings(AppConfig.PREF_CORE_SOCKS_PORT, "x")
        assertEquals(10808, SettingsManager.getSocksPort())
        MmkvManager.encodeSettings(AppConfig.PREF_SOCKS_PORT, "20808")
        assertEquals(20808, SettingsManager.getSocksPort())
    }
}
