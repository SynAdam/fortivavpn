package engine

import (
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/base64"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// The timed door check (Check.Timed): two requests, the faster of the two
// as the result, and the timeline of Android's timed check. Every door
// here runs in this process on the loopback address; an address that must
// not answer is a documentation address.

// timed is a timed check of link with a wait of ms milliseconds.
func timed(link string, ms int64) Check {
	return Check{Link: link, Timed: true, TimeoutMs: &ms}
}

// field reads a timeline field, -1 when it is missing.
func field(t *testing.T, detail map[string]any, key string) int64 {
	t.Helper()
	v, ok := detail[key]
	if !ok {
		return -1
	}
	n, ok := v.(int64)
	if !ok {
		t.Fatalf("%s is %T, want int64: %v", key, v, detail)
	}
	return n
}

// webAnswering is a web server for the probe whose n-th answer (from 1)
// answer writes. addr is where a door must send the probe to reach it.
func webAnswering(t *testing.T, answer func(n int32, w http.ResponseWriter)) (url, addr string) {
	t.Helper()
	var hits atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		answer(hits.Add(1), w)
	}))
	t.Cleanup(srv.Close)
	port := srv.Listener.Addr().(*net.TCPAddr).Port
	return "http://" + probeHost + ":" + strconv.Itoa(port) + "/generate_204", srv.Listener.Addr().String()
}

// openDoorTimeline checks the timeline of a timed check that passed on a
// door reached over TCP.
func openDoorTimeline(t *testing.T, detail map[string]any, tls bool) {
	t.Helper()
	if detail["timed"] != true || detail["phase"] != "ok" {
		t.Fatalf("want a timed check with phase ok: %v", detail)
	}
	ms, cold := field(t, detail, "ms"), field(t, detail, "coldMs")
	if ms < 0 || cold < ms {
		t.Errorf("ms %d and coldMs %d: the result is the faster request, so never over the first: %v", ms, cold, detail)
	}
	for _, key := range []string{"bootMs", "dialMs", "firstByteMs", "replyMs"} {
		if field(t, detail, key) < 0 {
			t.Errorf("no %s: %v", key, detail)
		}
	}
	if field(t, detail, "dials") < 1 || field(t, detail, "dialFails") != 0 {
		t.Errorf("dials %d, dialFails %d: %v", field(t, detail, "dials"), field(t, detail, "dialFails"), detail)
	}
	if field(t, detail, "bytesOut") <= 0 || field(t, detail, "bytesIn") <= 0 {
		t.Errorf("no bytes counted: %v", detail)
	}
	if first, reply := field(t, detail, "firstByteMs"), field(t, detail, "replyMs"); first > reply {
		t.Errorf("the first byte from the door (%d ms) came after the answer through it (%d ms)", first, reply)
	}
	tlsMs := field(t, detail, "tlsMs")
	switch {
	case tls && tlsMs < 0:
		t.Errorf("a TLS door with no tlsMs: %v", detail)
	case tls && tlsMs > field(t, detail, "replyMs"):
		t.Errorf("the handshake (%d ms) was done after the answer came (%d ms)", tlsMs, field(t, detail, "replyMs"))
	case !tls && tlsMs >= 0:
		t.Errorf("a door without TLS has tlsMs %d", tlsMs)
	}
	if _, ok := detail["dnsMs"]; ok {
		t.Errorf("a door at an address has dnsMs: %v", detail)
	}
	if _, ok := detail["error"]; ok {
		t.Errorf("an open door has an error: %v", detail)
	}
}

// A timed check of a door that answers: both requests reach the web
// server over one connection to the door, and every field Android's timed
// check gives is there.
func TestATimedCheckOfAnOpenDoor(t *testing.T) {
	url, addr, hits := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(url)

	detail := e.CheckDoorDetail(context.Background(), timed(link, 3000))
	openDoorTimeline(t, detail, false)
	if got := hits.Load(); got != 2 {
		t.Errorf("the web server got %d requests, want 2", got)
	}
	if got := field(t, detail, "dials"); got != 1 {
		t.Errorf("the second request opened another connection to the door: %d dials", got)
	}
}

