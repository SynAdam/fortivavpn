package com.vpn.fortivavpn.service

import com.google.gson.JsonParser
import com.vpn.fortivavpn.AppConfig
import com.vpn.fortivavpn.dto.ConfigResult
import com.vpn.fortivavpn.handler.ConfigRig
import com.vpn.fortivavpn.handler.DoorConfigsTest
import com.vpn.fortivavpn.handler.DoorOutbounds
import com.vpn.fortivavpn.handler.LocalPorts
import com.vpn.fortivavpn.handler.MmkvManager
import com.vpn.fortivavpn.handler.V2rayConfigManager
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File

/**
 * The order the tunnel starts its core in (CoreStart), with the configs
 * V2rayConfigManager builds as the tunnel's process builds them, and a core
 * that refuses some of them.
 *
 * A config the core refuses must never cost the user the connection the
 * first door's link gives. Each config that starts from the links is the
 * one main builds (door_configs_main.txt, see DoorConfigsTest).
 */
class CoreStartTest {
    private lateinit var rig: ConfigRig

    @Before
    fun setUp() {
        rig = ConfigRig()
    }

    @After
    fun tearDown() {
        rig.close()
    }

    /** A core that will not start what [refuses] picks, and keeps every config it was given. */
    private class Core(val refuses: (String) -> Boolean) {
        val given = mutableListOf<String>()

        fun run(config: String): Boolean {
            given.add(config)
            return !refuses(config)
        }
    }

    /**
     * A core that cannot listen on the SOCKS ports in [held], as when
     * another app holds them, and refuses what [refuses] picks. [error] is
     * why its last start failed, as V2RayServiceManager.runCore records it
     * from libv2ray's message.
     */
    private class PortCore(val held: Set<Int>, val refuses: (String) -> Boolean = { false }) {
        val given = mutableListOf<String>()
        var error: String? = null
            private set

        fun run(config: String): Boolean {
            given.add(config)
            error = when {
                socksPort(config) in held -> StartFailure.coreError(PORT_HELD)
                refuses(config) -> StartFailure.STARTUP_FAILED
                else -> null
            }
            return error == null
        }
    }

    /**
     * The ports of one start, made as startCore makes them: before the
     * first config is built. Every port looks free to the probe, as when
     * another app took one after the probe. The system hands out 40123,
     * then 40124, and so on.
     */
    private fun tries(): LocalPorts.Tries {
        var next = 40123
        return LocalPorts.Tries(emptySet(), { true }, { next++ })
    }

    /** One start as startCore runs it (CoreStart.firstOnFreePorts). */
    private fun start(first: ConfigResult, grouped: Boolean, core: PortCore, tries: LocalPorts.Tries) =
        CoreStart.firstOnFreePorts(first, grouped, core::run, tries, { core.error }, build)

    /** The backend's outbound of DoorConfigsTest, which has a setting no link gives. */
    private val backends: (String) -> Boolean = { it.contains("heartbeatPeriod") }

    /** A door group: its first outbound is the core's group of doors. */
    private val groups: (String) -> Boolean = {
        JsonParser.parseString(it).asJsonObject.getAsJsonArray("outbounds")[0].asJsonObject["protocol"].asString ==
            AppConfig.PROTOCOL_AUTOSELECT
    }

    private val main: Map<String, String> by lazy {
        File(DoorConfigsTest.GOLDEN).readLines().filter { it.isNotBlank() }.associate {
            it.substringAfter(' ') to it.substringBefore(' ')
        }
    }

    private val four = DoorConfigsTest.GROUPS.getValue("four doors")
    private val guids = four.links.indices.map { "door-$it" }

    /** Stores the four doors, with the backend's outbound for those in [withOutbound]. */
    private fun doors(withOutbound: Set<Int>) {
        four.links.forEachIndexed { i, link -> rig.door("door-$i", link!!) }
        val entries = guids.indices.map { if (it in withOutbound) DoorConfigsTest.ENTRY else "" }
        MmkvManager.encodeSettings(AppConfig.PREF_DOOR_OUTBOUNDS, DoorOutbounds.encode(guids, entries))
    }

