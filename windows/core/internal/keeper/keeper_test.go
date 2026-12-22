package keeper

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"path/filepath"
	"reflect"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/xtls/xray-core/core"
	_ "github.com/xtls/xray-core/main/distro/all"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/agent"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/calls"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

func TestMain(m *testing.M) {
	// A test built for another PC, as the Windows e2e workflow builds them,
	// is told where the routing data is.
	if os.Getenv("XRAY_LOCATION_ASSET") == "" {
		assets, err := filepath.Abs("../../.assets")
		if err == nil {
			_, err = os.Stat(filepath.Join(assets, "geosite.dat"))
		}
		if err != nil {
			fmt.Fprintln(os.Stderr, "run windows/core/stage.sh first: it stages the routing data these tests build against")
			os.Exit(1)
		}
		os.Setenv("XRAY_LOCATION_ASSET", assets)
	}
	os.Exit(m.Run())
}

const testUUID = "11111111-2222-3333-4444-555555555555"

// deviceUUID is a made-up device id.
const deviceUUID = "6f1c2d3e-4a5b-4c6d-8e7f-0a1b2c3d4e5f"

// probeHost is a name no routing list holds, so the probe goes to the door.
const probeHost = "probe.fortiva-keeper-test.net"

// clock is a fake clock that moves only when told to. A wait on it ends
// when the clock passes its end.
type clock struct {
	mu    sync.Mutex
	at    time.Time
	waits []wait
}

type wait struct {
	end time.Time
	ch  chan time.Time
}

func newClock() *clock { return &clock{at: time.Date(2026, 12, 22, 9, 0, 0, 0, time.UTC)} }

func (c *clock) now() time.Time {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.at
}

func (c *clock) after(d time.Duration) <-chan time.Time {
	c.mu.Lock()
	defer c.mu.Unlock()
	ch := make(chan time.Time, 1)
	c.waits = append(c.waits, wait{c.at.Add(d), ch})
	return ch
}

func (c *clock) move(d time.Duration) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.at = c.at.Add(d)
	left := c.waits[:0]
	for _, w := range c.waits {
		if w.end.After(c.at) {
			left = append(left, w)
			continue
		}
		w.ch <- c.at
	}
	c.waits = left
}

func freePort(t *testing.T) int {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	return l.Addr().(*net.TCPAddr).Port
}

// door is a VLESS server in this process that sends everything to target.
func door(t *testing.T, target string) string {
	t.Helper()
	port := freePort(t)
	cfg := fmt.Sprintf(`{
	  "inbounds": [{"listen": "127.0.0.1", "port": %d, "protocol": "vless",
	    "settings": {"clients": [{"id": %q}], "decryption": "none"}}],
	  "outbounds": [{"protocol": "freedom", "settings": {"redirect": %q,
	    "finalRules": [{"action": "allow"}]}}]
	}`, port, testUUID, target)
	var inst *core.Instance
	var err error
	engine.Exclusive(func() { inst, err = core.StartInstance("json", []byte(cfg)) })
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = inst.Close() })
	return fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none&encryption=none#test", testUUID, port)
}

// tunnel is an engine on c's clock, with a door that works, and the door's
// link.
func tunnel(t *testing.T, c *clock) (*engine.Engine, string) {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))
	t.Cleanup(srv.Close)
	url := "http://" + probeHost + ":" + strconv.Itoa(srv.Listener.Addr().(*net.TCPAddr).Port) + "/generate_204"
	link := door(t, srv.Listener.Addr().String())
	eng := engine.New(engine.Options{
		VerifyURLs:    []string{url},
		VerifyTimeout: 5 * time.Second,
		PingURL:       url,
		Resolve: func(context.Context, string) ([]netip.Addr, error) {
			return nil, errors.New("no lookups in this test")
		},
		Clock: c.now,
	})
	t.Cleanup(func() { eng.Close() })
	return eng, link
}

