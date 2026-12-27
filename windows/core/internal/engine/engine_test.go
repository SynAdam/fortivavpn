package engine

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"reflect"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	xlog "github.com/xtls/xray-core/common/log"
	"github.com/xtls/xray-core/features/stats"
	"github.com/xtls/xray-core/proxy/autoselect"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

func TestMain(m *testing.M) {
	// A child of TestTheNextRunKeepsARealCrash, which crashes.
	if dir := os.Getenv(crashDirEnv); dir != "" {
		crashChild(dir)
	}
	// The engine's dialer, as the desktop service and the iOS binding put
	// it in place before anything dials. The timed checks need it.
	InstallDoorTrace()
	// A test built for another PC, as the Windows e2e workflow builds them,
	// is told where the routing data is.
	if dir := os.Getenv("XRAY_LOCATION_ASSET"); dir != "" {
		os.Exit(m.Run())
	}
	assets, err := filepath.Abs("../../.assets")
	if err != nil {
		panic(err)
	}
	if _, err := os.Stat(filepath.Join(assets, "geosite.dat")); err != nil {
		fmt.Fprintln(os.Stderr, "run windows/core/stage.sh first: it stages the routing data these tests build against")
		os.Exit(1)
	}
	os.Setenv("XRAY_LOCATION_ASSET", assets)
	os.Exit(m.Run())
}

const testUUID = "11111111-2222-3333-4444-555555555555"

// probeHost is a name no routing list holds, so a request for it goes to the
// door rather than straight out the way a private address would. Only the
// test server knows where it is.
const probeHost = "probe.fortiva-e2e.net"

func freePort(t *testing.T) int {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	return l.Addr().(*net.TCPAddr).Port
}

// door is a VLESS server in this process, standing in for a Fortiva server:
// it accepts testUUID and sends everything it carries to target, which is
// how probeHost reaches the test's web server without any resolver knowing
// the name.
func door(t *testing.T, target string) (link string, closeDoor func()) {
	t.Helper()
	port := freePort(t)
	inst, err := startInstance(&xray.Config{
		Inbounds: []xray.Inbound{{
			Tag: "door", Protocol: "vless", Listen: "127.0.0.1", Port: port,
			Settings: map[string]any{"clients": []any{map[string]any{"id": testUUID}}, "decryption": "none"},
		}},
		Outbounds: []xray.Outbound{{Tag: "out", Protocol: "freedom", Settings: map[string]any{
			"redirect": target,
			// A server refuses to send its clients to its own private
			// addresses unless told otherwise, and the web server is one.
			"finalRules": []any{map[string]any{"action": "allow"}},
		}}},
	})
	if err != nil {
		t.Fatal(err)
	}
	link = fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none&encryption=none#test", testUUID, port)
	return link, func() { _ = inst.Close() }
}

// web answers the probe the doors are checked with, and counts the answers.
// addr is where a door must send the probe to reach it.
func web(t *testing.T) (url, addr string, hits *atomic.Int32) {
	t.Helper()
	return startWeb(t, false)
}

// quietWeb is web, except that it never answers a TLS handshake. The door
// group measures its doors with an https page (config.ProbeURL), which
// every test door sends here too. web answers it with a plain HTTP error,
// so the group counts the door as failed at once and can move to another
// one, and the error's bytes reach the door's counters whenever the probe
// ends. With quietWeb the group stays on the first door, and only what the
// test fetches goes through it.
func quietWeb(t *testing.T) (url, addr string, hits *atomic.Int32) {
	t.Helper()
	return startWeb(t, true)
}

func startWeb(t *testing.T, holdTLS bool) (url, addr string, hits *atomic.Int32) {
	t.Helper()
	hits = new(atomic.Int32)
	srv := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/generate_204" {
			hits.Add(1)
			w.WriteHeader(http.StatusNoContent)
			return
		}
		http.NotFound(w, r)
	}))
	if holdTLS {
		srv.Listener = heldTLS{srv.Listener}
	}
	srv.Start()
	t.Cleanup(srv.Close)
	port := srv.Listener.Addr().(*net.TCPAddr).Port
	return "http://" + probeHost + ":" + strconv.Itoa(port) + "/generate_204", srv.Listener.Addr().String(), hits
}

