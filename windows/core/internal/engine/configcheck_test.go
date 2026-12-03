package engine

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"strconv"
	"strings"
	"testing"
	"time"
)

// Variant tests' configs (realPingConfig, CheckConfig) and the url a check
// fetches (Check.URL).

// configOf is a variant test's config for link's door, as the backend
// writes it: the outbound tagged proxy, then helpers, and the log setting.
func configOf(t *testing.T, link, network string, helpers ...map[string]any) string {
	t.Helper()
	var entry map[string]any
	if err := json.Unmarshal([]byte(doorEntry(t, link, network)), &entry); err != nil {
		t.Fatal(err)
	}
	outbounds := []any{entry["outbound"]}
	for _, h := range helpers {
		outbounds = append(outbounds, h)
	}
	raw, err := json.Marshal(map[string]any{"outbounds": outbounds, "log": map[string]any{"loglevel": "none"}})
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}

// editConfig returns config with change applied to its first outbound.
func editConfig(t *testing.T, config string, change func(o map[string]any)) string {
	t.Helper()
	var c map[string]any
	if err := json.Unmarshal([]byte(config), &c); err != nil {
		t.Fatal(err)
	}
	change(c["outbounds"].([]any)[0].(map[string]any))
	raw, err := json.Marshal(c)
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}

func TestAConfigCheckDialsTheConfig(t *testing.T) {
	url, addr, hits := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	// The engine's own address answers 404, so only the backend's url can
	// pass.
	e := testEngine(strings.Replace(url, "/generate_204", "/nothing", 1))
	ctx := context.Background()

	c := ConfigCheck{Config: configOf(t, link, "tcp"), URL: url, TimeoutMs: waitMs(3000)}
	detail := e.CheckConfig(ctx, c)
	if detail["ms"].(int64) < 0 || detail["refused"] != nil {
		t.Fatalf("an open door: %v", detail)
	}
	if hits.Load() != 2 {
		t.Errorf("%d requests reached the backend's url, want 2", hits.Load())
	}
	if _, ok := detail["elapsedMs"].(int64); !ok {
		t.Errorf("no elapsedMs: %v", detail)
	}

	// A closed door is a failed check, not a refusal, and says how a plain
	// connection to the config's server went.
	closeDoor()
	detail = e.CheckConfig(ctx, c)
	if detail["ms"].(int64) >= 0 || detail["refused"] != nil || detail["tcp"] != "refused" {
		t.Errorf("a closed door: %v, want a failed check with tcp refused", detail)
	}
}

// The wait is the backend's. A config check without one, or with one the
// app would change, is not run, as on Android (TestLink.timeoutMsAsSent);
// and the check takes the wait it is given.
func TestAConfigCheckTakesTheBackendsWaitOrNone(t *testing.T) {
	url, _, _ := web(t)
	silent, accepted := silentDoor(t)
	e := testEngine(url)
	config := configOf(t, silent, "tcp")
	for _, wait := range []*int64{nil, waitMs(0), waitMs(999), waitMs(20_001), waitMs(-3000)} {
		detail := e.CheckConfig(context.Background(), ConfigCheck{Config: config, URL: url, TimeoutMs: wait})
		if detail["refused"] != true || detail["ms"].(int64) != -1 {
			t.Errorf("wait %v: %v, want refused", wait, detail)
		}
	}
	select {
	case <-accepted:
		t.Fatal("a check that was not run connected")
	default:
	}

	for _, ms := range []int64{1000, 1500} {
		began := time.Now()
		detail := e.CheckConfig(context.Background(), ConfigCheck{Config: config, URL: url, TimeoutMs: waitMs(ms)})
		took := time.Since(began)
		if detail["refused"] != nil || detail["ms"].(int64) >= 0 {
			t.Errorf("wait %d: %v, want a failed check", ms, detail)
		}
		if took < time.Duration(ms)*time.Millisecond-50*time.Millisecond || took > time.Duration(ms)*time.Millisecond+2*time.Second {
			t.Errorf("wait %d ms took %v", ms, took)
		}
		if !strings.Contains(fmt.Sprint(detail["error"]), "no answer in "+strconv.FormatInt(ms, 10)+" ms") {
			t.Errorf("wait %d: error %v", ms, detail["error"])
		}
	}
}