    private fun oneDoor(doorOutbounds: Boolean = true): ConfigResult =
        V2rayConfigManager.getV2rayConfig(rig.context, "door-0", doorOutbounds)

    private fun group(doorOutbounds: Boolean = true): ConfigResult =
        V2rayConfigManager.getV2rayAutoSelectConfig(rig.context, guids, four.exits, four.penalties, doorOutbounds)

    /** What V2RayServiceManager.startCore builds when the first config does not start. */
    private val build: (Boolean, Boolean) -> ConfigResult = { grouped, doorOutbounds ->
        if (grouped) group(doorOutbounds) else oneDoor(doorOutbounds)
    }

    @Test
    fun aDoorWhoseOutboundTheCoreRefusesStartsFromItsLink() {
        doors(withOutbound = setOf(0))
        val first = oneDoor()
        assertTrue(first.doorOutbounds)
        val core = Core(backends)
        val started = checkNotNull(CoreStart.firstThatStarts(first, false, core::run, build))
        assertFalse(started.grouped)
        assertEquals(main["one xhttp-reality"], ConfigRig.sha256(started.result.content))
        assertEquals(2, core.given.size)
    }

    @Test
    fun aGroupWhoseOutboundsTheCoreRefusesStartsFromTheLinksAndStaysAGroup() {
        doors(withOutbound = setOf(0, 2))
        val first = group()
        assertTrue(first.doorOutbounds)
        val core = Core(backends)
        val started = checkNotNull(CoreStart.firstThatStarts(first, true, core::run, build))
        assertTrue(started.grouped)
        assertEquals(main["group four doors"], ConfigRig.sha256(started.result.content))
        assertEquals(2, core.given.size)
    }

    @Test
    fun aGroupTheCoreRefusesFromTheLinksTooStartsThroughTheFirstDoorsLink() {
        doors(withOutbound = setOf(0, 2))
        val core = Core { backends(it) || groups(it) }
        val started = checkNotNull(CoreStart.firstThatStarts(group(), true, core::run, build))
        assertFalse(started.grouped)
        assertEquals(main["one xhttp-reality"], ConfigRig.sha256(started.result.content))
        assertEquals(3, core.given.size)
    }

    @Test
    fun aGroupWithoutOutboundsGoesStraightToTheFirstDoorsLink() {
        doors(withOutbound = emptySet())
        val first = group()
        assertFalse(first.doorOutbounds)
        val core = Core(groups)
        val started = checkNotNull(CoreStart.firstThatStarts(first, true, core::run, build))
        assertFalse(started.grouped)
        assertEquals(main["one xhttp-reality"], ConfigRig.sha256(started.result.content))
        assertEquals(listOf(first.content), core.given.take(1))
        assertEquals(2, core.given.size)
    }

    @Test
    fun aConfigTheCoreStartsIsTheOneKept() {
        doors(withOutbound = setOf(0))
        for (grouped in listOf(true, false)) {
            val first = if (grouped) group() else oneDoor()
            val core = Core { false }
            val started = checkNotNull(CoreStart.firstThatStarts(first, grouped, core::run, build))
            assertTrue(started.result === first)
            assertEquals(grouped, started.grouped)
            assertEquals(1, core.given.size)
        }
    }

    @Test
    fun nothingStartsWhenTheCoreRefusesEveryConfig() {
        doors(withOutbound = setOf(0))
        val core = Core { true }
        assertNull(CoreStart.firstThatStarts(group(), true, core::run, build))
        assertEquals(3, core.given.size)
        val alone = Core { true }
        assertNull(CoreStart.firstThatStarts(oneDoor(), false, alone::run, build))
        assertEquals(2, alone.given.size)
        // A door without the backend's outbound is not built again.
        doors(withOutbound = emptySet())
        val plain = Core { true }
        assertNull(CoreStart.firstThatStarts(oneDoor(), false, plain::run, build))
        assertEquals(1, plain.given.size)
    }