// heldTLS is a listener whose connections never answer a TLS handshake:
// a connection that begins with one reads nothing more until it closes.
type heldTLS struct{ net.Listener }

func (l heldTLS) Accept() (net.Conn, error) {
	c, err := l.Listener.Accept()
	if err != nil {
		return nil, err
	}
	return &heldConn{Conn: c}, nil
}

type heldConn struct {
	net.Conn
	begun bool
}

func (c *heldConn) Read(b []byte) (int, error) {
	n, err := c.Conn.Read(b)
	handshake := !c.begun && n > 0 && b[0] == 0x16
	c.begun = c.begun || n > 0
	for handshake && err == nil {
		_, err = c.Conn.Read(b)
	}
	if handshake {
		return 0, err
	}
	return n, err
}

func testEngine(url string) *Engine {
	return New(Options{
		VerifyURLs:    []string{url},
		VerifyTimeout: 5 * time.Second,
		PingURL:       url,
		Resolve: func(context.Context, string) ([]netip.Addr, error) {
			return nil, errors.New("no lookups in this test")
		},
	})
}

// settle waits for the attempt that started at seq to end.
func settle(t *testing.T, e *Engine, seq uint64) Status {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	for {
		st := e.Watch(ctx, seq)
		if ctx.Err() != nil {
			t.Fatalf("still %s after 20s", st.State)
		}
		if st.State != Connecting {
			return st
		}
		seq = st.Seq
	}
}

func TestConnectVerifyAndDisconnect(t *testing.T) {
	url, addr, hits := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(url)

	st, err := e.Connect(config.Request{Link: link})
	if err != nil {
		t.Fatal(err)
	}
	if st.State != Connecting {
		t.Fatalf("connect returned %s, want connecting", st.State)
	}
	st = settle(t, e, st.Seq)
	if st.State != Connected {
		t.Fatalf("state %s (%s: %s), want connected", st.State, st.Reason, st.Error)
	}
	if hits.Load() == 0 {
		t.Error("the probe never reached the web server through the door")
	}

	// Only the download is asserted: on plain TCP without TLS, which this
	// stand-in door is and no Fortiva door is, the core takes a direct copy
	// path that skips the upload counter. Over TLS both directions count.
	stats := e.TunnelStats()
	if _, ok := stats["bytes_up"].(int64); !ok {
		t.Errorf("no upload reading: %v", stats)
	}
	if down, _ := stats["bytes_down"].(int64); down <= 0 {
		t.Errorf("verification traffic not counted: %v", stats)
	}
	if again := e.TunnelStats(); again["bytes_up"] != int64(0) || again["bytes_down"] != int64(0) {
		t.Errorf("counters should restart at every read: %v", again)
	}

	if ms := e.RealPing(context.Background(), link); ms < 0 {
		t.Errorf("door check failed on a working door: %d", ms)
	}
	detail := e.RealPingDetail(context.Background(), link)
	if ms, _ := detail["ms"].(int64); ms < 0 {
		t.Errorf("detailed check failed: %v", detail)
	}
	if _, ok := detail["tcp"]; ok {
		t.Errorf("a passing check needs no TCP verdict: %v", detail)
	}

	st = e.Disconnect()
	if st.State != Disconnected {
		t.Errorf("after disconnect: %s", st.State)
	}
	if e.TunnelStats() != nil {
		t.Error("no stats without a tunnel")
	}
}