// A config the check cannot use is refused, and nothing is dialled.
func TestAConfigCheckThatCannotRunIsRefused(t *testing.T) {
	url, _, _ := web(t)
	silent, accepted := silentDoor(t)
	e := testEngine(url)
	good := configOf(t, silent, "tcp")
	cases := map[string]ConfigCheck{
		"no url":              {Config: good},
		"ftp url":             {Config: good, URL: "ftp://probe.example/generate_204"},
		"no host":             {Config: good, URL: "http:///generate_204"},
		"relative url":        {Config: good, URL: "/generate_204"},
		"a password":          {Config: good, URL: "http://user:secret@probe.example/generate_204"},
		"long url":            {Config: good, URL: "http://probe.example/" + strings.Repeat("a", maxCheckURL)},
		"not JSON":            {Config: "not json"},
		"no config":           {},
		"inbounds":            {Config: strings.Replace(good, `"log":`, `"inbounds":[],"log":`, 1)},
		"wireguard":           {Config: editConfig(t, good, func(o map[string]any) { o["protocol"] = "wireguard" })},
		"socks":               {Config: editConfig(t, good, func(o map[string]any) { o["protocol"] = "socks" })},
		"a key off the lists": {Config: editConfig(t, good, func(o map[string]any) { o["sendThrough"] = "192.0.2.1" })},
		"a helper that is no splitter": {Config: configOf(t, silent, "tcp", map[string]any{
			"tag": "relay", "protocol": "vless", "settings": map[string]any{},
		})},
		// The pinned core removed the h2 transport and will not start it.
		"core": {Config: configOf(t, silent, "h2")},
		// It dials through a splitter nobody brings, and the app sent none.
		"no splitter": {Config: editConfig(t, good, func(o map[string]any) {
			o["streamSettings"].(map[string]any)["sockopt"] = map[string]any{"dialerProxy": "fragment"}
		})},
	}
	for name, c := range cases {
		if c.URL == "" && name != "no url" {
			c.URL = url
		}
		c.TimeoutMs = waitMs(2000)
		detail := e.CheckConfig(context.Background(), c)
		if detail["refused"] != true || detail["ms"].(int64) != -1 {
			t.Errorf("%s: %v, want refused", name, detail)
		}
		if _, ok := detail["tcp"]; ok {
			t.Errorf("%s: a refused check made a plain connection: %v", name, detail)
		}
		if msg := fmt.Sprint(detail["error"]); strings.Contains(msg, "secret") || strings.Contains(msg, "127.0.0.1") {
			t.Errorf("%s: the error quotes the request: %v", name, msg)
		}
	}
	select {
	case <-accepted:
		t.Fatal("a refused check connected")
	default:
	}
}

// An outbound that dials through "fragment" and brings no splitter is
// dialled with the app's split, as a door check's is; the config's own
// splitter comes first.
func TestAConfigCheckTakesTheAppsSplit(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(url)
	through := editConfig(t, configOf(t, link, "tcp"), func(o map[string]any) {
		o["streamSettings"].(map[string]any)["sockopt"] = map[string]any{"dialerProxy": "fragment"}
	})
	c := ConfigCheck{Config: through, URL: url, TimeoutMs: waitMs(3000), Splitter: "tlshello,10-20,1-2"}
	if detail := e.CheckConfig(context.Background(), c); detail["ms"].(int64) < 0 || detail["refused"] != nil {
		t.Errorf("with the app's split: %v", detail)
	}
}

// A server name that does not resolve is a failed check on the phone's
// network, as for a door named by a host: not refused, tcp "dns", and the
// host is not named. While the checks are bound, the bound resolver looks
// the name up.
func TestAConfigCheckOfANameThatDoesNotResolve(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	named := strings.Replace(link, "@127.0.0.1:", "@door.example.net:", 1)
	config := configOf(t, named, "tcp")
	c := ConfigCheck{Config: config, URL: url, TimeoutMs: waitMs(3000), Timed: true}

	e := testEngine(url) // its resolver answers nothing
	detail := e.CheckConfig(context.Background(), c)
	if detail["refused"] != nil || detail["ms"].(int64) != -1 || detail["tcp"] != "dns" {
		t.Fatalf("an unknown name: %v", detail)
	}
	if strings.Contains(fmt.Sprint(detail), "door.example.net") {
		t.Errorf("the answer names the host: %v", detail)
	}
	if _, ok := detail["phase"]; ok {
		t.Errorf("a check that dialled nothing has a phase: %v", detail)
	}

	var bound int
	setCheckBinding(1, func(_ context.Context, host string) ([]netip.Addr, error) {
		bound++
		if host != "door.example.net" {
			return nil, errors.New("no such host")
		}
		return []netip.Addr{netip.MustParseAddr("127.0.0.1")}, nil
	})
	t.Cleanup(func() { setCheckBinding(0, nil) })
	detail = e.CheckConfig(context.Background(), c)
	if detail["ms"].(int64) < 0 || detail["phase"] != "ok" || detail["timed"] != true || bound != 1 {
		t.Errorf("bound: %v after %d bound lookups, want an open, timed check", detail, bound)
	}
}

