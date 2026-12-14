package config

// The parity test: every input in testdata/parity_inputs.jsonl is built here
// the way the service builds a connect, and compared with what Android builds
// for the same input (testdata/android_golden, written by the JVM test
// ParityGoldensTest). Every difference must be in testdata/parity_gaps.json,
// either as an intentional platform difference or as a gap still to close,
// and every entry there must still match a difference. So the list can only
// shrink: closing a gap fails the test until its entry is removed, and a new
// difference fails it until someone decides which kind it is.
//
// The design is tunnel-parity-design.md (iOS readiness notes, 2026-11-30),
// section 3.1. testdata/README.md says how to read a failure.

import (
	"bufio"
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net/netip"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"testing"

	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf/serial"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

const (
	parityInputsFile = "testdata/parity_inputs.jsonl"
	parityGoldenDir  = "testdata/android_golden"
	parityGapsFile   = "testdata/parity_gaps.json"
)

// parityInput is one line of parity_inputs.jsonl. The optional fields have
// the names of the app's connect call (MainActivity on Android). DNS is the
// resolvers of the app's DNS screen, one comma-separated string as the app
// sends it, which Android does not read. An unknown field fails the test, so
// a new kind of input is not silently ignored here.
type parityInput struct {
	ID             string              `json:"id"`
	Covers         string              `json:"covers"`
	Link           string              `json:"link"`
	Alternates     []string            `json:"alternates"`
	Exits          []string            `json:"exits"`
	Penalties      []json.Number       `json:"penalties"`
	DoorOutbounds  []json.RawMessage   `json:"doorOutbounds"`
	BlockAdult     bool                `json:"block_adult"`
	DirectCountry  string              `json:"direct_country"`
	DNS            string              `json:"dns"`
	OwnDoors       []int               `json:"own_doors"`
	MoveBackEveryS *int                `json:"move_back_every_s"`
	Resolve        map[string][]string `json:"resolve"`
}

// androidGolden is one file of android_golden.
type androidGolden struct {
	ID            string          `json:"id"`
	Built         bool            `json:"built"`
	RefusedAt     string          `json:"refusedAt"`
	Grouped       bool            `json:"grouped"`
	DoorOutbounds bool            `json:"doorOutbounds"`
	MoveBack      json.RawMessage `json:"moveBack"`
	Config        json.RawMessage `json:"config"`
}

// parityGaps is parity_gaps.json.
type parityGaps struct {
	About []string `json:"about"`
	// Intentional differences stay: the design keeps them on purpose.
	Intentional []gapEntry `json:"intentional"`
	// Gaps are differences to close.
	Gaps []gapEntry `json:"gaps"`
	// Load lists inputs whose Go config the pinned core refuses to load.
	Load []loadEntry `json:"load"`
	// AndroidLoad lists inputs whose Android config the same core refuses
	// to load, so a reason that says so is checked.
	AndroidLoad []loadEntry `json:"androidLoad"`
}

// gapEntry covers every difference of input ID (or of every input, for
// "*") at Path or below it. A path segment "*" matches any one segment.
type gapEntry struct {
	ID       string `json:"id"`
	Path     string `json:"path"`
	Category string `json:"category"`
	Reason   string `json:"reason"`

	segments []string
	hits     int
}

type loadEntry struct {
	ID       string `json:"id"`
	Category string `json:"category"`
	Reason   string `json:"reason"`
}

// goResult is what the Go side does with one input.
type goResult struct {
	built *Built
	err   error
}

type parityData struct {
	inputs  []parityInput
	goldens map[string]androidGolden
	results map[string]goResult
	// iosLeftOut are the inputs the build leaves out (parity_nogpl_test.go).
	// No other test compares them.
	iosLeftOut []parityInput
}

var (
	parityOnce sync.Once
	parityRun  parityData
	parityErr  error
)

// loadParity reads the inputs and goldens and builds every input once, for
// all the parity tests.
func loadParity(t *testing.T) parityData {
	t.Helper()
	parityOnce.Do(func() {
		parityRun, parityErr = readParity()
	})
	if parityErr != nil {
		t.Fatal(parityErr)
	}
	return parityRun
}

func readParity() (parityData, error) {
	var d parityData
	f, err := os.Open(parityInputsFile)
	if err != nil {
		return d, err
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 0, 1<<20), 1<<20)
	seen := map[string]bool{}
	for n := 1; sc.Scan(); n++ {
		line := bytes.TrimSpace(sc.Bytes())
		if len(line) == 0 {
			continue
		}
		var in parityInput
		dec := json.NewDecoder(bytes.NewReader(line))
		dec.DisallowUnknownFields()
		dec.UseNumber()
		if err := dec.Decode(&in); err != nil {
			return d, fmt.Errorf("%s line %d: %v", parityInputsFile, n, err)
		}
		if in.ID == "" || seen[in.ID] {
			return d, fmt.Errorf("%s line %d: id %q is empty or repeated", parityInputsFile, n, in.ID)
		}
		seen[in.ID] = true
		d.inputs = append(d.inputs, in)
	}
	if err := sc.Err(); err != nil {
		return d, err
	}

	d.goldens = map[string]androidGolden{}
	files, err := filepath.Glob(filepath.Join(parityGoldenDir, "*.json"))
	if err != nil {
		return d, err
	}
	for _, name := range files {
		raw, err := os.ReadFile(name)
		if err != nil {
			return d, err
		}
		var g androidGolden
		if err := json.Unmarshal(raw, &g); err != nil {
			return d, fmt.Errorf("%s: %v", name, err)
		}
		if g.ID+".json" != filepath.Base(name) {
			return d, fmt.Errorf("%s holds id %q", name, g.ID)
		}
		if !seen[g.ID] {
			return d, fmt.Errorf("%s has no input", name)
		}
		d.goldens[g.ID] = g
	}
	for _, in := range d.inputs {
		if _, ok := d.goldens[in.ID]; !ok {
			return d, fmt.Errorf("input %s has no Android golden; write them with ParityGoldensTest (testdata/README.md)", in.ID)
		}
	}

	d.results = map[string]goResult{}
	var kept []parityInput
	for _, in := range d.inputs {
		if leftOutOfThisBuild(in) {
			d.iosLeftOut = append(d.iosLeftOut, in)
			continue
		}
		kept = append(kept, in)
		built, err := buildLikeTheService(in)
		d.results[in.ID] = goResult{built: built, err: err}
	}
	d.inputs = kept
	return d, nil
}