// With no one signed in to Windows, the service closes the tunnel, and the
// app reads why at its next start.
func TestNoOneSignedInClosesTheTunnel(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(url)

	idle := e.Status()
	if st := e.SignedOut(); st.Seq != idle.Seq || st.State != Disconnected {
		t.Fatalf("with no tunnel: %+v, want the status left as %+v", st, idle)
	}

	st, err := e.Connect(config.Request{Link: link})
	if err != nil {
		t.Fatal(err)
	}
	if st = settle(t, e, st.Seq); st.State != Connected {
		t.Fatalf("state %s (%s: %s), want connected", st.State, st.Reason, st.Error)
	}
	st = e.SignedOut()
	if st.State != Disconnected || st.Reason != ReasonSignedOut {
		t.Errorf("after the sign-out: %s %q, want disconnected %q", st.State, st.Reason, ReasonSignedOut)
	}
	if e.TunnelStats() != nil {
		t.Error("the tunnel is still there")
	}
	if again := e.SignedOut(); again.Seq != st.Seq {
		t.Errorf("a second check changed the status: %+v", again)
	}
}

// through fetches a page as a program on the PC does: from an address, with
// the site's name only in what it sends (the HTTP Host header, or the TLS
// hello's server name), through an inbound that sniffs as the TUN inbound
// does. The address is the default resolver's, port 80 or 443, which no
// routing list holds, so the connection is the door's to carry.
func through(t *testing.T, e *Engine, name string, secure bool) (int, error) {
	t.Helper()
	inst := e.running().inst
	if inst == nil {
		t.Fatal("no tunnel")
	}
	built, err := config.Build(context.Background(), config.Request{
		Link: "vless://" + testUUID + "@127.0.0.1:1?type=tcp&security=none",
	}, nil)
	if err != nil {
		t.Fatal(err)
	}
	port := freePort(t)
	err = addInbound(inst, xray.Inbound{
		Tag: "socks" + strconv.Itoa(port), Protocol: "socks", Listen: "127.0.0.1", Port: port,
		Settings: xray.SocksSettings{Auth: "noauth"}, Sniffing: built.Tun.Sniffing,
	})
	if err != nil {
		t.Fatal(err)
	}
	proxy, _ := url.Parse("socks5://127.0.0.1:" + strconv.Itoa(port))
	client := &http.Client{Timeout: 10 * time.Second, Transport: &http.Transport{
		Proxy:             http.ProxyURL(proxy),
		DisableKeepAlives: true,
		TLSClientConfig:   &tls.Config{ServerName: name, InsecureSkipVerify: true},
	}}
	scheme := "http://"
	if secure {
		scheme = "https://"
	}
	req, err := http.NewRequest(http.MethodGet, scheme+config.DefaultDNS+"/generate_204", nil)
	if err != nil {
		t.Fatal(err)
	}
	req.Host = name
	resp, err := client.Do(req)
	if err != nil {
		return 0, err
	}
	resp.Body.Close()
	return resp.StatusCode, nil
}

// With the setting that blocks adult content on, a site of the list does
// not load through the tunnel, over HTTP or HTTPS, through one door or a
// group, while any other site does. Off, it loads as any other site.
func TestAdultSitesDoNotLoadWithTheSettingOn(t *testing.T) {
	var pages atomic.Int32
	site := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		pages.Add(1)
		w.WriteHeader(http.StatusNoContent)
	})
	plain := httptest.NewServer(site)
	defer plain.Close()
	secure := httptest.NewTLSServer(site)
	defer secure.Close()
	plainDoor, closePlain := door(t, plain.Listener.Addr().String())
	defer closePlain()
	secureDoor, closeSecure := door(t, secure.Listener.Addr().String())
	defer closeSecure()

	for _, tls := range []bool{false, true} {
		for _, on := range []bool{false, true} {
			for _, group := range []bool{false, true} {
				link, probe := plainDoor, "http://"+probeHost+"/generate_204"
				if tls {
					link, probe = secureDoor, "https://"+probeHost+"/generate_204"
				}
				what := fmt.Sprintf("tls %v, setting %v, group %v", tls, on, group)
				e := New(Options{
					VerifyURLs: []string{probe}, PingURL: probe,
					Resolve: func(context.Context, string) ([]netip.Addr, error) { return nil, errors.New("no lookups") },
				})
				// Started without Connect, whose check of a door refuses the
				// secure server's certificate.
				req := config.Request{Link: link, BlockAdult: on}
				if group {
					req.Alternates = []string{link}
				}
				built, err := config.Build(context.Background(), req, nil)
				if err != nil {
					t.Fatal(err)
				}
				inst, err := startInstance(built.Config)
				if err != nil {
					t.Fatalf("%s: %v", what, err)
				}
				e.inst, e.doors = inst, built.Doors

				for _, name := range []string{"www.pornhub.com", "example.com"} {
					before := pages.Load()
					code, err := through(t, e, name, tls)
					loaded := err == nil && code == http.StatusNoContent && pages.Load() > before
					want := !on || name == "example.com"
					if loaded != want {
						t.Errorf("%s: %s loaded %v, want %v (HTTP %d, %v)", what, name, loaded, want, code, err)
					}
					if !want && pages.Load() != before {
						t.Errorf("%s: %s reached its server", what, name)
					}
				}
				e.Disconnect()
			}
		}
	}
}

