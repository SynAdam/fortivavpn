package com.vpn.fortivavpn.handler

import com.google.gson.JsonParser
import com.vpn.fortivavpn.AppConfig
import com.vpn.fortivavpn.dto.RulesetItem
import com.vpn.fortivavpn.util.JsonUtil
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.util.zip.ZipFile

/**
 * The setting "a country's sites without the VPN" (DirectCountry,
 * SettingsManager.directCountry) in the config the tunnel starts with, and
 * its lists against the desktop core's and the data the app ships.
 */
class DirectCountryTest {
    private lateinit var rig: ConfigRig

    @Before
    fun setUp() {
        rig = ConfigRig()
        // As SettingsManager.initRoutingRulesets seeds them.
        val preset = File("src/main/assets/custom_routing_lan").readText()
        MmkvManager.encodeRoutingRulesets(JsonUtil.fromJson(preset, Array<RulesetItem>::class.java).toMutableList())
    }

    @After
    fun tearDown() {
        rig.close()
    }

    /** The routing rules that go direct, as "domain=..." or "ip=...". */
    private fun direct(country: String?): List<String> {
        SettingsManager.setDirectCountry(country)
        rig.door("door-0", DoorConfigsTest.XHTTP_REALITY)
        val config = JsonParser.parseString(V2rayConfigManager.getV2rayConfig(rig.context, "door-0").content).asJsonObject
        return config.getAsJsonObject("routing").getAsJsonArray("rules").map { it.asJsonObject }
            .filter { it["outboundTag"]?.asString == AppConfig.TAG_DIRECT && it["port"] == null }
            .map { rule ->
                listOf("domain", "ip").mapNotNull { key ->
                    rule.getAsJsonArray(key)?.joinToString(",") { it.asString }?.let { "$key=$it" }
                }.joinToString(";")
            }
    }

    private val private = listOf("ip=geoip:private", "domain=geosite:private")

    @Test
    fun offSendsOnlyPrivateTrafficDirect() {
        for (country in listOf(null, "", "zz", "iran", "IRN")) {
            assertEquals("$country", private, direct(country))
        }
        // Iran's sites no longer go direct for everyone.
        SettingsManager.setDirectCountry(null)
        assertNull(SettingsManager.directCountry())
    }

    @Test
    fun aCountrysNamesThenItsAddressesGoDirect() {
        val cases = mapOf(
            "ir" to listOf("domain=domain:ir,geosite:category-ir", "ip=geoip:ir"),
            "RU" to listOf("domain=domain:ru,geosite:category-ru", "ip=geoip:ru"),
            "tr" to listOf("domain=domain:tr", "ip=geoip:tr"),
            "gb" to listOf("domain=domain:uk", "ip=geoip:gb"),
            // Top-level domains that sites everywhere use: addresses only.
            "co" to listOf("ip=geoip:co"),
            "io" to listOf("ip=geoip:io"),
        )
        for ((country, rules) in cases) {
            assertEquals(country, private + rules, direct(country))
        }
    }

    /** The domestic resolver answers the country's names, as it does the preset's. */
    @Test
    fun theDomesticResolverAnswersTheCountrysNames() {
        SettingsManager.setDirectCountry("ru")
        rig.door("door-0", DoorConfigsTest.XHTTP_REALITY)
        val config = JsonParser.parseString(V2rayConfigManager.getV2rayConfig(rig.context, "door-0").content).asJsonObject
        val scoped = config.getAsJsonObject("dns").getAsJsonArray("servers")
            .filter { it.isJsonObject && it.asJsonObject.has("domains") }
            .map { s -> s.asJsonObject.getAsJsonArray("domains").map { it.asString } }
        assertEquals(listOf(listOf("domain:ru", "geosite:category-ru")), scoped)
    }

    /** A Go string constant of direct.go, as its words. */
    private fun goWords(source: String, name: String): Set<String> {
        val m = Regex("const $name = `([^`]*)`").find(source) ?: error("direct.go has no $name")
        return m.groupValues[1].trim().split(Regex("\\s+")).toSet()
    }

    @Test
    fun theListsAreTheDesktopCoresLists() {
        val go = File("../../windows/core/internal/config/direct.go").readText()
        assertEquals(goWords(go, "directCountryCodes"), DirectCountry.CODES)
        assertEquals(goWords(go, "sharedTLDs"), DirectCountry.SHARED_TLDS)
        val lists = Regex("\"(\\w\\w)\": \"(geosite:[\\w-]+)\"").findAll(go).associate { it.groupValues[1] to it.groupValues[2] }
        assertEquals(lists, DirectCountry.SITE_LISTS)
        val tlds = Regex("\"(\\w\\w)\": \"(\\w+)\",").findAll(go).associate { it.groupValues[1] to it.groupValues[2] }
            .filterValues { !it.startsWith("geosite") }
        assertEquals(tlds, DirectCountry.TLDS)
        assertEquals(250, DirectCountry.CODES.size)
    }

    /**
     * The geo data the app ships holds every list the rules can name: the
     * core refuses a config that names a list its file lacks, which would
     * stop every connect for a person who picked that country.
     */
    @Test
    fun theShippedDataHoldsEveryCountrysLists() {
        val (geoip, geosite) = ZipFile("libs/libv2ray.aar").use { aar ->
            aar.getInputStream(aar.getEntry("assets/geoip.dat")).readBytes() to
                aar.getInputStream(aar.getEntry("assets/geosite.dat")).readBytes()
        }
        val ips = listCodes(geoip)
        val sites = listCodes(geosite)
        for (country in DirectCountry.CODES) {
            assertTrue("geoip.dat has no list ${country.uppercase()}", country.uppercase() in ips)
        }
        for (list in DirectCountry.SITE_LISTS.values) {
            val code = list.removePrefix("geosite:").uppercase()
            assertTrue("geosite.dat has no list $code", code in sites)
        }
    }

    /**
     * The codes of a geoip.dat or geosite.dat: each list is field 1 of the
     * file's message, and its code is field 1 of the list.
     */
    private fun listCodes(data: ByteArray): Set<String> {
        var at = 0
        fun varint(): Long {
            var out = 0L
            var shift = 0
            while (true) {
                val b = data[at++].toInt() and 0xff
                out = out or ((b and 0x7f).toLong() shl shift)
                if (b < 0x80) return out
                shift += 7
            }
        }
        val out = HashSet<String>()
        while (at < data.size) {
            check(data[at++].toInt() == 0x0a) { "not a list at $at" }
            val end = varint().toInt() + at
            check(data[at++].toInt() == 0x0a) { "a list without a code at $at" }
            val length = varint().toInt()
            out.add(String(data, at, length, Charsets.US_ASCII).uppercase())
            at = end
        }
        return out
    }
}
