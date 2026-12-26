package main

import (
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"runtime/debug"
	"strconv"
	"strings"
	"testing"

	"google.golang.org/protobuf/proto"

	"github.com/xtls/xray-core/common/geodata"
	"github.com/xtls/xray-core/core"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

// How much memory the routing data costs the core, with the iOS
// configuration and the extension's memory settings (memory limit 30 MiB,
// GC 10 %, ios/core/README.md). Each case runs in a process of its own,
// because Xray keeps the lists it has read in process-wide caches. Each
// reads the Go heap in use and, on a Mac, phys_footprint with
// footprint(1), after a collection, before and after the core starts.
//
// The first case starts the same configuration with every geoip: and
// geosite: list taken out of the rules, so the difference to it is what
// the lists cost. With windows/core/.assets staged, the GPL files of the
// other builds are measured too, whole and cut by geotrim, for comparison.
//
// On iOS, Xray matches sites with a smaller, slower matcher than on a Mac
// (common/geodata, newDomainMatcherFactory), so a Mac reads the sites'
// cost high. A phone decides.
//
//	go test -modfile=../../ios/core/.src/go.ios.mod -tags fortiva_nogpl,http2legacy ./cmd/geobuild -run Memory -v

// memCase is one measurement, handed to the child process.
type memCase struct {
	Name  string `json:"name"`
	Dir   string `json:"dir"`
	Adult bool   `json:"adult"`
	// Strip takes every geoip: and geosite: list out of the rules.
	Strip bool `json:"strip"`
	// Country is the one the setting "a country's sites without the VPN"
	// picks, or "".
	Country string `json:"country,omitempty"`
}

// memReading is what the child process prints.
type memReading struct {
	HeapBefore, HeapAfter uint64
	FootBefore, FootAfter int64
}

const memEnv = "FORTIVA_GEOBUILD_MEMORY_CASE"

// The most the committed lists may add to the Go heap, with the setting
// to block adult content on. The design's budget for the Go runtime, one
// Xray instance and the trimmed routing data together is 4 MiB
// (tunnel-parity-design.md, section 2.19).
const maxListHeap = 4 << 20

// The most one country's lists may add to the Go heap, with the setting
// "a country's sites without the VPN" (config/direct.go). The extension
// peaks at about 33 MiB of its 50 MiB with 200 connections open
// (engine/footprint_darwin_test.go).
const maxCountryHeap = 6 << 20

func TestRoutingDataMemory(t *testing.T) {
	if testing.Short() {
		t.Skip("starts the core in several processes")
	}
	ours, _ := filepath.Abs(geoDir)
	cases := []memCase{
		{Name: "no lists in the rules", Dir: ours, Adult: true, Strip: true},
		{Name: "iOS lists", Dir: ours},
		{Name: "iOS lists, block adult", Dir: ours, Adult: true},
		{Name: "iOS lists, Iran's sites direct", Dir: ours, Country: "ir"},
		{Name: "iOS lists, Russia's sites direct", Dir: ours, Country: "ru"},
		{Name: "iOS lists, the most ranges direct", Dir: ours, Country: "us"},
	}
	if full, _ := filepath.Abs("../../.assets"); fileExists(filepath.Join(full, geositeFile)) {
		trimmed := trimGPL(t, full)
		cases = append(cases,
			memCase{Name: "GPL lists cut by geotrim", Dir: trimmed},
			memCase{Name: "GPL lists cut by geotrim, block adult", Dir: trimmed, Adult: true},
			memCase{Name: "GPL files whole", Dir: full},
			memCase{Name: "GPL files whole, block adult", Dir: full, Adult: true},
		)
	} else {
		t.Log("windows/core/.assets is not staged: the GPL files are not measured")
	}

	readings := map[string]memReading{}
	t.Logf("%-40s %14s %14s", "case", "Go heap added", "footprint added")
	for _, c := range cases {
		raw, _ := json.Marshal(c)
		cmd := exec.Command(os.Args[0], "-test.run=^TestRoutingDataMemoryCore$", "-test.count=1", "-test.v")
		cmd.Env = append(os.Environ(), memEnv+"="+string(raw))
		out, err := cmd.CombinedOutput()
		if err != nil {
			t.Fatalf("%s: %v\n%s", c.Name, err, out)
		}
		m := regexp.MustCompile(`GEOMEM (\{.*\})`).FindSubmatch(out)
		if m == nil {
			t.Fatalf("%s: no reading\n%s", c.Name, out)
		}
		var r memReading
		if err := json.Unmarshal(m[1], &r); err != nil {
			t.Fatal(err)
		}
		readings[c.Name] = r
		foot := "n/a"
		if r.FootBefore > 0 {
			foot = mib(r.FootAfter-r.FootBefore) + " of " + mib(r.FootAfter)
		}
		t.Logf("%-40s %14s %14s", c.Name, mib(int64(r.HeapAfter)-int64(r.HeapBefore)), foot)
	}

	base := readings["no lists in the rules"]
	adult := readings["iOS lists, block adult"]
	added := int64(adult.HeapAfter) - int64(base.HeapAfter)
	t.Logf("the iOS lists add %s to the Go heap with block adult on, against no lists", mib(added))
	if added > maxListHeap {
		t.Fatalf("the iOS lists add %s to the Go heap; the budget is %s", mib(added), mib(maxListHeap))
	}
	// The United States has the most ranges of any country, so no country
	// the person can pick costs more.
	most := readings["iOS lists, the most ranges direct"]
	added = int64(most.HeapAfter) - int64(readings["iOS lists"].HeapAfter)
	t.Logf("the country with the most ranges adds %s to the Go heap", mib(added))
	if added > maxCountryHeap {
		t.Fatalf("the country with the most ranges adds %s to the Go heap; the budget is %s", mib(added), mib(maxCountryHeap))
	}
}

// TestRoutingDataMemoryCore is the child process of TestRoutingDataMemory.
func TestRoutingDataMemoryCore(t *testing.T) {
	raw := os.Getenv(memEnv)
	if raw == "" {
		t.Skip("TestRoutingDataMemory runs this in a process of its own")
	}
	var c memCase
	if err := json.Unmarshal([]byte(raw), &c); err != nil {
		t.Fatal(err)
	}
	// As the extension passes them to FortivaInit.
	debug.SetMemoryLimit(30 << 20)
	debug.SetGCPercent(10)
	t.Setenv("XRAY_LOCATION_ASSET", c.Dir)

	built := iosConfig(t, c.Adult, c.Country)
	if c.Strip {
		stripLists(built.Config.Routing)
	}
	data, err := json.Marshal(built.Config)
	if err != nil {
		t.Fatal(err)
	}
	var r memReading
	r.HeapBefore, r.FootBefore = memNow(t)
	inst, err := core.StartInstance("json", data)
	if err != nil {
		t.Fatal(err)
	}
	r.HeapAfter, r.FootAfter = memNow(t)
	out, _ := json.Marshal(r)
	fmt.Printf("GEOMEM %s\n", out)
	inst.Close()
}

// stripLists takes every geoip: and geosite: list out of the rules, and
// the rules left with nothing to match.
func stripLists(r *xray.Routing) {
	keep := func(list []string) []string {
		var out []string
		for _, s := range list {
			if !strings.HasPrefix(s, "geoip:") && !strings.HasPrefix(s, "geosite:") {
				out = append(out, s)
			}
		}
		return out
	}
	var rules []xray.Rule
	for _, rule := range r.Rules {
		had := len(rule.IP) + len(rule.Domain)
		rule.IP, rule.Domain = keep(rule.IP), keep(rule.Domain)
		if had > 0 && len(rule.IP)+len(rule.Domain) == 0 {
			continue
		}
		rules = append(rules, rule)
	}
	r.Rules = rules
}

// memNow is the Go heap in use and, on a Mac, this process's
// phys_footprint, after a collection.
func memNow(t *testing.T) (uint64, int64) {
	t.Helper()
	runtime.GC()
	debug.FreeOSMemory()
	var m runtime.MemStats
	runtime.ReadMemStats(&m)
	return m.HeapInuse, footprint(os.Getpid())
}

// footprint is pid's phys_footprint in bytes, or 0 where footprint(1)
// does not run.
func footprint(pid int) int64 {
	if runtime.GOOS != "darwin" {
		return 0
	}
	out, err := exec.Command("footprint", "-f", "bytes", "--noCategories", strconv.Itoa(pid)).CombinedOutput()
	if err != nil {
		return 0
	}
	m := regexp.MustCompile(`phys_footprint: (\d+) B`).FindSubmatch(out)
	if m == nil {
		return 0
	}
	n, _ := strconv.ParseInt(string(m[1]), 10, 64)
	return n
}

func mib(n int64) string {
	return fmt.Sprintf("%.2f MiB", float64(n)/(1<<20))
}

func fileExists(path string) bool {
	_, err := os.Stat(path)
	return err == nil
}

// trimGPL writes the lists the rules name from the GPL files in full, as
// cmd/geotrim does for the router, into a temporary folder. Measured only,
// never shipped.
func trimGPL(t *testing.T, full string) string {
	t.Helper()
	out := t.TempDir()
	var ips geodata.GeoIPList
	if err := loadProto(filepath.Join(full, geoipFile), &ips); err != nil {
		t.Fatal(err)
	}
	kept := &geodata.GeoIPList{}
	for _, code := range ipLists {
		if e := ipEntry(&ips, code); e != nil {
			kept.Entry = append(kept.Entry, e)
		}
	}
	data, _ := proto.Marshal(kept)
	os.WriteFile(filepath.Join(out, geoipFile), data, 0o644)
	dat, err := os.ReadFile(filepath.Join(full, geositeFile))
	if err != nil {
		t.Fatal(err)
	}
	sites, err := pickSites(dat, siteLists, nil)
	if err != nil {
		t.Fatal(err)
	}
	data, _ = proto.Marshal(sites)
	os.WriteFile(filepath.Join(out, geositeFile), data, 0o644)
	return out
}
