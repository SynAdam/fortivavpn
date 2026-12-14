package com.vpn.fortivavpn.handler

import com.vpn.fortivavpn.AppConfig
import com.vpn.fortivavpn.dto.V2rayConfig.RoutingBean.RulesBean

/**
 * The setting "a country's sites without the VPN"
 * (lib/services/direct_country.dart in the app). Off until the person picks
 * a country. With one picked, connections to that country's sites and
 * addresses leave through the phone's own network, and everything else goes
 * through the tunnel.
 *
 * Two rules do it, as the desktop core builds them
 * (windows/core/internal/config/direct.go): one for names and one for
 * addresses. They are two rules because the conditions of one rule must all
 * hold at once, and a connection matches by its name or by its address. The
 * names are the country's top-level domain and, for the countries that have
 * one, a list of its sites under other endings (geosite). The addresses are
 * the country's list in geoip.dat.
 *
 * The lists below are the desktop core's, and ParityGoldensTest and
 * DirectCountryTest hold them to it.
 */
object DirectCountry {
    /**
     * The countries the setting may pick: every ISO 3166-1 alpha-2 code and
     * XK, as the app's country names cover them. The geoip.dat the app
     * ships holds a list for each (DirectCountryTest). A code not here gets
     * no rules, because the core refuses a config that names a list its
     * file lacks.
     */
    val CODES: Set<String> = """
        ad ae af ag ai al am ao aq ar as at au aw ax az ba bb bd be
        bf bg bh bi bj bl bm bn bo bq br bs bt bv bw by bz ca cc cd
        cf cg ch ci ck cl cm cn co cr cu cv cw cx cy cz de dj dk dm
        do dz ec ee eg eh er es et fi fj fk fm fo fr ga gb gd ge gf
        gg gh gi gl gm gn gp gq gr gs gt gu gw gy hk hm hn hr ht hu
        id ie il im in io iq ir is it je jm jo jp ke kg kh ki km kn
        kp kr kw ky kz la lb lc li lk lr ls lt lu lv ly ma mc md me
        mf mg mh mk ml mm mn mo mp mq mr ms mt mu mv mw mx my mz na
        nc ne nf ng ni nl no np nr nu nz om pa pe pf pg ph pk pl pm
        pn pr ps pt pw py qa re ro rs ru rw sa sb sc sd se sg sh si
        sj sk sl sm sn so sr ss st sv sx sy sz tc td tf tg th tj tk
        tl tm tn to tr tt tv tw tz ua ug um us uy uz va vc ve vg vi
        vn vu wf ws xk ye yt za zm zw
    """.trim().split(Regex("\\s+")).toSet()

    /**
     * The countries with a list of their sites in geosite.dat, for sites
     * under other endings than the country's own (aparat.com, yandex.com).
     */
    val SITE_LISTS: Map<String, String> = mapOf(
        "ir" to "geosite:category-ir",
        "ru" to "geosite:category-ru",
    )

    /** The countries whose top-level domain is not their code. */
    val TLDS: Map<String, String> = mapOf("gb" to "uk")

    /**
     * The countries whose top-level domain sites everywhere use (bit.ly,
     * github.io, twitch.tv, t.co). Their names would send foreign sites
     * around the tunnel, so these countries are matched by their addresses
     * alone.
     */
    val SHARED_TLDS: Set<String> = """
        ad ag ai as bz cc cd cf co cx dj fm ga gd gg gl gq im io la
        ly me ml mn ms nu pw sc sh so sr st tk tm to tv vc ws
    """.trim().split(Regex("\\s+")).toSet()

    /** The code [code] names, in lower case, or null for none or an unknown one. */
    fun of(code: String?): String? = code?.trim()?.lowercase()?.takeIf { it in CODES }

    /** The names the country's rule matches: its top-level domain and its site list, either of which it may lack. */
    fun names(code: String?): List<String> {
        val country = of(code) ?: return emptyList()
        val out = ArrayList<String>()
        if (country !in SHARED_TLDS) out.add("domain:" + (TLDS[country] ?: country))
        SITE_LISTS[country]?.let { out.add(it) }
        return out
    }

    /**
     * The rules that send the country's sites direct, names first, then
     * addresses. None for null or an unknown code.
     */
    fun rules(code: String?): List<RulesBean> {
        val country = of(code) ?: return emptyList()
        val out = ArrayList<RulesBean>()
        val names = names(country)
        if (names.isNotEmpty()) out.add(RulesBean(domain = ArrayList(names), outboundTag = AppConfig.TAG_DIRECT))
        out.add(RulesBean(ip = arrayListOf("geoip:$country"), outboundTag = AppConfig.TAG_DIRECT))
        return out
    }
}
