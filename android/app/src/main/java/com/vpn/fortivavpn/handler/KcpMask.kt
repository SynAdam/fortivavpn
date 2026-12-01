package com.vpn.fortivavpn.handler

import com.google.gson.JsonArray
import com.google.gson.JsonObject

/**
 * The mKCP framing of a kcp link, written as the core's finalmask.
 *
 * The app's Xray core removed mKCP's `header` and `seed` settings and
 * refuses a config that has either, even a header of type none ("mkcp
 * header & seed has been removed"). mKCP has no framing of its own any
 * more: without a mask the core sends bare mKCP, which a server on an older
 * core does not read. The framing those servers use is now the
 * "mkcp-legacy" UDP mask (infra/conf/transport_finalmask.go, MkcpLegacy):
 *
 * - with no seed, the old checksum and XOR ("original");
 * - with a seed, AES-128-GCM keyed by it;
 * - and, when the link names a header type, that header.
 *
 * The first mask in the list is the innermost one (finalmask.go wraps them
 * in reverse). So the seal goes first and the header second: on the wire
 * the header comes first and the sealed packet after it, as the old core
 * wrote them (kcp/io.go, KCPPacketWriter).
 */
object KcpMask {
    // The header types the old core read, by the name mkcp-legacy gives
    // them. "wechat" is the same header as "wechat-video".
    private val HEADERS = mapOf(
        "srtp" to "srtp",
        "utp" to "utp",
        "wechat-video" to "wechat",
        "wechat" to "wechat",
        "dtls" to "dtls",
        "wireguard" to "wireguard",
        "dns" to "dns",
    )

    /** Whether [headerType] is none or a header the core can write. */
    fun knows(headerType: String?): Boolean = isNone(headerType) || header(headerType) != null

    /**
     * The finalmask of a kcp link with [headerType] and [seed]. [domain] is
     * the name a dns header asks for; the link's host carries it.
     *
     * A header type the core does not know is left out. [CoreRefusals]
     * refuses such a link before any config is built from it.
     */
    fun finalmask(headerType: String?, seed: String?, domain: String?): JsonObject {
        val udp = JsonArray()
        udp.add(legacy(header = null, value = seed))
        if (!isNone(headerType)) {
            header(headerType)?.let { name ->
                udp.add(legacy(header = name, value = if (name == "dns") domain else null))
            }
        }
        return JsonObject().apply { add("udp", udp) }
    }

    private fun isNone(headerType: String?): Boolean =
        headerType.isNullOrBlank() || headerType.trim().equals("none", ignoreCase = true)

    private fun header(headerType: String?): String? = HEADERS[headerType?.trim()?.lowercase()]

    private fun legacy(header: String?, value: String?): JsonObject {
        val mask = JsonObject()
        mask.addProperty("type", "mkcp-legacy")
        val settings = JsonObject()
        if (!header.isNullOrEmpty()) settings.addProperty("header", header)
        if (!value.isNullOrEmpty()) settings.addProperty("value", value)
        if (settings.size() > 0) mask.add("settings", settings)
        return mask
    }
}
