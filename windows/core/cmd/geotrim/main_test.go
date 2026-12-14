package main

import (
	"context"
	"encoding/json"
	"net/netip"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"

	"github.com/xtls/xray-core/core"
	_ "github.com/xtls/xray-core/main/distro/all"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// The router ships only the trimmed files, so the configuration it runs
// must start on them: a list a rule names and the files lack makes the core
// refuse every connect.
func TestTheTunnelsRulesLoadFromTheTrimmedData(t *testing.T) {
	full, _ := filepath.Abs("../../.assets")
	if _, err := os.Stat(filepath.Join(full, "geosite.dat")); err != nil {
		t.Skip("run windows/core/stage.sh first")
	}
	out := t.TempDir()
	domains := filepath.Join(out, "ir.json")
	if err := run(full, out, codes(defaultIPs), codes(defaultSites), domains, "CATEGORY-IR"); err != nil {
		t.Fatal(err)
	}
	for _, f := range []string{"geoip.dat", "geosite.dat"} {
		info, err := os.Stat(filepath.Join(out, f))
		if err != nil || info.Size() > 1<<20 {
			t.Fatalf("%s: %v, %d bytes", f, err, info.Size())
		}
	}
	var list struct {
		Suffix []string `json:"suffix"`
	}
	data, _ := os.ReadFile(domains)
	if err := json.Unmarshal(data, &list); err != nil || len(list.Suffix) < 50 {
		t.Fatalf("the domain list has %d names: %v", len(list.Suffix), err)
	}

	t.Setenv("XRAY_LOCATION_ASSET", out)
	// With the setting to block adult content off, and on, and with each
	// country a router can send around its tunnel.
	for _, country := range append([]string{""}, routerCountries...) {
		for _, blockAdult := range []bool{false, true} {
			built, err := config.BuildWith(context.Background(), config.Request{
				Link:          "vless://11111111-2222-3333-4444-555555555555@192.0.2.10:443?type=tcp&security=none#t",
				BlockAdult:    blockAdult,
				DirectCountry: country,
			}, func(context.Context, string) ([]netip.Addr, error) { return nil, nil }, config.RouterAdapter)
			if err != nil {
				t.Fatal(err)
			}
			raw, _ := json.Marshal(built.Config)
			if country != "" && !strings.Contains(string(raw), "geoip:"+country) {
				t.Fatalf("%s: the rules do not name its addresses", country)
			}
			inst, err := core.StartInstance("json", raw)
			if err != nil {
				t.Fatalf("country %q, blockAdult %v: the core refused the router's rules on the trimmed data: %v", country, blockAdult, err)
			}
			_ = inst.Close()
		}
	}
}

// The list the setting to block adult content names is in the routing data
// every client ships, and is the real one: it holds sites by name.
func TestTheAdultListHoldsSites(t *testing.T) {
	full, _ := filepath.Abs("../../.assets")
	if _, err := os.Stat(filepath.Join(full, "geosite.dat")); err != nil {
		t.Skip("run windows/core/stage.sh first")
	}
	code := strings.ToUpper(strings.TrimPrefix(config.AdultSites, "geosite:"))
	if !codes(defaultSites)[code] {
		t.Fatalf("geotrim does not keep %s, which a rule names", code)
	}
	out := filepath.Join(t.TempDir(), "adult.json")
	if err := run(full, "", nil, nil, out, code); err != nil {
		t.Fatal(err)
	}
	var list struct {
		Suffix []string `json:"suffix"`
	}
	data, _ := os.ReadFile(out)
	if err := json.Unmarshal(data, &list); err != nil || len(list.Suffix) < 1000 {
		t.Fatalf("the list has %d names: %v", len(list.Suffix), err)
	}
	for _, site := range []string{"pornhub.com", "xvideos.com", "xnxx.com"} {
		if i := sort.SearchStrings(list.Suffix, site); i == len(list.Suffix) || list.Suffix[i] != site {
			t.Errorf("%s is not on the list", site)
		}
	}
}

func TestAListTheRulesNeedCannotBeLeftOut(t *testing.T) {
	full, _ := filepath.Abs("../../.assets")
	if _, err := os.Stat(filepath.Join(full, "geosite.dat")); err != nil {
		t.Skip("run windows/core/stage.sh first")
	}
	if err := run(full, t.TempDir(), codes("PRIVATE,NO-SUCH-LIST"), codes("PRIVATE"), "", ""); err == nil {
		t.Fatal("a missing list was not refused")
	}
}