// The result is the faster of the two requests, and coldMs is the first.
func TestATimedCheckGivesTheFasterRequest(t *testing.T) {
	// Far longer than a busy machine holds the fast request up.
	const slow = 2000
	url, addr := webAnswering(t, func(n int32, w http.ResponseWriter) {
		if n == 1 {
			time.Sleep(slow * time.Millisecond)
		}
		w.WriteHeader(http.StatusNoContent)
	})
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(url)

	for _, c := range []Check{timed(link, 10000), {Link: link}} {
		detail := e.CheckDoorDetail(context.Background(), c)
		ms := field(t, detail, "ms")
		if ms < 0 || ms >= slow {
			t.Errorf("timed %v: ms %d, want the second, fast request: %v", c.Timed, ms, detail)
		}
		if c.Timed && field(t, detail, "coldMs") < slow {
			t.Errorf("coldMs %d, want the first, slow request: %v", field(t, detail, "coldMs"), detail)
		}
		if !c.Timed {
			if _, ok := detail["timed"]; ok {
				t.Errorf("an untimed check says timed: %v", detail)
			}
			if _, ok := detail["coldMs"]; ok {
				t.Errorf("an untimed check has a timeline: %v", detail)
			}
		}
	}
}

// A door reads open only when both requests passed: a second request that
// fails fails the check, timed or not, and the timed one says a reply had
// come.
func TestBothRequestsMustPass(t *testing.T) {
	url, addr := webAnswering(t, func(n int32, w http.ResponseWriter) {
		if n%2 == 0 {
			w.WriteHeader(http.StatusInternalServerError)
			return
		}
		w.WriteHeader(http.StatusNoContent)
	})
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(url)

	detail := e.CheckDoorDetail(context.Background(), timed(link, 3000))
	if field(t, detail, "ms") >= 0 || detail["error"] != "probe answered HTTP 500" {
		t.Fatalf("a failed second request: %v", detail)
	}
	if field(t, detail, "coldMs") < 0 || field(t, detail, "replyMs") < 0 || detail["phase"] != "proxy" {
		t.Errorf("want coldMs, replyMs and phase proxy: %v", detail)
	}
	if ms := e.CheckDoor(context.Background(), Check{Link: link}); ms >= 0 {
		t.Errorf("the untimed check passed with a failed second request: %d ms", ms)
	}
}

// An answer that comes after the wait reads closed, with phase "late". The
// second answer comes only once the test ends, so a check that a busy
// machine holds up cannot read it in time. A check that takes over 1.5 times
// its wait fails the test. One that never gives up gets the answer after 20
// seconds, so the test still ends.
func TestAnAnswerAfterTheWaitIsLate(t *testing.T) {
	release := make(chan struct{})
	url, addr := webAnswering(t, func(n int32, w http.ResponseWriter) {
		if n%2 == 0 {
			select {
			case <-release:
			case <-time.After(20 * time.Second):
			}
		}
		w.WriteHeader(http.StatusNoContent)
	})
	// Before the web server closes, which waits for the held answer.
	t.Cleanup(func() { close(release) })
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(url)

	started := time.Now()
	detail := e.CheckDoorDetail(context.Background(), timed(link, 3000))
	if took := time.Since(started); took > 4500*time.Millisecond {
		t.Errorf("the check took %v with a wait of 3000 ms", took)
	}
	if field(t, detail, "ms") >= 0 || detail["error"] != "no answer in 3000 ms" || detail["phase"] != "late" {
		t.Fatalf("want a closed door, the wait's words and phase late: %v", detail)
	}
	if field(t, detail, "coldMs") < 0 {
		t.Errorf("the first request was answered, so coldMs: %v", detail)
	}
}

// lateTimer is a context whose deadline is at but which does not end
// there. A context's own timer can run late on a busy machine, so its Err
// is still nil a moment after the deadline. The HTTP client's timeouts,
// which fetch sets from the deadline, then fire first. Here the context
// never ends, so they always do.
type lateTimer struct {
	context.Context
	at time.Time
}

func (c lateTimer) Deadline() (time.Time, bool) { return c.at, true }

// When the HTTP client's own timeout fires before the check's context
// ends, the check reads the same as when the context ended first: the
// wait's words, and phase "late" because an answer had come (issue #701).
func TestAClientTimeoutBeforeTheDeadlineIsLate(t *testing.T) {
	release := make(chan struct{})
	url, addr := webAnswering(t, func(n int32, w http.ResponseWriter) {
		if n%2 == 0 {
			<-release
		}
		w.WriteHeader(http.StatusNoContent)
	})
	// Before the web server closes, which waits for the held answer.
	t.Cleanup(func() { close(release) })
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(url)

	cfg, err := config.PingAt(link, netip.Addr{})
	if err != nil {
		t.Fatal(err)
	}
	tl := &timeline{}
	inst, err := tl.boot(cfg)
	if err != nil {
		t.Fatal(err)
	}
	const wait = 2000 * time.Millisecond
	ctx := lateTimer{context.Background(), time.Now().Add(wait)}
	out := map[string]any{"ms": int64(-1)}
	e.measure(ctx, ctx, inst, "", 0, url, wait, false, out, tl)
	tl.write(out)
	if field(t, out, "ms") >= 0 || out["error"] != "no answer in 2000 ms" || out["phase"] != "late" {
		t.Fatalf("want a closed door, the wait's words and phase late: %v", out)
	}
	if field(t, out, "coldMs") < 0 || field(t, out, "replyMs") < 0 {
		t.Errorf("the first request was answered, so coldMs and replyMs: %v", out)
	}
}

