package binding

import (
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	neturl "net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"

	"github.com/xtls/xray-core/core"
	// The test doors are started from JSON text. The binding itself reads
	// no configuration file and needs no loader.
	_ "github.com/xtls/xray-core/main/json"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

const testUUID = "11111111-2222-3333-4444-555555555555"

// assets is the routing data windows/core/stage.sh stages.
func assets(t *testing.T) string {
	t.Helper()
	dir, err := filepath.Abs("../../.assets")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(dir, "geosite.dat")); err != nil {
		t.Skip("run windows/core/stage.sh first: it stages the routing data")
	}
	return dir
}

type reply struct {
	OK     bool            `json:"ok"`
	Result json.RawMessage `json:"result"`
	Error  *struct {
		Code    string `json:"code"`
		Message string `json:"message"`
	} `json:"error"`
}

func decodeReply(t *testing.T, raw []byte) reply {
	t.Helper()
	var r reply
	if err := json.Unmarshal(raw, &r); err != nil {
		t.Fatalf("not JSON: %s", raw)
	}
	return r
}

func call(t *testing.T, method string, params any) reply {
	t.Helper()
	req := map[string]any{"v": 1, "method": method}
	if params != nil {
		req["params"] = params
	}
	raw, _ := json.Marshal(req)
	return decodeReply(t, Call(raw))
}

func initBinding(t *testing.T, extra map[string]any) reply {
	t.Helper()
	p := map[string]any{"process": "extension", "stateDir": t.TempDir(), "version": "test"}
	for k, v := range extra {
		p[k] = v
	}
	raw, _ := json.Marshal(p)
	r := decodeReply(t, Init(raw))
	t.Cleanup(func() {
		state.Lock()
		eng := state.eng
		state.Unlock()
		if eng != nil {
			eng.Disconnect()
		}
		engine.ResetProcess()
	})
	return r
}

// web answers the probe; door is a VLESS server in this process that
// sends everything it carries to the web server.
func web(t *testing.T) (url, addr string) {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))
	t.Cleanup(srv.Close)
	port := srv.Listener.Addr().(*net.TCPAddr).Port
	return "http://probe.example.net:" + strconv.Itoa(port) + "/generate_204", srv.Listener.Addr().String()
}

func door(t *testing.T, target string) string {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := l.Addr().(*net.TCPAddr).Port
	l.Close()
	cfg := fmt.Sprintf(`{
		"log": {"loglevel": "none"},
		"inbounds": [{"listen": "127.0.0.1", "port": %d, "protocol": "vless",
			"settings": {"clients": [{"id": %q}], "decryption": "none"}}],
		"outbounds": [{"protocol": "freedom", "settings": {"redirect": %q,
			"finalRules": [{"action": "allow"}]}}]
	}`, port, testUUID, target)
	inst, err := core.StartInstance("json", []byte(cfg))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { inst.Close() })
	return fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none&encryption=none#door", testUUID, port)
}

func TestInitRefusesBadParameters(t *testing.T) {
	for _, raw := range []string{``, `{}`, `{"process": "app", "stateDir": "x", "speling": 1}`, `not json`,
		`{"stateDir": "x"}`, `{"process": "../app", "stateDir": "x"}`, `{"process": "App", "stateDir": "x"}`,
		`{"process": "app"}`} {
		if r := decodeReply(t, Init([]byte(raw))); r.OK || r.Error.Code != "BAD_REQUEST" {
			t.Errorf("%q: %+v, want BAD_REQUEST", raw, r)
		}
	}
	r := initBinding(t, map[string]any{"assetDir": t.TempDir()})
	if r.OK || !strings.Contains(r.Error.Message, "geoip.dat") {
		t.Errorf("an asset folder without the routing data: %+v", r)
	}
}

// A refused Init changes nothing: the tunnel's engine keeps running, and
// the trace of a crash stays where the next Init reports it.
func TestARefusedInitChangesNothing(t *testing.T) {
	dir := t.TempDir()
	if r := initBinding(t, map[string]any{"stateDir": dir}); !r.OK {
		t.Fatalf("init: %+v", r.Error)
	}
	state.Lock()
	eng := state.eng
	state.Unlock()
	trace := filepath.Join(dir, engine.CrashFile("extension"))
	if err := os.WriteFile(trace, []byte("goroutine 1 [running]:\n"), 0o600); err != nil {
		t.Fatal(err)
	}

	r := initBinding(t, map[string]any{"stateDir": dir, "assetDir": t.TempDir()})
	if r.OK {
		t.Fatal("an asset folder without the routing data was taken")
	}
	state.Lock()
	same := state.eng == eng
	state.Unlock()
	if !same {
		t.Error("a refused Init replaced the engine")
	}
	if b, err := os.ReadFile(trace); err != nil || len(b) == 0 {
		t.Errorf("a refused Init moved the crash trace: %v", err)
	}
	r = initBinding(t, map[string]any{"stateDir": dir})
	if !strings.Contains(string(r.Result), `"lastCrash":true`) {
		t.Fatalf("the next Init does not report the crash: %s %+v", r.Result, r.Error)
	}
}