// The core of the iOS build leaves out the Shadowsocks 2022 ciphers, so it
// does not start such a config, and the check is refused rather than read
// as a closed door. The desktop core starts it.
func TestAShadowsocks2022ConfigOnTheIOSCore(t *testing.T) {
	url, _, _ := web(t)
	port := freePort(t)
	config := fmt.Sprintf(`{"outbounds":[{"tag":"proxy","protocol":"shadowsocks","settings":{"servers":[`+
		`{"address":"127.0.0.1","port":%d,"method":"2022-blake3-aes-128-gcm","password":"AAAAAAAAAAAAAAAAAAAAAA==","level":8}]},`+
		`"streamSettings":{"network":"raw","security":"none"}}],"log":{"loglevel":"none"}}`, port)
	detail := testEngine(url).CheckConfig(context.Background(), ConfigCheck{Config: config, URL: url, TimeoutMs: waitMs(1000)})
	if wantIOSCore {
		if detail["refused"] != true {
			t.Errorf("the iOS core: %v, want refused", detail)
		}
		return
	}
	if detail["refused"] != nil || detail["ms"].(int64) != -1 {
		t.Errorf("the desktop core: %v, want a failed check", detail)
	}
}

// realPingDetail fetches the url the app sends, and refuses one it cannot
// use without dialling.
func TestADoorCheckFetchesTheURLItIsGiven(t *testing.T) {
	url, addr, hits := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(strings.Replace(url, "/generate_204", "/nothing", 1))
	ctx := context.Background()

	if detail := e.CheckDoorDetail(ctx, Check{Link: link}); detail["ms"].(int64) >= 0 {
		t.Fatalf("the engine's own url passed: %v", detail)
	}
	if detail := e.CheckDoorDetail(ctx, Check{Link: link, URL: url}); detail["ms"].(int64) < 0 {
		t.Errorf("with the app's url: %v", detail)
	}
	if ms := e.CheckDoor(ctx, Check{Link: link, URL: url}); ms < 0 {
		t.Errorf("realPing with the app's url failed")
	}
	if hits.Load() != 4 {
		t.Errorf("%d requests reached the url, want 4", hits.Load())
	}

	silent, accepted := silentDoor(t)
	for _, bad := range []string{"ftp://probe.example/x", "probe.example/x", "http://user:pw@probe.example/x"} {
		detail := e.CheckDoorDetail(ctx, Check{Link: silent, URL: bad})
		if detail["ms"].(int64) != -1 || detail["error"] != errCheckURL.Error() {
			t.Errorf("%q: %v", bad, detail)
		}
		if _, ok := detail["tcp"]; ok {
			t.Errorf("%q: a plain connection was made: %v", bad, detail)
		}
	}
	select {
	case <-accepted:
		t.Fatal("a check with a url it cannot use connected")
	default:
	}
}

// A url that answers something other than 204 or 200 fails the check, as
// the engine's own does.
func TestAConfigCheckOfAURLThatAnswersAnotherPage(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusFound)
	}))
	t.Cleanup(srv.Close)
	port := srv.Listener.Addr().(*net.TCPAddr).Port
	portal := "http://" + probeHost + ":" + strconv.Itoa(port) + "/generate_204"
	link, closeDoor := door(t, srv.Listener.Addr().String())
	defer closeDoor()
	detail := testEngine(portal).CheckConfig(context.Background(),
		ConfigCheck{Config: configOf(t, link, "tcp"), URL: portal, TimeoutMs: waitMs(3000)})
	if detail["ms"].(int64) != -1 || detail["refused"] != nil || !strings.Contains(fmt.Sprint(detail["error"]), "HTTP 302") {
		t.Errorf("a page in place of the answer: %v", detail)
	}
}