// connectParams is what the desktop app sends the service for this connect.
// lib/services/desktop_tunnel.dart passes link, alternates, exits,
// penalties, dns, blockAdult, direct_country (as directCountry),
// doorOutbounds, own_doors (as ownDoors) and move_back_every_s (as
// moveBackEverySec) on from the app's connect call.
// The app sends each door outbound as JSON text, "" for a door without one,
// and none at all when no door has one.
func connectParams(in parityInput) ([]byte, error) {
	params := map[string]any{"link": in.Link}
	if len(in.Alternates) > 0 {
		params["alternates"] = in.Alternates
	}
	if len(in.Exits) > 0 {
		params["exits"] = in.Exits
	}
	if len(in.Penalties) > 0 {
		params["penalties"] = in.Penalties
	}
	if dns := dnsList(in.DNS); len(dns) > 0 {
		params["dns"] = dns
	}
	if in.BlockAdult {
		params["blockAdult"] = true
	}
	if in.DirectCountry != "" {
		params["directCountry"] = in.DirectCountry
	}
	outbounds, err := doorOutboundTexts(in.DoorOutbounds)
	if err != nil {
		return nil, err
	}
	if slices.ContainsFunc(outbounds, func(s string) bool { return s != "" }) {
		params["doorOutbounds"] = outbounds
	}
	if len(in.OwnDoors) > 0 {
		params["ownDoors"] = in.OwnDoors
	}
	if in.MoveBackEveryS != nil {
		params["moveBackEverySec"] = *in.MoveBackEveryS
	}
	return json.Marshal(params)
}

// doorOutboundTexts is each door outbound of an input as the app sends it:
// an object as its JSON text, a string as it is.
func doorOutboundTexts(entries []json.RawMessage) ([]string, error) {
	var out []string
	for _, raw := range entries {
		var text string
		if err := json.Unmarshal(raw, &text); err == nil {
			out = append(out, text)
			continue
		}
		var compact bytes.Buffer
		if err := json.Compact(&compact, raw); err != nil {
			return nil, err
		}
		out = append(out, compact.String())
	}
	return out, nil
}

// dnsList splits the app's comma-separated resolvers into a list, leaving
// out empty parts, as the desktop bridge does (_dnsList in
// lib/services/desktop_tunnel.dart).
func dnsList(value string) []string {
	var out []string
	for _, part := range strings.Split(value, ",") {
		if part = strings.TrimSpace(part); part != "" {
			out = append(out, part)
		}
	}
	return out
}

// buildLikeTheService takes the steps a connect takes in the service, up to
// the configuration the tunnel runs: the call's parameters are read the way
// cmd/fortiva-core's handler reads them (unknown fields refused), the chosen
// link is checked as Engine.Connect checks it, and the configuration is built
// as Engine.run builds it, with the Windows adapter, the default. Only the
// first configuration is built: like the Android goldens, this leaves out the
// fall back to the chosen door alone when the core refuses a group.
func buildLikeTheService(in parityInput) (*Built, error) {
	params, err := connectParams(in)
	if err != nil {
		return nil, err
	}
	var req Request
	dec := json.NewDecoder(bytes.NewReader(params))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		return nil, fmt.Errorf("params: %w", err)
	}
	if _, err := Ping(req.Link); err != nil {
		return nil, err
	}
	resolve := func(_ context.Context, host string) ([]netip.Addr, error) {
		list, ok := in.Resolve[host]
		if !ok {
			return nil, errors.New("no such host")
		}
		var out []netip.Addr
		for _, a := range list {
			addr, err := netip.ParseAddr(a)
			if err != nil {
				return nil, err
			}
			out = append(out, addr)
		}
		return out, nil
	}
	return BuildWith(context.Background(), req, resolve, Adapter)
}

// running is the configuration the tunnel runs once it captures traffic:
// the built one with the TUN inbound added, as Engine.run adds it.
func running(b *Built) *xray.Config {
	c := *b.Config
	c.Inbounds = append(slices.Clone(c.Inbounds), b.Tun)
	return &c
}

func readGaps(t *testing.T) *parityGaps {
	t.Helper()
	raw, err := os.ReadFile(parityGapsFile)
	if err != nil {
		t.Fatal(err)
	}
	var gaps parityGaps
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&gaps); err != nil {
		t.Fatalf("%s: %v", parityGapsFile, err)
	}
	for _, list := range [][]gapEntry{gaps.Intentional, gaps.Gaps} {
		for i := range list {
			list[i].segments = splitPath(list[i].Path)
		}
	}
	return &gaps
}

