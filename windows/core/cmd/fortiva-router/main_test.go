package main

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"runtime"
	"runtime/debug"
	"strings"
	"testing"

	"google.golang.org/protobuf/proto"

	"github.com/xtls/xray-core/common/geodata"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/agent"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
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

func TestWhatIsTypedAfterLocation(t *testing.T) {
	for _, c := range []struct {
		args []string
		want string
	}{
		{nil, `{}`},
		{[]string{"auto"}, `{"server_id":0}`},
		{[]string{" 12 "}, `{"server_id":12}`},
		{[]string{"0"}, ""},
		{[]string{"-3"}, ""},
		{[]string{"Helsinki"}, ""},
		{[]string{""}, ""},
	} {
		got, err := locationParams(c.args)
		if got != c.want || (c.want == "") != (err != nil) {
			t.Errorf("locationParams(%q) = %q, %v; want %q", c.args, got, err, c.want)
		}
	}
}

// The command says what the app says for a location that does not load.
func TestTheLocationCallSaysTheAppsWords(t *testing.T) {
	data, err := os.ReadFile(filepath.FromSlash("../../../../lib/l10n/app_en.arb"))
	if err != nil {
		t.Fatal(err)
	}
	var app map[string]any
	if err := json.Unmarshal(data, &app); err != nil {
		t.Fatal(err)
	}
	if want := app["myServersPlaceUnavailable"]; locationFailed != want {
		t.Fatalf("the command says %q, the app says %q", locationFailed, want)
	}
}

// The control call "location" lists the places, chooses one, says so when
// its doors did not come, and goes back to automatic. It never holds a link.
func TestTheLocationCall(t *testing.T) {
	const door = `{"server_id":1,"inbound_id":1,"door":"tcp-reality","uri":"vless://made-up-id@192.0.2.1:443?type=tcp#Fortiva%20DE%20Nuremberg"}`
	const behind = `{"server_id":9,"inbound_id":1,"door":"tcp-reality","uri":"vless://made-up-id@192.0.2.9:443?type=tcp#Fortiva%20NL%20Amsterdam"}`
	ready := false
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		_ = json.NewDecoder(r.Body).Decode(&body)
		answer := `{"paths":[` + door + `],"quota":{"unlimited":true},"locations":[{"server_id":9,"country_code":"NL","city":"Amsterdam","label":"Fortiva NL Amsterdam"}]}`
		if body["picked_server_id"] == float64(9) {
			answer = `{"paths":[` + door + `],"quota":{"unlimited":true},"pick":"later"}`
			if ready {
				answer = `{"paths":[` + door + `,` + behind + `],"quota":{"unlimited":true}}`
			}
		}
		_, _ = io.WriteString(w, answer)
	}))
	defer srv.Close()
	store, err := agent.NewStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	ag := agent.New(agent.Options{Store: store, API: &agent.API{Base: srv.URL, Platform: "router"}, Tunnel: engine.New(engine.Options{})})
	ask := func(params string) string {
		t.Helper()
		out, err := handler(nil, ag, nil)(context.Background(), "location", json.RawMessage(params))
		if err != nil {
			t.Fatalf("location %s: %v", params, err)
		}
		data, _ := json.Marshal(out)
		if strings.Contains(string(data), "vless") || strings.Contains(string(data), "192.0.2.") {
			t.Fatalf("location %s answered with a link: %s", params, data)
		}
		return string(data)
	}

	if got := ask(""); got != `{"locations":[],"ok":true,"picked":0}` {
		t.Fatalf("before the first answer: %s", got)
	}
	if got := ask(`{"server_id":9}`); got != `{"locations":[{"server_id":1,"label":"Fortiva DE Nuremberg"}],"message":"This location is not available right now. Try again later.","ok":false,"picked":9}` {
		t.Fatalf("a location whose doors did not come: %s", got)
	}
	ready = true
	if got := ask(`{"server_id":9}`); got != `{"locations":[{"server_id":1,"label":"Fortiva DE Nuremberg"},{"server_id":9,"label":"Fortiva NL Amsterdam"}],"ok":true,"picked":9}` {
		t.Fatalf("a location whose doors came: %s", got)
	}
	if got := ask(`{"server_id":0}`); got != `{"locations":[{"server_id":1,"label":"Fortiva DE Nuremberg"},{"server_id":9,"label":"Fortiva NL Amsterdam"}],"ok":true,"picked":0}` {
		t.Fatalf("back to automatic: %s", got)
	}
	for _, bad := range []string{`{"server_id":-1}`, `{"server_id":"nine"}`, `[]`} {
		if _, err := handler(nil, ag, nil)(context.Background(), "location", json.RawMessage(bad)); err == nil || !strings.Contains(err.Error(), control.CodeBadRequest) {
			t.Errorf("location %s: %v, want a bad request", bad, err)
		}
	}
}