// up connects eng through link and waits until it is connected.
func up(t *testing.T, eng *engine.Engine, link string) engine.Status {
	t.Helper()
	st, err := eng.Connect(config.Request{Link: link})
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	for st.State == engine.Connecting {
		if st = eng.Watch(ctx, st.Seq); ctx.Err() != nil {
			t.Fatalf("still %s after 20s", st.State)
		}
	}
	if st.State != engine.Connected {
		t.Fatalf("state %s (%s: %s), want connected", st.State, st.Reason, st.Error)
	}
	return st
}

// backend takes the beats. It answers each call with the next of answers,
// then 200.
type backend struct {
	srv *httptest.Server

	mu      sync.Mutex
	answers []int
	calls   []call
}

type call struct {
	path    string
	header  http.Header
	body    map[string]any
	at      time.Time
	answer  int
	nEvents int
}

func newBackend(t *testing.T, c *clock, answers ...int) *backend {
	b := &backend{answers: answers}
	b.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		var body map[string]any
		_ = json.Unmarshal(raw, &body)
		b.mu.Lock()
		answer := http.StatusOK
		if len(b.answers) > 0 {
			answer, b.answers = b.answers[0], b.answers[1:]
		}
		events, _ := body["events"].([]any)
		b.calls = append(b.calls, call{r.URL.Path, r.Header.Clone(), body, c.now(), answer, len(events)})
		b.mu.Unlock()
		w.WriteHeader(answer)
		fmt.Fprint(w, `{"accepted":1}`)
	}))
	t.Cleanup(b.srv.Close)
	return b
}

func (b *backend) took() []call {
	b.mu.Lock()
	defer b.mu.Unlock()
	return append([]call(nil), b.calls...)
}

// beatsAt is how long after start each call that the backend took came.
func (b *backend) beatsAt(start time.Time) []time.Duration {
	var out []time.Duration
	for _, c := range b.took() {
		out = append(out, c.at.Sub(start))
	}
	return out
}

func values(base string) json.RawMessage {
	return json.RawMessage(`{
	  "deviceId": "` + deviceUUID + `",
	  "apiBase": "` + base + `",
	  "relays": [{"url": "https://192.0.2.10:8443", "pin": "` + strings.Repeat("ab", 32) + `"}],
	  "appVersion": "2.9.0",
	  "platform": "windows",
	  "osVersion": "10.0.26100",
	  "attempt": {
	    "attemptId": "a1b2c3d4e5f60718",
	    "door": "reality-tcp",
	    "strategy": {"transport": "tcp", "security": "reality"},
	    "serverHost": "203.0.113.7",
	    "connectedMs": 0,
	    "verifiedMs": 0,
	    "moves": 2,
	    "failovers": 1
	  }
	}`)
}

// keeperFor makes a keeper on eng and c that posts to b, as the service's
// keeper posts to the app's backend, and gives it the app's values.
func keeperFor(t *testing.T, eng *engine.Engine, c *clock, b *backend, logf func(string, ...any)) *Keeper {
	t.Helper()
	k := New(Options{
		Engine: eng,
		Logf:   logf,
		Now:    c.now,
		After:  c.after,
		// The test's backend is plain HTTP on loopback: the values name an
		// https one, which the keeper refuses otherwise.
		API: func(v Values) Poster {
			return &agent.API{Base: b.srv.URL, Version: v.AppVersion, Platform: v.Platform}
		},
	})
	if err := k.ReportAs(values("https://api.example.test")); err != nil {
		t.Fatal(err)
	}
	return k
}

// run steps k as Run does, a minute at a time, until the clock is at end,
// calling each minute first. It returns the steps' waits.
func run(k *Keeper, c *clock, end time.Time, each func(minute int)) {
	start := c.now()
	next := start
	for minute := 0; !c.now().After(end); minute++ {
		if each != nil {
			each(minute)
		}
		if !c.now().Before(next) {
			next = c.now().Add(k.step(context.Background()))
		}
		if c.now().Equal(end) {
			return
		}
		c.move(time.Minute)
	}
}