// Nothing listens: no TCP connection, phase "tcp", every connect failed.
// A documentation address does not answer either way.
func TestATimedCheckWithNoConnection(t *testing.T) {
	url, _, _ := web(t)
	e := testEngine(url)
	for _, link := range []string{
		deadLink(t),
		fmt.Sprintf("vless://%s@192.0.2.1:443?type=tcp&security=none&encryption=none#doc", testUUID),
	} {
		detail := e.CheckDoorDetail(context.Background(), timed(link, 1000))
		if field(t, detail, "ms") >= 0 || detail["phase"] != "tcp" {
			t.Errorf("want phase tcp: %v", detail)
			continue
		}
		dials, fails := field(t, detail, "dials"), field(t, detail, "dialFails")
		if dials < 1 || fails != dials {
			t.Errorf("dials %d, dialFails %d: %v", dials, fails, detail)
		}
		for _, key := range []string{"dialMs", "firstByteMs", "tlsMs", "replyMs", "coldMs"} {
			if _, ok := detail[key]; ok {
				t.Errorf("%s with no connection: %v", key, detail)
			}
		}
		if err, _ := detail["error"].(string); strings.Contains(err, "127.0.0.1") || strings.Contains(err, "192.0.2.1") {
			t.Errorf("the error names an address: %q", err)
		}
	}
}

// A server that takes the connection and never answers: phase "tls" for a
// TLS door, whose handshake was sent and not answered, and "proxy" for a
// door without TLS.
func TestATimedCheckOfASilentServer(t *testing.T) {
	url, _, _ := web(t)
	e := testEngine(url)
	plain, _ := silentDoor(t)
	tls := strings.Replace(plain, "security=none", "security=tls&sni=door.example.net", 1)

	for _, c := range []struct {
		link, phase string
	}{{tls, "tls"}, {plain, "proxy"}} {
		detail := e.CheckDoorDetail(context.Background(), timed(c.link, 1000))
		if field(t, detail, "ms") >= 0 || detail["phase"] != c.phase {
			t.Errorf("want phase %s: %v", c.phase, detail)
		}
		if field(t, detail, "dialMs") < 0 || field(t, detail, "bytesOut") <= 0 || field(t, detail, "bytesIn") != 0 {
			t.Errorf("connected, sent and read nothing: %v", detail)
		}
		if _, ok := detail["firstByteMs"]; ok {
			t.Errorf("a silent server sent a first byte: %v", detail)
		}
	}
}

// A door behind TLS: the handshake is timed.
func TestATimedCheckOfATLSDoor(t *testing.T) {
	url, addr, _ := web(t)
	const name = "door.example.net"
	link, pin := tlsDoor(t, addr, name)
	e := testEngine(url)
	entry := editEntry(t, doorEntry(t, link, "tcp"), func(e map[string]any) {
		stream := outboundOf(e)["streamSettings"].(map[string]any)
		stream["security"] = "tls"
		stream["tlsSettings"] = map[string]any{"serverName": name, "pinnedPeerCertSha256": pin}
	})
	c := timed(link, 3000)
	c.DoorOutbound = entry
	openDoorTimeline(t, e.CheckDoorDetail(context.Background(), c), true)

	// With the app's split, the hello goes out in pieces and reads the same.
	c.Splitter = "tlshello,10-20,1-2"
	openDoorTimeline(t, e.CheckDoorDetail(context.Background(), c), true)
}

// transportDoor is a VLESS door in this process with stream settings of
// its own, sending everything it carries to target. It returns its port.
func transportDoor(t *testing.T, target string, stream map[string]any) int {
	t.Helper()
	port := freePort(t)
	startRaw(t, map[string]any{
		"inbounds": []any{map[string]any{
			"tag": "door", "protocol": "vless", "listen": "127.0.0.1", "port": port,
			"settings":       map[string]any{"clients": []any{map[string]any{"id": testUUID}}, "decryption": "none"},
			"streamSettings": stream,
		}},
		"outbounds": []any{map[string]any{"tag": "out", "protocol": "freedom", "settings": map[string]any{
			"redirect":   target,
			"finalRules": []any{map[string]any{"action": "allow"}},
		}}},
	})
	return port
}