func TestCallsNeedInit(t *testing.T) {
	state.Lock()
	state.eng, state.handler = nil, nil
	state.Unlock()
	if r := call(t, "hello", nil); r.OK || !strings.Contains(r.Error.Message, "FortivaInit") {
		t.Fatalf("a call before init: %+v", r)
	}
	if r := decodeReply(t, AttachTun(3)); r.OK {
		t.Fatalf("attach before init: %+v", r)
	}
}

func TestInitAndCalls(t *testing.T) {
	r := initBinding(t, map[string]any{"assetDir": assets(t)})
	if !r.OK {
		t.Fatalf("init: %+v", r.Error)
	}
	var info map[string]any
	_ = json.Unmarshal(r.Result, &info)
	if info["assets"] != true || info["lastCrash"] != false || info["core"] != "test" {
		t.Fatalf("init result: %v", info)
	}

	if r := call(t, "hello", nil); !r.OK || !strings.Contains(string(r.Result), `"protocol":1`) {
		t.Fatalf("hello: %s", r.Result)
	}
	if r := call(t, "connect", map[string]any{"link": "x"}); r.OK || r.Error.Code != "UNKNOWN_METHOD" {
		t.Fatalf("connect is the desktop's: %+v", r)
	}
	// The extension's timer call: words and numbers, here with no tunnel.
	if r := call(t, "selfCheck", map[string]any{"online": true}); !r.OK || !strings.Contains(string(r.Result), `"result":"down"`) {
		t.Fatalf("selfCheck with no tunnel: %s %+v", r.Result, r.Error)
	}
	if r := call(t, "selfCheckCancel", nil); !r.OK || string(r.Result) != `{"cancelled":false}` {
		t.Fatalf("selfCheckCancel with no tunnel: %s %+v", r.Result, r.Error)
	}
	raw := []byte(`{"v": 2, "method": "hello"}`)
	if r := decodeReply(t, Call(raw)); r.OK || r.Error.Code != "VERSION" {
		t.Fatalf("another protocol: %+v", r)
	}
	if r := decodeReply(t, Call([]byte(`{"v": 1}`))); r.OK || r.Error.Code != "BAD_REQUEST" {
		t.Fatalf("no method: %+v", r)
	}
	if r := call(t, "realPing", map[string]any{"link": "not a link"}); !r.OK || string(r.Result) != "-1" {
		t.Fatalf("realPing of a bad link: %s %+v", r.Result, r.Error)
	}
	if r := call(t, "stop", nil); !r.OK || !strings.Contains(string(r.Result), `"disconnected"`) {
		t.Fatalf("stop: %s", r.Result)
	}
}

func TestSetNat64(t *testing.T) {
	if r := initBinding(t, nil); !r.OK {
		t.Fatalf("init: %+v", r.Error)
	}
	cases := []struct {
		params any
		ok     bool
		nat64  bool
		prefix string
		ipv4   bool
	}{
		{map[string]any{"prefixes": []string{"64:ff9b::/96"}}, false, false, "", true},
		{map[string]any{"prefixes": []string{"64:ff9b::/96"}, "ipv4": true}, true, false, "", true},
		{map[string]any{"prefixes": []string{"64:ff9b::/96"}, "ipv4": false}, true, true, "64:ff9b::/96", false},
		{map[string]any{"prefixes": []string{"64:ff9b::/95", "2001:db8:64::/96"}, "ipv4": false}, true, true, "2001:db8:64::/96", false},
		{map[string]any{"prefixes": []string{"not a prefix"}, "ipv4": false}, false, false, "2001:db8:64::/96", false},
		{map[string]any{"ipv4": false}, true, false, "", false},
		{map[string]any{"prefixes": []string{"64:ff9b::/96"}, "ipv4": true}, true, false, "", true},
	}
	for i, c := range cases {
		r := call(t, "setNat64", c.params)
		if r.OK != c.ok {
			t.Fatalf("case %d: %+v %s", i, r.Error, r.Result)
		}
		if r.OK && string(r.Result) != fmt.Sprintf(`{"nat64":%v}`, c.nat64) {
			t.Fatalf("case %d: %s", i, r.Result)
		}
		got := engine.NAT64Prefix()
		if (c.prefix == "" && got.IsValid()) || (c.prefix != "" && got != netip.MustParsePrefix(c.prefix)) {
			t.Fatalf("case %d: the prefix is %s, want %q", i, got, c.prefix)
		}
		state.Lock()
		ipv4 := state.ipv4
		state.Unlock()
		if ipv4 != c.ipv4 {
			t.Fatalf("case %d: ipv4 is %v", i, ipv4)
		}
	}

	// A new init starts clean.
	call(t, "setNat64", map[string]any{"prefixes": []string{"64:ff9b::/96"}, "ipv4": false})
	initBinding(t, nil)
	if engine.NAT64Prefix().IsValid() {
		t.Fatal("init left the NAT64 prefix set")
	}
}