// When the core refuses the group of doors, the engine tries the chosen
// door alone, and that tunnel must keep the setting.
func TestTheChosenDoorAloneKeepsTheSetting(t *testing.T) {
	url, addr, hits := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(url)
	// A standby door that reads as a link and that the core refuses.
	refused := "vless://" + testUUID + "@127.0.0.1:1?type=tcp&security=reality&sni=example.com&fp=chrome&pbk=bad&sid=00"
	st, err := e.Connect(config.Request{Link: link, Alternates: []string{refused}, BlockAdult: true})
	if err != nil {
		t.Fatal(err)
	}
	if st = settle(t, e, st.Seq); st.State != Connected || st.Doors != 1 {
		t.Fatalf("state %s with %d doors (%s: %s), want one door", st.State, st.Doors, st.Reason, st.Error)
	}
	defer e.Disconnect()
	before := hits.Load()
	if code, err := through(t, e, "www.pornhub.com", false); hits.Load() != before {
		t.Errorf("the site loaded: HTTP %d, %v", code, err)
	}
	if code, err := through(t, e, "example.com", false); hits.Load() != before+1 {
		t.Errorf("another site did not load: HTTP %d, %v", code, err)
	}
}

// The door report carries each door's penalty, as Android's does, so the
// backend can read what the group was told next to what it chose.
func TestTheDoorReportCarriesThePenalties(t *testing.T) {
	url, addr, _ := web(t)
	first, closeFirst := door(t, addr)
	defer closeFirst()
	second, closeSecond := door(t, addr)
	defer closeSecond()
	e := testEngine(url)

	st, err := e.Connect(config.Request{Link: first, Alternates: []string{second}, Penalties: []int64{0, 1500}})
	if err != nil {
		t.Fatal(err)
	}
	if st = settle(t, e, st.Seq); st.State != Connected {
		t.Fatalf("state %s (%s: %s), want connected", st.State, st.Reason, st.Error)
	}
	defer e.Disconnect()

	raw, _ := e.TunnelStats()["door_status"].(string)
	var report struct {
		Doors []struct {
			Index     int   `json:"index"`
			PenaltyMs int64 `json:"penalty_ms"`
		} `json:"doors"`
	}
	if err := json.Unmarshal([]byte(raw), &report); err != nil {
		t.Fatalf("door_status %q: %v", raw, err)
	}
	got := map[int]int64{}
	for _, d := range report.Doors {
		got[d.Index] = d.PenaltyMs
	}
	if want := map[int]int64{0: 0, 1: 1500}; !reflect.DeepEqual(got, want) {
		t.Errorf("penalties by door %v, want %v", got, want)
	}
}

