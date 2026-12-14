package geopack

import (
	"bytes"
	"os"
	"path/filepath"
	"testing"

	"google.golang.org/protobuf/encoding/protowire"
	"google.golang.org/protobuf/proto"

	"github.com/xtls/xray-core/common/geodata"
)

func cidr(a, b, c, d byte, prefix uint32) *geodata.CIDR {
	return &geodata.CIDR{Ip: []byte{a, b, c, d}, Prefix: prefix}
}

// A router's data: geoip.dat with the private addresses and Iran's,
// geosite.dat, and every country packed.
func routerData(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	held, _ := proto.Marshal(&geodata.GeoIPList{Entry: []*geodata.GeoIP{
		{Code: "PRIVATE", Cidr: []*geodata.CIDR{cidr(10, 0, 0, 0, 8)}},
		{Code: "IR", Cidr: []*geodata.CIDR{cidr(192, 0, 2, 0, 24)}},
	}})
	sites, _ := proto.Marshal(&geodata.GeoSiteList{Entry: []*geodata.GeoSite{
		{Code: "PRIVATE", Domain: []*geodata.Domain{{Type: geodata.Domain_Full, Value: "localhost"}}},
	}})
	os.WriteFile(filepath.Join(dir, "geoip.dat"), held, 0o644)
	os.WriteFile(filepath.Join(dir, "geosite.dat"), sites, 0o644)
	big := make([]*geodata.CIDR, 5000)
	for i := range big {
		big[i] = cidr(100, byte(i>>8), byte(i), 0, 24)
	}
	err := Write(filepath.Join(dir, CountriesFile), &geodata.GeoIPList{Entry: []*geodata.GeoIP{
		{Code: "AD", Cidr: []*geodata.CIDR{cidr(203, 0, 113, 0, 26)}},
		{Code: "IR", Cidr: []*geodata.CIDR{cidr(192, 0, 2, 0, 24)}},
		{Code: "TR", Cidr: []*geodata.CIDR{cidr(198, 51, 100, 0, 24)}},
		{Code: "US", Cidr: big},
	}})
	if err != nil {
		t.Fatal(err)
	}
	return dir
}

func codesIn(t *testing.T, path string) map[string]int {
	t.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var list geodata.GeoIPList
	if err := proto.Unmarshal(data, &list); err != nil {
		t.Fatal(err)
	}
	out := map[string]int{}
	for _, e := range list.Entry {
		out[e.Code] = len(e.Cidr)
	}
	return out
}

// A country geoip.dat lacks is unpacked beside geoip.dat's own lists, and
// only that country: the core then reads one country's list, as it does
// for one geoip.dat holds.
func TestACountryTheFlashLacksIsUnpackedAlone(t *testing.T) {
	dir := routerData(t)
	out := filepath.Join(t.TempDir(), "geo")
	for _, c := range []struct {
		country string
		cidrs   int
	}{{"tr", 1}, {" TR ", 1}, {"us", 5000}, {"ad", 1}} {
		got, err := Unpack(dir, c.country, out)
		if err != nil || got != out {
			t.Fatalf("Unpack(%q) = %q, %v; want %q", c.country, got, err, out)
		}
		codes := codesIn(t, filepath.Join(out, "geoip.dat"))
		code := map[string]string{"tr": "TR", " TR ": "TR", "us": "US", "ad": "AD"}[c.country]
		if len(codes) != 3 || codes["PRIVATE"] != 1 || codes["IR"] != 1 || codes[code] != c.cidrs {
			t.Fatalf("Unpack(%q) wrote the lists %v", c.country, codes)
		}
		want, _ := os.ReadFile(filepath.Join(dir, "geosite.dat"))
		if sites, _ := os.ReadFile(filepath.Join(out, "geosite.dat")); !bytes.Equal(sites, want) {
			t.Fatalf("Unpack(%q) did not copy geosite.dat", c.country)
		}
	}
}

// No country, or one geoip.dat holds, needs nothing unpacked, and what an
// earlier pick unpacked is taken out of memory.
func TestNoUnpackingForACountryTheFlashHolds(t *testing.T) {
	dir := routerData(t)
	out := filepath.Join(t.TempDir(), "geo")
	for _, country := range []string{"", "ir", "IR"} {
		if _, err := Unpack(dir, "tr", out); err != nil {
			t.Fatal(err)
		}
		got, err := Unpack(dir, country, out)
		if err != nil || got != dir {
			t.Fatalf("Unpack(%q) = %q, %v; want %q", country, got, err, dir)
		}
		if _, err := os.Stat(out); !os.IsNotExist(err) {
			t.Fatalf("Unpack(%q) left %s: %v", country, out, err)
		}
	}
}

// A code with no list, or data without the packed file (an older package),
// leaves the data as it is, and says why.
func TestACountryWithNoListLeavesTheDataAsItIs(t *testing.T) {
	dir := routerData(t)
	out := filepath.Join(t.TempDir(), "geo")
	if got, err := Unpack(dir, "zz", out); err == nil || got != dir {
		t.Fatalf("Unpack(zz) = %q, %v; want %q and an error", got, err, dir)
	}
	os.Remove(filepath.Join(dir, CountriesFile))
	if got, err := Unpack(dir, "tr", out); err == nil || got != dir {
		t.Fatalf("without %s: Unpack(tr) = %q, %v; want %q and an error", CountriesFile, got, err, dir)
	}
	if _, err := os.Stat(out); !os.IsNotExist(err) {
		t.Fatalf("a failed unpack wrote %s", out)
	}
}

// A list whose code comes after its addresses is found too: Peek reads
// only the start of each entry, and the code is not always there.
func TestAnEntryWithItsCodeLastIsFound(t *testing.T) {
	dir := routerData(t)
	ranges, _ := proto.Marshal(&geodata.GeoIP{Cidr: []*geodata.CIDR{cidr(198, 51, 100, 0, 24)}})
	entry := protowire.AppendString(protowire.AppendTag(ranges, 1, protowire.BytesType), "TR")
	list := protowire.AppendBytes(protowire.AppendTag(nil, 1, protowire.BytesType), entry)
	var back geodata.GeoIPList
	if err := proto.Unmarshal(list, &back); err != nil || back.Entry[0].Code != "TR" {
		t.Fatalf("the hand-made list does not read back: %v", err)
	}
	// Write would put the code first again, so the hand-made bytes are
	// packed as they are.
	path := filepath.Join(dir, CountriesFile)
	f, _ := os.Create(path)
	if err := writeGzip(f, list); err != nil {
		t.Fatal(err)
	}
	got, err := find(path, "tr")
	if err != nil || !bytes.Equal(got, entry) {
		t.Fatalf("find(tr) = %x, %v; want %x", got, err, entry)
	}
}

// The same lists give the same bytes, so a build is the same on any
// machine.
func TestWriteGivesTheSameBytes(t *testing.T) {
	dir := t.TempDir()
	list := &geodata.GeoIPList{Entry: []*geodata.GeoIP{{Code: "TR", Cidr: []*geodata.CIDR{cidr(198, 51, 100, 0, 24)}}}}
	a, b := filepath.Join(dir, "a"), filepath.Join(dir, "b")
	if err := Write(a, list); err != nil {
		t.Fatal(err)
	}
	if err := Write(b, list); err != nil {
		t.Fatal(err)
	}
	x, _ := os.ReadFile(a)
	y, _ := os.ReadFile(b)
	if !bytes.Equal(x, y) {
		t.Fatal("two writes of the same lists differ")
	}
}