// TestParityGapsFile checks the list itself: every entry names an input,
// says why in one line, and appears once.
func TestParityGapsFile(t *testing.T) {
	d := loadParity(t)
	gaps := readGaps(t)
	ids := map[string]bool{}
	for _, in := range d.inputs {
		ids[in.ID] = true
	}
	check := func(kind, id, path, category, reason string) {
		t.Helper()
		where := fmt.Sprintf("%s entry %s %s", kind, id, path)
		if id != "*" && !ids[id] {
			t.Errorf("%s: no input has this id", where)
		}
		if category == "" || strings.TrimSpace(reason) == "" || strings.Contains(reason, "\n") {
			t.Errorf("%s: needs a category and a one-line reason", where)
		}
	}
	seen := map[string]bool{}
	for kind, list := range map[string][]gapEntry{"intentional": gaps.Intentional, "gaps": gaps.Gaps} {
		for _, e := range list {
			check(kind, e.ID, e.Path, e.Category, e.Reason)
			if e.Path == "" {
				t.Errorf("%s entry %s: no path", kind, e.ID)
			}
			if kind == "gaps" && e.ID == "*" {
				t.Errorf("gap %s: a gap to close names its input; only intentional differences may use *", e.Path)
			}
			key := e.ID + " " + e.Path
			if seen[key] {
				t.Errorf("%s entry %s is listed twice", kind, key)
			}
			seen[key] = true
		}
	}
	for kind, list := range map[string][]loadEntry{"load": gaps.Load, "androidLoad": gaps.AndroidLoad} {
		loads := map[string]bool{}
		for _, e := range list {
			check(kind, e.ID, "", e.Category, e.Reason)
			if e.ID == "*" || loads[e.ID] {
				t.Errorf("%s entry %q: must name one input, once", kind, e.ID)
			}
			loads[e.ID] = true
		}
	}
}

// TestParityWithAndroid builds every input in Go and compares it with
// Android's golden for the same input.
func TestParityWithAndroid(t *testing.T) {
	d := loadParity(t)
	gaps := readGaps(t)

	var unlisted []parityDiff
	compared := 0
	for _, in := range d.inputs {
		if d.goldens[in.ID].Built && d.results[in.ID].err == nil {
			compared++
		}
		diffs, err := parityDiffs(d.goldens[in.ID], d.results[in.ID])
		if err != nil {
			t.Fatalf("%s: %v", in.ID, err)
		}
		for _, df := range diffs {
			df.ID = in.ID
			if e := matchGap(gaps.Intentional, df); e != nil {
				e.hits++
				continue
			}
			if e := matchGap(gaps.Gaps, df); e != nil {
				e.hits++
				continue
			}
			unlisted = append(unlisted, df)
		}
	}

	var stale []string
	for kind, list := range map[string][]gapEntry{"intentional": gaps.Intentional, "gap": gaps.Gaps} {
		for _, e := range list {
			if e.hits == 0 {
				stale = append(stale, fmt.Sprintf("  %s %s %s (%s)", kind, e.ID, e.Path, e.Reason))
			}
		}
	}
	sort.Strings(stale)
	if len(stale) > 0 {
		t.Errorf("%d entries of %s no longer match any difference. Remove them, so the list only shrinks:\n%s",
			len(stale), parityGapsFile, strings.Join(stale, "\n"))
	}
	if len(unlisted) > 0 {
		var b strings.Builder
		enc := json.NewEncoder(&b)
		enc.SetEscapeHTML(false)
		for _, df := range unlisted {
			b.WriteString("  ")
			_ = enc.Encode(map[string]any{"id": df.ID, "path": joinPath(df.Path), "android": df.Android, "go": df.Go})
		}
		t.Errorf("%d differences from Android are not in %s. Fix the Go side, or list each one with its reason "+
			"(\"(absent)\" means that side does not have the field):\n%s", len(unlisted), parityGapsFile, b.String())
	}

	// The size of the gap, for the log of a -v run.
	byCategory := map[string]int{}
	inputs := map[string]map[string]bool{}
	for _, e := range gaps.Gaps {
		byCategory[e.Category]++
		if inputs[e.Category] == nil {
			inputs[e.Category] = map[string]bool{}
		}
		inputs[e.Category][e.ID] = true
	}
	var cats []string
	for c := range byCategory {
		cats = append(cats, c)
	}
	sort.Strings(cats)
	for _, c := range cats {
		t.Logf("gap %-16s %3d entries, %3d inputs", c, byCategory[c], len(inputs[c]))
	}
	t.Logf("%d inputs, %d compared config by config", len(d.inputs), compared)
	t.Logf("%d intentional differences, %d gaps, %d configs the core refuses", len(gaps.Intentional), len(gaps.Gaps), len(gaps.Load))
	// No config compared would make every check above pass with nothing
	// checked.
	if compared == 0 {
		t.Error("no input was built on both sides, so no config was compared")
	}
}

// TestParityConfigsLoad loads every configuration the Go side builds into
// the pinned core: the core's own strict JSON reader, Build, and core.New,
// which makes every inbound, outbound and routing rule but opens nothing
// (the TUN device and the door group's probes start only with Start). An
// input the core refuses must be listed under "load" in parity_gaps.json,
// and a listed input must still be refused.
func TestParityConfigsLoad(t *testing.T) {
	d := loadParity(t)
	gaps := readGaps(t)
	listed := map[string]loadEntry{}
	for _, e := range gaps.Load {
		listed[e.ID] = e
	}
	loaded := 0
	for _, in := range d.inputs {
		r := d.results[in.ID]
		if r.err != nil {
			if _, ok := listed[in.ID]; ok {
				t.Errorf("%s: listed under load, but Go does not build it (%v)", in.ID, r.err)
			}
			continue
		}
		err := loadInCore(running(r.built))
		e, isListed := listed[in.ID]
		switch {
		case err != nil && !isListed:
			t.Errorf("%s: the core refuses the config Go builds: %v", in.ID, err)
		case err == nil && isListed:
			t.Errorf("%s: the core now loads it; remove it from load in %s (%s)", in.ID, parityGapsFile, e.Reason)
		case err == nil:
			loaded++
		}
	}
	t.Logf("%d configs loaded, %d refused as listed", loaded, len(gaps.Load))
}