// The door report says what the door in use carried down since the tunnel
// started, the bytes another reader took from the counters included, so
// the app can tell a door that carried data when it did not read every
// byte itself (clients #590).
func TestTheDoorReportCountsWhatEveryReaderTook(t *testing.T) {
	// The sums below hold only when nothing but this test's fetches goes
	// through the doors, and the group stays on one door (quietWeb).
	url, addr, _ := quietWeb(t)
	first, closeFirst := door(t, addr)
	defer closeFirst()
	second, closeSecond := door(t, addr)
	defer closeSecond()
	e := testEngine(url)

	st, err := e.Connect(config.Request{Link: first, Alternates: []string{second}})
	if err != nil {
		t.Fatal(err)
	}
	if st = settle(t, e, st.Seq); st.State != Connected {
		t.Fatalf("state %s (%s: %s), want connected", st.State, st.Reason, st.Error)
	}
	defer e.Disconnect()

	inUse := func(read map[string]any) (int, int64) {
		t.Helper()
		raw, _ := read["door_status"].(string)
		var report struct {
			InUseDown *int64 `json:"in_use_down"`
		}
		if err := json.Unmarshal([]byte(raw), &report); err != nil {
			t.Fatalf("door_status %q: %v", raw, err)
		}
		if report.InUseDown == nil {
			t.Fatalf("no in_use_down in %s", raw)
		}
		index, ok := read["door_index"].(int)
		if !ok {
			t.Fatalf("no door_index in %v", read)
		}
		return index, *report.InUseDown
	}

	index, before := inUse(e.TunnelStats())
	// Another reader takes the counters, as the session readings do.
	if code, err := through(t, e, "example.com", false); code != http.StatusNoContent {
		t.Fatalf("no page through the tunnel: HTTP %d, %v", code, err)
	}
	run := e.running()
	taken, ok := doorTraffic(run.inst.GetFeature(stats.ManagerType()), run.tally)
	if !ok || taken[index].down <= 0 {
		t.Fatalf("the other reader took %v from door %d, want bytes down", taken, index)
	}
	read := e.TunnelStats()
	// What this read took itself, from every door: at most a probe's
	// bytes, since nothing else went through the tunnel.
	down, _ := read["bytes_down"].(int64)
	want := before + taken[index].down
	if again, after := inUse(read); again != index || after < want || after > want+down {
		t.Errorf("door %d carried %d, then %d: want %d to %d, with the %d bytes the other reader took",
			again, before, after, want, want+down, taken[index].down)
	}
}

func TestDeadDoorFails(t *testing.T) {
	url, _, _ := web(t)
	e := testEngine(url)
	dead := fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none#dead", testUUID, freePort(t))

	st, err := e.Connect(config.Request{Link: dead})
	if err != nil {
		t.Fatal(err)
	}
	st = settle(t, e, st.Seq)
	if st.State != Failed || st.Reason != ReasonVerify {
		t.Errorf("state %s reason %q, want failed/verify", st.State, st.Reason)
	}
	// Nothing came back, and the core can say so (#591).
	if end := st.VerifyEnd; end == nil || *end != (VerifyEnd{Down: 0, Door: 0}) {
		t.Errorf("verify end %+v, want 0 bytes on door 0", end)
	}

	detail := e.RealPingDetail(context.Background(), dead)
	if detail["ms"] != int64(-1) || detail["tcp"] != "refused" {
		t.Errorf("detail %v, want ms -1 and tcp refused", detail)
	}
	if detail["error"] == "" || detail["error"] == nil {
		t.Errorf("a failed check should say why: %v", detail)
	}
}

// A door that carries an answer nobody can use fails with the bytes that
// came back, and which door of the group they came through (#591). The app
// and the status page never see either: the status carries them for the
// agent alone.
func TestAFailedVerifySaysWhatCameBack(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		http.Error(w, strings.Repeat("no", 400), http.StatusServiceUnavailable)
	}))
	defer srv.Close()
	addr := srv.Listener.Addr().String()
	link, closeDoor := door(t, addr)
	defer closeDoor()
	standby, closeStandby := door(t, addr)
	defer closeStandby()
	_, port, _ := net.SplitHostPort(addr)
	e := testEngine("http://" + probeHost + ":" + port + "/generate_204")

	for _, alternates := range [][]string{nil, {standby}} {
		st, err := e.Connect(config.Request{Link: link, Alternates: alternates})
		if err != nil {
			t.Fatal(err)
		}
		st = settle(t, e, st.Seq)
		if st.State != Failed || st.Reason != ReasonVerify {
			t.Fatalf("state %s reason %q, want failed/verify", st.State, st.Reason)
		}
		end := st.VerifyEnd
		if end == nil || end.Down < 800 || end.Door < 0 || end.Door > len(alternates) {
			t.Errorf("with %d alternates the verify ended with %+v, want at least the page's 800 bytes, and a door", len(alternates), end)
		}
		if raw, _ := json.Marshal(st); strings.Contains(strings.ToLower(string(raw)), "verifyend") {
			t.Errorf("the status says it to the app: %s", raw)
		}
		// The next status says nothing of it.
		if st = e.Disconnect(); st.VerifyEnd != nil {
			t.Errorf("after a disconnect the status still has %+v", st.VerifyEnd)
		}
	}
}

