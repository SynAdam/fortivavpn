package main

import (
	"bytes"
	"compress/gzip"
	"context"
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"path/filepath"
	"reflect"
	"sort"
	"strings"
	"testing"

	"google.golang.org/protobuf/encoding/protowire"
	"google.golang.org/protobuf/proto"

	"github.com/xtls/xray-core/common/geodata"
	"github.com/xtls/xray-core/core"
	_ "github.com/xtls/xray-core/main/distro/all"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// The committed data: what the iOS extension bundles.
const geoDir = "../../../../ios/core/geo"

// The record ios/core/check_geo.sh reads.
const recordFile = "../../../../ios/core/geo-sources.txt"

func mustPrefix(t *testing.T, s string) netip.Prefix {
	t.Helper()
	p, err := netip.ParsePrefix(s)
	if err != nil {
		t.Fatal(err)
	}
	return p
}

func rng(t *testing.T, first, last string) addrRange {
	t.Helper()
	return addrRange{netip.MustParseAddr(first), netip.MustParseAddr(last)}
}

func strs(ps []netip.Prefix) []string {
	var out []string
	for _, p := range ps {
		out = append(out, p.String())
	}
	return out
}

func TestPrefixesCoverARangeWithTheFewestPrefixes(t *testing.T) {
	for _, c := range []struct {
		first, last string
		want        []string
	}{
		{"192.0.2.0", "192.0.2.255", []string{"192.0.2.0/24"}},
		{"198.51.100.1", "198.51.100.6", []string{"198.51.100.1/32", "198.51.100.2/31", "198.51.100.4/31", "198.51.100.6/32"}},
		{"203.0.113.0", "203.0.113.0", []string{"203.0.113.0/32"}},
		{"240.0.0.0", "255.255.255.255", []string{"240.0.0.0/4"}},
		{"0.0.0.0", "255.255.255.255", []string{"0.0.0.0/0"}},
		{"2001:db8::", "2001:db8::ff", []string{"2001:db8::/120"}},
		{"2001:db8::1", "2001:db8::2", []string{"2001:db8::1/128", "2001:db8::2/128"}},
		{"ff00::", "ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff", []string{"ff00::/8"}},
	} {
		got := strs(prefixes(rng(t, c.first, c.last)))
		if !reflect.DeepEqual(got, c.want) {
			t.Errorf("%s-%s: %v, want %v", c.first, c.last, got, c.want)
		}
	}
}

func TestMergeJoinsRangesThatTouchOrOverlap(t *testing.T) {
	got := merge([]addrRange{
		rng(t, "2001:db8::100", "2001:db8::1ff"),
		rng(t, "192.0.2.128", "192.0.2.255"),
		rng(t, "192.0.2.0", "192.0.2.127"),
		rng(t, "2001:db8::", "2001:db8::ff"),
		rng(t, "198.51.100.0", "198.51.100.10"),
		rng(t, "198.51.100.5", "198.51.100.7"),
		rng(t, "203.0.113.0", "203.0.113.0"),
		rng(t, "203.0.113.2", "203.0.113.2"),
		// The family's last address, and IPv6 that starts where IPv4 ends.
		rng(t, "255.255.255.0", "255.255.255.255"),
		rng(t, "::", "::ff"),
	})
	var ps []string
	for _, r := range got {
		ps = append(ps, strs(prefixes(r))...)
	}
	want := []string{
		"192.0.2.0/24", "198.51.100.0/29", "198.51.100.8/31", "198.51.100.10/32",
		"203.0.113.0/32", "203.0.113.2/32", "255.255.255.0/24",
		"::/120", "2001:db8::/119",
	}
	if !reflect.DeepEqual(ps, want) {
		t.Fatalf("%v\nwant %v", ps, want)
	}
}

func TestCountryRangesReadsEveryCountry(t *testing.T) {
	csv := "192.0.2.0,192.0.2.255,IR\n198.51.100.0,198.51.100.255,ZZ\n2001:db8::,2001:db8::ffff,IR\n203.0.113.0,203.0.113.15,DE\n"
	got, err := countryRanges([]byte(csv))
	if err != nil {
		t.Fatal(err)
	}
	want := map[string][]addrRange{
		"IR": {rng(t, "192.0.2.0", "192.0.2.255"), rng(t, "2001:db8::", "2001:db8::ffff")},
		"ZZ": {rng(t, "198.51.100.0", "198.51.100.255")},
		"DE": {rng(t, "203.0.113.0", "203.0.113.15")},
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("%v, want %v", got, want)
	}
	for _, bad := range []string{
		"192.0.2.0,192.0.2.255\n",
		"192.0.2.9,192.0.2.1,IR\n",
		"192.0.2.0,2001:db8::,IR\n",
		"192.0.2.0,x,IR\n",
	} {
		if _, err := countryRanges([]byte(bad)); err == nil {
			t.Errorf("%q was read", bad)
		}
	}
}

func TestReadPrefixesRefusesHostBits(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "p.txt")
	os.WriteFile(path, []byte("# comment\n192.0.2.0/24   # with a comment\n\n2001:db8::/32\n"), 0o644)
	got, err := readPrefixes(path)
	if err != nil || len(got) != 2 {
		t.Fatalf("%v %v", got, err)
	}
	os.WriteFile(path, []byte("192.0.2.1/24\n"), 0o644)
	if _, err := readPrefixes(path); err == nil {
		t.Fatal("a prefix with host bits set was read")
	}
}

