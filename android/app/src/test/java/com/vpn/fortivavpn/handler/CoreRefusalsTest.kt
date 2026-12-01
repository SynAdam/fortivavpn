package com.vpn.fortivavpn.handler

import com.google.gson.JsonParser
import com.vpn.fortivavpn.dto.EConfigType
import com.vpn.fortivavpn.dto.ProfileItem
import com.vpn.fortivavpn.dto.V2rayConfig.OutboundBean.StreamSettingsBean
import com.vpn.fortivavpn.fmt.VlessFmt
import com.vpn.fortivavpn.util.JsonUtil
import java.net.URI
import java.net.URLEncoder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * What the app's Xray core refuses in a link (clients #492, #493), and how
 * the app writes those links so the core takes them. The parity goldens
 * load every such config into the core itself
 * (windows/core/internal/config/parity_test.go, TestParityAndroidConfigsLoad).
 */
class CoreRefusalsTest {
    private fun item(query: String): ProfileItem {
        val uri = URI("vless://00000000-0000-0000-0000-000000000000@192.0.2.10:443?$query#door")
        val item = ProfileItem.create(EConfigType.VLESS)
        item.server = uri.host
        VlessFmt.getItemFormQuery(item, VlessFmt.getQueryParam(uri), false)
        return item
    }

    /** The streamSettings the core is handed for a link with [query], as JSON. */
    private fun written(query: String) = item(query).let { item ->
        val stream = StreamSettingsBean()
        val sni = V2rayConfigManager.populateTransportSettings(stream, item)
        V2rayConfigManager.populateTlsSettings(stream, item, sni)
        JsonParser.parseString(JsonUtil.toJsonPretty(stream)).asJsonObject
    }

    private fun json(text: String) = JsonParser.parseString(text)

    @Test
    fun aKcpLinkKeepsItsHeaderAndSeedOutOfKcpSettings() {
        val stream = written("type=kcp&encryption=none&headerType=wechat-video&seed=s33d&host=k.example.net")
        assertEquals(
            json("""{"mtu":1350,"tti":50,"uplinkCapacity":12,"downlinkCapacity":100}"""),
            stream.get("kcpSettings"),
        )
        // The seal first and the header second: the header goes first on
        // the wire, as the old core wrote it.
        assertEquals(
            json(
                """{"udp":[{"type":"mkcp-legacy","settings":{"value":"s33d"}},""" +
                    """{"type":"mkcp-legacy","settings":{"header":"wechat"}}]}""",
            ),
            stream.get("finalmask"),
        )
    }

    @Test
    fun aKcpLinkWithNoHeaderOrSeedStillGetsTheOldFraming() {
        val expected = json("""{"udp":[{"type":"mkcp-legacy"}]}""")
        assertEquals(expected, written("type=kcp&encryption=none&headerType=none").get("finalmask"))
        assertEquals(expected, written("type=kcp&encryption=none&headerType=&seed=").get("finalmask"))
        assertEquals(expected, written("type=kcp&encryption=none").get("finalmask"))
    }

    @Test
    fun aDnsHeaderAsksForTheLinksHost() {
        assertEquals(
            json(
                """{"udp":[{"type":"mkcp-legacy"},""" +
                    """{"type":"mkcp-legacy","settings":{"header":"dns","value":"k.example.net"}}]}""",
            ),
            written("type=kcp&encryption=none&headerType=dns&host=k.example.net").get("finalmask"),
        )
    }

    @Test
    fun everyHeaderTheOldCoreReadIsKnown() {
        for (header in listOf("srtp", "utp", "wechat-video", "dtls", "wireguard", "dns", "none", "", "DTLS")) {
            assertNull(header, CoreRefusals.reason(item("type=kcp&encryption=none&headerType=$header")))
        }
        assertNotNull(CoreRefusals.reason(item("type=kcp&encryption=none&headerType=quic-crypto")))
    }

    @Test
    fun aKcpLinksMasksStayInnermostNextToTheLinksOwn() {
        val fm = """{"tcp":[{"type":"fragment","settings":{"packets":"tlshello","length":"10-20","delay":"1"}}],""" +
            """"udp":[{"type":"noise"}]}"""
        val stream = written(
            "type=kcp&encryption=none&security=tls&sni=k.example.net&fm=${URLEncoder.encode(fm, "UTF-8")}",
        )
        assertEquals(
            json(
                """{"tcp":[{"type":"fragment","settings":{"packets":"tlshello","length":"10-20","delay":"1"}}],""" +
                    """"udp":[{"type":"mkcp-legacy"},{"type":"noise"}]}""",
            ),
            stream.get("finalmask"),
        )
    }

    @Test
    fun allowInsecureIsNeverWritten() {
        for (query in listOf(
            "type=ws&security=tls&sni=cdn.example.net&host=cdn.example.net&path=%2Fws&allowInsecure=1",
            "type=tcp&security=reality&sni=www.example.com&pbk=key&allowInsecure=1",
        )) {
            assertFalse(query, written(query).toString().contains("allowInsecure"))
            assertNull(query, CoreRefusals.reason(item(query)))
        }
    }

    @Test
    fun removedTransportsAreRefused() {
        for (type in listOf("h2", "http", "h3", "quic")) {
            assertNotNull(type, CoreRefusals.reason(item("type=$type&security=tls&sni=h.example.net")))
        }
        for (type in listOf("tcp", "ws", "grpc", "xhttp", "httpupgrade", "kcp")) {
            assertNull(type, CoreRefusals.reason(item("type=$type&security=tls&sni=h.example.net")))
        }
    }

    @Test
    fun realityWithoutAKeyIsRefused() {
        assertNotNull(CoreRefusals.reason(item("type=tcp&security=reality&sni=www.example.com")))
        assertNull(CoreRefusals.reason(item("type=tcp&security=reality&sni=www.example.com&pbk=key")))
    }

    @Test
    fun mergingKeepsEitherSideWhenTheOtherIsMissing() {
        val own = KcpMask.finalmask(null, null, null)
        assertEquals(own, FinalMask.merge(own, null))
        val link = FinalMask.parse("""{"tcp":[{"type":"fragment"}]}""")
        assertEquals(link, FinalMask.merge(null, link))
        assertNull(FinalMask.merge(null, null))
    }
}
