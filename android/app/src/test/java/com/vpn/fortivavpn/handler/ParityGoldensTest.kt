package com.vpn.fortivavpn.handler

import android.content.res.AssetManager
import android.util.Base64
import com.google.gson.GsonBuilder
import com.google.gson.JsonArray
import com.google.gson.JsonElement
import com.google.gson.JsonObject
import com.google.gson.JsonParser
import com.vpn.fortivavpn.AppConfig
import com.vpn.fortivavpn.dto.ConfigResult
import com.vpn.fortivavpn.service.PsiphonSession
import com.vpn.fortivavpn.util.Utils
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.mockito.MockedStatic
import org.mockito.Mockito
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.InetAddress
import java.net.UnknownHostException

/**
 * Android's tunnel configs for the shared parity inputs, kept as goldens that
 * the Go core in windows/core is compared with (research/2026-11-30-ios-readiness,
 * tunnel-parity-design.md, sections 2.6 and 3.1).
 *
 * Each line of windows/core/internal/config/testdata/parity_inputs.jsonl is one
 * connect: a link and what the app sends with it. The test runs it through
 * Android's own code: the connect's import (AngConfigManager.importBatchConfig)
 * and settings, then the configs the tunnel's process builds
 * (V2rayConfigManager), on the JVM with ConfigRig, as DoorConfigsTest does. Each
 * input's result is in android_golden/<id>.json next to the inputs file.
 *
 * By default the test fails when a golden differs from what the code builds
 * now, or when an input has no golden. With PARITY_GOLDENS=write it writes the
 * goldens again instead. The README next to the files has both commands.
 */
class ParityGoldensTest {
    private lateinit var base64: MockedStatic<Base64>
    private lateinit var dns: MockedStatic<InetAddress>

    /** The host names the current input resolves, and their addresses. */
    private var names: Map<String, List<String>> = emptyMap()

    @Before
    fun setUp() {
        base64 = Mockito.mockStatic(Base64::class.java) { inv ->
            val flags = inv.arguments[1] as Int
            when (inv.method.name) {
                "decode" -> PhoneBase64.decode(inv.arguments[0], flags)
                "encodeToString" -> PhoneBase64.encode(inv.arguments[0] as ByteArray, flags)
                "encode" -> PhoneBase64.encode(inv.arguments[0] as ByteArray, flags).toByteArray()
                else -> Mockito.RETURNS_DEFAULTS.answer(inv)
            }
        }
        // The app looks up a door's host name before the core starts
        // (V2rayConfigManager.resolveOutboundDomainsToHosts). The input's
        // `resolve` gives the answers, and any other name has none, so a run
        // needs no network and gives the same config every time.
        dns = Mockito.mockStatic(InetAddress::class.java) { inv ->
            val host = inv.arguments.getOrNull(0) as? String
            when {
                inv.method.name != "getAllByName" || host == null -> inv.callRealMethod()
                host in names -> names.getValue(host)
                    .map { InetAddress.getByAddress(host, InetAddress.getByName(it).address) }
                    .toTypedArray()
                Utils.isPureIpAddress(host) || host == "localhost" -> inv.callRealMethod()
                else -> throw UnknownHostException(host)
            }
        }
    }

    @After
    fun tearDown() {
        dns.close()
        base64.close()
    }

