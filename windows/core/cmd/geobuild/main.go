// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

// Command geobuild builds the routing data of the iOS app, geoip.dat and
// geosite.dat, from permissively licensed sources only.
//
// The Android, Windows and macOS builds ship the geoip.dat and geosite.dat
// of Loyalsoldier/v2ray-rules-dat, which are GPL-3.0, and cmd/geotrim cuts
// them down for the router. The iOS app may hold no GPL code or data
// (LICENSING.md, "The iOS build"), so its files are built here, with the
// lists the tunnel's routing rules name (config.go, routing; direct.go)
// and nothing else:
//
//	geoip PRIVATE          private-ip.txt, written by hand from the IANA
//	                       special-purpose address registries
//	geoip of each country  DB-IP's IP to Country Lite, CC BY 4.0: every
//	                       country the setting "a country's sites without
//	                       the VPN" may pick (config.DirectCountries)
//	geosite PRIVATE        v2fly/domain-list-community's dlc.dat, MIT
//	geosite CATEGORY-IR    the same, with iran-tld.txt, Iran's top-level
//	                       domains from the IANA root zone database
//	geosite CATEGORY-RU    the same dlc.dat
//	geosite CATEGORY-PORN  the same dlc.dat; the setting to block adult
//	                       content names it
//
// The core reads one list out of a file without reading the rest
// (geodata's loader), so the lists of countries nobody picked cost space in
// the app and no memory.
//
// The two downloads are pinned in sources.json by URL and SHA-256 (of the
// data after gzip, when the file is compressed). A download whose sum
// differs is refused. Downloads are kept in a cache folder under their sum,
// so a second run needs no network. The same inputs give the same bytes.
//
// Run from windows/core:
//
//	go run ./cmd/geobuild           build ios/core/geo/geoip.dat and geosite.dat,
//	                                and record them in ios/core/geo-sources.txt
//	go run ./cmd/geobuild -check    build in memory; fail when the committed
//	                                files or their record differ
//	go run ./cmd/geobuild -compare ../../windows/core/.assets
//	                                print how each list differs from another
//	                                geoip.dat and geosite.dat
package main

import (
	"bufio"
	"bytes"
	"compress/gzip"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"google.golang.org/protobuf/proto"

	"github.com/xtls/xray-core/common/geodata"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// The lists the tunnel's routing rules name (internal/config/config.go,
// routing): geoip:private and geosite:private; with the setting to block
// adult content, geosite:category-porn; and with a country picked
// (direct.go), that country's geoip list and, for Iran and Russia, its
// geosite list. The test builds the iOS configuration for every country
// and checks that it names exactly these.
var (
	ipLists   = append(countryLists(), "PRIVATE")
	siteLists = []string{"CATEGORY-IR", "CATEGORY-PORN", "CATEGORY-RU", "PRIVATE"}
)

// countryLists are the geoip lists of the countries, by their codes in
// upper case, as DB-IP writes them.
func countryLists() []string {
	var out []string
	for _, c := range config.DirectCountries() {
		out = append(out, strings.ToUpper(c))
	}
	return out
}

// Limits on what a download may be. The DB-IP file is about 5 MB
// compressed and 32 MB of text; dlc.dat about 2.5 MB.
const (
	maxDownload = 64 << 20
	maxData     = 256 << 20
)

// source is one pinned download of sources.json.
type source struct {
	Name    string `json:"name"`
	URL     string `json:"url"`
	Gzip    bool   `json:"gzip,omitempty"`
	SHA256  string `json:"sha256"`
	Licence string `json:"licence"`
}

// sources is sources.json.
type sources struct {
	DBIP source `json:"dbip"`
	DLC  source `json:"dlc"`
}

// The files of the data folder (-dir).
const (
	sourcesFile = "sources.json"
	privateFile = "private-ip.txt"
	tldFile     = "iran-tld.txt"
	geoipFile   = "geoip.dat"
	geositeFile = "geosite.dat"
)

func main() {
	dir := flag.String("dir", "../../ios/core/geo", "folder with sources.json and the hand-written lists; the built files go here")
	record := flag.String("record", "../../ios/core/geo-sources.txt", "the record of permitted routing data that ios/core/check_geo.sh reads")
	cache := flag.String("cache", defaultCache(), "folder that keeps the downloads, by SHA-256")
	offline := flag.Bool("offline", false, "use only the cache; never download")
	check := flag.Bool("check", false, "build in memory and fail when the files in -dir or their record differ")
	compare := flag.String("compare", "", "print how the built lists differ from this folder's geoip.dat and geosite.dat")
	flag.Parse()
	if flag.NArg() != 0 {
		fmt.Fprintln(os.Stderr, "usage: geobuild [-dir DIR] [-record FILE] [-cache DIR] [-offline] [-check | -compare DIR]")
		os.Exit(2)
	}

	ctx := context.Background()
	f := fetcher{cache: *cache, offline: *offline, client: &http.Client{Timeout: 10 * time.Minute}}
	b, err := build(ctx, *dir, f)
	if err != nil {
		fmt.Fprintln(os.Stderr, "geobuild:", err)
		os.Exit(1)
	}
	switch {
	case *compare != "":
		err = printComparison(os.Stdout, b, *compare)
	case *check:
		err = checkCommitted(b, *dir, *record)
	default:
		err = write(b, *dir, *record)
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "geobuild:", err)
		os.Exit(1)
	}
	if !*check && *compare == "" {
		fmt.Printf("geoip.dat    %8d bytes  %s\n", len(b.geoip), sum(b.geoip))
		fmt.Printf("geosite.dat  %8d bytes  %s\n", len(b.geosite), sum(b.geosite))
	}
}