// No beat goes while the app reads the counters. Once it stops, the first
// beat goes 7 minutes later, then one every 5 minutes. The keeper's own
// read is not the app reading: if it were, the beats would come 7 minutes
// apart.
func TestBeatsComeSevenMinutesAfterTheAppWentQuietThenEveryFive(t *testing.T) {
	c := newClock()
	eng, link := tunnel(t, c)
	up(t, eng, link)
	b := newBackend(t, c)
	k := keeperFor(t, eng, c, b, t.Logf)
	start := c.now()

	// The app's stall watch reads every minute, and its beat every five,
	// for 20 minutes.
	run(k, c, start.Add(20*time.Minute), func(minute int) {
		eng.Stats(minute%5 == 0)
	})
	if got := b.took(); len(got) != 0 {
		t.Fatalf("%d beats while the app read the counters, want none", len(got))
	}

	// The window closes: the app read last at minute 20.
	run(k, c, start.Add(40*time.Minute), nil)
	want := []time.Duration{27 * time.Minute, 32 * time.Minute, 37 * time.Minute}
	if got := b.beatsAt(start); !reflect.DeepEqual(got, want) {
		t.Fatalf("beats at %v, want %v", got, want)
	}
}

// A read of the app's, as when its window opens again, starts the 7 minutes
// again.
func TestAnAppReadStartsTheSevenMinutesAgain(t *testing.T) {
	c := newClock()
	eng, link := tunnel(t, c)
	up(t, eng, link)
	b := newBackend(t, c)
	k := keeperFor(t, eng, c, b, t.Logf)
	start := c.now()

	run(k, c, start.Add(30*time.Minute), func(minute int) {
		if minute == 14 {
			eng.Stats(true)
		}
	})
	want := []time.Duration{7 * time.Minute, 12 * time.Minute, 21 * time.Minute, 26 * time.Minute}
	if got := b.beatsAt(start); !reflect.DeepEqual(got, want) {
		t.Fatalf("beats at %v, want %v", got, want)
	}
}

// The beat is the app's, with the Android keeper's facts and keeper set in
// diag, posted to the device's events with its own sent_at.
func TestTheBeatCarriesTheAppsFields(t *testing.T) {
	c := newClock()
	eng, link := tunnel(t, c)
	connected := c.now()
	up(t, eng, link)
	b := newBackend(t, c)
	k := New(Options{
		Engine: eng, Now: c.now, After: c.after, Logf: t.Logf,
		API: func(v Values) Poster {
			return &agent.API{Base: b.srv.URL, Version: v.AppVersion, Platform: v.Platform}
		},
	})
	params := strings.Replace(string(values("https://api.example.test/")), `"connectedMs": 0`,
		`"connectedMs": `+strconv.FormatInt(connected.Add(-time.Minute).UnixMilli(), 10), 1)
	params = strings.Replace(params, `"verifiedMs": 0`,
		`"verifiedMs": `+strconv.FormatInt(connected.UnixMilli(), 10), 1)
	if err := k.ReportAs(json.RawMessage(params)); err != nil {
		t.Fatal(err)
	}
	run(k, c, connected.Add(12*time.Minute), nil)

	got := b.took()
	if len(got) != 2 {
		t.Fatalf("%d calls, want two beats", len(got))
	}
	beat := got[0]
	if beat.path != "/api/v1/devices/"+deviceUUID+"/events" {
		t.Errorf("posted to %q", beat.path)
	}
	if beat.header.Get("X-App-Version") != "2.9.0" || beat.header.Get("X-App-Platform") != "windows" {
		t.Errorf("headers %v", beat.header)
	}
	sentAt := "2026-12-22T09:07:00.000000Z"
	if beat.body["via_tunnel"] != false || beat.body["sent_at"] != sentAt {
		t.Errorf("batch %v, want via_tunnel false and sent_at %s", beat.body, sentAt)
	}
	events := beat.body["events"].([]any)
	e := events[0].(map[string]any)
	want := map[string]any{
		"type":             "heartbeat",
		"app_version":      "2.9.0",
		"platform":         "windows",
		"os_version":       "10.0.26100",
		"attempt_id":       "a1b2c3d4e5f60718",
		"door":             "reality-tcp",
		"strategy":         map[string]any{"transport": "tcp", "security": "reality"},
		"server_host":      "203.0.113.7",
		"duration_seconds": float64(8 * 60),
		"client_ts":        sentAt,
		"diag": map[string]any{
			"keeper":     true,
			"verified_s": float64(7 * 60),
			"moves":      float64(2),
			"failovers":  float64(1),
		},
	}
	// The bytes since the counters were last read: the connect's own check
	// came back through the door, and nothing since.
	down, ok := e["bytes_down"].(float64)
	if up, upOK := e["bytes_up"].(float64); !ok || !upOK || down <= 0 || up < 0 {
		t.Errorf("first beat's bytes: up %v, down %v", e["bytes_up"], e["bytes_down"])
	}
	delete(e, "bytes_up")
	delete(e, "bytes_down")
	if !reflect.DeepEqual(e, want) {
		t.Errorf("beat\n%v\nwant\n%v", e, want)
	}
	next := got[1].body["events"].([]any)[0].(map[string]any)
	if next["bytes_up"] != float64(0) || next["bytes_down"] != float64(0) {
		t.Errorf("second beat's bytes: up %v, down %v, want none counted again", next["bytes_up"], next["bytes_down"])
	}
}