// TestParityAndroidConfigsLoad loads every config Android built for the
// inputs into the same pinned core, reading it as the phone's core does,
// with unknown fields ignored. An Android config the core refuses must be
// listed under "androidLoad" in parity_gaps.json, and a listed one must still
// be refused. Several reasons in that file rest on the core refusing
// Android's config too; this keeps them true.
func TestParityAndroidConfigsLoad(t *testing.T) {
	d := loadParity(t)
	gaps := readGaps(t)
	listed := map[string]loadEntry{}
	for _, e := range gaps.AndroidLoad {
		listed[e.ID] = e
	}
	loaded := 0
	for _, in := range d.inputs {
		g := d.goldens[in.ID]
		e, isListed := listed[in.ID]
		if !g.Built {
			if isListed {
				t.Errorf("%s: listed under androidLoad, but Android builds no config", in.ID)
			}
			continue
		}
		err := loadAndroidInCore(g.Config)
		switch {
		case err != nil && !isListed:
			t.Errorf("%s: the core refuses Android's config: %v", in.ID, err)
		case err == nil && isListed:
			t.Errorf("%s: the core now loads Android's config; remove it from androidLoad in %s (%s)", in.ID, parityGapsFile, e.Reason)
		case err == nil:
			loaded++
		}
	}
	t.Logf("%d Android configs loaded, %d refused as listed", loaded, len(gaps.AndroidLoad))
}

// loadAndroidInCore loads a golden's config. Its local ports are
// placeholders, which get a number here, and its log is turned off, because
// the core would print it while it loads (the log differs on purpose).
func loadAndroidInCore(config json.RawMessage) error {
	raw := bytes.ReplaceAll(config, []byte(`"<local-port>"`), []byte("10808"))
	raw, err := wellFormedRealityKeys(raw)
	if err != nil {
		return err
	}
	var cfg map[string]any
	if err := json.Unmarshal(raw, &cfg); err != nil {
		return err
	}
	cfg["log"] = map[string]any{"loglevel": "none", "access": "none"}
	if raw, err = json.Marshal(cfg); err != nil {
		return err
	}
	parsed, err := serial.DecodeJSONConfig(bytes.NewReader(raw))
	if err != nil {
		return err
	}
	built, err := parsed.Build()
	if err != nil {
		return err
	}
	inst, err := core.New(built)
	if err != nil {
		return err
	}
	return inst.Close()
}