func defaultCache() string {
	if d, err := os.UserCacheDir(); err == nil {
		return filepath.Join(d, "fortiva-geobuild")
	}
	return filepath.Join(os.TempDir(), "fortiva-geobuild")
}

// built is the output of one build.
type built struct {
	src     sources
	ips     *geodata.GeoIPList
	sites   *geodata.GeoSiteList
	geoip   []byte
	geosite []byte
}

// build reads the folder's inputs, fetches the pinned downloads, and makes
// both files.
func build(ctx context.Context, dir string, f fetcher) (*built, error) {
	raw, err := os.ReadFile(filepath.Join(dir, sourcesFile))
	if err != nil {
		return nil, err
	}
	var src sources
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&src); err != nil {
		return nil, fmt.Errorf("%s: %w", sourcesFile, err)
	}
	for _, s := range []source{src.DBIP, src.DLC} {
		if err := s.valid(); err != nil {
			return nil, fmt.Errorf("%s: %w", sourcesFile, err)
		}
	}

	private, err := readPrefixes(filepath.Join(dir, privateFile))
	if err != nil {
		return nil, err
	}
	tlds, err := readNames(filepath.Join(dir, tldFile))
	if err != nil {
		return nil, err
	}
	dbip, err := f.fetch(ctx, src.DBIP)
	if err != nil {
		return nil, err
	}
	byCountry, err := countryRanges(dbip)
	if err != nil {
		return nil, fmt.Errorf("%s: %w", src.DBIP.Name, err)
	}
	dlc, err := f.fetch(ctx, src.DLC)
	if err != nil {
		return nil, err
	}
	sites, err := pickSites(dlc, siteLists, map[string][]string{"CATEGORY-IR": tlds})
	if err != nil {
		return nil, fmt.Errorf("%s: %w", src.DLC.Name, err)
	}

	ips := &geodata.GeoIPList{}
	for _, code := range ipLists {
		ranges := ipv4Only(byCountry[code])
		if len(ranges) == 0 {
			// A few small territories have IPv6 addresses only.
			ranges = byCountry[code]
		}
		if code == "PRIVATE" {
			ranges = prefixRanges(private)
		}
		if len(ranges) == 0 {
			return nil, fmt.Errorf("%s: no addresses for %s", src.DBIP.Name, code)
		}
		ips.Entry = append(ips.Entry, &geodata.GeoIP{Code: code, Cidr: cidrs(merge(ranges))})
	}
	if err := sane(ips, sites); err != nil {
		return nil, err
	}
	opts := proto.MarshalOptions{Deterministic: true}
	b := &built{src: src, ips: ips, sites: sites}
	if b.geoip, err = opts.Marshal(ips); err != nil {
		return nil, err
	}
	if b.geosite, err = opts.Marshal(sites); err != nil {
		return nil, err
	}
	return b, nil
}