// realityKeys is a made-up REALITY key pair, as the server and the link
// write them.
func realityKeys(t *testing.T) (private, public string) {
	t.Helper()
	key, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	enc := base64.RawURLEncoding
	return enc.EncodeToString(key.Bytes()), enc.EncodeToString(key.PublicKey().Bytes())
}

// Every transport the doors use carries the check's identity to the
// connections the core opens, including gRPC, which makes its connections
// on contexts of its own. Without it a check would see no connection.
func TestATimedCheckSeesItsConnectionsOnEveryTransport(t *testing.T) {
	url, addr, _ := web(t)
	e := testEngine(url)

	// The site a REALITY door borrows its handshake from.
	site := httptest.NewUnstartedServer(http.NotFoundHandler())
	site.EnableHTTP2 = true
	site.StartTLS()
	t.Cleanup(site.Close)
	private, public := realityKeys(t)
	reality := func(network string, settings map[string]any) map[string]any {
		stream := map[string]any{
			"network": network, "security": "reality",
			"realitySettings": map[string]any{
				"target": site.Listener.Addr().String(), "serverNames": []any{"door.example.net"},
				"privateKey": private, "shortIds": []any{""},
			},
		}
		for k, v := range settings {
			stream[k] = v
		}
		return stream
	}
	realityQuery := "security=reality&sni=door.example.net&fp=chrome&pbk=" + public
	// A REALITY server reads the borrowed site's handshake once, on its
	// first connection, and that connection can wait for it. One check
	// through a door of its own goes first, and its result is not read.
	warm := transportDoor(t, addr, reality("tcp", nil))
	e.CheckDoorDetail(context.Background(), Check{
		Link: fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&%s&encryption=none#warm", testUUID, warm, realityQuery),
	})

	for _, c := range []struct {
		name   string
		stream map[string]any
		query  string
		tls    bool
	}{
		{"ws", map[string]any{"network": "ws", "wsSettings": map[string]any{"path": "/ws"}}, "type=ws&path=%2Fws&security=none", false},
		{"httpupgrade", map[string]any{"network": "httpupgrade", "httpupgradeSettings": map[string]any{"path": "/up"}}, "type=httpupgrade&path=%2Fup&security=none", false},
		{"grpc", map[string]any{"network": "grpc", "grpcSettings": map[string]any{"serviceName": "svc"}}, "type=grpc&serviceName=svc&security=none", false},
		{"xhttp", map[string]any{"network": "xhttp", "xhttpSettings": map[string]any{"path": "/x"}}, "type=xhttp&path=%2Fx&security=none", false},
		{"reality", reality("tcp", nil), "type=tcp&" + realityQuery, true},
		{"grpc-reality", reality("grpc", map[string]any{"grpcSettings": map[string]any{"serviceName": "svc"}}), "type=grpc&serviceName=svc&" + realityQuery, true},
		{"xhttp-reality", reality("xhttp", map[string]any{"xhttpSettings": map[string]any{"path": "/x"}}), "type=xhttp&path=%2Fx&" + realityQuery, true},
	} {
		t.Run(c.name, func(t *testing.T) {
			if raceDetector && strings.Contains(c.name, "xhttp") {
				// Xray-core's xhttp client races with itself
				// (splithttp.WaitReadCloser), in an untimed check too.
				t.Skip("Xray-core's xhttp client has a data race of its own")
			}
			port := transportDoor(t, addr, c.stream)
			link := fmt.Sprintf("vless://%s@127.0.0.1:%d?%s&encryption=none#%s", testUUID, port, c.query, c.name)
			openDoorTimeline(t, e.CheckDoorDetail(context.Background(), timed(link, 5000)), c.tls)
		})
	}
}

// Timed checks that run at once each see only their own connections.
func TestTimedChecksAtOnceKeepTheirOwnConnections(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(url)

	var wg sync.WaitGroup
	results := make([]map[string]any, 12)
	links := make([]string, len(results))
	for i := range results {
		links[i] = link
		if i%2 == 1 {
			links[i] = deadLink(t)
		}
	}
	for i := range results {
		wg.Add(1)
		go func() {
			defer wg.Done()
			results[i] = e.CheckDoorDetail(context.Background(), timed(links[i], 5000))
		}()
	}
	wg.Wait()
	for i, detail := range results {
		dials, fails := field(t, detail, "dials"), field(t, detail, "dialFails")
		if i%2 == 0 {
			if detail["phase"] != "ok" || dials != 1 || fails != 0 {
				t.Errorf("open door %d: %v", i, detail)
			}
		} else if detail["phase"] != "tcp" || dials < 1 || fails != dials {
			t.Errorf("closed door %d: %v", i, detail)
		}
	}
	empty := true
	traces.Range(func(any, any) bool { empty = false; return false })
	if !empty {
		t.Error("a check left its trace registered")
	}
}

