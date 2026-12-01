package com.vpn.fortivavpn.handler

import com.vpn.fortivavpn.AppConfig
import com.vpn.fortivavpn.dto.NetworkType
import com.vpn.fortivavpn.dto.ProfileItem

/**
 * Links whose config the app's Xray core refuses whatever the server does.
 *
 * The core refuses a whole config when one outbound in it is bad. A
 * standby door like that would take the dialled door and every other
 * standby down with it. So such a link is refused when it is read: as the
 * dialled link the connect fails at once, and as a standby door it is left
 * out of the group.
 *
 * The Windows core refuses the same links (windows/core/internal/link).
 */
object CoreRefusals {
    // Transports the core removed. A link names h2 as "http" too.
    private val REMOVED_TRANSPORTS = setOf("h2", "http", "h3", "quic")

    /** Why the core would refuse [profile]'s config, or null when it would not. */
    fun reason(profile: ProfileItem): String? {
        val network = profile.network.orEmpty()
        return when {
            network in REMOVED_TRANSPORTS -> "the $network transport was removed from the core"
            network == NetworkType.KCP.type && !KcpMask.knows(profile.headerType) ->
                "the core has no mKCP header of this type"
            // The vmess JSON form carries no REALITY key, and the core
            // refuses REALITY without one.
            profile.security == AppConfig.REALITY && profile.publicKey.isNullOrEmpty() ->
                "REALITY without a public key"
            else -> null
        }
    }
}