// A geosite file with the lists the build takes, another list, and fields
// Xray's message does not know (dlc.dat's GeoSite has more fields).
func fakeDLC(t *testing.T) []byte {
	t.Helper()
	l := &geodata.GeoSiteList{Entry: []*geodata.GeoSite{
		{Code: "OTHER", Domain: []*geodata.Domain{{Type: geodata.Domain_Domain, Value: "example.org"}}},
		{Code: "PRIVATE", Domain: []*geodata.Domain{{Type: geodata.Domain_Full, Value: "localhost"}}},
		{Code: "CATEGORY-IR", Domain: []*geodata.Domain{
			{Type: geodata.Domain_Domain, Value: "example.net"},
			{Type: geodata.Domain_Domain, Value: "ir"},
			{Type: geodata.Domain_Domain, Value: "example.com", Attribute: []*geodata.Domain_Attribute{{Key: "b"}}},
			{Type: geodata.Domain_Domain, Value: "example.com", Attribute: []*geodata.Domain_Attribute{{Key: "a"}, {Key: "b"}}},
			{Type: geodata.Domain_Full, Value: "www.example.net"},
		}},
		{Code: "CATEGORY-PORN", Domain: []*geodata.Domain{{Type: geodata.Domain_Regex, Value: `^x\.example$`}}},
		{Code: "CATEGORY-RU", Domain: []*geodata.Domain{{Type: geodata.Domain_Domain, Value: "example.org"}}},
	}}
	data, err := proto.Marshal(l)
	if err != nil {
		t.Fatal(err)
	}
	// An unknown field (number 4) in the first list, as in dlc.dat.
	var with []byte
	with = protowire.AppendTag(with, 4, protowire.BytesType)
	with = protowire.AppendString(with, "unknown")
	var raw geodata.GeoSiteList
	if err := proto.Unmarshal(data, &raw); err != nil {
		t.Fatal(err)
	}
	raw.Entry[1].ProtoReflect().SetUnknown(with)
	data, err = proto.Marshal(&raw)
	if err != nil {
		t.Fatal(err)
	}
	return data
}

func TestPickSitesKeepsTheNamedListsSortedWithoutRepeats(t *testing.T) {
	got, err := pickSites(fakeDLC(t), siteLists, map[string][]string{"CATEGORY-IR": {"ir", "xn--mgba3a4f16a"}})
	if err != nil {
		t.Fatal(err)
	}
	var codes []string
	for _, e := range got.Entry {
		codes = append(codes, e.Code)
		if len(e.ProtoReflect().GetUnknown()) > 0 {
			t.Errorf("%s keeps fields Xray does not know", e.Code)
		}
	}
	if !reflect.DeepEqual(codes, []string{"CATEGORY-IR", "CATEGORY-PORN", "CATEGORY-RU", "PRIVATE"}) {
		t.Fatalf("lists %v", codes)
	}
	var rules []string
	for _, d := range got.Entry[0].Domain {
		var keys []string
		for _, a := range d.Attribute {
			keys = append(keys, a.Key)
		}
		rules = append(rules, d.Type.String()+":"+d.Value+"@"+strings.Join(keys, "@"))
	}
	want := []string{
		"Domain:example.com@a@b", "Domain:example.net@", "Domain:ir@", "Domain:xn--mgba3a4f16a@",
		"Full:www.example.net@",
	}
	if !reflect.DeepEqual(rules, want) {
		t.Fatalf("CATEGORY-IR %v\nwant %v", rules, want)
	}
	if _, err := pickSites(fakeDLC(t), []string{"MISSING"}, nil); err == nil {
		t.Fatal("a missing list was not refused")
	}
}