// TestParityNoticesEachComparedField changes one field of an Android golden
// at a time, for each field the design compares (tunnel-parity-design.md,
// section 3.1), and checks that the comparison then reports a difference that
// no entry of parity_gaps.json covers. Each input used here matches Go today
// with no entry of its own. This keeps the rewriting before the comparison,
// and the entries that cover every input, from hiding these fields.
func TestParityNoticesEachComparedField(t *testing.T) {
	d := loadParity(t)
	gaps := readGaps(t)
	unlisted := func(id string, g androidGolden) (int, error) {
		diffs, err := parityDiffs(g, d.results[id])
		if err != nil {
			return 0, err
		}
		n := 0
		for _, df := range diffs {
			df.ID = id
			if matchGap(gaps.Intentional, df) == nil && matchGap(gaps.Gaps, df) == nil {
				n++
			}
		}
		return n, nil
	}
	set := func(path string, v any) func(map[string]any) error {
		return func(cfg map[string]any) error { return setAt(cfg, path, v) }
	}
	const (
		reality = "tcp-reality.base"
		door    = "outbounds[0].settings.vnext[0]."
		rs      = "outbounds[0].streamSettings.realitySettings."
		group   = "outbounds[0].settings."
	)
	cases := []struct {
		field, id string
		edit      func(map[string]any) error
	}{
		{"address", reality, set(door+"address", "203.0.113.99")},
		{"port", reality, set(door+"port", 444)},
		{"id", reality, set(door+"users[0].id", "00000000-0000-4000-8000-000000000000")},
		{"flow", reality, set(door+"users[0].flow", "")},
		{"encryption", reality, set(door+"users[0].encryption", "made-up")},
		{"network", reality, set("outbounds[0].streamSettings.network", "ws")},
		{"security", reality, set("outbounds[0].streamSettings.security", "tls")},
		{"sni", reality, set(rs+"serverName", "www.example.org")},
		{"fp", reality, set(rs+"fingerprint", "firefox")},
		{"pbk", reality, set(rs+"publicKey", "bm90LXRoZS1zYW1lLWtleQ")},
		{"sid", reality, set(rs+"shortId", "cd34")},
		{"spx", reality, set(rs+"spiderX", "/other")},
		{"alpn", "ws-tls.alpn", set("outbounds[0].streamSettings.tlsSettings.alpn", []any{"h2", "http/1.1"})},
		{"path", "ws-tls.alpn", set("outbounds[0].streamSettings.wsSettings.path", "/other")},
		{"host", "ws-tls.alpn", set("outbounds[0].streamSettings.wsSettings.headers.Host", "other.example.net")},
		{"mode", "xhttp-reality.mode-packet-up", set("outbounds[0].streamSettings.xhttpSettings.mode", "stream-up")},
		{"extra", "xhttp-tls.extra", set("outbounds[0].streamSettings.xhttpSettings.extra.xPaddingBytes", "1-2")},
		{"serviceName", "grpc-tls.multi", set("outbounds[0].streamSettings.grpcSettings.serviceName", "other")},
		{"multiMode", "grpc-tls.multi", set("outbounds[0].streamSettings.grpcSettings.multiMode", false)},
		{"authority", "edge.grpc-authority", set("outbounds[0].streamSettings.grpcSettings.authority", "other.example.net")},
		{"header", "edge.tcp-http-header", set("outbounds[0].streamSettings.tcpSettings.header.request.headers.Host", []any{"c.example.net"})},
		{"ech", "ws-tls.ech", set("outbounds[0].streamSettings.tlsSettings.echConfigList", "other.example.net+udp://192.0.2.54")},
		{"cs", "ws-tls.ff", set("outbounds[0].streamSettings.tlsSettings.cipherSuites", "TLS_AES_128_GCM_SHA256")},
		{"fm", "ws-tls.ff", set("outbounds[0].streamSettings.finalmask.tcp[1].settings.maxSplit", "12")},
		{"split length", "ws-tls.split", set("outbounds[3].settings.fragment.length", "100-200")},
		{"split interval", "ws-tls.split", set("outbounds[3].settings.fragment.interval", "5-6")},
		{"split packets", "ws-tls.split", set("outbounds[3].settings.fragment.packets", "1-3")},
		{"split dropped", "ws-tls.split", set("outbounds[0].streamSettings.sockopt", map[string]any{})},
		{"group split", "group.first-split-decides", set("outbounds[3].settings.fragment.length", "1-5")},
		{"group helper split", "group.door-outbounds", set("outbounds[5].settings.fragment.length", "1-5")},
		{"members", "group.four-doors", set(group+"outbounds", []any{"proxy@0", "proxy@2", "proxy@1", "proxy@3"})},
		{"initial", "group.four-doors", set(group+"initial", "proxy@1")},
		{"exits", "group.four-doors", set(group+"exits.proxy@3", "13")},
		{"penalties", "group.four-doors", set(group+"penalties.proxy@1", 1600)},
		{"dwell", "group.four-doors", set(group+"minDwell", "5m")},
		{"probe URL", "group.four-doors", set(group+"probeURL", "https://www.example.com/generate_204")},
		{"fallback probe URL", "group.four-doors", set(group+"fallbackProbeURL", "https://www.example.org/generate_204")},
		// Swaps two rules both sides have: the lookups to the doors (0) and
		// the QUIC refusal (2). The direct rules are grouped differently on
		// each side, so a swap among them would be covered by their entries.
		{"rule order", reality, func(cfg map[string]any) error {
			rules, _ := cfg["routing"].(map[string]any)["rules"].([]any)
			if len(rules) < 3 {
				return errors.New("fewer than 3 rules")
			}
			rules[0], rules[2] = rules[2], rules[0]
			return nil
		}},
		{"rule", reality, set("routing.rules[4].domain", []any{"domain:ir"})},
		{"routing domainStrategy", reality, set("routing.domainStrategy", "IPIfNonMatch")},
		{"resolver", reality, set("dns.servers[0]", "1.0.0.1")},
		{"sniffing", reality, set("inbounds[0].sniffing.routeOnly", false)},
		{"sniffed protocols", reality, set("inbounds[0].sniffing.destOverride", []any{"http"})},
		{"block response", reality, set("outbounds[2].settings.response.type", "none")},
		{"own-door penalty", "group.own-doors-vless-first", set(group+"penalties.proxy@0", 1500)},
		{"door outbound", "one.door-outbound", set("outbounds[0].streamSettings.wsSettings.heartbeatPeriod", 60)},
		{"door outbound splitter", "one.door-outbound", set("outbounds[3].settings.fragment.length", "1-5")},
	}
	for _, c := range cases {
		t.Run(c.field, func(t *testing.T) {
			g, ok := d.goldens[c.id]
			if !ok || !g.Built || d.results[c.id].err != nil {
				t.Fatalf("%s: use an input that both sides build", c.id)
			}
			if n, err := unlisted(c.id, g); err != nil || n != 0 {
				t.Fatalf("%s: %d differences not listed before the change (%v)", c.id, n, err)
			}
			tree, err := decodeTree(g.Config)
			if err != nil {
				t.Fatal(err)
			}
			cfg, _ := tree.(map[string]any)
			if err := c.edit(cfg); err != nil {
				t.Fatalf("%s: %v", c.id, err)
			}
			changed := g
			if changed.Config, err = json.Marshal(cfg); err != nil {
				t.Fatal(err)
			}
			n, err := unlisted(c.id, changed)
			if err != nil {
				t.Fatal(err)
			}
			if n == 0 {
				t.Errorf("a change to %s in the golden of %s goes unnoticed", c.field, c.id)
			}
		})
	}

	// What the golden says beside its config: the move back and whether a
	// door is dialled with the backend's outbound.
	beside := []struct {
		field, id string
		edit      func(*androidGolden)
	}{
		{"move-back interval", "group.own-doors-vless-first", func(g *androidGolden) {
			g.MoveBack = json.RawMessage(`{"own":[1,2],"everyS":60}`)
		}},
		{"move-back doors", "group.own-doors-vless-first", func(g *androidGolden) {
			g.MoveBack = json.RawMessage(`{"own":[2],"everyS":120}`)
		}},
		{"door outbounds used", "one.door-outbound", func(g *androidGolden) { g.DoorOutbounds = false }},
	}
	for _, c := range beside {
		t.Run(c.field, func(t *testing.T) {
			g := d.goldens[c.id]
			if n, err := unlisted(c.id, g); err != nil || n != 0 {
				t.Fatalf("%s: %d differences not listed before the change (%v)", c.id, n, err)
			}
			c.edit(&g)
			if n, err := unlisted(c.id, g); err != nil || n == 0 {
				t.Errorf("a change to %s in the golden of %s goes unnoticed (%v)", c.field, c.id, err)
			}
		})
	}
}

// setAt sets the value at path in a config decoded by decodeTree. A segment
// in brackets is a list index; every segment but the last must exist.
func setAt(tree any, path string, v any) error {
	segs := splitPath(path)
	cur := tree
	for i, s := range segs {
		last := i == len(segs)-1
		if strings.HasPrefix(s, "[") {
			list, _ := cur.([]any)
			n, err := strconv.Atoi(strings.Trim(s, "[]"))
			if err != nil || n < 0 || n >= len(list) {
				return fmt.Errorf("%s: no %s", path, s)
			}
			if last {
				list[n] = v
				return nil
			}
			cur = list[n]
			continue
		}
		m, ok := cur.(map[string]any)
		if !ok {
			return fmt.Errorf("%s: %s is not in an object", path, s)
		}
		if last {
			m[s] = v
			return nil
		}
		if cur, ok = m[s]; !ok {
			return fmt.Errorf("%s: no %s", path, s)
		}
	}
	return nil
}