func (s source) valid() error {
	switch {
	case s.Name == "" || s.Licence == "":
		return errors.New("a source has no name or licence")
	case !strings.HasPrefix(s.URL, "https://"):
		return fmt.Errorf("%s: the URL is not https", s.Name)
	case len(s.SHA256) != 64 || strings.ToLower(s.SHA256) != s.SHA256:
		return fmt.Errorf("%s: sha256 is not 64 lower-case hex digits", s.Name)
	}
	_, err := hex.DecodeString(s.SHA256)
	return err
}

// sane refuses lists that cannot be right, such as a source that lost a
// country or a list: the core would then route those sites through the
// tunnel, or refuse every configuration that names the list. The tests
// check the committed lists' sizes.
func sane(ips *geodata.GeoIPList, sites *geodata.GeoSiteList) error {
	for _, e := range ips.Entry {
		v4 := 0
		for _, c := range e.Cidr {
			if len(c.Ip) == 4 {
				v4++
			}
		}
		if len(e.Cidr) == 0 || v4 == 0 && (e.Code == "IR" || e.Code == "PRIVATE") {
			return fmt.Errorf("geoip %s has no IPv4 prefix", e.Code)
		}
	}
	for _, e := range sites.Entry {
		if len(e.Domain) == 0 {
			return fmt.Errorf("geosite %s is empty", e.Code)
		}
	}
	return nil
}

// fetcher gets pinned downloads, from the cache when it has them.
type fetcher struct {
	cache   string
	offline bool
	client  *http.Client
}