func gz(t *testing.T, data []byte) []byte {
	t.Helper()
	var b bytes.Buffer
	w := gzip.NewWriter(&b)
	w.Write(data)
	w.Close()
	return b.Bytes()
}

// A data folder and a server for its two downloads, with documentation
// addresses only.
func fakeSources(t *testing.T) (dir string, f fetcher, srv *httptest.Server) {
	t.Helper()
	var csv strings.Builder
	for i := 0; i < 16; i++ {
		// Sixteen /28s of 192.0.2.0/24, every other one Iranian.
		cc := "IR"
		if i%2 == 1 {
			cc = "ZZ"
		}
		a := netip.AddrFrom4([4]byte{192, 0, 2, byte(i * 16)})
		b := netip.AddrFrom4([4]byte{192, 0, 2, byte(i*16 + 15)})
		csv.WriteString(a.String() + "," + b.String() + "," + cc + "\n")
	}
	csv.WriteString("2001:db8::,2001:db8::ffff,IR\n")
	// Every other country: one address of 198.51.100.0/24 and an IPv6
	// range, but CC, which has an IPv6 range only, as in DB-IP.
	for i, code := range countryLists() {
		if code == "IR" {
			continue
		}
		v6 := netip.AddrFrom16([16]byte{0x20, 0x01, 0x0d, 0xb8, 0, 1, 0, byte(i)})
		csv.WriteString(v6.String() + "," + v6.String() + "," + code + "\n")
		if code != "CC" {
			a := netip.AddrFrom4([4]byte{198, 51, 100, byte(i)})
			csv.WriteString(a.String() + "," + a.String() + "," + code + "\n")
		}
	}
	dbip := []byte(csv.String())
	dlc := fakeDLC(t)
	srv = httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/dbip.csv.gz":
			w.Write(gz(t, dbip))
		case "/dlc.dat":
			w.Write(dlc)
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(srv.Close)
	dir = t.TempDir()
	src := sources{
		DBIP: source{Name: "dbip", URL: srv.URL + "/dbip.csv.gz", Gzip: true, SHA256: sum(dbip), Licence: "CC-BY-4.0"},
		DLC:  source{Name: "dlc", URL: srv.URL + "/dlc.dat", SHA256: sum(dlc), Licence: "MIT"},
	}
	raw, _ := json.Marshal(src)
	os.WriteFile(filepath.Join(dir, sourcesFile), raw, 0o644)
	os.WriteFile(filepath.Join(dir, privateFile), []byte("198.51.100.0/24\n203.0.113.0/24\n192.0.2.0/24\n10.0.0.0/8\n2001:db8::/32\n"), 0o644)
	os.WriteFile(filepath.Join(dir, tldFile), []byte("ir\nxn--mgba3a4f16a\n"), 0o644)
	return dir, fetcher{cache: t.TempDir(), client: srv.Client()}, srv
}