// Beats the backend cannot take now wait, a few at most, and go with the
// next one. Only a batch it refuses as invalid (422) is dropped, as the app
// and the router drop theirs.
func TestBeatsThatCouldNotGoWaitForTheNext(t *testing.T) {
	c := newClock()
	eng, link := tunnel(t, c)
	up(t, eng, link)
	b := newBackend(t, c, 503, 503, 200, 503, 503, 503, 503, 503, 503, 503, 503, 200, 422, 400, 404, 200)
	k := keeperFor(t, eng, c, b, t.Logf)
	start := c.now()
	run(k, c, start.Add(7*time.Minute+15*Every), nil)

	var sizes []int
	for _, call := range b.took() {
		sizes = append(sizes, call.nEvents)
	}
	// Three beats in one call; then eight calls that failed, of which the
	// newest six go; then one refused as invalid, dropped; then two that
	// failed otherwise, kept for the next.
	want := []int{1, 2, 3, 1, 2, 3, 4, 5, 6, 6, 6, 6, 1, 1, 2, 3}
	if !reflect.DeepEqual(sizes, want) {
		t.Fatalf("events in each call %v, want %v", sizes, want)
	}
}

// The values come only for a tunnel that is up, with an https base and a
// device id that is one; relays that are not https or have no pin are left
// out. An error says none of them.
func TestTheKeeperTakesOnlyValuesItCanUse(t *testing.T) {
	c := newClock()
	eng, link := tunnel(t, c)
	k := New(Options{Engine: eng, Now: c.now, After: c.after})
	code := func(err error) string {
		var coded *control.Error
		if errors.As(err, &coded) {
			return coded.Code
		}
		return ""
	}
	if err := k.ReportAs(values("https://api.example.test")); code(err) != control.CodeNotConnected {
		t.Fatalf("no tunnel up: %v, want %s", err, control.CodeNotConnected)
	}
	up(t, eng, link)
	for _, base := range []string{"http://192.0.2.1", "http://api.example.test", "https://", "ftp://192.0.2.1",
		"https://api.example.test/api", "https://u:p@api.example.test", "https://api.example.test?x=1", "api.example.test"} {
		err := k.ReportAs(values(base))
		if code(err) != control.CodeBadRequest {
			t.Errorf("base %q: %v, want %s", base, err, control.CodeBadRequest)
		}
		if err != nil && strings.Contains(err.Error(), deviceUUID) {
			t.Errorf("the refusal quotes the device id: %v", err)
		}
	}
	for _, id := range []string{"../../admin", "a/b", "a b", "a?b=1", strings.Repeat("a", 129)} {
		params := strings.Replace(string(values("https://api.example.test")), deviceUUID, id, 1)
		if err := k.ReportAs(json.RawMessage(params)); code(err) != control.CodeBadRequest {
			t.Errorf("device id %q: %v, want %s", id, err, control.CodeBadRequest)
		}
	}
	if err := k.ReportAs(json.RawMessage(`{"deviceId":"` + deviceUUID + `","apiBase":"https://api.example.test","token":"x"}`)); code(err) != control.CodeBadRequest {
		t.Errorf("a field it does not have: %v, want %s", err, control.CodeBadRequest)
	}
	k.mu.Lock()
	kept := k.values
	k.mu.Unlock()
	if kept != nil {
		t.Fatalf("refused values were kept: %+v", kept)
	}

	params := strings.Replace(string(values("https://api.example.test/")), `"relays": [`,
		`"relays": [{"url": "http://192.0.2.11", "pin": "`+strings.Repeat("ab", 32)+`"}, {"url": "https://192.0.2.12", "pin": "short"}, `, 1)
	if err := k.ReportAs(json.RawMessage(params)); err != nil {
		t.Fatal(err)
	}
	k.mu.Lock()
	kept = k.values
	k.mu.Unlock()
	if kept.APIBase != "https://api.example.test" {
		t.Errorf("base %q", kept.APIBase)
	}
	if want := []agent.Relay{{URL: "https://192.0.2.10:8443", Pin: strings.Repeat("ab", 32)}}; !reflect.DeepEqual(kept.Relays, want) {
		t.Errorf("relays %v, want only the one that passes", kept.Relays)
	}
}

