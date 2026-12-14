package config

import (
	"strings"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

// The setting "a country's sites without the VPN" (Request.DirectCountry,
// lib/services/direct_country.dart in the app). Off until the person picks
// a country. With one picked, connections to that country's sites and
// addresses leave through the device's own network, and everything else
// goes through the doors.
//
// Two rules do it, as Android builds them (DirectCountry.kt): one for names
// and one for addresses. They are two rules because the conditions of one
// rule must all hold at once: a connection matches by its name or by its
// address, not by both. The names are the country's top-level domain and,
// for the countries that have one, a list of its sites under other endings
// (geosite). The addresses are the country's list in geoip.dat.
//
// No "IPIfNonMatch" is needed for the address rule: the tunnel captures
// connections by address, and the sniffed name only adds a name to them
// (route-only sniffing), so the address rule always has an address.

// directCountryCodes are the countries Request.DirectCountry may name: every
// code the app's country names cover (lib/data/country_names.dart), which
// is every ISO 3166-1 alpha-2 code and XK. Every geoip.dat the core ships
// with holds a list for each (TestDirectCountriesAreInTheShippedData):
// Android's, which Windows, macOS and the router are built from, and the
// iOS one cmd/geobuild makes. Android (DirectCountry.kt) and the app
// (test/direct_country_test.dart) are checked against this list.
const directCountryCodes = `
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
`

// directSiteLists are the countries with a list of their sites in
// geosite.dat, for sites under other endings than the country's own
// (aparat.com, yandex.com). Every geosite.dat the core ships with must hold
// each (cmd/geotrim, cmd/geobuild): the core refuses a configuration that
// names a list the file lacks. A country not here is matched by its
// top-level domain and its addresses alone.
var directSiteLists = map[string]string{
	"ir": "geosite:category-ir",
	"ru": "geosite:category-ru",
}

// directTLDs are the countries whose top-level domain is not their code.
var directTLDs = map[string]string{
	"gb": "uk",
}

// sharedTLDs are the countries whose top-level domain sites everywhere use
// (bit.ly, github.io, twitch.tv, t.co): Google's list of generic
// country-code domains, and a few more as widely used. Their names would
// send foreign sites around the tunnel, so these countries are matched by
// their addresses alone.
const sharedTLDs = `
ad ag ai as bz cc cd cf co cx dj fm ga gd gg gl gq im io la
ly me ml mn ms nu pw sc sh so sr st tk tm to tv vc ws
`

var (
	directCountrySet = wordSet(directCountryCodes)
	sharedTLDSet     = wordSet(sharedTLDs)
)

func wordSet(s string) map[string]bool {
	out := map[string]bool{}
	for _, w := range strings.Fields(s) {
		out[w] = true
	}
	return out
}

// DirectCountries lists the codes Request.DirectCountry may name, in order.
func DirectCountries() []string { return strings.Fields(directCountryCodes) }

// directCountry is the code the request names, in lower case, or "" when it
// names none or one that is not in DirectCountries.
func directCountry(code string) string {
	code = strings.ToLower(strings.TrimSpace(code))
	if !directCountrySet[code] {
		return ""
	}
	return code
}

// DirectLists are what the country's rules match: names (its top-level
// domain and its geosite list, either of which a country may lack) and
// addresses (its geoip list). Both nil for "" or a code not in
// DirectCountries.
func DirectLists(code string) (names, addresses []string) {
	code = directCountry(code)
	if code == "" {
		return nil, nil
	}
	if !sharedTLDSet[code] {
		tld := code
		if t, ok := directTLDs[code]; ok {
			tld = t
		}
		names = append(names, "domain:"+tld)
	}
	if list, ok := directSiteLists[code]; ok {
		names = append(names, list)
	}
	return names, []string{"geoip:" + code}
}

// directRules are the rules that send the country's sites direct: the rule
// for names first, then the one for addresses, as Android orders them.
// None for "" or a code not in DirectCountries.
func directRules(code string) []xray.Rule {
	names, addresses := DirectLists(code)
	var out []xray.Rule
	if len(names) > 0 {
		out = append(out, xray.Rule{Type: "field", Domain: names, OutboundTag: DirectTag})
	}
	if len(addresses) > 0 {
		out = append(out, xray.Rule{Type: "field", IP: addresses, OutboundTag: DirectTag})
	}
	return out
}