func TestBuildGivesTheSameBytesAndUsesTheCache(t *testing.T) {
	dir, f, srv := fakeSources(t)
	a, err := build(context.Background(), dir, f)
	if err != nil {
		t.Fatal(err)
	}
	srv.Close()
	f.offline = true
	b, err := build(context.Background(), dir, f)
	if err != nil {
		t.Fatalf("the second build did not take the downloads from the cache: %v", err)
	}
	if !bytes.Equal(a.geoip, b.geoip) || !bytes.Equal(a.geosite, b.geosite) {
		t.Fatal("two builds of the same inputs differ")
	}
	var ips geodata.GeoIPList
	if err := proto.Unmarshal(a.geoip, &ips); err != nil {
		t.Fatal(err)
	}
	// A list for every country, in order, then PRIVATE. A country keeps
	// its IPv4 ranges alone, unless it has none.
	var got, codes []string
	for _, e := range ips.Entry {
		codes = append(codes, e.Code)
		if e.Code != "IR" && e.Code != "PRIVATE" && e.Code != "CC" && e.Code != "RU" {
			continue
		}
		for _, c := range e.Cidr {
			a, _ := netip.AddrFromSlice(c.Ip)
			got = append(got, e.Code+" "+netip.PrefixFrom(a, int(c.Prefix)).String())
		}
	}
	if !reflect.DeepEqual(codes, ipLists) || len(codes) != 251 {
		t.Fatalf("lists %v", codes)
	}
	want := []string{
		"CC 2001:db8:1:26::/128",
		"IR 192.0.2.0/28", "IR 192.0.2.32/28", "IR 192.0.2.64/28", "IR 192.0.2.96/28",
		"IR 192.0.2.128/28", "IR 192.0.2.160/28", "IR 192.0.2.192/28", "IR 192.0.2.224/28",
		"RU 198.51.100.190/32",
		"PRIVATE 10.0.0.0/8", "PRIVATE 192.0.2.0/24", "PRIVATE 198.51.100.0/24", "PRIVATE 203.0.113.0/24",
		"PRIVATE 2001:db8::/32",
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("%v\nwant %v", got, want)
	}

	// The record keeps its comments and lists both files.
	record := filepath.Join(dir, "record.txt")
	os.WriteFile(record, []byte("# a comment\n#\n\nold line\n"), 0o644)
	if err := write(a, dir, record); err != nil {
		t.Fatal(err)
	}
	text, _ := os.ReadFile(record)
	if !strings.HasPrefix(string(text), "# a comment\n#\n\n") || strings.Contains(string(text), "old line") ||
		!strings.Contains(string(text), sum(a.geoip)+"  geo/geoip.dat") || !strings.Contains(string(text), sum(a.geosite)+"  geo/geosite.dat") {
		t.Fatalf("record:\n%s", text)
	}
	if err := checkCommitted(a, dir, record); err != nil {
		t.Fatal(err)
	}
	os.WriteFile(filepath.Join(dir, geoipFile), []byte("changed"), 0o644)
	if err := checkCommitted(a, dir, record); err == nil {
		t.Fatal("-check passed a changed file")
	}
}

func TestADownloadWithAnotherSumIsRefused(t *testing.T) {
	dir, f, _ := fakeSources(t)
	raw, _ := os.ReadFile(filepath.Join(dir, sourcesFile))
	var src sources
	json.Unmarshal(raw, &src)
	src.DLC.SHA256 = strings.Repeat("0", 64)
	if _, err := f.fetch(context.Background(), src.DLC); err == nil || !strings.Contains(err.Error(), "pins") {
		t.Fatalf("a download whose sum differs was taken: %v", err)
	}
	src.DLC.URL += ".missing"
	if _, err := f.fetch(context.Background(), src.DLC); err == nil {
		t.Fatal("a missing download was taken")
	}
	src.DLC.URL = strings.Replace(src.DLC.URL, "https://", "http://", 1)
	if err := src.DLC.valid(); err == nil {
		t.Fatal("a plain http source was taken")
	}
}

// The committed files are what the pinned sources build. It needs the
// downloads in the cache: go run ./cmd/geobuild -check puts them there.
func TestTheCommittedFilesAreWhatThePinnedSourcesBuild(t *testing.T) {
	b, err := build(context.Background(), geoDir, fetcher{cache: defaultCache(), offline: true})
	if err != nil {
		if strings.Contains(err.Error(), "not in the cache") {
			t.Skip("the pinned sources are not in the cache; run go run ./cmd/geobuild -check once")
		}
		t.Fatal(err)
	}
	if err := checkCommitted(b, geoDir, recordFile); err != nil {
		t.Fatal(err)
	}
}