// Run beats on its own, and sends nothing once the app clears its values
// or the tunnel ends. The values go with the tunnel.
func TestNoBeatAfterTheClearOrTheEnd(t *testing.T) {
	c := newClock()
	eng, link := tunnel(t, c)
	up(t, eng, link)
	b := newBackend(t, c)
	k := keeperFor(t, eng, c, b, t.Logf)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go k.Run(ctx)

	beats := func(want int) {
		t.Helper()
		deadline := time.Now().Add(5 * time.Second)
		for len(b.took()) < want && time.Now().Before(deadline) {
			time.Sleep(10 * time.Millisecond)
		}
		// Long enough for a beat that should not come to arrive.
		time.Sleep(200 * time.Millisecond)
		if got := len(b.took()); got != want {
			t.Fatalf("%d beats, want %d", got, want)
		}
	}
	kept := func() bool {
		k.mu.Lock()
		defer k.mu.Unlock()
		return k.values != nil
	}

	c.move(AppSilent)
	beats(1)
	c.move(Every)
	beats(2)

	// Sharing goes off.
	if err := k.ReportAs(nil); err != nil {
		t.Fatal(err)
	}
	if kept() {
		t.Fatal("values kept after the clear")
	}
	c.move(Every)
	k.poke()
	beats(2)

	// Sharing comes on again: the 7 minutes count from the app's last read,
	// long past.
	if err := k.ReportAs(values("https://api.example.test")); err != nil {
		t.Fatal(err)
	}
	beats(3)

	eng.Disconnect()
	deadline := time.Now().Add(5 * time.Second)
	for kept() && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	if kept() {
		t.Fatal("values kept after the tunnel ended")
	}
	c.move(Every)
	k.poke()
	beats(3)

	// A new tunnel has no values until the app sends them.
	up(t, eng, link)
	c.move(AppSilent + Every)
	k.poke()
	beats(3)
}