    @Test
    fun theGoldensAreWhatAndroidBuilds() {
        val inputs = readInputs()
        val built = linkedMapOf<String, String>()
        for (input in inputs) {
            val id = input["id"].asString
            val first = golden(input)
            // Run-dependent values left in a config would make the goldens
            // flaky, so each input is built twice, from a fresh store.
            assertEquals("$id builds the same config twice", first, golden(input))
            built[id] = first
        }

        val present = GOLDEN_DIR.listFiles { f -> f.name.endsWith(".json") }.orEmpty().associateBy { it.name.removeSuffix(".json") }
        if (System.getenv("PARITY_GOLDENS") == "write") {
            GOLDEN_DIR.mkdirs()
            present.filterKeys { it !in built }.values.forEach { it.delete() }
            built.forEach { (id, text) -> File(GOLDEN_DIR, "$id.json").writeText(text) }
            println("[parity] wrote ${built.size} goldens to $GOLDEN_DIR")
            return
        }

        val problems = mutableListOf<String>()
        for ((id, text) in built) {
            val file = present[id]
            when {
                file == null -> problems += "$id: no golden"
                file.readText() != text -> problems += "$id: Android builds something else now"
            }
        }
        present.keys.filter { it !in built }.forEach { problems += "$it: a golden with no input" }
        if (problems.isNotEmpty()) {
            fail(
                "The goldens in $GOLDEN_DIR are out of date (${problems.size}):\n" +
                    problems.joinToString("\n") { "  $it" } +
                    "\nWrite them again with PARITY_GOLDENS=write (README.md in that folder).",
            )
        }
    }

    @Test
    fun theInputsUseOnlyDocumentationAddressesAndExampleNames() {
        // The inputs and goldens are published with the app's source.
        val bad = mutableListOf<String>()
        for (input in readInputs()) {
            val id = input["id"].asString
            val text = readable(input.deepCopy().apply { remove("id"); remove("covers") }.toString())
            for (m in IPV4.findAll(text)) {
                val address = m.value
                if (DOC_V4.none { address.startsWith(it) }) bad += "$id: $address"
            }
            for (m in IPV6.findAll(text)) {
                if (!m.value.lowercase().startsWith("2001:db8:")) bad += "$id: ${m.value}"
            }
            for (m in HOST.findAll(text)) {
                val name = m.value.lowercase()
                if (DOC_NAMES.none { name == it || name.endsWith(".$it") }) bad += "$id: $name"
            }
        }
        assertTrue("Use documentation addresses and example names only:\n${bad.joinToString("\n")}", bad.isEmpty())
    }

    @Test
    fun theTestSeesHostNamesAsAPhoneDoes() {
        // android.util.Patterns comes from the test sources, not the stub
        // android.jar, or every door named by a host would be refused here.
        assertTrue(Utils.isValidUrl("door.example.net"))
        assertTrue(Utils.isDomainName("cdn.example.net"))
    }

    /** The golden for [input]: what the connect and the tunnel's start build from it. */
    private fun golden(input: JsonObject): String {
        names = input.getAsJsonObject("resolve")?.entrySet()
            ?.associate { (name, list) -> name to list.asJsonArray.map { it.asString } }
            .orEmpty()
        val rig = ConfigRig()
        try {
            val out = JsonObject()
            out.addProperty("id", input["id"].asString)
            build(rig, input).entrySet().forEach { (k, v) -> out.add(k, v) }
            return GSON.toJson(out) + "\n"
        } finally {
            // The credentials are held in memory for the process; a later
            // test must not find them (DoorConfigsTest builds without).
            LocalSocks.clear()
            rig.close()
            names = emptyMap()
        }
    }