// geoTags is every geoip: and geosite: list the configuration names.
func geoTags(t *testing.T, cfg any) []string {
	t.Helper()
	raw, err := json.Marshal(cfg)
	if err != nil {
		t.Fatal(err)
	}
	var tree any
	json.Unmarshal(raw, &tree)
	seen := map[string]bool{}
	var walk func(v any)
	walk = func(v any) {
		switch v := v.(type) {
		case map[string]any:
			for _, x := range v {
				walk(x)
			}
		case []any:
			for _, x := range v {
				walk(x)
			}
		case string:
			for _, p := range []string{"geoip:", "geosite:", "ext:", "ext-ip:", "ext-domain:"} {
				if strings.HasPrefix(v, p) {
					seen[v] = true
				}
			}
		}
	}
	walk(tree)
	var out []string
	for k := range seen {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

func iosConfig(t *testing.T, blockAdult bool, directCountry string) *config.Built {
	t.Helper()
	built, err := config.BuildWith(context.Background(), config.Request{
		Link:          "vless://11111111-2222-3333-4444-555555555555@192.0.2.10:443?type=tcp&security=none#t",
		Alternates:    []string{"vless://11111111-2222-3333-4444-555555555556@192.0.2.11:443?type=tcp&security=none#u"},
		BlockAdult:    blockAdult,
		DirectCountry: directCountry,
	}, func(context.Context, string) ([]netip.Addr, error) { return nil, nil }, config.IOSAdapter)
	if err != nil {
		t.Fatal(err)
	}
	return built
}

// geobuild builds exactly the lists the iOS configuration names, with the
// setting to block adult content off and on, and with each country the
// setting "a country's sites without the VPN" may pick. A list the rules
// name and the files lack makes the core refuse every connect; a new list
// in the rules must come with a permissive source.
func TestTheBuiltListsAreTheOnesTheIOSRulesName(t *testing.T) {
	want := map[string]bool{}
	for _, c := range ipLists {
		want["geoip:"+strings.ToLower(c)] = true
	}
	for _, c := range siteLists {
		want["geosite:"+strings.ToLower(c)] = true
	}
	got := map[string]bool{}
	for _, country := range append([]string{""}, config.DirectCountries()...) {
		for _, adult := range []bool{false, true} {
			for _, tag := range geoTags(t, iosConfig(t, adult, country)) {
				got[tag] = true
			}
			tun := geoTags(t, iosConfig(t, adult, country).Tun)
			if len(tun) > 0 {
				t.Fatalf("the TUN inbound names routing data: %v", tun)
			}
		}
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("the iOS rules name %v; geobuild builds %v", got, want)
	}
	if !want[config.AdultSites] {
		t.Fatalf("geobuild does not build %s", config.AdultSites)
	}
}

// startCore starts the core on the configuration, as the extension's
// prepare does, and returns its error.
func startCore(t *testing.T, built *config.Built) error {
	t.Helper()
	raw, err := json.Marshal(built.Config)
	if err != nil {
		t.Fatal(err)
	}
	inst, err := core.StartInstance("json", raw)
	if err != nil {
		return err
	}
	return inst.Close()
}

// The core loads the committed files with the iOS adapter's configuration,
// with the setting to block adult content off and on. Built with
// fortiva_nogpl and the iOS module file it runs on the iOS core:
//
//	go test -modfile=../../ios/core/.src/go.ios.mod -tags fortiva_nogpl,http2legacy ./cmd/geobuild
func TestTheIOSCoreLoadsTheCommittedFiles(t *testing.T) {
	if wantIOSCore {
		// The iOS core refuses Shadowsocks 2022 (ios/core/patches); the
		// full core takes it.
		ss := []byte(`{"outbounds":[{"protocol":"shadowsocks","settings":{"servers":[{"address":"192.0.2.1","port":443,"method":"2022-blake3-aes-128-gcm","password":"AAAAAAAAAAAAAAAAAAAAAA=="}]}}]}`)
		if _, err := core.LoadConfig("json", bytes.NewReader(ss)); err == nil || !strings.Contains(err.Error(), "not in this build") {
			t.Fatalf("built with fortiva_nogpl, but the core is not the iOS one (run ios/core/stage.sh and pass -modfile): %v", err)
		}
	}
	dir, _ := filepath.Abs(geoDir)
	t.Setenv("XRAY_LOCATION_ASSET", dir)
	for _, adult := range []bool{false, true} {
		if err := startCore(t, iosConfig(t, adult, "")); err != nil {
			t.Fatalf("block adult %v: the core refused the iOS rules on the committed files: %v", adult, err)
		}
	}
	// Each country the app offers, so none of them stops every connect.
	for _, country := range config.DirectCountries() {
		if err := startCore(t, iosConfig(t, false, country)); err != nil {
			t.Fatalf("%s: the core refused the iOS rules on the committed files: %v", country, err)
		}
	}
}

func ipMatcher(t *testing.T, rule string) geodata.IPMatcher {
	t.Helper()
	rules, err := geodata.ParseIPRules([]string{rule})
	if err != nil {
		t.Fatal(err)
	}
	m, err := geodata.IPReg.BuildIPMatcher(rules)
	if err != nil {
		t.Fatal(err)
	}
	return m
}

func siteMatcher(t *testing.T, rule string) geodata.DomainMatcher {
	t.Helper()
	rules, err := geodata.ParseDomainRules([]string{rule}, geodata.Domain_Substr)
	if err != nil {
		t.Fatal(err)
	}
	m, err := geodata.DomainReg.BuildDomainMatcher(rules)
	if err != nil {
		t.Fatal(err)
	}
	return m
}

// The committed lists hold what each rule is for.
func TestTheCommittedListsMatchWhatTheRulesAreFor(t *testing.T) {
	dir, _ := filepath.Abs(geoDir)
	t.Setenv("XRAY_LOCATION_ASSET", dir)
	var ips geodata.GeoIPList
	if err := loadProto(filepath.Join(dir, geoipFile), &ips); err != nil {
		t.Fatal(err)
	}
	var sites geodata.GeoSiteList
	if err := loadProto(filepath.Join(dir, geositeFile), &sites); err != nil {
		t.Fatal(err)
	}

	private := ipMatcher(t, "geoip:private")
	for _, a := range []string{"192.0.2.1", "198.51.100.1", "203.0.113.1", "2001:db8::1", "fd00::1", "fe80::1", "ff02::1"} {
		if !private.Match(net.ParseIP(a)) {
			t.Errorf("geoip:private does not hold %s", a)
		}
	}
	// The NAT64 well-known prefix of RFC 6052 stands for public IPv4
	// addresses: here the documentation address 192.0.2.1 behind it.
	nat64 := net.IP{0, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0, 192, 0, 2, 1}
	if private.Match(nat64) {
		t.Error("geoip:private holds the NAT64 prefix")
	}
	ir := ipMatcher(t, "geoip:ir")
	if ir.Match(net.ParseIP("192.0.2.1")) {
		t.Error("geoip:ir holds a documentation address")
	}
	e := ipEntry(&ips, "IR")
	if e == nil || len(e.Cidr) < 1000 {
		t.Fatal("geoip IR has fewer than 1000 prefixes")
	}
	for _, c := range []*geodata.CIDR{e.Cidr[0], e.Cidr[len(e.Cidr)/2], e.Cidr[len(e.Cidr)-1]} {
		if !ir.Match(net.IP(c.Ip)) {
			t.Errorf("geoip:ir does not match an address of its own list")
		}
	}

	// Each country's list holds what DB-IP places there and nothing of
	// the documentation ranges; Russia's names and addresses as a sample.
	for _, code := range []string{"ru", "gb", "us", "tr"} {
		e := ipEntry(&ips, strings.ToUpper(code))
		if e == nil || len(e.Cidr) < 100 {
			t.Fatalf("geoip %s has fewer than 100 prefixes", code)
		}
		m := ipMatcher(t, "geoip:"+code)
		if m.Match(net.ParseIP("192.0.2.1")) || !m.Match(net.IP(e.Cidr[len(e.Cidr)/2].Ip)) {
			t.Errorf("geoip:%s does not match what it holds", code)
		}
	}
	russia := siteMatcher(t, "geosite:category-ru")
	if !russia.MatchAny("yandex.ru") || russia.MatchAny("example.com") {
		t.Error("geosite:category-ru does not hold yandex.ru, or holds example.com")
	}

	iran := siteMatcher(t, "geosite:category-ir")
	for _, name := range []string{"example.ir", "www.example.ir", "example.xn--mgba3a4f16a"} {
		if !iran.MatchAny(name) {
			t.Errorf("geosite:category-ir does not hold %s", name)
		}
	}
	if iran.MatchAny("example.com") {
		t.Error("geosite:category-ir holds example.com")
	}
	if !siteMatcher(t, "geosite:private").MatchAny("localhost") {
		t.Error("geosite:private does not hold localhost")
	}
	adult := siteMatcher(t, config.AdultSites)
	porn := siteEntry(&sites, "CATEGORY-PORN")
	n := 0
	for _, d := range porn.Domain {
		if d.Type == geodata.Domain_Domain {
			n++
			if n%500 == 1 && !adult.MatchAny("www."+d.Value) {
				t.Errorf("%s does not match a site of its own list", config.AdultSites)
			}
		}
	}
	if n < 1000 || adult.MatchAny("example.com") {
		t.Errorf("%s: %d sites, or it holds example.com", config.AdultSites, n)
	}
}

// The committed files stay small. The core reads only the lists a
// configuration names out of them (geodata's loader), so their size costs
// space in the app, not the extension's memory (50 MiB in all); the memory
// test measures the lists. Every country's IPv4 ranges are about 6 MB.
func TestTheCommittedFilesAreSmall(t *testing.T) {
	total := int64(0)
	for _, f := range []string{geoipFile, geositeFile} {
		info, err := os.Stat(filepath.Join(geoDir, f))
		if err != nil {
			t.Fatal(err)
		}
		total += info.Size()
	}
	if total > 8<<20 {
		t.Fatalf("the routing data is %d KiB; the budget is 8 MiB", total>>10)
	}
}