func TestPreferFamily(t *testing.T) {
	v4, v6 := netip.MustParseAddr("192.0.2.1"), netip.MustParseAddr("2001:db8::c000:201")
	both := []netip.Addr{v4, v6}
	if got := PreferFamily(both, true); len(got) != 2 {
		t.Fatalf("with IPv4: %v", got)
	}
	if got := PreferFamily(both, false); len(got) != 1 || got[0] != v6 {
		t.Fatalf("without IPv4: %v", got)
	}
	if got := PreferFamily([]netip.Addr{v4}, false); len(got) != 1 || got[0] != v4 {
		t.Fatalf("without IPv4 and no IPv6 answer: %v", got)
	}
}

func TestInitKeepsALastCrash(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, engine.CrashFile("extension")), []byte("goroutine 1 [running]:\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	// The app shares the folder and has its own files: the extension's
	// crash is not the app's.
	r := initBinding(t, map[string]any{"stateDir": dir, "process": "app"})
	if !r.OK || !strings.Contains(string(r.Result), `"lastCrash":false`) {
		t.Fatalf("the app's init: %s %+v", r.Result, r.Error)
	}
	if info, err := os.Stat(filepath.Join(dir, engine.CrashFile("extension"))); err != nil || info.Size() == 0 {
		t.Fatalf("the app's init moved the extension's trace: %v", err)
	}

	r = initBinding(t, map[string]any{"stateDir": dir})
	if !r.OK || !strings.Contains(string(r.Result), `"lastCrash":true`) {
		t.Fatalf("init: %s %+v", r.Result, r.Error)
	}
	if b, err := os.ReadFile(filepath.Join(dir, engine.LastCrashFile("extension"))); err != nil || !strings.Contains(string(b), "goroutine") {
		t.Fatalf("the last crash was not kept: %v", err)
	}
	if info, err := os.Stat(filepath.Join(dir, engine.CrashFile("extension"))); err != nil || info.Size() != 0 {
		t.Fatalf("the crash file is not ready for the next crash: %v", err)
	}
	r = initBinding(t, map[string]any{"stateDir": dir})
	if !strings.Contains(string(r.Result), `"lastCrash":false`) {
		t.Fatalf("an empty crash file is no crash: %s", r.Result)
	}
}

// Init answers the last crash's summary with the flag, and nothing of an
// older crash once a run ended without one.
func TestInitAnswersTheLastCrashSummary(t *testing.T) {
	dir := t.TempDir()
	trace := "fatal error: concurrent map writes\n\ngoroutine 14 [running]:\n" +
		"internal/runtime/maps.fatal({0x104e57e60?, 0x0?})\n\t/usr/local/go/src/runtime/panic.go:1181 +0x20\n" +
		"github.com/xtls/xray-core/app/stats.(*Manager).RegisterCounter(0x14000132000, {0x14000220150, 0x1c})\n\t/build/stats.go:37 +0x80\n"
	if err := os.WriteFile(filepath.Join(dir, engine.CrashFile("extension")), []byte(trace), 0o600); err != nil {
		t.Fatal(err)
	}
	summary := func() map[string]any {
		t.Helper()
		r := initBinding(t, map[string]any{"stateDir": dir})
		if !r.OK {
			t.Fatalf("init: %+v", r.Error)
		}
		var info map[string]any
		if err := json.Unmarshal(r.Result, &info); err != nil {
			t.Fatal(err)
		}
		return info
	}
	info := summary()
	if info["lastCrash"] != true || info["lastCrashLine"] != "fatal error: concurrent map writes" ||
		info["lastCrashFunc"] != "github.com/xtls/xray-core/app/stats.(*Manager).RegisterCounter" {
		t.Fatalf("init after a crash: %v", info)
	}
	info = summary()
	if info["lastCrash"] != false || info["lastCrashLine"] != "" || info["lastCrashFunc"] != "" {
		t.Fatalf("init after a clean run: %v", info)
	}
}