    /**
     * The connect as MainActivity runs it ("connect", startConnection,
     * importStandbyDoors, writeDoorOutbounds, writeMoveBack, doorPenalties),
     * then the config as V2RayServiceManager.startCore builds it first
     * (standbyDoors, ownDoors, doorExits, doorPenalties). Those functions are
     * private, and neither class loads on the JVM, so their steps are here in
     * the same order. The import and the configs are the app's own code.
     */
    private fun build(rig: ConfigRig, input: JsonObject): JsonObject {
        // What AngApplication.onCreate does in every process of the app.
        val assets = Mockito.mock(AssetManager::class.java)
        Mockito.`when`(assets.open(Mockito.anyString())).thenAnswer { File("src/main/assets", it.arguments[0] as String).inputStream() }
        Mockito.`when`(rig.context.assets).thenReturn(assets)
        SettingsManager.initRoutingRulesets(rig.context)

        // MainActivity, "connect". It does not read the input's `dns`, the
        // resolvers of the app's DNS screen, so neither does this test
        // (tunnel-parity-design.md, section 6).
        val link = input["link"].asString
        val alternates = strings(input, "alternates")
        val exits = strings(input, "exits")
        val penalties = input.getAsJsonArray("penalties")?.map { number(it)?.coerceIn(0L, Int.MAX_VALUE.toLong())?.toInt() ?: 0 }.orEmpty()
        val outbounds = input.getAsJsonArray("doorOutbounds")?.map { entry(it) }.orEmpty()
        SettingsManager.setBlockAdult(input["block_adult"]?.takeIf { it.isJsonPrimitive }?.asBoolean == true)
        SettingsManager.setDirectCountry(input["direct_country"]?.takeIf { it.isJsonPrimitive }?.asString)
        val own = input.getAsJsonArray("own_doors")?.mapNotNull { number(it)?.toInt() }?.filter { it > 0 }.orEmpty()
        val everyS = input["move_back_every_s"]?.let { number(it)?.toInt() }
        MmkvManager.encodeSettings(AppConfig.PREF_AUTOSELECT_OWN, own.joinToString(","))
        MmkvManager.encodeSettings(
            AppConfig.PREF_MOVE_BACK_EVERY_S,
            if (own.isNotEmpty() && everyS != null && everyS >= 30) everyS.toString() else "",
        )

        // MainActivity.startConnection. It first removes every stored door
        // (MmkvManager.removeAllServer), whose MMKV.clearAll is native and
        // cannot run here. Each input starts on a new, empty store instead.
        PsiphonSession.clear()
        if (AngConfigManager.importBatchConfig(link, "", false).first <= 0) return refused("import")
        val guid = MmkvManager.decodeServerList().firstOrNull() ?: return refused("import")
        val doors = standbyDoors(guid, alternates)
        MmkvManager.encodeSettings(AppConfig.PREF_AUTOSELECT_GUIDS, doors)
        MmkvManager.encodeSettings(AppConfig.PREF_AUTOSELECT_EXITS, if (doors.isEmpty()) "" else exits.joinToString(",") { it.replace(",", "") })
        MmkvManager.encodeSettings(AppConfig.PREF_AUTOSELECT_PENALTIES, if (doors.isEmpty()) "" else penalties.joinToString(","))
        val doorGuids = if (doors.isEmpty()) listOf(guid) else doors.split(",")
        val encoded = DoorOutbounds.encode(doorGuids, outbounds)
        if (encoded.isNotEmpty() || !MmkvManager.decodeSettingsString(AppConfig.PREF_DOOR_OUTBOUNDS).isNullOrEmpty()) {
            MmkvManager.encodeSettings(AppConfig.PREF_DOOR_OUTBOUNDS, encoded)
        }
        MmkvManager.setSelectServer(guid)
        MmkvManager.encodeSettings(AppConfig.PREF_MODE, AppConfig.VPN)

        // V2RayServiceManager.startCore.
        val selected = MmkvManager.getSelectServer() ?: return refused("build")
        MmkvManager.decodeServerConfig(selected) ?: return refused("build")
        LocalSocks.renew()
        LocalPorts.Tries(emptySet())
        val stored = MmkvManager.decodeSettingsString(AppConfig.PREF_AUTOSELECT_GUIDS).orEmpty().split(",")
        val group = if (stored.size > 1 && stored.first() == selected) stored else emptyList()
        val ownDoors = if (group.size > 1) {
            MmkvManager.decodeSettingsString(AppConfig.PREF_AUTOSELECT_OWN).orEmpty().split(",")
                .mapNotNull { it.trim().toIntOrNull() }.filter { it > 0 }.toSet()
        } else {
            emptySet()
        }
        var result = if (group.size > 1) {
            V2rayConfigManager.getV2rayAutoSelectConfig(
                rig.context,
                group,
                MmkvManager.decodeSettingsString(AppConfig.PREF_AUTOSELECT_EXITS).orEmpty().split(","),
                MmkvManager.decodeSettingsString(AppConfig.PREF_AUTOSELECT_PENALTIES).orEmpty().split(",")
                    .map { it.trim().toIntOrNull() ?: 0 },
                own = ownDoors,
            )
        } else {
            ConfigResult(false)
        }
        val grouped = result.status
        if (!grouped) result = V2rayConfigManager.getV2rayConfig(rig.context, selected)
        if (!result.status) return refused("build")

        val out = JsonObject()
        out.addProperty("built", true)
        out.addProperty("grouped", grouped)
        out.addProperty("doorOutbounds", result.doorOutbounds)
        // What MoveBack.start keeps: nothing unless the group holds our doors.
        if (grouped && ownDoors.isNotEmpty()) {
            out.add(
                "moveBack",
                JsonObject().apply {
                    add("own", JsonArray().apply { ownDoors.sorted().forEach { add(it) } })
                    val interval = MmkvManager.decodeSettingsString(AppConfig.PREF_MOVE_BACK_EVERY_S)?.trim()?.toIntOrNull()
                    addProperty("everyS", interval?.takeIf { it >= 30 } ?: 0)
                },
            )
        }
        out.add("config", normalise(JsonParser.parseString(result.content).asJsonObject))
        return out
    }