// madeUpRealityKey is a well-formed REALITY public key (32 bytes) that
// belongs to no server.
var madeUpRealityKey = base64.RawURLEncoding.EncodeToString([]byte("fortiva-parity-test-key-32-bytes"))

func loadInCore(c *xray.Config) error {
	raw, err := json.Marshal(c)
	if err != nil {
		return err
	}
	if raw, err = wellFormedRealityKeys(raw); err != nil {
		return err
	}
	parsed, err := serial.DecodeJSONConfigStrict(bytes.NewReader(raw))
	if err != nil {
		return err
	}
	built, err := parsed.Build()
	if err != nil {
		return err
	}
	inst, err := core.New(built)
	if err != nil {
		return err
	}
	return inst.Close()
}

// wellFormedRealityKeys puts madeUpRealityKey in place of every REALITY
// public key that is not 32 bytes. The backend's door links, and so the
// inputs, carry keys that only look like one ("longpublickeyfortests..."
// and a user id), which the core refuses. The parity test compares the key
// each side writes; this check is about everything else in the config. A
// config with no key at all keeps it that way: that is a fault of the
// config, which the core should report.
func wellFormedRealityKeys(raw []byte) ([]byte, error) {
	var cfg map[string]any
	if err := json.Unmarshal(raw, &cfg); err != nil {
		return nil, err
	}
	outs, _ := cfg["outbounds"].([]any)
	for _, o := range outs {
		m, _ := o.(map[string]any)
		ss, _ := m["streamSettings"].(map[string]any)
		rs, _ := ss["realitySettings"].(map[string]any)
		if rs == nil {
			continue
		}
		key, _ := rs["publicKey"].(string)
		if key == "" {
			continue
		}
		if b, err := base64.RawURLEncoding.DecodeString(key); err != nil || len(b) != 32 {
			rs["publicKey"] = madeUpRealityKey
		}
	}
	return json.Marshal(cfg)
}

// --- comparing ---------------------------------------------------------------

// parityDiff is one difference: the value each side has at Path, or
// absentValue where that side does not have the field.
type parityDiff struct {
	ID      string
	Path    []string
	Android any
	Go      any
}

// absentValue stands for a field one side does not have.
const absentValue = "(absent)"

type absent struct{}

func parityDiffs(g androidGolden, r goResult) ([]parityDiff, error) {
	goBuilt := r.err == nil
	if g.Built != goBuilt {
		return []parityDiff{{Path: []string{"built"}, Android: g.Built, Go: goBuilt}}, nil
	}
	if !g.Built {
		return nil, nil
	}

	android := map[string]any{"grouped": g.Grouped, "doorOutbounds": g.DoorOutbounds}
	if len(g.MoveBack) > 0 {
		v, err := decodeTree(g.MoveBack)
		if err != nil {
			return nil, err
		}
		android["moveBack"] = v
	}
	cfg, err := decodeTree(g.Config)
	if err != nil {
		return nil, err
	}
	android["config"] = cfg

	raw, err := json.Marshal(running(r.built))
	if err != nil {
		return nil, err
	}
	goCfg, err := decodeTree(raw)
	if err != nil {
		return nil, err
	}
	gov := map[string]any{"grouped": len(r.built.Doors) > 1, "doorOutbounds": r.built.DoorOutbounds, "config": goCfg}
	if r.built.MoveBack != nil {
		raw, err := json.Marshal(r.built.MoveBack)
		if err != nil {
			return nil, err
		}
		if gov["moveBack"], err = decodeTree(raw); err != nil {
			return nil, err
		}
	}

	// The resolvers the tunnel asks, which each side keeps in its own place:
	// Android in its dns section, Go in the TUN inbound it hands to the
	// system. The dns section itself is an intentional difference.
	android["resolvers"] = androidResolvers(cfg)
	gov["resolvers"] = tunResolvers(goCfg)

	var diffs []parityDiff
	aRules := takeRules(android)
	gRules := takeRules(gov)
	normaliseView(android)
	normaliseView(gov)
	diffTree(nil, android, gov, &diffs)
	diffs = append(diffs, diffRules(aRules, gRules)...)
	return diffs, nil
}

// androidResolvers lists the addresses in an Android config's dns.servers,
// each once, in order. A server is an address, or an object with one.
func androidResolvers(cfg any) []any {
	c, _ := cfg.(map[string]any)
	dns, _ := c["dns"].(map[string]any)
	servers, _ := dns["servers"].([]any)
	var out []any
	for _, s := range servers {
		addr, ok := s.(string)
		if m, isMap := s.(map[string]any); isMap {
			addr, ok = m["address"].(string)
		}
		if ok && !slices.Contains(out, any(addr)) {
			out = append(out, addr)
		}
	}
	return out
}

// tunResolvers lists the resolvers of a Go config's TUN inbound.
func tunResolvers(cfg any) []any {
	c, _ := cfg.(map[string]any)
	inbounds, _ := c["inbounds"].([]any)
	for _, in := range inbounds {
		m, _ := in.(map[string]any)
		if m["protocol"] != "tun" {
			continue
		}
		settings, _ := m["settings"].(map[string]any)
		list, _ := settings["dns"].([]any)
		return list
	}
	return nil
}

func decodeTree(raw []byte) (any, error) {
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.UseNumber()
	var v any
	err := dec.Decode(&v)
	return v, err
}