// The control call "redeem" ("fortiva redeem CODE") shows a creator's
// code's terms first, and applies it only with --yes.
func TestTheRedeemCallShowsACreatorsCodeFirst(t *testing.T) {
	var asked []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		_, after, _ := strings.Cut(r.URL.Path, "/codes")
		switch {
		case strings.HasSuffix(after, "/preview"):
			asked = append(asked, "preview")
			_, _ = io.WriteString(w, `{"code":"SARA","can_use":true}`)
		case after == "/redeem":
			asked = append(asked, "apply "+string(body))
			_, _ = io.WriteString(w, `{"code":"SARA","mode":"on"}`)
		}
	}))
	defer srv.Close()
	store, err := agent.NewStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	ag := agent.New(agent.Options{Store: store, API: &agent.API{Base: srv.URL, Platform: "router"}, Tunnel: engine.New(engine.Options{})})
	h := handler(nil, ag, nil)
	redeem := func(typed ...string) string {
		t.Helper()
		params, err := agent.CodeParams(typed)
		if err != nil {
			t.Fatal(err)
		}
		out, err := h(context.Background(), "redeem", json.RawMessage(params))
		if err != nil {
			t.Fatalf("redeem: %v", err)
		}
		data, _ := json.Marshal(out)
		return string(data)
	}
	if got := redeem("SARA"); !strings.HasPrefix(got, `{"confirm":"Not applied yet.`) || !strings.Contains(got, `"preview":{"can_use":true,"code":"SARA"}`) {
		t.Fatalf("the terms: %s", got)
	}
	if got := redeem("SARA", "--yes"); got != `{"creator":true,"ok":true,"result":{"code":"SARA","mode":"on"}}` {
		t.Fatalf("applied: %s", got)
	}
	if got := strings.Join(asked, ", "); got != `preview, apply {"code":"SARA","source":"typed"}` {
		t.Fatalf("the backend was asked %s", got)
	}
	if _, err := h(context.Background(), "redeem", json.RawMessage(`{"yes":true}`)); err == nil || !strings.Contains(err.Error(), control.CodeBadRequest) {
		t.Fatalf("no code: %v, want a bad request", err)
	}
}

// The control call "gift" ("fortiva gift") takes the gift of the event in
// the last answer and says so in JSON, or says why not.
func TestTheGiftCall(t *testing.T) {
	const door = `{"server_id":1,"inbound_id":1,"door":"tcp-reality","uri":"vless://made-up-id@192.0.2.1:443?type=tcp#Fortiva%20DE%20Nuremberg"}`
	var claims []string
	refuse := ""
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		if strings.HasSuffix(r.URL.Path, "/event-gift/claim") {
			claims = append(claims, string(body))
			if refuse != "" {
				http.Error(w, `{"detail":{"reason":"`+refuse+`"}}`, http.StatusUnprocessableEntity)
				return
			}
			_, _ = io.WriteString(w, `{"claimed":true,"event_id":7,"until":"2027-01-20T20:30:00Z","quota":{"unlimited":false}}`)
			return
		}
		_, _ = io.WriteString(w, `{"paths":[`+door+`],"quota":{"unlimited":false,"limit_bytes":4,"remaining_bytes":4},"gift_event":{"id":7,"picture":"tree","ends_at":"2099-01-20T20:30:00Z","bytes_per_day":5,"claimed":false}}`)
	}))
	defer srv.Close()
	store, err := agent.NewStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	ag := agent.New(agent.Options{Store: store, API: &agent.API{Base: srv.URL, Platform: "router"}, Tunnel: engine.New(engine.Options{})})
	gift := func() string {
		t.Helper()
		out, err := handler(nil, ag, nil)(context.Background(), "gift", nil)
		if err != nil {
			t.Fatalf("gift: %v", err)
		}
		data, _ := json.Marshal(out)
		return string(data)
	}
	if got := gift(); got != `{"error":"no_gift"}` {
		t.Fatalf("before the first answer: %s", got)
	}
	// Choosing a location fetches the doors, and the answer has the gift.
	if _, err := handler(nil, ag, nil)(context.Background(), "location", json.RawMessage(`{"server_id":9}`)); err != nil {
		t.Fatal(err)
	}
	if got := gift(); got != `{"ok":true,"until":"2027-01-20T20:30:00Z"}` {
		t.Fatalf("the gift taken: %s", got)
	}
	if len(claims) != 1 || claims[0] != `{"event_id":7}` {
		t.Fatalf("the backend got the claims %q", claims)
	}
	refuse = "not_eligible"
	if got := gift(); got != `{"error":"not_eligible"}` {
		t.Fatalf("refused: %s", got)
	}
	if got := gift(); got != `{"error":"no_gift"}` {
		t.Fatalf("after a refusal: %s", got)
	}
}

// The program keeps the trace a crash left in its folder in memory as the
// last crash and says so; a start after a clean run says nothing.
func TestTheRouterKeepsALastCrash(t *testing.T) {
	t.Cleanup(func() { _ = debug.SetCrashOutput(nil, debug.CrashOptions{}) })
	dir := filepath.Join(t.TempDir(), "fortiva")
	if keepCrash(dir, t.Logf) {
		t.Fatal("a first start reports a crash")
	}
	if err := os.WriteFile(filepath.Join(dir, engine.CrashFile("router")), []byte("goroutine 1 [running]:\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if !keepCrash(dir, t.Logf) {
		t.Fatal("the start after a crash does not report it")
	}
	if b, err := os.ReadFile(filepath.Join(dir, engine.LastCrashFile("router"))); err != nil || !strings.Contains(string(b), "goroutine") {
		t.Fatalf("the last crash was not kept: %v", err)
	}
	if keepCrash(dir, t.Logf) {
		t.Fatal("an empty crash file is reported as a crash")
	}
}