    /** MainActivity.importStandbyDoors: every door's guid in the order sent, or "" for one door. */
    private fun standbyDoors(guid: String, alternates: List<String>): String {
        if (alternates.isEmpty()) return ""
        val doors = mutableListOf(guid)
        for (link in alternates.take(MAX_STANDBY_DOORS)) {
            val before = MmkvManager.decodeServerList().toSet()
            val imported = try {
                AngConfigManager.importBatchConfig(link, "", false).first > 0
            } catch (e: Exception) {
                false
            }
            val added = if (imported) MmkvManager.decodeServerList().firstOrNull { it !in before } else null
            doors.add(added.orEmpty())
        }
        return if (doors.any { it.isNotEmpty() && it != guid }) doors.joinToString(",") else ""
    }

    private fun refused(at: String) = JsonObject().apply {
        addProperty("built", false)
        addProperty("refusedAt", at)
    }

    /**
     * [config] with the values that change from run to run replaced: the
     * local ports the core listens on, which are chosen free at each start
     * (LocalPorts), the SOCKS credentials made for each start (LocalSocks),
     * and the local port of the hysteria2 plugin.
     *
     * The IPv6 addresses of the names this input looked up are written as a
     * phone writes them. The app puts each looked-up address in the DNS hosts
     * as InetAddress.hostAddress gives it, which on a phone is the short form
     * (2001:db8::80) and on the JVM the long one (2001:db8:0:0:0:0:0:80).
     * The app's own hosts entries are left as they are.
     */
    private fun normalise(config: JsonObject): JsonObject {
        config.getAsJsonObject("dns")?.getAsJsonObject("hosts")?.let { hosts ->
            for ((name, value) in hosts.entrySet().toList()) {
                if (name !in names) continue
                when {
                    value.isJsonArray -> hosts.add(name, JsonArray().apply { value.asJsonArray.forEach { add(phoneIpv6(it.asString)) } })
                    value.isJsonPrimitive -> hosts.addProperty(name, phoneIpv6(value.asString))
                }
            }
        }
        config.getAsJsonArray("inbounds")?.forEach { e ->
            val inbound = e.asJsonObject
            if (inbound.has("port")) inbound.addProperty("port", LOCAL_PORT)
            inbound.getAsJsonObject("settings")?.getAsJsonArray("accounts")?.forEach { a ->
                val account = a.asJsonObject
                if (account.has("user")) account.addProperty("user", "<socks-user>")
                if (account.has("pass")) account.addProperty("pass", "<socks-pass>")
            }
        }
        config.getAsJsonArray("outbounds")?.forEach { e ->
            val outbound = e.asJsonObject
            if (outbound["protocol"]?.asString != "socks") return@forEach
            outbound.getAsJsonObject("settings")?.getAsJsonArray("servers")?.forEach { s ->
                val server = s.asJsonObject
                if (server["address"]?.asString == AppConfig.LOOPBACK && server.has("port")) {
                    server.addProperty("port", LOCAL_PORT)
                }
            }
        }
        return config
    }