// normaliseView rewrites what both sides write differently but means the
// same, the same way on both sides, so only real differences remain:
//
//   - "remarks" goes: it is the link's name, which nothing dials with.
//   - The outbounds become an object keyed by tag, so their order does not
//     matter, and "defaultOutbound" keeps the first tag, the one the core
//     sends unmatched traffic to.
//   - A TLS hello split becomes "split" in the door's streamSettings, with
//     "via" naming how it is done: through a freedom "fragment" outbound the
//     door dials through (sockopt.dialerProxy, Android), or a finalmask
//     "fragment" mask in the door's own stream (Go). The splitter outbound
//     goes, and its own streamSettings become the split's "socket", so they
//     are still compared. The split's numbers are compared as they are.
//   - A mux that is not enabled goes, and so does every false, "", {} and
//     [], which the core reads the same as a field that is not there.
func normaliseView(view map[string]any) {
	cfg, ok := view["config"].(map[string]any)
	if !ok {
		return
	}
	delete(cfg, "remarks")
	if outs, ok := cfg["outbounds"].([]any); ok {
		outs = foldSplits(outs)
		byTag := map[string]any{}
		for i, o := range outs {
			m, ok := o.(map[string]any)
			if !ok {
				continue
			}
			tag, _ := m["tag"].(string)
			if tag == "" {
				tag = "(no tag)"
			}
			if i == 0 {
				cfg["defaultOutbound"] = tag
			}
			delete(m, "tag")
			if mux, ok := m["mux"].(map[string]any); ok && mux["enabled"] != true {
				delete(m, "mux")
			}
			key := tag
			for n := 2; byTag[key] != nil; n++ {
				key = fmt.Sprintf("%s(%d)", tag, n)
			}
			byTag[key] = m
		}
		cfg["outbounds"] = byTag
	}
	for k, v := range view {
		view[k] = dropZero(v)
	}
}

func foldSplits(outs []any) []any {
	byTag := map[string]map[string]any{}
	for _, o := range outs {
		if m, ok := o.(map[string]any); ok {
			if tag, _ := m["tag"].(string); tag != "" {
				byTag[tag] = m
			}
		}
	}
	folded := map[string]bool{}
	for _, o := range outs {
		m, _ := o.(map[string]any)
		ss, _ := m["streamSettings"].(map[string]any)
		if ss == nil {
			continue
		}
		if so, _ := ss["sockopt"].(map[string]any); so != nil {
			via, _ := so["dialerProxy"].(string)
			if frag := splitterOf(byTag[via]); frag != nil {
				split := map[string]any{
					"via": "dialerProxy", "packets": frag["packets"],
					"length": frag["length"], "interval": frag["interval"],
				}
				if socket, ok := byTag[via]["streamSettings"]; ok {
					split["socket"] = socket
				}
				ss["split"] = split
				delete(so, "dialerProxy")
				folded[via] = true
			}
		}
		if s := finalMaskSplit(ss["finalmask"]); s != nil {
			ss["split"] = s
			delete(ss, "finalmask")
		}
	}
	var out []any
	for _, o := range outs {
		m, _ := o.(map[string]any)
		if tag, _ := m["tag"].(string); folded[tag] {
			continue
		}
		out = append(out, o)
	}
	return out
}

// splitterOf returns the fragment settings of a freedom outbound that only
// splits the TLS hello, or nil.
func splitterOf(o map[string]any) map[string]any {
	if o == nil || o["protocol"] != "freedom" {
		return nil
	}
	settings, _ := o["settings"].(map[string]any)
	frag, _ := settings["fragment"].(map[string]any)
	if frag == nil || len(settings) != 1 {
		return nil
	}
	for k := range frag {
		if k != "packets" && k != "length" && k != "interval" {
			return nil
		}
	}
	return frag
}

// finalMaskSplit reads a finalmask that is exactly the split Go writes for a
// link's fragment parameter (link.fragmentMask): one TCP "fragment" mask with
// packets, length and delay. Any other finalmask, such as a link's own fm
// parameter, is compared as it is.
func finalMaskSplit(v any) map[string]any {
	fm, _ := v.(map[string]any)
	if len(fm) != 1 {
		return nil
	}
	tcp, _ := fm["tcp"].([]any)
	if len(tcp) != 1 {
		return nil
	}
	mask, _ := tcp[0].(map[string]any)
	if len(mask) != 2 || mask["type"] != "fragment" {
		return nil
	}
	settings, _ := mask["settings"].(map[string]any)
	if settings == nil || settings["packets"] == nil {
		return nil
	}
	for k := range settings {
		if k != "packets" && k != "length" && k != "delay" {
			return nil
		}
	}
	return map[string]any{
		"via": "finalmask", "packets": settings["packets"],
		"length": settings["length"], "interval": settings["delay"],
	}
}

func dropZero(v any) any {
	switch x := v.(type) {
	case map[string]any:
		for k, item := range x {
			item = dropZero(item)
			if isZero(item) {
				delete(x, k)
			} else {
				x[k] = item
			}
		}
		return x
	case []any:
		for i := range x {
			x[i] = dropZero(x[i])
		}
		return x
	}
	return v
}

func isZero(v any) bool {
	switch x := v.(type) {
	case nil:
		return true
	case bool:
		return !x
	case string:
		return x == ""
	case map[string]any:
		return len(x) == 0
	case []any:
		return len(x) == 0
	}
	return false
}

// takeRules removes the routing rules from a view, to be compared on their
// own: as a sequence, where a rule one side lacks should not shift every
// rule after it.
func takeRules(view map[string]any) []any {
	cfg, _ := view["config"].(map[string]any)
	routing, _ := cfg["routing"].(map[string]any)
	rules, _ := routing["rules"].([]any)
	if routing != nil {
		delete(routing, "rules")
	}
	return rules
}