// A door named by a host: the timed check looks the name up as the tunnel
// does, times it, and dials the address.
func TestATimedCheckTimesTheLookup(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	named := strings.Replace(link, "@127.0.0.1:", "@door.example.net:", 1)
	var asked atomic.Int32
	e := New(Options{
		PingURL: url,
		Resolve: func(context.Context, string) ([]netip.Addr, error) {
			asked.Add(1)
			time.Sleep(30 * time.Millisecond)
			return []netip.Addr{netip.MustParseAddr("127.0.0.1")}, nil
		},
	})
	detail := e.CheckDoorDetail(context.Background(), timed(named, 3000))
	if detail["phase"] != "ok" || field(t, detail, "dnsMs") < 30 {
		t.Fatalf("want an open door with dnsMs of 30 or more: %v", detail)
	}
	if asked.Load() != 1 {
		t.Errorf("the name was looked up %d times", asked.Load())
	}

	// A name that does not resolve: no connection was tried.
	e = New(Options{PingURL: url, Resolve: func(context.Context, string) ([]netip.Addr, error) {
		return nil, errors.New("no such host")
	}})
	detail = e.CheckDoorDetail(context.Background(), timed(named, 3000))
	if detail["ms"].(int64) >= 0 || detail["tcp"] != "dns" || field(t, detail, "dnsMs") < 0 {
		t.Errorf("an unknown name: %v", detail)
	}
	if _, ok := detail["phase"]; ok {
		t.Errorf("a check that dialled nothing has a phase: %v", detail)
	}

	// While the checks are bound, the name goes to the bound interface's
	// resolver, and its lookup is timed too, failed or not. The door is on
	// the loopback address, which the binding leaves alone.
	var bound atomic.Int32
	answer := true
	setCheckBinding(1, func(context.Context, string) ([]netip.Addr, error) {
		bound.Add(1)
		time.Sleep(30 * time.Millisecond)
		if !answer {
			return nil, errors.New("no such host")
		}
		return []netip.Addr{netip.MustParseAddr("127.0.0.1")}, nil
	})
	t.Cleanup(func() { setCheckBinding(0, nil) })
	detail = e.CheckDoorDetail(context.Background(), timed(named, 3000))
	if detail["phase"] != "ok" || field(t, detail, "dnsMs") < 30 || bound.Load() != 1 {
		t.Errorf("bound: want an open door, dnsMs of 30 or more and one bound lookup: %v, %d lookups", detail, bound.Load())
	}
	answer = false
	detail = e.CheckDoorDetail(context.Background(), timed(named, 3000))
	if detail["tcp"] != "dns" || field(t, detail, "dnsMs") < 30 {
		t.Errorf("bound, an unknown name: %v", detail)
	}
}

// Without the engine's dialer in place the check runs, untimed.
func TestATimedCheckWithoutTheDialerRunsUntimed(t *testing.T) {
	InstallDoorTrace()
	dialerInstalled.Store(false)
	t.Cleanup(func() { dialerInstalled.Store(true) })
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()

	detail := testEngine(url).CheckDoorDetail(context.Background(), timed(link, 3000))
	if field(t, detail, "ms") < 0 {
		t.Fatalf("the check failed: %v", detail)
	}
	for _, key := range []string{"timed", "phase", "coldMs", "dials"} {
		if _, ok := detail[key]; ok {
			t.Errorf("%s without the dialer: %v", key, detail)
		}
	}
}

// A dialer hook registered after the engine's dialer is in place still
// runs, and is not an error.
func TestAHookAfterTheDialerIsNoError(t *testing.T) {
	InstallDoorTrace()
	var ran atomic.Bool
	if err := registerDialerHook(func(network, address string, c syscall.RawConn) error {
		ran.Store(true)
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	if ms := testEngine(url).CheckDoor(context.Background(), Check{Link: link}); ms < 0 {
		t.Fatal("the check failed")
	}
	if !ran.Load() {
		t.Error("the hook did not run")
	}
	if err := registerDialerHook(nil); err == nil {
		t.Error("a nil hook was taken")
	}
}