    @Test
    fun aGroupRefusedOverAPortIsBuiltAgainOnOtherPortsAndKeepsTheBackendsOutbounds() {
        doors(withOutbound = setOf(0, 2))
        val core = PortCore(held = setOf(10808))
        val tries = tries()
        val first = group()
        assertEquals(10808, socksPort(first.content))
        val started = checkNotNull(start(first, true, core, tries))
        assertTrue(started.grouped)
        assertTrue(started.result.doorOutbounds)
        assertTrue(backends(started.result.content))
        // The config is built after the ports moved, so it listens on the
        // new port.
        assertEquals(listOf(10808, 40123), core.given.map(::socksPort))
        assertEquals(40123, tries.ports.socks)
    }

    @Test
    fun aPlainDoorRefusedOverAPortStartsOnOtherPorts() {
        // Before, one door with no backend outbound had a single try, and
        // every start failed while another app held the port.
        doors(withOutbound = emptySet())
        val core = PortCore(held = setOf(10808))
        val started = checkNotNull(start(oneDoor(), false, core, tries()))
        assertFalse(started.grouped)
        // 10808 looks free to the probe, but the core could not listen on
        // it, so the retry does not take it again.
        assertEquals(listOf(10808, 40123), core.given.map(::socksPort))
    }

    @Test
    fun aConfigIsBuiltAgainOnOtherPortsAtMostTwiceInOneStart() {
        doors(withOutbound = setOf(0))
        // Every port is held: each try is refused over a port.
        val core = PortCore(held = (1..65535).toSet())
        assertNull(start(group(), true, core, tries()))
        // The group with the backend's outbounds three times, then the
        // group and the one door from the links once each, every one on a
        // port no try of this start had.
        assertEquals(3 + CoreStart.PORT_RETRIES, core.given.size)
        val ports = core.given.map(::socksPort)
        assertEquals(ports.distinct(), ports)
        assertTrue(core.given.take(3).all(backends))
        assertFalse(groups(core.given.last()))
        assertEquals(StartFailure.PORT_IN_USE, core.error)
    }

    @Test
    fun aConfigRefusedForAnotherReasonIsNotBuiltAgainOnOtherPorts() {
        doors(withOutbound = emptySet())
        val core = PortCore(held = emptySet()) { true }
        assertNull(start(oneDoor(), false, core, tries()))
        assertEquals(1, core.given.size)
    }

    @Test
    fun theNextConfigAfterARefusalForAnotherReasonKeepsThePreferredPort() {
        // The core refused the backend's outbound, not the port, so the
        // config from the link listens on 10808 again.
        doors(withOutbound = setOf(0))
        val core = PortCore(held = emptySet(), refuses = backends)
        val tries = tries()
        val started = checkNotNull(start(oneDoor(), false, core, tries))
        assertFalse(started.result.doorOutbounds)
        assertEquals(listOf(10808, 10808), core.given.map(::socksPort))
        assertEquals(10808, tries.ports.socks)
    }

    @Test
    fun aPortRefusedOnceIsNotTakenAgainLaterInTheSameStart() {
        // The group with the backend's outbounds is refused over 10808,
        // then on 40123 for its outbounds. The group from the links is
        // built on ports chosen again, and 10808 stays out of this start.
        doors(withOutbound = setOf(0, 2))
        val core = PortCore(held = setOf(10808), refuses = backends)
        val started = checkNotNull(start(group(), true, core, tries()))
        assertTrue(started.grouped)
        assertFalse(started.result.doorOutbounds)
        assertEquals(listOf(10808, 40123, 40124), core.given.map(::socksPort))
    }

    private companion object {
        /** libv2ray's message when another app holds a port the core listens on. */
        const val PORT_HELD = "startup failed: failed to listen TCP: bind: address already in use"

        fun socksPort(config: String): Int =
            JsonParser.parseString(config).asJsonObject.getAsJsonArray("inbounds")
                .map { it.asJsonObject }
                .first { it["tag"].asString == "socks" }["port"].asInt
    }
}
