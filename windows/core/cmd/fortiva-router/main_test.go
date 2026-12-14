package main

import (
	"os"
	"path/filepath"
	"reflect"
	"runtime"
	"strings"
	"testing"

	"google.golang.org/protobuf/proto"

	"github.com/xtls/xray-core/common/geodata"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/geopack"
)

// A country whose lists the router's routing data holds is taken; one whose
// lists it lacks, or no country at all, is off, so the core is never given
// a list it would refuse.
func TestTheRouterTakesOnlyACountryItsDataHolds(t *testing.T) {
	dir := t.TempDir()
	ips, _ := proto.Marshal(&geodata.GeoIPList{Entry: []*geodata.GeoIP{
		{Code: "PRIVATE", Cidr: []*geodata.CIDR{{Ip: []byte{10, 0, 0, 0}, Prefix: 8}}},
		{Code: "IR", Cidr: []*geodata.CIDR{{Ip: []byte{192, 0, 2, 0}, Prefix: 24}}},
		{Code: "TR", Cidr: []*geodata.CIDR{{Ip: []byte{198, 51, 100, 0}, Prefix: 24}}},
	}})
	sites, _ := proto.Marshal(&geodata.GeoSiteList{Entry: []*geodata.GeoSite{
		{Code: "PRIVATE", Domain: []*geodata.Domain{{Type: geodata.Domain_Full, Value: "localhost"}}},
		{Code: "CATEGORY-IR", Domain: []*geodata.Domain{{Type: geodata.Domain_Domain, Value: "example.ir"}}},
	}})
	os.WriteFile(filepath.Join(dir, "geoip.dat"), ips, 0o644)
	os.WriteFile(filepath.Join(dir, "geosite.dat"), sites, 0o644)
	t.Setenv("XRAY_LOCATION_ASSET", dir)

	for code, want := range map[string]string{
		"":     "",
		"ir":   "ir",
		" IR ": "ir",
		"tr":   "tr", // addresses and its top-level domain only
		"ru":   "",   // its lists are not in the data
		"de":   "",
		"zz":   "",
	} {
		got, err := heldDirectCountry(code)
		if got != want || (want == "" && code != "" && err == nil) {
			t.Errorf("heldDirectCountry(%q) = %q, %v; want %q", code, got, err, want)
		}
	}
}

// A country the flash's geoip.dat lacks is unpacked into memory from the
// packed file of every country, and the core reads the data from there; a
// country geoip.dat holds is read from the flash, and what an earlier pick
// unpacked is gone.
func TestACountryTheFlashLacksIsUnpacked(t *testing.T) {
	dir := t.TempDir()
	ips, _ := proto.Marshal(&geodata.GeoIPList{Entry: []*geodata.GeoIP{
		{Code: "PRIVATE", Cidr: []*geodata.CIDR{{Ip: []byte{10, 0, 0, 0}, Prefix: 8}}},
		{Code: "IR", Cidr: []*geodata.CIDR{{Ip: []byte{192, 0, 2, 0}, Prefix: 24}}},
	}})
	sites, _ := proto.Marshal(&geodata.GeoSiteList{Entry: []*geodata.GeoSite{
		{Code: "PRIVATE", Domain: []*geodata.Domain{{Type: geodata.Domain_Full, Value: "localhost"}}},
		{Code: "CATEGORY-IR", Domain: []*geodata.Domain{{Type: geodata.Domain_Domain, Value: "example.ir"}}},
	}})
	os.WriteFile(filepath.Join(dir, "geoip.dat"), ips, 0o644)
	os.WriteFile(filepath.Join(dir, "geosite.dat"), sites, 0o644)
	err := geopack.Write(filepath.Join(dir, geopack.CountriesFile), &geodata.GeoIPList{Entry: []*geodata.GeoIP{
		{Code: "DE", Cidr: []*geodata.CIDR{{Ip: []byte{203, 0, 113, 0}, Prefix: 24}}},
		{Code: "IR", Cidr: []*geodata.CIDR{{Ip: []byte{192, 0, 2, 0}, Prefix: 24}}},
		{Code: "TR", Cidr: []*geodata.CIDR{{Ip: []byte{198, 51, 100, 0}, Prefix: 24}}},
	}})
	if err != nil {
		t.Fatal(err)
	}
	unpackDir = filepath.Join(t.TempDir(), "geo")
	t.Cleanup(func() { unpackDir = filepath.Join(os.TempDir(), "fortiva", "geo") })

	for _, c := range []struct{ code, want, reads string }{
		{"de", "de", unpackDir},
		{"TR", "tr", unpackDir},
		{"ir", "ir", dir},
		{"", "", dir},
		{"zz", "", dir},
	} {
		t.Setenv("XRAY_LOCATION_ASSET", dir)
		got, err := directCountryOf(c.code)
		if got != c.want || (c.want == "" && c.code != "" && err == nil) {
			t.Fatalf("directCountryOf(%q) = %q, %v; want %q", c.code, got, err, c.want)
		}
		if reads := os.Getenv("XRAY_LOCATION_ASSET"); reads != c.reads {
			t.Fatalf("directCountryOf(%q): the core reads %s, want %s", c.code, reads, c.reads)
		}
		if _, err := os.Stat(unpackDir); (c.reads == unpackDir) != (err == nil) {
			t.Fatalf("directCountryOf(%q): %s is there: %v", c.code, unpackDir, err == nil)
		}
	}

	// An older package has no packed file: only geoip.dat's countries.
	os.Remove(filepath.Join(dir, geopack.CountriesFile))
	t.Setenv("XRAY_LOCATION_ASSET", dir)
	if got, err := directCountryOf("de"); got != "" || err == nil {
		t.Fatalf("without %s: directCountryOf(de) = %q, %v", geopack.CountriesFile, got, err)
	}
}

func TestBlockingAdultContentChangesOnlyTheDefaultResolver(t *testing.T) {
	for _, c := range []struct {
		dns   string
		block bool
		want  []string
	}{
		{"1.1.1.1", false, []string{"1.1.1.1"}},
		{"1.1.1.1", true, []string{"1.1.1.3"}},
		{"", true, []string{"1.1.1.3"}},
		{"9.9.9.9, 1.1.1.1", true, []string{"9.9.9.9", "1.1.1.1"}},
		{"9.9.9.9, 1.1.1.1", false, []string{"9.9.9.9", "1.1.1.1"}},
	} {
		if got := routerDNS(c.dns, c.block); !reflect.DeepEqual(got, c.want) {
			t.Errorf("routerDNS(%q, %v) = %v, want %v", c.dns, c.block, got, c.want)
		}
	}
}

// The hook points the network's lookups (dnsmasq) at the resolvers it is
// told, which must be the ones the tunnel carries.
func TestTheHookIsToldTheResolvers(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("the hook is a shell script")
	}
	dir := t.TempDir()
	script, out := filepath.Join(dir, "hook.sh"), filepath.Join(dir, "out")
	if err := os.WriteFile(script, []byte("#!/bin/sh\necho \"$1 $FORTIVA_DNS\" >> "+out+"\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	hook := runHook(script, true, []string{"1.1.1.3", "9.9.9.9"}, engine.NewLogSink(nil, false))
	hook("up")
	hook("down")
	got, _ := os.ReadFile(out)
	if want := "up 1.1.1.3,9.9.9.9\ndown 1.1.1.3,9.9.9.9\n"; string(got) != want {
		t.Errorf("the hook got %q, want %q", strings.TrimSpace(string(got)), want)
	}
}