// fetch returns the data of s, checked against its SHA-256.
func (f fetcher) fetch(ctx context.Context, s source) ([]byte, error) {
	cached := filepath.Join(f.cache, s.SHA256)
	if data, err := os.ReadFile(cached); err == nil && sum(data) == s.SHA256 {
		return data, nil
	}
	if f.offline {
		return nil, fmt.Errorf("%s: not in the cache %s, and -offline is set", s.Name, f.cache)
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, s.URL, nil)
	if err != nil {
		return nil, err
	}
	resp, err := f.client.Do(req)
	if err != nil {
		return nil, fmt.Errorf("%s: %w", s.Name, err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("%s: %s answered %s", s.Name, s.URL, resp.Status)
	}
	data, err := readAtMost(resp.Body, maxDownload)
	if err != nil {
		return nil, fmt.Errorf("%s: %w", s.Name, err)
	}
	if s.Gzip {
		zr, err := gzip.NewReader(bytes.NewReader(data))
		if err != nil {
			return nil, fmt.Errorf("%s: %w", s.Name, err)
		}
		if data, err = readAtMost(zr, maxData); err != nil {
			return nil, fmt.Errorf("%s: %w", s.Name, err)
		}
	}
	if got := sum(data); got != s.SHA256 {
		return nil, fmt.Errorf("%s: the data has sha256 %s, but sources.json pins %s", s.Name, got, s.SHA256)
	}
	if err := writeAtomic(cached, data); err != nil {
		return nil, err
	}
	return data, nil
}

func readAtMost(r io.Reader, limit int64) ([]byte, error) {
	data, err := io.ReadAll(io.LimitReader(r, limit+1))
	if err != nil {
		return nil, err
	}
	if int64(len(data)) > limit {
		return nil, fmt.Errorf("more than %d MiB", limit>>20)
	}
	return data, nil
}

func sum(data []byte) string {
	h := sha256.Sum256(data)
	return hex.EncodeToString(h[:])
}

// addrRange is the addresses from first to last, both included, of one
// family.
type addrRange struct{ first, last netip.Addr }

// ipv4Only keeps the IPv4 ranges. The iOS tunnel carries IPv4 alone: it
// refuses an IPv6 connection that no direct rule takes, and the app then
// tries the site's IPv4 address, which the country's list holds. With the
// IPv6 ranges of every country the file would be about 24 MB. A country
// with IPv6 addresses only keeps them (build).
func ipv4Only(in []addrRange) []addrRange {
	var out []addrRange
	for _, r := range in {
		if r.first.Is4() {
			out = append(out, r)
		}
	}
	return out
}

// countryRanges reads DB-IP's country CSV, "first,last,country" on each
// line, and returns each country's ranges by its code.
func countryRanges(csv []byte) (map[string][]addrRange, error) {
	out := map[string][]addrRange{}
	sc := bufio.NewScanner(bytes.NewReader(csv))
	n := 0
	for sc.Scan() {
		n++
		line := strings.TrimSpace(sc.Text())
		if line == "" {
			continue
		}
		f := strings.Split(line, ",")
		if len(f) != 3 {
			return nil, fmt.Errorf("line %d: %d fields, not 3", n, len(f))
		}
		first, err1 := netip.ParseAddr(f[0])
		last, err2 := netip.ParseAddr(f[1])
		if err1 != nil || err2 != nil || first.Is4() != last.Is4() || last.Less(first) {
			return nil, fmt.Errorf("line %d: not a range of addresses", n)
		}
		out[f[2]] = append(out[f[2]], addrRange{first.Unmap(), last.Unmap()})
	}
	if err := sc.Err(); err != nil {
		return nil, err
	}
	return out, nil
}

// readPrefixes reads one prefix per line; # starts a comment. A prefix
// with host bits set is refused, because it is most likely a typing error.
func readPrefixes(path string) ([]netip.Prefix, error) {
	lines, err := readLines(path)
	if err != nil {
		return nil, err
	}
	var out []netip.Prefix
	for _, l := range lines {
		p, err := netip.ParsePrefix(l.text)
		if err != nil {
			return nil, fmt.Errorf("%s:%d: %w", path, l.n, err)
		}
		if p != p.Masked() {
			return nil, fmt.Errorf("%s:%d: %s has host bits set", path, l.n, l.text)
		}
		out = append(out, p)
	}
	if len(out) == 0 {
		return nil, fmt.Errorf("%s: no prefixes", path)
	}
	return out, nil
}

// readNames reads one domain name per line, in lower-case ASCII.
func readNames(path string) ([]string, error) {
	lines, err := readLines(path)
	if err != nil {
		return nil, err
	}
	var out []string
	for _, l := range lines {
		for _, r := range l.text {
			if !(r >= 'a' && r <= 'z' || r >= '0' && r <= '9' || r == '-' || r == '.') {
				return nil, fmt.Errorf("%s:%d: %q is not a lower-case ASCII name", path, l.n, l.text)
			}
		}
		out = append(out, l.text)
	}
	return out, nil
}

type line struct {
	n    int
	text string
}

// readLines returns the lines of path that hold something, without
// comments and spaces.
func readLines(path string) ([]line, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var out []line
	for i, l := range strings.Split(string(data), "\n") {
		if c := strings.IndexByte(l, '#'); c >= 0 {
			l = l[:c]
		}
		if l = strings.TrimSpace(l); l != "" {
			out = append(out, line{i + 1, l})
		}
	}
	return out, nil
}

func prefixRanges(ps []netip.Prefix) []addrRange {
	out := make([]addrRange, 0, len(ps))
	for _, p := range ps {
		out = append(out, addrRange{p.Addr(), lastAddr(p)})
	}
	return out
}

// merge sorts ranges, IPv4 first, and joins those that overlap or touch.
func merge(in []addrRange) []addrRange {
	rs := append([]addrRange(nil), in...)
	sort.Slice(rs, func(i, j int) bool {
		if c := rs[i].first.Compare(rs[j].first); c != 0 {
			return c < 0
		}
		return rs[i].last.Less(rs[j].last)
	})
	var out []addrRange
	for _, r := range rs {
		if n := len(out); n > 0 {
			cur := &out[n-1]
			next := cur.last.Next() // invalid after the family's last address
			if cur.first.Is4() == r.first.Is4() && (!next.IsValid() || !next.Less(r.first)) {
				if cur.last.Less(r.last) {
					cur.last = r.last
				}
				continue
			}
		}
		out = append(out, r)
	}
	return out
}

// prefixes covers r with the fewest prefixes, in address order.
func prefixes(r addrRange) []netip.Prefix {
	var out []netip.Prefix
	first := r.first
	for {
		var p netip.Prefix
		for bits := 0; bits <= first.BitLen(); bits++ {
			c := netip.PrefixFrom(first, bits)
			if c.Masked().Addr() == first && !r.last.Less(lastAddr(c)) {
				p = c
				break
			}
		}
		out = append(out, p)
		end := lastAddr(p)
		if end == r.last {
			return out
		}
		first = end.Next()
	}
}

// lastAddr is the last address of p.
func lastAddr(p netip.Prefix) netip.Addr {
	b := p.Masked().Addr().AsSlice()
	for i := p.Bits(); i < len(b)*8; i++ {
		b[i/8] |= 0x80 >> (i % 8)
	}
	a, _ := netip.AddrFromSlice(b)
	return a
}

func cidrs(rs []addrRange) []*geodata.CIDR {
	var out []*geodata.CIDR
	for _, r := range rs {
		for _, p := range prefixes(r) {
			out = append(out, &geodata.CIDR{Ip: p.Addr().AsSlice(), Prefix: uint32(p.Bits())})
		}
	}
	return out
}

// pickSites takes the lists codes from a geosite file, adds the domain
// rules extra names for a list, and returns them in code order, each with
// its rules sorted and without repeats. Only the type, value and
// attributes of each rule are kept.
func pickSites(dat []byte, codes []string, extra map[string][]string) (*geodata.GeoSiteList, error) {
	var in geodata.GeoSiteList
	if err := proto.Unmarshal(dat, &in); err != nil {
		return nil, err
	}
	byCode := map[string]*geodata.GeoSite{}
	for _, e := range in.Entry {
		byCode[strings.ToUpper(e.Code)] = e
	}
	sorted := append([]string(nil), codes...)
	sort.Strings(sorted)
	out := &geodata.GeoSiteList{}
	for _, code := range sorted {
		e, ok := byCode[code]
		if !ok {
			return nil, fmt.Errorf("no list %s", code)
		}
		var domains []*geodata.Domain
		for _, d := range e.Domain {
			domains = append(domains, copyDomain(d))
		}
		for _, name := range extra[code] {
			domains = append(domains, &geodata.Domain{Type: geodata.Domain_Domain, Value: name})
		}
		out.Entry = append(out.Entry, &geodata.GeoSite{Code: code, Domain: dedupe(domains)})
	}
	return out, nil
}

func copyDomain(d *geodata.Domain) *geodata.Domain {
	out := &geodata.Domain{Type: d.Type, Value: d.Value}
	for _, a := range d.Attribute {
		c := &geodata.Domain_Attribute{Key: a.Key}
		switch v := a.TypedValue.(type) {
		case *geodata.Domain_Attribute_BoolValue:
			c.TypedValue = &geodata.Domain_Attribute_BoolValue{BoolValue: v.BoolValue}
		case *geodata.Domain_Attribute_IntValue:
			c.TypedValue = &geodata.Domain_Attribute_IntValue{IntValue: v.IntValue}
		}
		out.Attribute = append(out.Attribute, c)
	}
	return out
}

// dedupe sorts rules by type and value and keeps one of each, with the
// attributes of every copy, by key.
func dedupe(in []*geodata.Domain) []*geodata.Domain {
	sort.SliceStable(in, func(i, j int) bool {
		if in[i].Type != in[j].Type {
			return in[i].Type < in[j].Type
		}
		return in[i].Value < in[j].Value
	})
	var out []*geodata.Domain
	for _, d := range in {
		if n := len(out); n > 0 && out[n-1].Type == d.Type && out[n-1].Value == d.Value {
			out[n-1].Attribute = append(out[n-1].Attribute, d.Attribute...)
			continue
		}
		out = append(out, d)
	}
	for _, d := range out {
		sort.SliceStable(d.Attribute, func(i, j int) bool { return d.Attribute[i].Key < d.Attribute[j].Key })
		var attrs []*geodata.Domain_Attribute
		for _, a := range d.Attribute {
			if n := len(attrs); n == 0 || attrs[n-1].Key != a.Key {
				attrs = append(attrs, a)
			}
		}
		d.Attribute = attrs
	}
	return out
}

// recordLines are the lines of the record (ios/core/geo-sources.txt) for
// the built files, which ios/core/check_geo.sh reads.
func (b *built) recordLines() []string {
	return []string{
		fmt.Sprintf("%s  geo/%s  %s (geoip of each country); IANA special-purpose registries, private-ip.txt (geoip PRIVATE)  %s",
			sum(b.geoip), geoipFile, b.src.DBIP.Name, b.src.DBIP.Licence),
		fmt.Sprintf("%s  geo/%s  %s; Iran's top-level domains, iran-tld.txt  %s",
			sum(b.geosite), geositeFile, b.src.DLC.Name, b.src.DLC.Licence),
	}
}

// withRecord is the record file's text with its record lines replaced by
// b's: the comment lines stay as they are.
func (b *built) withRecord(old string) string {
	var out []string
	for _, l := range strings.Split(strings.TrimRight(old, "\n"), "\n") {
		if t := strings.TrimSpace(l); t == "" || strings.HasPrefix(t, "#") {
			out = append(out, l)
		}
	}
	for len(out) > 0 && strings.TrimSpace(out[len(out)-1]) == "" {
		out = out[:len(out)-1]
	}
	out = append(out, "")
	out = append(out, b.recordLines()...)
	return strings.Join(out, "\n") + "\n"
}

func write(b *built, dir, record string) error {
	old, err := os.ReadFile(record)
	if err != nil {
		return err
	}
	if err := writeAtomic(filepath.Join(dir, geoipFile), b.geoip); err != nil {
		return err
	}
	if err := writeAtomic(filepath.Join(dir, geositeFile), b.geosite); err != nil {
		return err
	}
	return writeAtomic(record, []byte(b.withRecord(string(old))))
}

// checkCommitted fails when the files in dir, or the record, are not what
// this build makes.
func checkCommitted(b *built, dir, record string) error {
	var wrong []string
	for name, want := range map[string][]byte{geoipFile: b.geoip, geositeFile: b.geosite} {
		got, err := os.ReadFile(filepath.Join(dir, name))
		if err != nil || !bytes.Equal(got, want) {
			wrong = append(wrong, name)
		}
	}
	old, err := os.ReadFile(record)
	if err != nil || string(old) != b.withRecord(string(old)) {
		wrong = append(wrong, filepath.Base(record))
	}
	if len(wrong) > 0 {
		sort.Strings(wrong)
		return fmt.Errorf("%s not what the pinned sources build; run go run ./cmd/geobuild", strings.Join(wrong, ", "))
	}
	fmt.Printf("geobuild: %s and %s are what the pinned sources build\n", geoipFile, geositeFile)
	return nil
}

func writeAtomic(path string, data []byte) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(filepath.Dir(path), ".geobuild-*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	if _, err := tmp.Write(data); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Chmod(0o644); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return os.Rename(tmp.Name(), path)
}