    /**
     * [address] in the short form a phone's InetAddress.hostAddress gives
     * (inet_ntop): no leading zeros, and the longest run of two or more zero
     * groups as "::". Anything that is not an IPv6 address comes back as it is.
     */
    private fun phoneIpv6(address: String): String {
        if (!address.contains(':') || !Utils.isPureIpAddress(address)) return address
        val groups = InetAddress.getByName(address).address.toList().chunked(2) { (hi, lo) ->
            ((hi.toInt() and 0xff) shl 8) or (lo.toInt() and 0xff)
        }
        var bestStart = -1
        var bestLength = 0
        var i = 0
        while (i < groups.size) {
            if (groups[i] != 0) { i++; continue }
            val start = i
            while (i < groups.size && groups[i] == 0) i++
            if (i - start > bestLength) { bestStart = start; bestLength = i - start }
        }
        val hex = groups.map { Integer.toHexString(it) }
        if (bestLength < 2) return hex.joinToString(":")
        return hex.subList(0, bestStart).joinToString(":") + "::" + hex.subList(bestStart + bestLength, groups.size).joinToString(":")
    }

    private fun strings(input: JsonObject, key: String): List<String> =
        input.getAsJsonArray(key)?.map { it.asString }.orEmpty()

    /** A number the app's channel hands over as a Number; anything else is none. */
    private fun number(e: JsonElement): Long? =
        e.takeIf { it.isJsonPrimitive && it.asJsonPrimitive.isNumber }?.asLong

    /** A door outbound as the channel carries it: JSON text, or "" for none. */
    private fun entry(e: JsonElement): String = when {
        e.isJsonNull -> ""
        e.isJsonPrimitive -> e.asString
        else -> e.toString()
    }

    private fun readInputs(): List<JsonObject> {
        assertTrue("no inputs at $INPUTS", INPUTS.isFile)
        val inputs = INPUTS.readLines().filter { it.isNotBlank() }.map { JsonParser.parseString(it).asJsonObject }
        val ids = inputs.map { it["id"].asString }
        ids.forEach { assertTrue("id $it: use a-z, 0-9, '.' and '-'", ID.matches(it)) }
        assertEquals("ids are unique", ids.size, ids.toSet().size)
        return inputs
    }

    /** [text] with %XX escapes and the base64 inside vmess:// and ss:// links decoded, for the address check. */
    private fun readable(text: String): String {
        val unescaped = ESCAPE.replace(text) { it.groupValues[1].toInt(16).toChar().toString() }
        val decoded = BASE64_LINK.findAll(unescaped).flatMap { m ->
            listOf(0, Base64.URL_SAFE).mapNotNull { flags ->
                try {
                    String(PhoneBase64.decode(m.groupValues[1], flags), Charsets.ISO_8859_1)
                } catch (e: IllegalArgumentException) {
                    null
                }
            }
        }.filter { text -> text.all { it.code in 0x20..0x7e } }
        // Text that is not base64 decodes to bytes that are not text, and is
        // left out: only what a link really holds is checked.
        return (sequenceOf(unescaped) + decoded).joinToString(" ")
    }

    /**
     * android.util.Base64 as a phone runs it. The phone's decoder skips every
     * character outside its alphabet and stops at '=', where the JVM's
     * refuses, and Utils.decode reads every link through it, so a link that
     * is not base64 reads as on a phone.
     */
    internal object PhoneBase64 {
        private const val SKIP = -1
        private const val EQUALS = -2

        private fun digit(c: Int, urlSafe: Boolean): Int = when (c.toChar()) {
            in 'A'..'Z' -> c - 'A'.code
            in 'a'..'z' -> c - 'a'.code + 26
            in '0'..'9' -> c - '0'.code + 52
            '+' -> if (urlSafe) SKIP else 62
            '/' -> if (urlSafe) SKIP else 63
            '-' -> if (urlSafe) 62 else SKIP
            '_' -> if (urlSafe) 63 else SKIP
            '=' -> EQUALS
            else -> SKIP
        }

