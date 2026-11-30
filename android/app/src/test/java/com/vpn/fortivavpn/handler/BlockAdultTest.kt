package com.vpn.fortivavpn.handler

import com.google.gson.JsonArray
import com.google.gson.JsonObject
import com.google.gson.JsonParser
import com.vpn.fortivavpn.AppConfig
import com.vpn.fortivavpn.dto.ConfigResult
import com.vpn.fortivavpn.dto.RulesetItem
import com.vpn.fortivavpn.service.PsiphonSession
import com.vpn.fortivavpn.util.JsonUtil
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.util.zip.ZipFile

/**
 * The setting to block adult content (SettingsManager.blockAdult) in every
 * config the tunnel can start its core with: one door, a group of doors, a
 * community link of another kind, and the backup network. Built with the
 * routing preset the app seeds, on the app's own template.
 *
 * DoorConfigsTest holds the configs with the setting off to the bytes main
 * builds. Here they are held to the ones with it on, less what it adds.
 */
class BlockAdultTest {
    private lateinit var rig: ConfigRig

    @Before
    fun setUp() {
        rig = ConfigRig()
        // As SettingsManager.initRoutingRulesets seeds them.
        val preset = File("src/main/assets/custom_routing_white_iran").readText()
        MmkvManager.encodeRoutingRulesets(JsonUtil.fromJson(preset, Array<RulesetItem>::class.java).toMutableList())
    }

    @After
    fun tearDown() {
        rig.close()
    }

    private fun obj(json: String): JsonObject = JsonParser.parseString(json).asJsonObject

    private fun JsonObject.rules(): JsonArray = getAsJsonObject("routing").getAsJsonArray("rules")

    private fun JsonObject.list(key: String): List<String> =
        get(key)?.takeIf { it.isJsonArray }?.asJsonArray?.map { it.asString }.orEmpty()

    private fun JsonObject.text(key: String): String? = get(key)?.takeIf { it.isJsonPrimitive }?.asString

    /** Every config the tunnel can start with, by name. */
    private val builds: Map<String, () -> ConfigResult> = mapOf(
        "our door" to {
            rig.door("door-0", DoorConfigsTest.XHTTP_REALITY)
            V2rayConfigManager.getV2rayConfig(rig.context, "door-0")
        },
        "our door with the backend's outbound" to {
            rig.door("door-0", DoorConfigsTest.WS_TLS)
            MmkvManager.encodeSettings(
                AppConfig.PREF_DOOR_OUTBOUNDS,
                DoorOutbounds.encode(listOf("door-0"), listOf(DoorConfigsTest.ENTRY)),
            )
            V2rayConfigManager.getV2rayConfig(rig.context, "door-0").also {
                MmkvManager.encodeSettings(AppConfig.PREF_DOOR_OUTBOUNDS, "")
            }
        },
        "a group" to {
            val four = DoorConfigsTest.GROUPS.getValue("four doors")
            four.links.forEachIndexed { i, link -> rig.door("door-$i", link!!) }
            V2rayConfigManager.getV2rayAutoSelectConfig(
                rig.context,
                four.links.indices.map { "door-$it" },
                four.exits,
                four.penalties,
            )
        },
        "a community link of another kind" to {
            val profile = checkNotNull(TestLink.read(TROJAN)) { "the link did not parse" }.first
            MmkvManager.encodeServerConfig("community", profile)
            V2rayConfigManager.getV2rayConfig(rig.context, "community")
        },
        "the backup network" to {
            PsiphonSession.write(PsiphonSession("backup", 41000, "{}", 60_000L, ""))
            MmkvManager.encodeServerConfig("backup", PsiphonSession.profile(41000))
            MmkvManager.setSelectServer("backup")
            V2rayConfigManager.getV2rayConfig(rig.context, "backup").also { PsiphonSession.clear() }
        },
    )

    /** Each config with the setting [on], read. */
    private fun build(on: Boolean): Map<String, JsonObject> {
        SettingsManager.setBlockAdult(on)
        return builds.mapValues { (name, build) ->
            val result = build()
            assertTrue(name, result.status)
            obj(result.content)
        }
    }

    private fun isAdultRule(rule: JsonObject) = rule.list("domain") == listOf(AppConfig.GEOSITE_ADULT)

    @Test
    fun onEveryConfigSendsTheListToTheBlockOutboundBeforeAnySiteGoesAnywhere() {
        for ((name, config) in build(on = true)) {
            val rules = config.rules().map { it.asJsonObject }
            val at = rules.indexOfFirst(::isAdultRule)
            assertTrue("$name has no rule", at >= 0)
            assertEquals(name, 1, rules.count(::isAdultRule))
            assertEquals(name, "block", rules[at].text("outboundTag"))
            assertEquals(name, "field", rules[at].text("type"))
            // Nothing else narrows it: the rule holds for any port, network
            // and inbound.
            assertEquals(name, setOf("type", "domain", "outboundTag"), rules[at].keySet())
            // The rules before it are for lookups alone.
            for (rule in rules.take(at)) assertEquals("$name: $rule", "53", rule.text("port"))
            val block = config.getAsJsonArray("outbounds").map { it.asJsonObject }.single { it.text("tag") == "block" }
            assertEquals(name, "blackhole", block.text("protocol"))
            // The core knows the site by the name it sniffs.
            val sniffing = config.getAsJsonArray("inbounds")[0].asJsonObject.getAsJsonObject("sniffing")
            assertTrue(name, sniffing.get("enabled").asBoolean)
            assertEquals(name, listOf("http", "tls"), sniffing.list("destOverride"))
        }
    }