// When the group is on a standby door as the verify gives up, that is the
// door named, and the bytes are still those of all doors together: here the
// page came through the first one (#591).
func TestAFailedVerifyNamesTheStandbyTheGroupIsOn(t *testing.T) {
	srv := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		if !autoselect.PinMember(config.ProxyTag, config.MemberTag(1)) {
			t.Error("the group did not take the standby door")
		}
		http.Error(w, strings.Repeat("no", 400), http.StatusServiceUnavailable)
	}))
	// As in quietWeb: the group's own probes do not end during the test. A
	// first door they had found dead would be chosen again once this page
	// came through it.
	srv.Listener = heldTLS{srv.Listener}
	srv.Start()
	defer srv.Close()
	addr := srv.Listener.Addr().String()
	link, closeDoor := door(t, addr)
	defer closeDoor()
	standby, closeStandby := door(t, addr)
	defer closeStandby()
	_, port, _ := net.SplitHostPort(addr)
	e := testEngine("http://" + probeHost + ":" + port + "/generate_204")

	st, err := e.Connect(config.Request{Link: link, Alternates: []string{standby}})
	if err != nil {
		t.Fatal(err)
	}
	st = settle(t, e, st.Seq)
	if st.State != Failed || st.Reason != ReasonVerify {
		t.Fatalf("state %s reason %q, want failed/verify", st.State, st.Reason)
	}
	if end := st.VerifyEnd; end == nil || end.Door != 1 || end.Down < 800 {
		t.Errorf("the verify ended with %+v, want door 1 and at least the page's 800 bytes", end)
	}
}

// The engine checks the doors before the tunnel is up, and the counters
// hold those bytes. Every read says how many, so the app can tell them from
// what came down since (#591).
func TestTheStatsSayWhatCameDownBeforeTheTunnelWasUp(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(url)
	for _, sample := range []int64{0, 1000} {
		st, err := e.Connect(config.Request{Link: link, SessionSampleMs: sample, SessionStallMs: 3 * sample})
		if err != nil {
			t.Fatal(err)
		}
		if st = settle(t, e, st.Seq); st.State != Connected {
			t.Fatalf("state %s (%s: %s), want connected", st.State, st.Reason, st.Error)
		}
		if sample > 0 {
			// A read takes a fresh reading only a second after the last one.
			time.Sleep(1100 * time.Millisecond)
		}
		first := e.TunnelStats()
		before, _ := first["down_before_up"].(int64)
		if down, _ := first["bytes_down"].(int64); before <= 0 || down != before {
			t.Errorf("sample %d: %d bytes down, %d of them before the tunnel was up: want the same, above 0", sample, down, before)
		}
		if code, err := through(t, e, "example.com", false); code != http.StatusNoContent {
			t.Fatalf("no page through the tunnel: HTTP %d, %v", code, err)
		}
		if again := e.TunnelStats(); again["down_before_up"] != before {
			t.Errorf("sample %d: a later read says %v before the tunnel was up, want %d again", sample, again["down_before_up"], before)
		}
		e.Disconnect()
	}
}