        fun decode(input: Any, flags: Int): ByteArray {
            val bytes = if (input is String) input.toByteArray() else input as ByteArray
            val urlSafe = flags and Base64.URL_SAFE != 0
            val out = ByteArrayOutputStream()
            var state = 0
            var value = 0
            for (b in bytes) {
                val d = digit(b.toInt() and 0xff, urlSafe)
                when (state) {
                    0 -> if (d >= 0) { value = d; state = 1 } else if (d != SKIP) bad()
                    1 -> if (d >= 0) { value = (value shl 6) or d; state = 2 } else if (d != SKIP) bad()
                    2 -> when {
                        d >= 0 -> { value = (value shl 6) or d; state = 3 }
                        d == EQUALS -> { out.write(value shr 4); state = 4 }
                        d != SKIP -> bad()
                    }
                    3 -> when {
                        d >= 0 -> {
                            value = (value shl 6) or d
                            out.write(value shr 16); out.write(value shr 8); out.write(value)
                            state = 0
                        }
                        d == EQUALS -> { out.write(value shr 10); out.write(value shr 2); state = 5 }
                        d != SKIP -> bad()
                    }
                    4 -> if (d == EQUALS) state = 5 else if (d != SKIP) bad()
                    5 -> if (d != SKIP) bad()
                }
            }
            when (state) {
                1, 4 -> bad()
                2 -> out.write(value shr 4)
                3 -> { out.write(value shr 10); out.write(value shr 2) }
            }
            return out.toByteArray()
        }

        fun encode(input: ByteArray, flags: Int): String {
            var encoder = if (flags and Base64.URL_SAFE != 0) java.util.Base64.getUrlEncoder() else java.util.Base64.getEncoder()
            if (flags and Base64.NO_PADDING != 0) encoder = encoder.withoutPadding()
            val text = encoder.encodeToString(input)
            if (flags and Base64.NO_WRAP != 0) return text
            val eol = if (flags and Base64.CRLF != 0) "\r\n" else "\n"
            return text.chunked(76).joinToString(eol, postfix = eol)
        }

        private fun bad(): Nothing = throw IllegalArgumentException("bad base-64")
    }

    companion object {
        /** MainActivity.MAX_STANDBY_DOORS. */
        private const val MAX_STANDBY_DOORS = 4

        private const val LOCAL_PORT = "<local-port>"

        private val TESTDATA: File by lazy {
            val root = generateSequence(File("").absoluteFile) { it.parentFile }
                .firstOrNull { File(it, "windows/core/internal/config").isDirectory }
                ?: error("run from inside the repository")
            File(root, "windows/core/internal/config/testdata")
        }
        private val INPUTS: File get() = File(TESTDATA, "parity_inputs.jsonl")
        private val GOLDEN_DIR: File get() = File(TESTDATA, "android_golden")

        private val GSON = GsonBuilder().setPrettyPrinting().disableHtmlEscaping().create()

        private val ID = Regex("^[a-z0-9][a-z0-9.-]*$")
        private val ESCAPE = Regex("%([0-9a-fA-F]{2})")
        private val BASE64_LINK = Regex("(?:vmess|ss|socks)://([A-Za-z0-9+/_=-]{8,})")
        private val IPV4 = Regex("(?<![0-9.])\\d{1,3}(?:\\.\\d{1,3}){3}(?![0-9.])")
        private val IPV6 = Regex("(?i)(?<![0-9a-z:])(?:[0-9a-f]{1,4}:){2,7}(?::|[0-9a-f]{1,4})?(?::[0-9a-f]{1,4})*")
        private val HOST = Regex("(?i)(?<![a-z0-9.-])(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\\.)+[a-z]{2,63}(?![a-z0-9-])")
        private val DOC_V4 = listOf("192.0.2.", "198.51.100.", "203.0.113.")
        private val DOC_NAMES = listOf("example.com", "example.net", "example.org")
    }
}