func TestPrepareAndInitAgain(t *testing.T) {
	dir := assets(t)
	url, addr := web(t)
	link := door(t, addr)
	verifyURLs = []string{url}
	t.Cleanup(func() { verifyURLs = nil })
	if r := initBinding(t, map[string]any{"assetDir": dir}); !r.OK {
		t.Fatalf("init: %+v", r.Error)
	}

	r := call(t, "prepare", map[string]any{"link": link})
	if !r.OK || !strings.Contains(string(r.Result), `"state":"connecting"`) {
		t.Fatalf("prepare: %s %+v", r.Result, r.Error)
	}
	if r := call(t, "realPing", map[string]any{"link": link}); !r.OK || string(r.Result) == "-1" {
		t.Fatalf("realPing of the door: %s %+v", r.Result, r.Error)
	}

	// iOS may reuse the process: a new init drops the prepared tunnel.
	if r := initBinding(t, map[string]any{"assetDir": dir}); !r.OK {
		t.Fatalf("init again: %+v", r.Error)
	}
	if r := decodeReply(t, AttachTun(3)); r.OK || r.Error.Code != "NOT_CONNECTED" {
		t.Fatalf("attach after a new init: %s %+v", r.Result, r.Error)
	}
}

// The app's door check through FortivaCore's call takes the door's
// outbound, the app's split and the wait: the link points where nothing
// listens, and only the outbound reaches the door.
func TestTheAppsCheckTakesTheDoorsOutbound(t *testing.T) {
	url, addr := web(t)
	link := door(t, addr)
	verifyURLs = []string{url}
	t.Cleanup(func() { verifyURLs = nil })
	if r := initBinding(t, map[string]any{"process": "app"}); !r.OK {
		t.Fatalf("init: %+v", r.Error)
	}
	u, err := neturl.Parse(link)
	if err != nil {
		t.Fatal(err)
	}
	entry := fmt.Sprintf(`{"outbound":{"tag":"proxy","protocol":"vless",`+
		`"settings":{"vnext":[{"address":"127.0.0.1","port":%s,"users":[{"id":%q,"encryption":"none"}]}]},`+
		`"streamSettings":{"network":"tcp","security":"none","sockopt":{"dialerProxy":"fragment"}}}}`, u.Port(), testUUID)
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	dead := fmt.Sprintf("vless://%s@%s?type=tcp&security=none&encryption=none#dead", testUUID, l.Addr())
	l.Close()

	params := map[string]any{"link": dead, "doorOutbound": entry, "splitter": "tlshello,10-20,1-2", "timeoutMs": 2000}
	if r := call(t, "realPing", params); !r.OK || string(r.Result) == "-1" {
		t.Fatalf("realPing with the outbound: %s %+v", r.Result, r.Error)
	}
	r := call(t, "realPingDetail", params)
	if !r.OK || strings.Contains(string(r.Result), `"ms":-1`) {
		t.Fatalf("realPingDetail with the outbound: %s %+v", r.Result, r.Error)
	}
	// Without the outbound the same check dials the dead link and says how
	// long it waited at most.
	delete(params, "doorOutbound")
	if r := call(t, "realPing", params); !r.OK || string(r.Result) != "-1" {
		t.Fatalf("realPing of the dead link: %s %+v", r.Result, r.Error)
	}
}

// A variant test's config through FortivaCore's call: the app's check of a
// whole config, with the backend's url and wait. A config the check cannot
// use answers "refused" and dials nothing.
func TestTheAppsCheckOfAVariantTestsConfig(t *testing.T) {
	url, addr := web(t)
	link := door(t, addr)
	if r := initBinding(t, map[string]any{"process": "app"}); !r.OK {
		t.Fatalf("init: %+v", r.Error)
	}
	u, err := neturl.Parse(link)
	if err != nil {
		t.Fatal(err)
	}
	config := fmt.Sprintf(`{"outbounds":[{"tag":"proxy","protocol":"vless",`+
		`"settings":{"vnext":[{"address":"127.0.0.1","port":%s,"users":[{"id":%q,"encryption":"none","level":8}]}]},`+
		`"streamSettings":{"network":"tcp","security":"none","sockopt":{"dialerProxy":"fragment"}}},`+
		`{"tag":"fragment","protocol":"freedom","settings":{"fragment":{"packets":"tlshello","length":"100-200","interval":"10-20"}}}],`+
		`"log":{"loglevel":"none"}}`, u.Port(), testUUID)
	params := map[string]any{"config": config, "url": url, "timeoutMs": 2000, "splitter": "tlshello,10-20,1-2", "timed": true}
	r := call(t, "realPingConfig", params)
	if !r.OK || strings.Contains(string(r.Result), `"ms":-1`) || strings.Contains(string(r.Result), `"refused"`) ||
		!strings.Contains(string(r.Result), `"timed":true`) {
		t.Fatalf("realPingConfig: %s %+v", r.Result, r.Error)
	}
	params["config"] = strings.Replace(config, `"protocol":"vless"`, `"protocol":"wireguard"`, 1)
	if r := call(t, "realPingConfig", params); !r.OK || !strings.Contains(string(r.Result), `"refused":true`) {
		t.Fatalf("a WireGuard config: %s %+v", r.Result, r.Error)
	}
}