// The device id goes in the beat's path and nowhere else: not in a line of
// the service's log, whatever the backend answers or the pipe refuses, and
// not in a file.
func TestTheDeviceIDIsInNoLogLineOrFile(t *testing.T) {
	dir := t.TempDir()
	t.Chdir(dir)
	t.Setenv("HOME", dir)
	t.Setenv("TMPDIR", dir)

	c := newClock()
	eng, link := tunnel(t, c)
	logs := engine.NewLogSink(nil, true)
	var mu sync.Mutex
	var lines []string
	logf := func(format string, args ...any) {
		mu.Lock()
		lines = append(lines, fmt.Sprintf(format, args...))
		mu.Unlock()
		logs.Printf(format, args...)
	}

	// The backend answers with the path it was sent to, as an error page
	// can: not found, busy, then a refusal for good. Then a backend that
	// cannot be reached.
	var mu2 sync.Mutex
	answers := []int{http.StatusNotFound, http.StatusServiceUnavailable, http.StatusBadRequest}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu2.Lock()
		answer := http.StatusBadRequest
		if len(answers) > 0 {
			answer, answers = answers[0], answers[1:]
		}
		mu2.Unlock()
		http.Error(w, "device "+r.URL.Path, answer)
	}))
	t.Cleanup(srv.Close)
	gone := httptest.NewServer(http.NotFoundHandler())
	goneURL := gone.URL
	gone.Close()

	k := New(Options{
		Engine: eng, Now: c.now, After: c.after, Logf: logf,
		API: func(v Values) Poster {
			base := srv.URL
			if v.Attempt.Door == "gone" {
				base = goneURL
			}
			return &agent.API{Base: base, Version: v.AppVersion, Platform: v.Platform}
		},
	})
	pipe := &control.Server{Handler: calls.Handler(calls.Options{Engine: eng, Logs: logs, Keeper: k}), Logf: logf}
	addr := `\\.\pipe\FortivaKeeperTest` + strconv.FormatInt(time.Now().UnixNano(), 10)
	if runtime.GOOS != "windows" {
		// Unix-socket paths are short on macOS, so not t.TempDir.
		sock, err := os.MkdirTemp("/tmp", "fk")
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { os.RemoveAll(sock) })
		addr = filepath.Join(sock, "s")
	}
	l, err := control.Listen(addr)
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go func() { _ = pipe.Serve(ctx, l) }()
	call := func(params json.RawMessage) error {
		return control.Call(context.Background(), addr, "reportAs", params, nil)
	}

	// Refused before a tunnel, with a bad base, and with a field it does
	// not have.
	for _, params := range []string{
		string(values("https://api.example.test")),
		string(values("http://api.example.test")),
		`{"deviceId":"` + deviceUUID + `","apiBase":"https://api.example.test","secret":1}`,
	} {
		if call(json.RawMessage(params)) == nil {
			t.Fatalf("reportAs %s was taken", params)
		}
		if params == string(values("https://api.example.test")) {
			up(t, eng, link)
		}
	}
	if err := call(values("https://api.example.test")); err != nil {
		t.Fatal(err)
	}
	start := c.now()
	run(k, c, start.Add(17*time.Minute), nil)
	// Then a backend that cannot be reached.
	if err := call(json.RawMessage(strings.Replace(string(values("https://api.example.test")), "reality-tcp", "gone", 1))); err != nil {
		t.Fatal(err)
	}
	run(k, c, c.now().Add(10*time.Minute), nil)

	mu.Lock()
	defer mu.Unlock()
	if len(lines) < 5 {
		t.Fatalf("only %d log lines; the test should make more:\n%s", len(lines), strings.Join(lines, "\n"))
	}
	for _, line := range append(lines, logs.Tail(0)...) {
		if strings.Contains(line, deviceUUID) {
			t.Errorf("a log line holds the device id: %s", line)
		}
		if strings.Contains(line, "192.0.2.10") || strings.Contains(line, "203.0.113.7") {
			t.Errorf("a log line holds an address the app sent: %s", line)
		}
	}
	_ = filepath.WalkDir(dir, func(path string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() || d.Type()&fs.ModeSocket != 0 {
			return nil
		}
		if raw, err := os.ReadFile(path); err == nil && strings.Contains(string(raw), deviceUUID) {
			t.Errorf("%s holds the device id", path)
		}
		return nil
	})
}

// The values are the attempt behind the tunnel that was up when the app
// sent them. A connect that replaced that tunnel, seen only once the new
// one is up, is another attempt: no beat names the old one.
func TestTheValuesGoWithTheirTunnel(t *testing.T) {
	c := newClock()
	eng, link := tunnel(t, c)
	up(t, eng, link)
	b := newBackend(t, c)
	k := keeperFor(t, eng, c, b, t.Logf)

	up(t, eng, link)
	c.move(AppSilent)
	k.step(context.Background())
	if got := len(b.took()); got != 0 {
		t.Fatalf("%d beats for the tunnel the values came with after it was replaced, want none", got)
	}
	k.mu.Lock()
	kept := k.values
	k.mu.Unlock()
	if kept != nil {
		t.Fatal("values kept for a tunnel that was replaced")
	}
}
