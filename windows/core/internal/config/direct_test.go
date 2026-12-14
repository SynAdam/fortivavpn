package config

import (
	"context"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"sort"
	"strings"
	"testing"

	"google.golang.org/protobuf/proto"

	"github.com/xtls/xray-core/common/geodata"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

func directOf(t *testing.T, country string) []xray.Rule {
	t.Helper()
	built, err := Build(context.Background(), Request{Link: wsTLS, DirectCountry: country}, noLookups)
	if err != nil {
		t.Fatal(err)
	}
	loadStrict(t, built.Config)
	var out []xray.Rule
	for _, r := range built.Config.Routing.Rules {
		if r.OutboundTag == DirectTag {
			out = append(out, r)
		}
	}
	return out
}

var privateDirect = []xray.Rule{
	{Type: "field", IP: []string{"geoip:private"}, OutboundTag: DirectTag},
	{Type: "field", Domain: []string{"geosite:private"}, OutboundTag: DirectTag},
}

// Off, only private addresses and names go around the tunnel: no country's
// sites, Iran's included, which went direct for everyone before the
// setting.
func TestNoCountrySendsOnlyPrivateTrafficDirect(t *testing.T) {
	for _, country := range []string{"", "zz", "iran", "i", " ", "IRN"} {
		if got := directOf(t, country); !reflect.DeepEqual(got, privateDirect) {
			t.Errorf("%q: direct rules %+v", country, got)
		}
	}
}

// A country's names and addresses go direct in two rules, names first, as
// Android orders them.
func TestACountrysNamesAndAddressesGoDirect(t *testing.T) {
	rule := func(domains, ips []string) xray.Rule {
		return xray.Rule{Type: "field", Domain: domains, IP: ips, OutboundTag: DirectTag}
	}
	for country, want := range map[string][]xray.Rule{
		"ir":  {rule([]string{"domain:ir", "geosite:category-ir"}, nil), rule(nil, []string{"geoip:ir"})},
		"RU":  {rule([]string{"domain:ru", "geosite:category-ru"}, nil), rule(nil, []string{"geoip:ru"})},
		" tr": {rule([]string{"domain:tr"}, nil), rule(nil, []string{"geoip:tr"})},
		"gb":  {rule([]string{"domain:uk"}, nil), rule(nil, []string{"geoip:gb"})},
		// Their top-level domains are used by sites everywhere.
		"co": {rule(nil, []string{"geoip:co"})},
		"io": {rule(nil, []string{"geoip:io"})},
		"tv": {rule(nil, []string{"geoip:tv"})},
	} {
		if got := directOf(t, country); !reflect.DeepEqual(got, append(slices.Clone(privateDirect), want...)) {
			t.Errorf("%q: direct rules %+v", country, got)
		}
	}
}

// The country's rules stand after every refusal, so the setting to block
// adult content and the QUIC refusal hold for its sites too, and before the
// IPv6 refusal, so its IPv6 addresses go direct.
func TestACountrysRulesStandBetweenTheRefusalsAndIPv6(t *testing.T) {
	built, err := Build(context.Background(), Request{Link: wsTLS, BlockAdult: true, DirectCountry: "ru"}, noLookups)
	if err != nil {
		t.Fatal(err)
	}
	rules := built.Config.Routing.Rules
	first, last := -1, -1
	for i, r := range rules {
		if r.OutboundTag == DirectTag {
			if first < 0 {
				first = i
			}
			last = i
		}
	}
	for i, r := range rules {
		switch {
		case i < first && r.OutboundTag != BlockTag && i != 0:
			t.Errorf("rule %d before the direct ones is %+v", i, r)
		case i > last && !reflect.DeepEqual(r.IP, []string{"::/0"}):
			t.Errorf("rule %d after the direct ones is %+v", i, r)
		}
	}
	if !reflect.DeepEqual(rules[last].IP, []string{"geoip:ru"}) {
		t.Errorf("the last direct rule is %+v", rules[last])
	}
}

// The core takes every country the app offers on the data Android, Windows
// and macOS ship. A list it lacked would stop every connect.
func TestEveryCountryLoads(t *testing.T) {
	for _, country := range DirectCountries() {
		directOf(t, country)
	}
}

func geoCodes(t *testing.T, path string) map[string]bool {
	t.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var list geodata.GeoIPList
	if err := proto.Unmarshal(data, &list); err != nil {
		t.Fatal(err)
	}
	out := map[string]bool{}
	for _, e := range list.Entry {
		out[strings.ToLower(e.Code)] = true
	}
	return out
}

// The countries are every country the shipped data has a list for: each
// code is in Android's geoip.dat and in the iOS one, and no country of
// Android's is missing from the app.
func TestDirectCountriesAreInTheShippedData(t *testing.T) {
	codes := DirectCountries()
	if !sort.StringsAreSorted(codes) || len(codes) != 250 || len(directCountrySet) != len(codes) {
		t.Fatalf("%d codes, sorted %v, %d different", len(codes), sort.StringsAreSorted(codes), len(directCountrySet))
	}
	android := geoCodes(t, "../../.assets/geoip.dat")
	ios := geoCodes(t, filepath.FromSlash("../../../../ios/core/geo/geoip.dat"))
	for _, c := range codes {
		if !android[c] || !ios[c] {
			t.Errorf("%s: in Android's geoip.dat %v, in the iOS one %v", c, android[c], ios[c])
		}
	}
	for c := range android {
		if len(c) == 2 && !directCountrySet[c] {
			t.Errorf("Android's geoip.dat has %s, which the setting does not offer", c)
		}
	}
	for c := range sharedTLDSet {
		if !directCountrySet[c] {
			t.Errorf("sharedTLDs names %s, which is no country of the list", c)
		}
	}
	for c := range directSiteLists {
		if !directCountrySet[c] {
			t.Errorf("directSiteLists names %s, which is no country of the list", c)
		}
	}
}
