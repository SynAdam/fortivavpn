package com.vpn.fortivavpn

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.vpn.fortivavpn.handler.AngConfigManager
import com.vpn.fortivavpn.handler.MmkvManager
import com.vpn.fortivavpn.handler.SettingsManager
import com.vpn.fortivavpn.handler.TestLink
import com.vpn.fortivavpn.handler.V2rayConfigManager
import com.vpn.fortivavpn.util.Utils
import go.Seq
import libv2ray.Libv2ray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The links the phone's core used to refuse (clients #492, #493), dialled
 * by the phone's own core.
 *
 * It needs a kcp server on an older core (Xray 26.1.23 or earlier, which
 * still reads the mKCP header and seed), so it runs only when one is named.
 * `kcpLinks` holds one or more kcp links to it, separated by `|`:
 *
 *     ./gradlew :app:connectedDebugAndroidTest \
 *       -Pandroid.testInstrumentationRunnerArguments.class=com.vpn.fortivavpn.CoreRefusedLinksDeviceTest \
 *       -Pandroid.testInstrumentationRunnerArguments.kcpLinks='vless://...?type=kcp&headerType=wechat-video&seed=...#a|...' \
 *       -Pandroid.testInstrumentationRunnerArguments.url='http://127.0.0.1:8000/'
 *
 * `url` names the page to fetch, as the server sees it
 * (https://www.gstatic.com/generate_204 when it is not given). From an
 * emulator, a server on the computer it runs on is at 10.0.2.2.
 *
 * The group test removes the app's stored doors, as every connect does.
 */
@RunWith(AndroidJUnit4::class)
class CoreRefusedLinksDeviceTest {
    private lateinit var links: List<String>
    private lateinit var url: String

    @Before
    fun setUp() {
        val args = InstrumentationRegistry.getArguments()
        links = args.getString("kcpLinks").orEmpty().split('|').map { it.trim() }.filter { it.isNotEmpty() }
        assumeTrue("no kcpLinks argument: there is no server to dial", links.isNotEmpty())
        url = args.getString("url") ?: "https://www.gstatic.com/generate_204"
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        // As V2RayTestService sets the core up.
        Seq.setContext(context)
        SettingsManager.initAssets(context, context.assets)
        Libv2ray.initCoreEnv(Utils.userAssetPath(context), Utils.getDeviceIdForXUDPBaseKey())
    }

    private fun delay(config: String): Long =
        runCatching { Libv2ray.measureOutboundDelay(config, url) }.getOrElse { -1L }

    @Test
    fun aKcpLinkCarriesTrafficToAServerOnTheOldCore() {
        for (link in links) {
            val name = TestLink.redact(link)
            val (_, outbound) = checkNotNull(TestLink.read(link)) { "the link did not read: $name" }
            assertEquals("kcp", outbound.streamSettings?.network)
            assertTrue("no answer through $name", delay(TestLink.config(outbound, null, null)) > 0)

            // Without its masks the core sends bare mKCP, which the server
            // does not read: the masks are what make it work.
            outbound.streamSettings?.finalmask = null
            assertTrue("bare mKCP got an answer through $name", delay(TestLink.config(outbound, null, null)) <= 0)
        }
    }

    @Test
    fun aGroupWithStandbyDoorsTheCoreUsedToRefuseCarriesTraffic() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        // Standby doors nothing answers on: only the config they make matters.
        val standbys = listOf(
            // allowInsecure: dialled with the certificate checked.
            "vless://00000000-0000-0000-0000-000000000001@192.0.2.20:443?type=ws&security=tls&encryption=none" +
                "&sni=cdn.example.net&host=cdn.example.net&path=%2Fws&allowInsecure=1#insecure",
            // h2: the core removed it, so the link is not imported.
            "vless://00000000-0000-0000-0000-000000000002@192.0.2.21:443?type=http&security=tls&encryption=none" +
                "&sni=h.example.net&path=%2Fh2#h2",
            // vmess with REALITY: its JSON form has no key, so it is not imported.
            "vmess://eyJ2IjoiMiIsInBzIjoidm0tcmVhbGl0eSIsImFkZCI6IjIwMy4wLjExMy4yMCIsInBvcnQiOiI0NDMiLCJpZCI6IjNmNmZl" +
                "ZmVjLTk5ODMtNGRjYy1hYWFlLWFjNzE1MTcwOWM2NyIsImFpZCI6IjAiLCJzY3kiOiJhdXRvIiwibmV0IjoidGNwIiwidHlwZSI6" +
                "Im5vbmUiLCJob3N0IjoiIiwicGF0aCI6IiIsInRscyI6InJlYWxpdHkiLCJzbmkiOiJ3d3cuZXhhbXBsZS5jb20iLCJhbHBuIjoi" +
                "IiwiZnAiOiJjaHJvbWUifQ==",
            // An empty VLESS encryption: written as none.
            "vless://00000000-0000-0000-0000-000000000003@192.0.2.22:443?type=ws&security=tls&encryption=" +
                "&sni=cdn.example.net&host=cdn.example.net&path=%2Fws#empty-encryption",
        )

        // MainActivity.connect and importStandbyDoors.
        MmkvManager.removeAllServer()
        assertTrue("the kcp link did not import", AngConfigManager.importBatchConfig(links.first(), "", false).first > 0)
        val guid = MmkvManager.decodeServerList().first()
        val doors = mutableListOf(guid)
        for (link in standbys) {
            val before = MmkvManager.decodeServerList().toSet()
            AngConfigManager.importBatchConfig(link, "", false)
            doors.add(MmkvManager.decodeServerList().firstOrNull { it !in before }.orEmpty())
        }
        assertEquals(listOf(true, false, false, true), doors.drop(1).map { it.isNotEmpty() })

        // V2RayServiceManager.startCore.
        val result = V2rayConfigManager.getV2rayAutoSelectConfig(context, doors)
        assertTrue("no group config", result.status)
        assertFalse(result.content.contains("allowInsecure"))
        // The phone's core takes the whole config and carries traffic
        // through the dialled door. Before #492 and #493 it refused it.
        assertTrue("no answer through the group", delay(result.content) > 0)
    }
}