// diffRules lines the two rule lists up on their longest common sequence and
// reports every rule outside it, by what it matches and where it sends it.
func diffRules(android, goRules []any) []parityDiff {
	a := make([]string, len(android))
	for i, r := range android {
		a[i] = ruleKey(r)
	}
	g := make([]string, len(goRules))
	for i, r := range goRules {
		g[i] = ruleKey(r)
	}
	lcs := make([][]int, len(a)+1)
	for i := range lcs {
		lcs[i] = make([]int, len(g)+1)
	}
	for i := len(a) - 1; i >= 0; i-- {
		for j := len(g) - 1; j >= 0; j-- {
			if a[i] == g[j] {
				lcs[i][j] = lcs[i+1][j+1] + 1
			} else {
				lcs[i][j] = max(lcs[i+1][j], lcs[i][j+1])
			}
		}
	}
	var out []parityDiff
	path := func(key string) []string { return []string{"config", "routing", "rules", "[" + key + "]"} }
	i, j := 0, 0
	for i < len(a) || j < len(g) {
		switch {
		case i < len(a) && j < len(g) && a[i] == g[j]:
			i++
			j++
		case j < len(g) && (i == len(a) || lcs[i][j+1] >= lcs[i+1][j]):
			out = append(out, parityDiff{Path: path(g[j]), Android: absentValue, Go: dropZero(goRules[j])})
			j++
		default:
			out = append(out, parityDiff{Path: path(a[i]), Android: dropZero(android[i]), Go: absentValue})
			i++
		}
	}
	return out
}

// ruleKey names a rule by what it matches and where it sends it, such as
// "ip=1.1.1.1;port=53 -> proxy".
func ruleKey(v any) string {
	r, _ := dropZero(v).(map[string]any)
	var keys []string
	for k := range r {
		if k == "outboundTag" || (k == "type" && r[k] == "field") {
			continue
		}
		keys = append(keys, k)
	}
	sort.Strings(keys)
	var parts []string
	for _, k := range keys {
		var val string
		switch x := r[k].(type) {
		case []any:
			items := make([]string, len(x))
			for i, item := range x {
				items[i] = fmt.Sprint(item)
			}
			val = strings.Join(items, ",")
		default:
			val = fmt.Sprint(x)
		}
		parts = append(parts, k+"="+val)
	}
	return strings.Join(parts, ";") + " -> " + fmt.Sprint(r["outboundTag"])
}

// diffTree reports every leaf where the two trees differ. A side that lacks
// a whole object or list of objects is walked as empty, so each difference is
// reported at the field it is about.
func diffTree(path []string, a, g any, out *[]parityDiff) {
	am, aMap := a.(map[string]any)
	gm, gMap := g.(map[string]any)
	_, aAbsent := a.(absent)
	_, gAbsent := g.(absent)
	if (aMap || gMap) && (aMap || aAbsent) && (gMap || gAbsent) {
		keys := map[string]bool{}
		for k := range am {
			keys[k] = true
		}
		for k := range gm {
			keys[k] = true
		}
		sorted := make([]string, 0, len(keys))
		for k := range keys {
			sorted = append(sorted, k)
		}
		sort.Strings(sorted)
		for _, k := range sorted {
			av, ok := am[k]
			if !ok {
				av = absent{}
			}
			gv, ok := gm[k]
			if !ok {
				gv = absent{}
			}
			diffTree(append(slices.Clone(path), keySegment(k)), av, gv, out)
		}
		return
	}
	al, aList := objectList(a)
	gl, gList := objectList(g)
	if (aList || gList) && (aList || aAbsent) && (gList || gAbsent) {
		for i := range max(len(al), len(gl)) {
			var av, gv any = absent{}, absent{}
			if i < len(al) {
				av = al[i]
			}
			if i < len(gl) {
				gv = gl[i]
			}
			diffTree(append(slices.Clone(path), fmt.Sprintf("[%d]", i)), av, gv, out)
		}
		return
	}
	if reflect.DeepEqual(a, g) {
		return
	}
	shown := func(v any) any {
		if _, ok := v.(absent); ok {
			return absentValue
		}
		return v
	}
	*out = append(*out, parityDiff{Path: path, Android: shown(a), Go: shown(g)})
}

// keySegment is a field's path segment. A name with a dot in it, such as a
// host name in dns.hosts, is written in brackets.
func keySegment(k string) string {
	if strings.ContainsAny(k, ".[]") {
		return "[" + k + "]"
	}
	return k
}

// objectList reports whether v is a list that holds an object.
func objectList(v any) ([]any, bool) {
	list, ok := v.([]any)
	if !ok {
		return nil, false
	}
	for _, item := range list {
		if _, ok := item.(map[string]any); ok {
			return list, true
		}
	}
	return list, false
}

// splitPath splits "config.outbounds.proxy@1.settings.vnext[0].address" into
// its segments. An index or a rule key in brackets is a segment of its own,
// and may hold dots.
func splitPath(p string) []string {
	var segs []string
	var cur strings.Builder
	flush := func() {
		if cur.Len() > 0 {
			segs = append(segs, cur.String())
			cur.Reset()
		}
	}
	depth := 0
	for _, r := range p {
		switch {
		case depth == 0 && r == '.':
			flush()
		case depth == 0 && r == '[':
			flush()
			depth = 1
			cur.WriteRune(r)
		case depth == 1 && r == ']':
			cur.WriteRune(r)
			flush()
			depth = 0
		default:
			cur.WriteRune(r)
		}
	}
	flush()
	return segs
}

func joinPath(segs []string) string {
	var b strings.Builder
	for i, s := range segs {
		if i > 0 && !strings.HasPrefix(s, "[") {
			b.WriteByte('.')
		}
		b.WriteString(s)
	}
	return b.String()
}

// matchGap returns the first entry that covers the difference: the same
// input, or "*", and a path that is the difference's path or above it.
func matchGap(list []gapEntry, df parityDiff) *gapEntry {
	for i := range list {
		e := &list[i]
		if e.ID != "*" && e.ID != df.ID {
			continue
		}
		if len(e.segments) > len(df.Path) {
			continue
		}
		ok := true
		for k, s := range e.segments {
			if s != "*" && s != df.Path[k] {
				ok = false
				break
			}
		}
		if ok {
			return e
		}
	}
	return nil
}