    @Test
    fun onEveryLookupGoesToTheResolverThatAnswersNoAdultName() {
        assertEquals(listOf("1.1.1.1"), SettingsManager.getVpnDnsServers())
        for ((name, config) in build(on = true)) {
            assertEquals(name, listOf("1.1.1.3"), SettingsManager.getVpnDnsServers())
            val servers = config.getAsJsonObject("dns").getAsJsonArray("servers").map {
                if (it.isJsonObject) it.asJsonObject.text("address") else it.asString
            }
            val want = if (name == "the backup network") "tcp://1.1.1.3" else "1.1.1.3"
            assertEquals(name, setOf(want), servers.toSet())
            // The first rule for the resolver's lookups sends them through
            // the tunnel, and no rule sends another resolver's around it.
            val lookups = config.rules().map { it.asJsonObject }.filter { it.text("port") == "53" && it.has("ip") }
            assertEquals(name, "proxy", lookups.first().text("outboundTag"))
            for (rule in lookups) assertEquals(name, listOf("1.1.1.3"), rule.list("ip"))
        }
    }

    @Test
    fun theSettingChangesNothingElse() {
        val off = build(on = false)
        for ((name, config) in build(on = true)) {
            val rules = JsonArray()
            for (rule in config.rules()) if (!isAdultRule(rule.asJsonObject)) rules.add(rule)
            config.getAsJsonObject("routing").add("rules", rules)
            // The configs hold no other text with the resolver's address in it.
            assertEquals(name, off.getValue(name), obj(config.toString().replace("1.1.1.3", "1.1.1.1")))
        }
    }

    @Test
    fun offOrNeverSetIsTheConfigAsItWas() {
        val never = builds.mapValues { it.value().content }
        SettingsManager.setBlockAdult(true)
        builds.forEach { it.value() }
        SettingsManager.setBlockAdult(false)
        assertEquals(never, builds.mapValues { it.value().content })
        assertFalse(never.values.any { it.contains("category-porn") || it.contains("1.1.1.3") })
    }

    @Test
    fun withoutTheGeoDatabasesTheRuleGoesAndTheResolverStays() {
        checkNotNull(rig.context.getExternalFilesDir("assets")).listFiles()!!.forEach { it.delete() }
        for ((name, config) in build(on = true)) {
            // One token the core cannot resolve would keep the tunnel down.
            assertFalse(name, config.toString().contains("geosite:") || config.toString().contains("geoip:"))
            // A rule left without its list would block every site.
            for (rule in config.rules().map { it.asJsonObject }.filter { it.text("outboundTag") == "block" }) {
                assertEquals("$name: $rule", "443", rule.text("port"))
            }
            assertTrue(name, config.getAsJsonObject("dns").toString().contains("1.1.1.3"))
            assertFalse(name, config.getAsJsonObject("dns").toString().contains("\"1.1.1.1\"}"))
        }
        assertEquals(listOf("1.1.1.3"), SettingsManager.getVpnDnsServers())
    }

    @Test
    fun theSettingIsKeptAndAConnectionReportNeverNamesIt() {
        assertFalse(SettingsManager.blockAdult())
        SettingsManager.setBlockAdult(true)
        assertTrue(SettingsManager.blockAdult())
        // What MainActivity reports as the resolver.
        assertEquals(listOf("1.1.1.1"), SettingsManager.getChosenDnsServers())
        SettingsManager.setBlockAdult(false)
        assertFalse(SettingsManager.blockAdult())
        assertEquals(listOf("1.1.1.1"), SettingsManager.getRemoteDnsServers())
        assertEquals(listOf("1.1.1.1"), SettingsManager.getDomesticDnsServers())
    }

    /**
     * The list is in the geosite.dat the app ships. The core refuses a
     * config that names a list the file lacks, and the tunnel would then
     * never start with the setting on.
     */
    @Test
    fun theShippedGeositeHoldsTheList() {
        val code = AppConfig.GEOSITE_ADULT.removePrefix("geosite:").uppercase()
        val data = ZipFile("libs/libv2ray.aar").use { aar ->
            aar.getInputStream(aar.getEntry("assets/geosite.dat")).readBytes()
        }
        // A list's code is field 1 of its message: the tag, the length, the text.
        val marker = byteArrayOf(0x0a, code.length.toByte()) + code.toByteArray()
        val found = (0..data.size - marker.size).any { at -> marker.indices.all { data[at + it] == marker[it] } }
        assertTrue("geosite.dat has no list $code", found)
    }

    companion object {
        const val TROJAN = "trojan://secret@203.0.113.20:443?type=ws&security=tls" +
            "&sni=community.example.site&host=community.example.site&path=%2Fws#community"
    }
}
