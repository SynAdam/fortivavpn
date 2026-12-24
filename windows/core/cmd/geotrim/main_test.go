package main

import (
	"context"
	"encoding/json"
	"net/netip"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"sync"
	"testing"

	"github.com/xtls/xray-core/core"
	_ "github.com/xtls/xray-core/main/distro/all"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/geopack"
)

// The router ships only the trimmed files, so the configuration it runs
// must start on them: a list a rule names and the files lack makes the core
// refuse every connect. Each country the apps offer starts on the data the
// router reads for it: geoip.dat, or the country unpacked beside it from
// the packed file (internal/geopack).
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
	for f, most := range map[string]int64{"geoip.dat": 1 << 20, "geosite.dat": 1 << 20, geopack.CountriesFile: 3 << 20} {
		info, err := os.Stat(filepath.Join(out, f))
		if err != nil {
			t.Fatal(err)
		}
		t.Logf("%s: %d bytes", f, info.Size())
		if info.Size() > most {
			t.Fatalf("%s: %d bytes, more than %d", f, info.Size(), most)
		}
	}
	var list struct {
		Suffix []string `json:"suffix"`
	}
	data, _ := os.ReadFile(domains)
	if err := json.Unmarshal(data, &list); err != nil || len(list.Suffix) < 50 {
		t.Fatalf("the domain list has %d names: %v", len(list.Suffix), err)
	}

	// With no country, with each country the apps offer, and with the
	// setting to block adult content off, and on with no country, with
	// one geoip.dat holds and with one unpacked.
	countries := append([]string{""}, config.DirectCountries()...)
	unpacked := unpackEach(t, out, countries)
	for i, country := range countries {
		dir, err := unpacked[i].dir, unpacked[i].err
		if err != nil {
			t.Fatalf("%s: %v", country, err)
		}
		if held := country == "" || country == "ir" || country == "ru"; held != (dir == out) {
			t.Fatalf("%s: read from %s", country, dir)
		}
		t.Setenv("XRAY_LOCATION_ASSET", dir)
		adult := []bool{false}
		if country == "" || country == "ir" || country == "tr" {
			adult = append(adult, true)
		}
		for _, blockAdult := range adult {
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
		if dir != out {
			_ = os.RemoveAll(dir)
		}
	}
}

// unpackResult is what geopack.Unpack returned for one country.
type unpackResult struct {
	dir string
	err error
}

// unpackEach runs geopack.Unpack on the data in dir for each country, into
// a folder of the country's own, several at once. Each call reads the
// packed file from its start up to the country, so one after another the
// calls for every country take most of the test's time, and more than ten
// minutes under -race on a busy computer. The cores still start one at a
// time, as XRAY_LOCATION_ASSET is one for the whole process.
func unpackEach(t *testing.T, dir string, countries []string) []unpackResult {
	t.Helper()
	root := t.TempDir()
	out := make([]unpackResult, len(countries))
	next := make(chan int)
	var wg sync.WaitGroup
	for range runtime.GOMAXPROCS(0) {
		wg.Go(func() {
			for i := range next {
				d, err := geopack.Unpack(dir, countries[i], filepath.Join(root, "geo-"+countries[i]))
				out[i] = unpackResult{d, err}
			}
		})
	}
	for i := range countries {
		next <- i
	}
	close(next)
	wg.Wait()
	return out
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