func TestBadLinkIsRefusedAtOnce(t *testing.T) {
	e := testEngine("http://unused.invalid/")
	before := e.Status()
	_, err := e.Connect(config.Request{Link: "vmess://whatever"})
	var coded *control.Error
	if !errors.As(err, &coded) || coded.Code != control.CodeInvalidLink {
		t.Fatalf("got %v, want %s", err, control.CodeInvalidLink)
	}
	if after := e.Status(); after.Seq != before.Seq {
		t.Errorf("a refused link must not change the state: %+v", after)
	}
}

func TestConnectReplacesTheRunningTunnel(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	e := testEngine(url)

	st, _ := e.Connect(config.Request{Link: link})
	if st = settle(t, e, st.Seq); st.State != Connected {
		t.Fatalf("first connect: %s %s", st.State, st.Error)
	}
	first := e.running().inst

	st, _ = e.Connect(config.Request{Link: link})
	if st = settle(t, e, st.Seq); st.State != Connected {
		t.Fatalf("second connect: %s %s", st.State, st.Error)
	}
	second := e.running().inst
	if first == second {
		t.Error("the second connect kept the first instance")
	}
	if first.IsRunning() {
		t.Error("the replaced instance is still running")
	}
	e.Disconnect()
}

func TestLogTail(t *testing.T) {
	sink := NewLogSink(nil, false)
	for i := range ringLines + 5 {
		sink.Printf("line %d", i)
	}
	tail := sink.Tail(3)
	if len(tail) != 3 || !endsWith(tail[2], fmt.Sprintf("line %d", ringLines+4)) || !endsWith(tail[0], fmt.Sprintf("line %d", ringLines+2)) {
		t.Errorf("tail %q", tail)
	}
	if all := sink.Tail(0); len(all) != ringLines {
		t.Errorf("ring holds %d lines, want %d", len(all), ringLines)
	}
}

func TestAQuietSinkKeepsTheCoresConnectionLinesOutOfItsOutput(t *testing.T) {
	// 192.0.2.0/24 is for documentation.
	info := &xlog.GeneralMessage{Severity: xlog.Severity_Info, Content: "[tun] processing from 192.0.2.23:51514 to tcp:example.com:443"}
	warning := &xlog.GeneralMessage{Severity: xlog.Severity_Warning, Content: "a door failed"}
	for _, quiet := range []bool{false, true} {
		var out strings.Builder
		sink := NewLogSink(&out, false)
		if quiet {
			sink.QuietCore()
		}
		sink.Handle(info)
		sink.Handle(warning)
		sink.Printf("[agent] connected")
		written := out.String()
		if strings.Contains(written, "192.0.2.23") == quiet {
			t.Errorf("quiet %v: the connection line in the output is %v:\n%s", quiet, !quiet, written)
		}
		if !strings.Contains(written, "a door failed") || !strings.Contains(written, "[agent] connected") {
			t.Errorf("quiet %v: a warning or the agent's own line is missing:\n%s", quiet, written)
		}
		// The tail, which the logs call reads, keeps what it kept.
		if tail := strings.Join(sink.Tail(0), "\n"); !strings.Contains(tail, "192.0.2.23") || !strings.Contains(tail, "a door failed") {
			t.Errorf("quiet %v: tail %q", quiet, tail)
		}
	}
}

func endsWith(s, suffix string) bool {
	return len(s) >= len(suffix) && s[len(s)-len(suffix):] == suffix
}

// A door check starts and closes an instance of its own. Had it installed
// its log module, the process's log would end with it.
func TestDoorCheckKeepsTheLog(t *testing.T) {
	sink := NewLogSink(nil, false)
	xlog.RegisterHandler(sink)

	cfg, err := config.Ping(fmt.Sprintf("vless://%s@127.0.0.1:1?type=tcp#x", testUUID))
	if err != nil {
		t.Fatal(err)
	}
	inst, err := startInstance(cfg)
	if err != nil {
		t.Fatal(err)
	}
	_ = inst.Close()

	xlog.Record(&xlog.GeneralMessage{Severity: xlog.Severity_Info, Content: "after the check"})
	tail := sink.Tail(1)
	if len(tail) != 1 || !endsWith(tail[0], "after the check") {
		t.Errorf("the log stopped reaching the sink: %q", tail)
	}
}
