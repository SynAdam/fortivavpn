package agent

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"github.com/xtls/xray-core/core"
	_ "github.com/xtls/xray-core/main/distro/all"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

func TestMain(m *testing.M) {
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

func path(server, inbound int, uri string) Path {
	return Path{ServerID: server, InboundID: inbound, Door: "tcp-reality", URI: uri}
}

func TestTheDoorThatLastWorkedGoesFirstAndFailedOnesLast(t *testing.T) {
	now := time.Now()
	paths := []Path{path(1, 1, "a"), path(1, 2, "b"), path(2, 1, "c"), path(2, 2, "d"), path(3, 1, "e")}
	last := &DoorKey{ServerID: 2, InboundID: 1}
	failed := map[DoorKey]time.Time{
		{ServerID: 1, InboundID: 1}: now.Add(-time.Minute),
		{ServerID: 1, InboundID: 2}: now.Add(-3 * time.Minute),
		// Long enough ago to be forgotten.
		{ServerID: 3, InboundID: 1}: now.Add(-time.Hour),
	}
	var got []string
	for _, p := range Order(paths, Memory{LastDoor: last}, failed, now, 10*time.Minute) {
		got = append(got, p.URI)
	}
	if strings.Join(got, "") != "cdeba" {
		t.Fatalf("order %v, want c d e b a", got)
	}
}

func TestSearchLandsWhereAOneByOneSearchWould(t *testing.T) {
	paths := []Path{path(1, 1, "slow-closed"), path(1, 2, "slow-open"), path(2, 1, "fast-open"), path(2, 2, "never")}
	var asked sync.Map
	ping := func(ctx context.Context, link string) int64 {
		asked.Store(link, true)
		switch link {
		case "slow-closed":
			time.Sleep(150 * time.Millisecond)
			return -1
		case "slow-open":
			time.Sleep(100 * time.Millisecond)
			return 100
		case "fast-open":
			return 5
		}
		<-ctx.Done()
		return -1
	}
	chosen, results := Search(context.Background(), paths, ping, 3, 0)
	if chosen != 1 {
		t.Fatalf("chose %d, want 1: the fast door comes later in the backend's order (results %v)", chosen, results)
	}
	if results[0] != -1 || results[2] != 5 {
		t.Fatalf("results %v", results)
	}
}

func TestSearchFindsNothingWhenEveryDoorIsClosed(t *testing.T) {
	paths := []Path{path(1, 1, "a"), path(1, 2, "b")}
	chosen, results := Search(context.Background(), paths, func(context.Context, string) int64 { return -1 }, 4, 0)
	if chosen != -1 || results[0] != -1 || results[1] != -1 {
		t.Fatalf("chose %d with %v", chosen, results)
	}
}

func TestChecksTheSearchCutShortDoNotCountAsClosed(t *testing.T) {
	paths := []Path{path(1, 1, "open"), path(1, 2, "slow"), path(2, 1, "slower")}
	ping := func(ctx context.Context, link string) int64 {
		if link == "open" {
			time.Sleep(50 * time.Millisecond)
			return 20
		}
		// Still checking when the first door answers.
		<-ctx.Done()
		return -1
	}
	chosen, results := Search(context.Background(), paths, ping, 3, 0)
	if chosen != 0 || results[1] != -2 || results[2] != -2 {
		t.Fatalf("chose %d with %v, want 0 with the other two never finished (-2)", chosen, results)
	}
	if req := Request(Held(paths, chosen, results), nil); len(req.Alternates) != 2 {
		t.Fatalf("standby doors %v, want both unfinished doors", req.Alternates)
	}
}

func TestStandbyDoorsLeaveOutTheOnesFoundClosed(t *testing.T) {
	paths := []Path{path(1, 1, "a"), path(1, 2, "b"), path(2, 1, "c"), path(2, 2, "d"), path(3, 1, "e"), path(3, 2, "f"), path(4, 1, "g")}
	paths[2].PenaltyMs = 700
	req := Request(Held(paths, 1, []int64{-1, 50, 30, -1, -2, -2, -2}), []string{"9.9.9.9"})
	if req.Link != "b" || strings.Join(req.Alternates, "") != "cefg" {
		t.Fatalf("link %s standby %v", req.Link, req.Alternates)
	}
	if strings.Join(req.Exits, ",") != "s1,s2,s3,s3,s4" || req.Penalties[1] != 700 {
		t.Fatalf("exits %v penalties %v", req.Exits, req.Penalties)
	}
	if len(req.DNS) != 1 || req.DNS[0] != "9.9.9.9" {
		t.Fatalf("dns %v", req.DNS)
	}
}

func TestARelayIsTrustedOnlyByItsPin(t *testing.T) {
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.WriteString(w, `{"ok":true}`)
	}))
	defer srv.Close()
	sum := sha256.Sum256(srv.Certificate().Raw)
	good := Relay{URL: srv.URL, Pin: hex.EncodeToString(sum[:])}
	bad := Relay{URL: srv.URL, Pin: strings.Repeat("0", 64)}

	var out map[string]bool
	if err := (&API{}).once(context.Background(), relayClient(good, nil), http.MethodGet, srv.URL+"/x", nil, nil, &out); err != nil || !out["ok"] {
		t.Fatalf("the pinned relay was refused: %v", err)
	}
	if err := (&API{}).once(context.Background(), relayClient(bad, nil), http.MethodGet, srv.URL+"/x", nil, nil, &out); err == nil {
		t.Fatal("a relay with another certificate was trusted")
	}
}

func TestACallFallsBackToARelayWhenTheBackendCannotBeReached(t *testing.T) {
	relay := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.WriteString(w, `{"path":"`+r.URL.Path+`"}`)
	}))
	defer relay.Close()
	sum := sha256.Sum256(relay.Certificate().Raw)
	pinned := []Relay{{URL: relay.URL, Pin: hex.EncodeToString(sum[:])}}

	// Fortiva's backend out of reach: the relay carries the call. The
	// backend's own address is made unreachable through the dialer, since
	// DefaultBase is a real name.
	api := &API{Bind: refuseAll(relay.Listener.Addr().String())}
	api.SetRelays(pinned)
	var out map[string]string
	if err := api.Get(context.Background(), "/api/v1/app/config", &out, false); err != nil {
		t.Fatal(err)
	}
	if out["path"] != "/api/v1/app/config" || api.Route() != "relay" {
		t.Fatalf("answer %v via %s", out, api.Route())
	}

	// Another backend, as in a test: never a relay, which would reach
	// Fortiva's own backend instead.
	other := &API{Base: "http://127.0.0.1:" + strconv.Itoa(deadPort(t))}
	other.SetRelays(pinned)
	if err := other.Get(context.Background(), "/api/v1/app/config", &out, false); err == nil {
		t.Fatalf("a router pointed at another backend used a relay (via %s)", other.Route())
	}
}

func TestGetAsNamesTheDeviceOnEveryRoute(t *testing.T) {
	const id = "6f1c2b3a-0000-4000-8000-00000000a477"
	var mu sync.Mutex
	var seen []string
	record := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		seen = append(seen, r.Header.Get(DeviceHeader))
		mu.Unlock()
		_, _ = io.WriteString(w, `{}`)
	})
	got := func() []string {
		mu.Lock()
		defer mu.Unlock()
		out := seen
		seen = nil
		return out
	}

	direct := httptest.NewServer(record)
	defer direct.Close()
	api := &API{Base: direct.URL, Platform: "router"}
	if err := api.GetAs(context.Background(), "/api/v1/app/config", " "+id+" ", nil, false); err != nil {
		t.Fatal(err)
	}
	// Without an id, and on a plain Get, the call goes without the header.
	if err := api.GetAs(context.Background(), "/api/v1/app/config", " ", nil, false); err != nil {
		t.Fatal(err)
	}
	if err := api.Get(context.Background(), "/api/v1/app/config", nil, false); err != nil {
		t.Fatal(err)
	}
	if s := got(); len(s) != 3 || s[0] != id || s[1] != "" || s[2] != "" {
		t.Fatalf("the backend saw %q, want the id on the first call only", s)
	}

	// The backend out of reach: the relay carries the call, and the header.
	relay := httptest.NewTLSServer(record)
	defer relay.Close()
	sum := sha256.Sum256(relay.Certificate().Raw)
	relayed := &API{Bind: refuseAll(relay.Listener.Addr().String())}
	relayed.SetRelays([]Relay{{URL: relay.URL, Pin: hex.EncodeToString(sum[:])}})
	if err := relayed.GetAs(context.Background(), "/api/v1/app/config", id, nil, false); err != nil {
		t.Fatal(err)
	}
	if s := got(); len(s) != 1 || s[0] != id || relayed.Route() != "relay" {
		t.Fatalf("through the relay the backend saw %q via %s", s, relayed.Route())
	}
}

func TestTheBackendsAnswerThroughARelayKeepsItsStatus(t *testing.T) {
	relay := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusBadRequest)
		_, _ = io.WriteString(w, `{"detail":"code not accepted"}`)
	}))
	defer relay.Close()
	sum := sha256.Sum256(relay.Certificate().Raw)
	api := &API{Bind: refuseAll(relay.Listener.Addr().String())}
	api.SetRelays([]Relay{{URL: relay.URL, Pin: hex.EncodeToString(sum[:])}})
	err := api.Post(context.Background(), "/api/v1/devices/x/billing/redeem", map[string]string{"code": "BAD"}, nil, false)
	var apiErr *APIError
	if !errors.As(err, &apiErr) || apiErr.Status != http.StatusBadRequest || !strings.Contains(apiErr.Body, "code not accepted") {
		t.Fatalf("the backend's answer through the relay is %v", err)
	}
	_, port, _ := net.SplitHostPort(relay.Listener.Addr().String())
	if strings.Contains(err.Error(), port) || !strings.Contains(err.Error(), "relay 1") {
		t.Fatalf("the error names the relay's address, or not its number: %v", err)
	}
}

// refuseAll fails every dial but the one to allowed.
func refuseAll(allowed string) func(network, address string, c syscall.RawConn) error {
	return func(network, address string, c syscall.RawConn) error {
		if address == allowed {
			return nil
		}
		return errors.New("refused by the test")
	}
}

func TestARelaysAddressNeverReachesAnError(t *testing.T) {
	// Every dial refused, so the backend and both relays fail. 192.0.2.0/24
	// is for documentation.
	deadRelay := strconv.Itoa(deadPort(t))
	api := &API{Bind: refuseAll("")}
	api.SetRelays([]Relay{
		{URL: "https://192.0.2.44:443", Pin: strings.Repeat("a", 64)},
		{URL: "https://127.0.0.1:" + deadRelay, Pin: strings.Repeat("b", 64)},
	})
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	err := api.Get(ctx, "/api/v1/app/config", nil, false)
	if err == nil {
		t.Fatal("nothing answers, yet the call worked")
	}
	if strings.Contains(err.Error(), "192.0.2.44") || strings.Contains(err.Error(), deadRelay) {
		t.Fatalf("a relay's address is in the error: %v", err)
	}
	if !strings.Contains(err.Error(), "relay 1: failed") || !strings.Contains(err.Error(), "relay 2: failed") {
		t.Fatalf("the relays are not named by number: %v", err)
	}
}

func deadPort(t *testing.T) int {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := l.Addr().(*net.TCPAddr).Port
	l.Close()
	return port
}

func TestTheDeviceIdIsMadeOnceAndKept(t *testing.T) {
	dir := t.TempDir()
	s, _ := NewStore(dir)
	a, err := s.DeviceID()
	if err != nil || !validUUID(a) {
		t.Fatalf("id %q %v", a, err)
	}
	s2, _ := NewStore(dir)
	if b, _ := s2.DeviceID(); b != a {
		t.Fatalf("a second start made another id: %s then %s", a, b)
	}
}

func TestAFileIsNotRewrittenWhenNothingChanged(t *testing.T) {
	dir := t.TempDir()
	s, _ := NewStore(dir)
	if err := s.SaveMemory(Memory{Paused: true}); err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(dir, memoryFile)
	old := time.Now().Add(-time.Hour)
	_ = os.Chtimes(file, old, old)
	if err := s.SaveMemory(Memory{Paused: true}); err != nil {
		t.Fatal(err)
	}
	if info, _ := os.Stat(file); info.ModTime().After(old.Add(time.Minute)) {
		t.Fatal("the same memory was written again")
	}
	if err := s.SaveMemory(Memory{Paused: false}); err != nil {
		t.Fatal(err)
	}
	if info, _ := os.Stat(file); !info.ModTime().After(old.Add(time.Minute)) {
		t.Fatal("changed memory was not written")
	}
}

func TestAFileIsSyncedBeforeItsRenameAndTheDirectoryAfter(t *testing.T) {
	dir := t.TempDir()
	s, _ := NewStore(dir)
	path := filepath.Join(dir, memoryFile)
	var steps []string
	oldFile, oldDir := syncFile, syncDir
	t.Cleanup(func() { syncFile, syncDir = oldFile, oldDir })
	syncFile = func(f *os.File) error {
		// Still the temporary file: the rename has not happened yet.
		if _, err := os.Stat(path); err == nil {
			steps = append(steps, "file synced after the rename")
		} else {
			steps = append(steps, "file "+filepath.Base(f.Name()))
		}
		return f.Sync()
	}
	syncDir = func(d string) error {
		data, err := os.ReadFile(path)
		if err != nil || !strings.Contains(string(data), "paused") {
			steps = append(steps, "directory synced before the rename")
		} else {
			steps = append(steps, "directory "+filepath.Base(d))
		}
		return nil
	}
	if err := s.SaveMemory(Memory{Paused: true}); err != nil {
		t.Fatal(err)
	}
	want := "file " + memoryFile + ".tmp, directory " + filepath.Base(dir)
	if got := strings.Join(steps, ", "); got != want {
		t.Fatalf("steps %q, want %q", got, want)
	}
	if _, err := os.Stat(path + ".tmp"); err == nil {
		t.Fatal("the temporary file was left behind")
	}
}

// --- the whole agent, on the real engine and real doors ------------------

const testUUID = "11111111-2222-3333-4444-555555555555"

// probeHost is a name no routing list holds, so the probe goes to the door.
const probeHost = "probe.fortiva-router-e2e.net"

// door is a VLESS server in this process that sends everything to target.
func door(t *testing.T, target string) string {
	t.Helper()
	port := deadPort(t)
	cfg := fmt.Sprintf(`{
	  "inbounds": [{"listen": "127.0.0.1", "port": %d, "protocol": "vless",
	    "settings": {"clients": [{"id": %q}], "decryption": "none"}}],
	  "outbounds": [{"protocol": "freedom", "settings": {"redirect": %q,
	    "finalRules": [{"action": "allow"}]}}]
	}`, port, testUUID, target)
	// Tests start doors while the agent checks others, and two starts at
	// once race on the core's dialer tables (engine.Exclusive).
	var inst *core.Instance
	var err error
	engine.Exclusive(func() { inst, err = core.StartInstance("json", []byte(cfg)) })
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = inst.Close() })
	return fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none&encryption=none#test", testUUID, port)
}

// probe answers the request every door check and every connect fetches.
func probe(t *testing.T) (url, addr string) {
	t.Helper()
	srv := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))
	srv.Listener = holdTLS{srv.Listener}
	srv.Start()
	t.Cleanup(srv.Close)
	port := srv.Listener.Addr().(*net.TCPAddr).Port
	return "http://" + probeHost + ":" + strconv.Itoa(port) + "/generate_204", srv.Listener.Addr().String()
}

// holdTLS never answers a TLS handshake. The core's door group measures its
// doors with an https page, which every test door sends here too. A wrong
// answer would count the doors as dead at once, and then the group starts on
// whichever of them it heard from last.
type holdTLS struct{ net.Listener }

func (l holdTLS) Accept() (net.Conn, error) {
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

// backend is the API, recording what the router sent.
type backend struct {
	mu        sync.Mutex
	paths     []Path
	quota     Quota
	registers []map[string]any
	events    []map[string]any
	redeemed  []string
	// configIDs is the device header of each /app/config call, and
	// connectionData the connection_data block it is answered with, none
	// when empty.
	configIDs      []string
	connectionData string
	// fetches is when each /configs/dedicated call arrived, and asked what
	// it said.
	fetches []time.Time
	asked   []map[string]any
	// more, when set, adds keys to the answer to a /configs/dedicated call.
	more func(body map[string]any) map[string]any
	// hold, when set, keeps the answer to such a call waiting until the
	// channel it returns is closed, if it returns one.
	hold func(body map[string]any) <-chan struct{}
	// failRegisters is how many registers are answered 500 before one is
	// taken. unknown answers a /configs/dedicated call 404 until then, as
	// the backend does for a device it has never seen.
	failRegisters int
	unknown       bool
	down          atomic.Bool
	// conns counts the connections the router opened to the backend.
	conns atomic.Int32
	// holdEvents keeps every events call waiting until release is closed.
	holdEvents atomic.Bool
	release    chan struct{}
	// held counts the events calls that arrived while holdEvents was set.
	held atomic.Int32
	// eventAnswers is the status each events call answers with, in turn;
	// the calls after the list are taken. batches is how many events each
	// call carried.
	eventAnswers []int
	batches      []int
	// refuse, when set, picks the events the backend refuses: a call that
	// would be taken is answered 422 when it carries one of them.
	refuse func(e map[string]any) bool
	// billing is the answer to GET /devices/{id}/billing, or nil for a 404.
	// A Premium code makes it say Premium until redeemedUntil. While
	// holdBilling is set, those calls wait until it is closed before they
	// answer, and billingHeld counts the ones waiting.
	billing      map[string]any
	billingCalls int
	holdBilling  chan struct{}
	billingHeld  atomic.Int32
	// forbid, while set, is the body of the 403 the backend answers
	// register and /configs/dedicated with, as when it refuses a preview
	// build. codes is the preview code each call carried.
	forbid  atomic.Pointer[string]
	codes   []string
	refused int
	// claims is the body of each event gift claim, and claimStatus and
	// claimBody the answer they get: a 200 with the quota when claimStatus
	// is 0, and for a claim of Premium days with extendedUntil, which then
	// is the end in the answer about Premium too.
	claims      []map[string]any
	claimStatus int
	claimBody   string
	// creators answers the calls about creators' codes, by the method and
	// the path after /codes, with a status and a body. nil answers 404, as
	// a backend with creators' codes off. codeCalls is each call but the
	// reads of the codes in use, with its body.
	creators  func(call string) (int, string)
	codeCalls []string
}

// redeemedUntil is the day the fake backend's Premium ends after a code.
const redeemedUntil = "2027-01-30T10:00:00Z"

// extendedUntil is the day the fake backend's Premium ends once an event's
// Premium days were taken.
const extendedUntil = "2027-03-08T08:30:00Z"

func (b *backend) handler(t *testing.T) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if b.down.Load() {
			hj, _ := w.(http.Hijacker)
			conn, _, _ := hj.Hijack()
			conn.Close()
			return
		}
		if strings.HasSuffix(r.URL.Path, "/events") && b.holdEvents.Load() {
			// Read first: the server sees the client leave only once the
			// body is read.
			raw, _ := io.ReadAll(r.Body)
			r.Body = io.NopCloser(bytes.NewReader(raw))
			b.held.Add(1)
			select {
			case <-b.release:
			case <-r.Context().Done():
				return
			}
		}
		if got := r.Header.Get("X-App-Platform"); got != "router" {
			t.Errorf("%s came with X-App-Platform %q", r.URL.Path, got)
		}
		var body map[string]any
		_ = json.NewDecoder(r.Body).Decode(&body)
		b.mu.Lock()
		defer b.mu.Unlock()
		b.codes = append(b.codes, r.Header.Get(PreviewHeader))
		if no := b.forbid.Load(); no != nil && (r.URL.Path == "/api/v1/devices/register" || r.URL.Path == "/api/v1/configs/dedicated") {
			b.refused++
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusForbidden)
			_, _ = io.WriteString(w, *no)
			return
		}
		switch {
		case r.URL.Path == "/api/v1/devices/register":
			b.registers = append(b.registers, body)
			if b.failRegisters > 0 {
				b.failRegisters--
				http.Error(w, `{"detail":"no"}`, http.StatusInternalServerError)
				return
			}
			b.unknown = false
			_, _ = io.WriteString(w, `{}`)
		case r.URL.Path == "/api/v1/app/config":
			b.configIDs = append(b.configIDs, r.Header.Get(DeviceHeader))
			if b.connectionData != "" {
				_, _ = io.WriteString(w, `{"api_relays":[],"connection_data":`+b.connectionData+`}`)
				return
			}
			_, _ = io.WriteString(w, `{"api_relays":[]}`)
		case r.URL.Path == "/api/v1/configs/dedicated":
			b.fetches = append(b.fetches, time.Now())
			b.asked = append(b.asked, body)
			if b.unknown {
				http.Error(w, `{"detail":"Device not found"}`, http.StatusNotFound)
				return
			}
			answer := map[string]any{"configs": []string{}, "paths": b.paths, "quota": b.quota}
			if b.more != nil {
				for k, v := range b.more(body) {
					answer[k] = v
				}
			}
			if b.hold != nil {
				if until := b.hold(body); until != nil {
					b.mu.Unlock()
					select {
					case <-until:
					case <-r.Context().Done():
					}
					b.mu.Lock()
				}
			}
			_ = json.NewEncoder(w).Encode(answer)
		case strings.HasSuffix(r.URL.Path, "/events"):
			sent := body["events"].([]any)
			b.batches = append(b.batches, len(sent))
			status := http.StatusOK
			if len(b.eventAnswers) > 0 {
				status = b.eventAnswers[0]
				b.eventAnswers = b.eventAnswers[1:]
			}
			for _, e := range sent {
				if status == http.StatusOK && b.refuse != nil && b.refuse(e.(map[string]any)) {
					status = http.StatusUnprocessableEntity
				}
			}
			if status != http.StatusOK {
				http.Error(w, `{"detail":"no"}`, status)
				return
			}
			for _, e := range sent {
				b.events = append(b.events, e.(map[string]any))
			}
			_, _ = io.WriteString(w, `{"accepted":1}`)
		case strings.HasSuffix(r.URL.Path, "/event-gift/claim"):
			b.claims = append(b.claims, body)
			if b.claimStatus != 0 {
				http.Error(w, b.claimBody, b.claimStatus)
				return
			}
			answer := map[string]any{"claimed": true, "event_id": body["event_id"], "until": "2027-01-20T20:30:00Z", "quota": b.quota}
			if body["gift"] == "premium_days" {
				answer["bytes_per_day"], answer["premium_days"], answer["premium_until"] = 0, 7, extendedUntil
				if b.billing != nil {
					b.billing["premium"] = map[string]any{"active": true, "until": extendedUntil, "source": "event_gift"}
				}
			}
			_ = json.NewEncoder(w).Encode(answer)
		case strings.Contains(r.URL.Path, "/codes"):
			_, after, _ := strings.Cut(r.URL.Path, "/codes")
			call := r.Method + " " + after
			if after != "" {
				said, _ := json.Marshal(body)
				b.codeCalls = append(b.codeCalls, call+" "+string(said))
			}
			if b.creators == nil {
				http.NotFound(w, r)
				return
			}
			status, answer := b.creators(call)
			w.WriteHeader(status)
			_, _ = io.WriteString(w, answer)
		case strings.HasSuffix(r.URL.Path, "/billing/redeem"):
			b.redeemed = append(b.redeemed, body["code"].(string))
			b.quota = Quota{Unlimited: true}
			if b.billing != nil {
				b.billing["premium"] = map[string]any{"active": true, "until": redeemedUntil}
			}
			_, _ = io.WriteString(w, `{"premium":true}`)
		case strings.HasSuffix(r.URL.Path, "/billing"):
			b.billingCalls++
			// The answer is what was true when the call came, so a call
			// held past a Premium code still answers from before it.
			var answer []byte
			if b.billing != nil {
				answer, _ = json.Marshal(b.billing)
			}
			if hold := b.holdBilling; hold != nil {
				b.billingHeld.Add(1)
				b.mu.Unlock()
				select {
				case <-hold:
				case <-r.Context().Done():
				}
				b.mu.Lock()
				b.billingHeld.Add(-1)
			}
			if answer == nil {
				http.NotFound(w, r)
				return
			}
			_, _ = w.Write(answer)
		default:
			http.NotFound(w, r)
		}
	})
}

func (b *backend) fetchTimes() []time.Time {
	b.mu.Lock()
	defer b.mu.Unlock()
	return append([]time.Time(nil), b.fetches...)
}

func (b *backend) lastAsked() map[string]any {
	b.mu.Lock()
	defer b.mu.Unlock()
	if len(b.asked) == 0 {
		return nil
	}
	return b.asked[len(b.asked)-1]
}

func (b *backend) eventList() []map[string]any {
	b.mu.Lock()
	defer b.mu.Unlock()
	return append([]map[string]any(nil), b.events...)
}

func (b *backend) batchSizes() []int {
	b.mu.Lock()
	defer b.mu.Unlock()
	return append([]int(nil), b.batches...)
}

func (b *backend) registerCount() int {
	b.mu.Lock()
	defer b.mu.Unlock()
	return len(b.registers)
}

func (b *backend) eventTypes() []string {
	b.mu.Lock()
	defer b.mu.Unlock()
	var out []string
	for _, e := range b.events {
		out = append(out, e["type"].(string))
	}
	return out
}

func testAgent(t *testing.T, b *backend, probeURL string, dir string, tweaks ...func(*Options)) (*Agent, *engine.Engine) {
	t.Helper()
	srv := httptest.NewUnstartedServer(b.handler(t))
	srv.Config.ConnState = func(_ net.Conn, s http.ConnState) {
		if s == http.StateNew {
			b.conns.Add(1)
		}
	}
	srv.Start()
	t.Cleanup(srv.Close)
	eng := engine.New(engine.Options{
		VerifyURLs: []string{probeURL}, PingURL: probeURL, VerifyTimeout: 5 * time.Second,
		Resolve: func(context.Context, string) ([]netip.Addr, error) { return nil, errors.New("no lookups here") },
	})
	store, err := NewStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	api := &API{Base: srv.URL, Version: "9.9.9", Platform: "router"}
	o := Options{
		Store: store, API: api, Tunnel: eng, Version: "9.9.9",
		Model: "Test Router", OSVersion: "OpenWrt 24.10.0",
		Parallel: 2, PingTimeout: 3 * time.Second, ConnectWait: 15 * time.Second,
		HeartbeatEach: 200 * time.Millisecond, RetryMin: 100 * time.Millisecond, RetryMax: 200 * time.Millisecond,
		Logf: t.Logf,
	}
	for _, tweak := range tweaks {
		tweak(&o)
	}
	return New(o), eng
}

// start runs ag until the test ends, and waits for it to stop.
func start(t *testing.T, ag *Agent) {
	t.Helper()
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { _ = ag.Run(ctx); close(done) }()
	t.Cleanup(func() { cancel(); <-done })
}

func waitFor(t *testing.T, what string, ok func() bool) {
	t.Helper()
	deadline := time.Now().Add(30 * time.Second)
	for !ok() {
		if time.Now().After(deadline) {
			t.Fatalf("timed out waiting until %s", what)
		}
		time.Sleep(50 * time.Millisecond)
	}
}

func TestTheRouterConnectsThroughTheFirstOpenDoorAndReports(t *testing.T) {
	probeURL, probeAddr := probe(t)
	open := door(t, probeAddr)
	closed := fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none#closed", testUUID, deadPort(t))
	b := &backend{
		paths: []Path{
			{ServerID: 1, InboundID: 1, Door: "tcp-reality", URI: closed},
			{ServerID: 2, InboundID: 7, Door: "xhttp-reality", URI: open},
		},
		quota: Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 30},
	}
	dir := t.TempDir()
	ag, eng := testAgent(t, b, probeURL, dir)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { _ = ag.Run(ctx); close(done) }()

	waitFor(t, "the router is connected", func() bool { return ag.Status().State == StateConnected })
	st := ag.Status()
	if st.Door == nil || st.Door.ServerID != 2 || eng.Status().State != engine.Connected {
		t.Fatalf("status %+v", st)
	}
	if st.Quota == nil || st.Quota.RemainingBytes != 1<<30 {
		t.Fatalf("quota %+v", st.Quota)
	}
	waitFor(t, "a heartbeat arrived", func() bool { return contains(b.eventTypes(), "heartbeat") })

	b.mu.Lock()
	reg := b.registers[0]
	configIDs := append([]string(nil), b.configIDs...)
	b.mu.Unlock()
	if reg["platform"] != "router" || reg["device_model"] != "Test Router" || reg["device_id"] != ag.DeviceID() {
		t.Fatalf("registered as %v", reg)
	}
	// The config names the router, so the backend can place it by its own
	// country.
	if len(configIDs) != 1 || configIDs[0] != ag.DeviceID() {
		t.Fatalf("the config calls named %q, want the router's id once", configIDs)
	}
	saved, err := ag.o.Store.LoadConfigs()
	if err != nil || len(saved.Paths) != 2 {
		t.Fatalf("the doors were not saved: %v", err)
	}
	if m := ag.o.Store.LoadMemory(); m.LastDoor == nil || m.LastDoor.InboundID != 7 {
		t.Fatalf("memory %+v", m)
	}

	// Paused, it closes the tunnel and says so; resumed, it comes back.
	ag.SetPaused(true)
	waitFor(t, "the router is paused", func() bool { return ag.Status().State == StatePaused })
	if eng.Status().State == engine.Connected {
		t.Fatal("the tunnel stayed up while paused")
	}
	waitFor(t, "a disconnected event arrived", func() bool { return contains(b.eventTypes(), "disconnected") })
	ag.SetPaused(false)
	waitFor(t, "the router is connected again", func() bool { return ag.Status().State == StateConnected })

	// A Premium code reaches the backend, and the doors are fetched again.
	ctxR, cancelR := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancelR()
	if _, err := ag.Redeem(ctxR, "ABCD-1234"); err != nil {
		t.Fatal(err)
	}
	waitFor(t, "the router is Premium", func() bool {
		q := ag.Status().Quota
		return q != nil && q.Unlimited
	})

	cancel()
	<-done
	if eng.Status().State == engine.Connected {
		t.Fatal("the tunnel outlived the agent")
	}
	for _, e := range b.eventTypes() {
		if e == "connect_failed" {
			// The closed door was found closed by its check and never dialled.
			t.Fatalf("a connect failed: %v", b.eventTypes())
		}
	}
}

// A run after a crash says so in its first connected event, once for the
// crash: the connects after a drop do not. A clean start sends them
// without a diag, as before.
func TestTheRunAfterACrashSaysSoOnceWhenItConnects(t *testing.T) {
	for _, crashed := range []bool{false, true} {
		t.Run(fmt.Sprintf("crashed=%v", crashed), func(t *testing.T) {
			probeURL, probeAddr := probe(t)
			b := &backend{
				paths: []Path{{ServerID: 1, InboundID: 1, Door: "tcp-reality", URI: door(t, probeAddr)}},
				quota: Quota{Unlimited: true},
			}
			var stalled atomic.Bool
			ag, _ := testAgent(t, b, probeURL, t.TempDir(), func(o *Options) {
				o.CoreCrash = crashed
				o.LivenessEvery, o.LivenessMisses = 100*time.Millisecond, 2
				o.Liveness = func(context.Context) error {
					if stalled.Load() {
						return errors.New("the page did not load")
					}
					return nil
				}
			})
			start(t, ag)
			waitFor(t, "a heartbeat arrived", func() bool { return contains(b.eventTypes(), "heartbeat") })

			// The tunnel stalls and drops, and the router connects again.
			stalled.Store(true)
			waitFor(t, "the stall is reported", func() bool { return contains(b.eventTypes(), "dropped") })
			stalled.Store(false)
			connects := func() int {
				n := 0
				for _, e := range b.eventTypes() {
					if e == "connected" {
						n++
					}
				}
				return n
			}
			waitFor(t, "the router connected again", func() bool { return connects() >= 2 })

			first := true
			for _, e := range b.eventList() {
				diag, _ := e["diag"].(map[string]any)
				switch e["type"] {
				case "connected":
					if crashed && first && (len(diag) != 1 || diag["core_crash"] != true) {
						t.Fatalf("the first connected after a crash: diag %v, want core_crash", e["diag"])
					}
					if (!crashed || !first) && e["diag"] != nil {
						t.Fatalf("a connected event, crashed %v, first %v: diag %v, want none", crashed, first, e["diag"])
					}
					first = false
				case "heartbeat":
					if _, ok := diag["core_crash"]; ok {
						t.Fatalf("a heartbeat says core_crash: %v", diag)
					}
				}
			}
		})
	}
}

// A door that answers its check and then carries nothing the connect can use
// is a verify_failed. It says how much came back and through which door only
// while the backend's failed_bytes switch is true (#591), and is otherwise
// the event it always was, with no diag.
func TestAFailedVerifySaysWhatCameBackOnlyWhileTheBackendAsks(t *testing.T) {
	cases := []struct {
		block string
		on    bool
	}{
		{"", false},
		{`null`, false},
		{`"on"`, false},
		{`{"timed_checks":true}`, false},
		{`{"failed_bytes":false}`, false},
		{`{"failed_bytes":"true"}`, false},
		{`{"failed_bytes":1}`, false},
		{`{"timed_checks":true,"failed_bytes":true}`, true},
	}
	for _, c := range cases {
		t.Run(c.block, func(t *testing.T) {
			// The door's own check gets its answer, and the connect's gets a
			// page that is not one.
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.URL.Path == "/check" {
					w.WriteHeader(http.StatusNoContent)
					return
				}
				http.Error(w, strings.Repeat("no", 400), http.StatusServiceUnavailable)
			}))
			t.Cleanup(srv.Close)
			addr := srv.Listener.Addr().String()
			_, port, _ := net.SplitHostPort(addr)
			page := "http://" + probeHost + ":" + port
			b := &backend{
				paths:          []Path{{ServerID: 1, InboundID: 1, Door: "xhttp-reality-b", URI: door(t, addr)}},
				quota:          Quota{Unlimited: true},
				connectionData: c.block,
			}
			ag, _ := testAgent(t, b, page, t.TempDir(), func(o *Options) {
				o.Tunnel = engine.New(engine.Options{
					VerifyURLs: []string{page + "/generate_204"}, PingURL: page + "/check", VerifyTimeout: 5 * time.Second,
					Resolve: func(context.Context, string) ([]netip.Addr, error) { return nil, errors.New("no lookups here") },
				})
			})
			start(t, ag)
			waitFor(t, "the failed verify is reported", func() bool { return contains(b.eventTypes(), "verify_failed") })
			for _, e := range b.eventList() {
				if e["type"] != "verify_failed" {
					if e["diag"] != nil {
						t.Errorf("a %v event has diag %v, want none", e["type"], e["diag"])
					}
					continue
				}
				if e["door"] != "xhttp-reality-b" || e["attempt_id"] == nil || e["error"] == "" {
					t.Errorf("verify_failed %v", e)
				}
				if !c.on {
					if _, ok := e["diag"]; ok {
						t.Errorf("block %s: diag %v, want none", c.block, e["diag"])
					}
					continue
				}
				diag, _ := e["diag"].(map[string]any)
				if down, _ := diag["verify_bytes"].(float64); down < 800 || diag["verify_door"] != "xhttp-reality-b" || len(diag) != 2 {
					t.Errorf("diag %v, want the page's bytes and the door", e["diag"])
				}
			}
		})
	}
}

// What the core cannot say is left out, never sent as 0.
func TestAFailedVerifyLeavesOutWhatTheCoreCannotSay(t *testing.T) {
	doors := []Path{{Door: "tcp-reality"}, {Door: "ws-tls"}, {}}
	on, off := &Agent{failedBytes: true}, &Agent{}
	for _, c := range []struct {
		end  *engine.VerifyEnd
		want map[string]any
	}{
		{nil, map[string]any{}},
		{&engine.VerifyEnd{Down: 0, Door: 0}, map[string]any{"verify_bytes": int64(0), "verify_door": "tcp-reality"}},
		{&engine.VerifyEnd{Down: 5200, Door: 1}, map[string]any{"verify_bytes": int64(5200), "verify_door": "ws-tls"}},
		{&engine.VerifyEnd{Down: 5200, Door: -1}, map[string]any{"verify_bytes": int64(5200)}},
		{&engine.VerifyEnd{Down: -1, Door: 1}, map[string]any{"verify_door": "ws-tls"}},
		{&engine.VerifyEnd{Down: -1, Door: 2}, map[string]any{}},
		{&engine.VerifyEnd{Down: -1, Door: 3}, map[string]any{}},
	} {
		if got := on.verifyDiag(c.end, doors); fmt.Sprint(got) != fmt.Sprint(c.want) {
			t.Errorf("%+v: diag %v, want %v", c.end, got, c.want)
		}
		if got := off.verifyDiag(c.end, doors); got != nil {
			t.Errorf("%+v with the switch off: diag %v, want none", c.end, got)
		}
	}
}

// recorder keeps the connect requests an agent makes of its tunnel.
type recorder struct {
	Tunnel
	mu   sync.Mutex
	reqs []config.Request
}

func (r *recorder) Connect(req config.Request) (engine.Status, error) {
	r.mu.Lock()
	r.reqs = append(r.reqs, req)
	r.mu.Unlock()
	return r.Tunnel.Connect(req)
}

// The router's setting to block adult content, and the country whose sites
// go around its tunnel, are in every connect it makes.
func TestTheSettingToBlockAdultContentReachesTheTunnel(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := &backend{
		paths: []Path{{ServerID: 1, InboundID: 1, Door: "tcp-reality", URI: door(t, probeAddr)}},
		quota: Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 30},
	}
	for i, on := range []bool{false, true} {
		country := []string{"", "ru"}[i]
		rec := &recorder{}
		ag, _ := testAgent(t, b, probeURL, t.TempDir(), func(o *Options) {
			rec.Tunnel, o.Tunnel = o.Tunnel, rec
			o.BlockAdult = on
			o.DirectCountry = country
		})
		start(t, ag)
		waitFor(t, "the router is connected", func() bool { return ag.Status().State == StateConnected })
		rec.mu.Lock()
		for _, req := range rec.reqs {
			if req.BlockAdult != on || req.DirectCountry != country {
				t.Errorf("setting %v, %q: connected with blockAdult %v, directCountry %q", on, country, req.BlockAdult, req.DirectCountry)
			}
		}
		rec.mu.Unlock()
	}
}

func TestARouterThatCannotReachTheBackendUsesItsSavedDoors(t *testing.T) {
	probeURL, probeAddr := probe(t)
	open := door(t, probeAddr)
	dir := t.TempDir()
	store, _ := NewStore(dir)
	_ = store.SaveConfigs(&Configs{
		Paths:     []Path{{ServerID: 3, InboundID: 1, Door: "tcp-reality", URI: open}},
		Quota:     Quota{Unlimited: true},
		FetchedAt: time.Now().Add(-48 * time.Hour),
	})
	b := &backend{}
	b.down.Store(true)
	ag, _ := testAgent(t, b, probeURL, dir)
	start(t, ag)
	waitFor(t, "the router is connected on its saved doors", func() bool { return ag.Status().State == StateConnected })
}

func TestARouterOutOfDataWaitsWithoutDialling(t *testing.T) {
	probeURL, _ := probe(t)
	reset := time.Now().Add(time.Hour)
	b := &backend{quota: Quota{LimitBytes: 100, UsedBytes: 100, Blocked: true, ResetsAt: &reset}}
	ag, eng := testAgent(t, b, probeURL, t.TempDir())
	start(t, ag)
	waitFor(t, "the router says its data is used up", func() bool { return ag.Status().State == StateNoData })
	if eng.Status().State != engine.Disconnected {
		t.Fatalf("tunnel %s", eng.Status().State)
	}
}

// The reset is the same moment for every router, so each one adds its own
// random wait to it.
func TestTheWaitAfterTheResetIsSpread(t *testing.T) {
	seen := map[time.Duration]bool{}
	for range 200 {
		w := randomRefillWait()
		if w < 0 || w > RefillSpread {
			t.Fatalf("wait %v, want 0 to %v", w, RefillSpread)
		}
		seen[w.Truncate(time.Second)] = true
	}
	if len(seen) < 10 {
		t.Fatalf("200 waits fell in %d different seconds", len(seen))
	}
}

// An answer with no door says why: out_of_data only when the allowance is
// used up, and no_doors while data is left. Until 2026-12-22 both said
// out_of_data, and the router's page said the data was used up when it was
// not. Either way the router dials nothing and asks again after the same
// wait.
func TestNoDoorsWithDataLeftIsNotCalledOutOfData(t *testing.T) {
	probeURL, _ := probe(t)
	const wait = 300 * time.Millisecond
	for _, c := range []struct {
		name  string
		quota Quota
		want  State
	}{
		{"data left", Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 30}, StateNoDoors},
		{"used up", Quota{LimitBytes: 1 << 30, UsedBytes: 1 << 30, Blocked: true}, StateNoData},
		{"nothing left and not blocked", Quota{LimitBytes: 1 << 30, UsedBytes: 1 << 30}, StateNoData},
	} {
		t.Run(c.name, func(t *testing.T) {
			b := &backend{quota: c.quota}
			ag, eng := testAgent(t, b, probeURL, t.TempDir(), func(o *Options) { o.NoDataWait = wait })
			start(t, ag)
			waitFor(t, "the router says why it has no door", func() bool { return ag.Status().State == c.want })
			time.Sleep(5 * wait)
			if st := ag.Status().State; st != c.want {
				t.Fatalf("state %s, want %s", st, c.want)
			}
			if eng.Status().State != engine.Disconnected {
				t.Fatalf("tunnel %s", eng.Status().State)
			}
			fetches := b.fetchTimes()
			if len(fetches) < 3 || len(fetches) > 8 {
				t.Fatalf("%d fetches in %v with a wait of %v", len(fetches), 5*wait, wait)
			}
			for i := 1; i < len(fetches); i++ {
				if gap := fetches[i].Sub(fetches[i-1]); gap < wait {
					t.Fatalf("fetch %d came %v after the one before, sooner than the wait of %v", i, gap, wait)
				}
			}
		})
	}
}

// lastBefore is the event of type kind just before the first one of type
// then, and that one.
func lastBefore(events []map[string]any, kind, then string) (before, at map[string]any) {
	for _, e := range events {
		if e["type"] == then {
			return before, e
		}
		if e["type"] == kind {
			before = e
		} else if e["type"] != "connected" {
			before = nil
		}
	}
	return nil, nil
}

func TestTheAllowanceRunningOutWhileUpEndsTheSessionWithABeat(t *testing.T) {
	probeURL, probeAddr := probe(t)
	open := door(t, probeAddr)
	b := &backend{
		paths: []Path{{ServerID: 2, InboundID: 7, Door: "tcp-reality", URI: open}},
		quota: Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 30},
	}
	ag, eng := testAgent(t, b, probeURL, t.TempDir(), func(o *Options) {
		// No beat of its own and no fetch of its own: only the end sends one.
		o.HeartbeatEach, o.RefreshEvery, o.NoDataWait = time.Hour, time.Hour, time.Hour
	})
	start(t, ag)
	waitFor(t, "the router is connected", func() bool { return ag.Status().State == StateConnected })

	b.mu.Lock()
	b.quota = Quota{LimitBytes: 1 << 30, UsedBytes: 1 << 30, Blocked: true}
	b.mu.Unlock()
	ag.Refresh()
	waitFor(t, "the session ended", func() bool { return contains(b.eventTypes(), "disconnected") })
	beat, ended := lastBefore(b.eventList(), "heartbeat", "disconnected")
	if beat == nil {
		t.Fatalf("no heartbeat before the end: %v", b.eventTypes())
	}
	if _, ok := beat["bytes_up"]; !ok {
		t.Fatalf("the last beat carries no bytes: %v", beat)
	}
	if diag, _ := ended["diag"].(map[string]any); ended["door"] != "tcp-reality" || diag["reason"] != "out_of_data" {
		t.Fatalf("the end was reported as %v", ended)
	}
	if eng.Status().State == engine.Connected || ag.Status().Door != nil {
		t.Fatalf("tunnel %s, door %v after the allowance ran out", eng.Status().State, ag.Status().Door)
	}

	// After the reset no door opens; that failure names no door.
	closed := fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none#closed", testUUID, deadPort(t))
	b.mu.Lock()
	b.quota = Quota{Unlimited: true}
	b.paths = []Path{{ServerID: 3, InboundID: 1, Door: "tcp-closed", URI: closed}}
	b.mu.Unlock()
	ag.Refresh()
	waitFor(t, "the closed door is reported", func() bool { return contains(b.eventTypes(), "connect_failed") })
	_, failed := lastBefore(b.eventList(), "", "connect_failed")
	if _, ok := failed["door"]; ok || failed["server_host"] != nil {
		t.Fatalf("a later event carries the old door: %v", failed)
	}
}

func TestAStalledTunnelEndsWithItsLastBeat(t *testing.T) {
	probeURL, probeAddr := probe(t)
	open := door(t, probeAddr)
	b := &backend{paths: []Path{{ServerID: 2, InboundID: 7, Door: "tcp-reality", URI: open}}, quota: Quota{Unlimited: true}}
	var stalled atomic.Bool
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), func(o *Options) {
		o.HeartbeatEach = time.Hour
		o.LivenessEvery, o.LivenessMisses = 100*time.Millisecond, 2
		o.Liveness = func(context.Context) error {
			if stalled.Load() {
				return errors.New("the page did not load")
			}
			return nil
		}
	})
	start(t, ag)
	waitFor(t, "the router is connected", func() bool { return ag.Status().State == StateConnected })
	stalled.Store(true)
	waitFor(t, "the stall is reported", func() bool { return contains(b.eventTypes(), "dropped") })
	stalled.Store(false)
	beat, dropped := lastBefore(b.eventList(), "heartbeat", "dropped")
	if beat == nil {
		t.Fatalf("no heartbeat before the drop: %v", b.eventTypes())
	}
	if _, ok := beat["bytes_up"]; !ok {
		t.Fatalf("the last beat carries no bytes: %v", beat)
	}
	if dropped["error"] != "stalled" || dropped["door"] != "tcp-reality" {
		t.Fatalf("the drop was reported as %v", dropped)
	}
}

func TestAStartingRouterTakesTheLookupsBackFirst(t *testing.T) {
	probeURL, _ := probe(t)
	b := &backend{quota: Quota{LimitBytes: 100, UsedBytes: 100, Blocked: true}}
	var mu sync.Mutex
	var hooks []string
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), func(o *Options) {
		o.Hook = func(event string) {
			mu.Lock()
			hooks = append(hooks, event)
			mu.Unlock()
		}
	})
	start(t, ag)
	waitFor(t, "the router says its data is used up", func() bool { return ag.Status().State == StateNoData })
	mu.Lock()
	defer mu.Unlock()
	// A process killed while its tunnel was up left the lookups pointed at
	// it, and this one cannot connect.
	if strings.Join(hooks, " ") != "down" {
		t.Fatalf("hook calls %v, want one down", hooks)
	}
}

func TestAStoppingRouterTakesTheLookupsBackBeforeItReports(t *testing.T) {
	probeURL, probeAddr := probe(t)
	open := door(t, probeAddr)
	b := &backend{
		paths:   []Path{{ServerID: 2, InboundID: 7, Door: "tcp-reality", URI: open}},
		quota:   Quota{Unlimited: true},
		release: make(chan struct{}),
	}
	hooks := make(chan string, 16)
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), func(o *Options) {
		o.HeartbeatEach = time.Hour
		o.Hook = func(event string) { hooks <- event }
	})
	release := sync.OnceFunc(func() { close(b.release) })
	t.Cleanup(release)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { _ = ag.Run(ctx); close(done) }()
	defer func() { cancel(); <-done }()
	for up := false; !up; {
		select {
		case e := <-hooks:
			up = e == "up"
		case <-time.After(30 * time.Second):
			t.Fatal("the tunnel never came up")
		}
	}

	// A backend too slow to take the last events: procd would kill the
	// process while it waits, so the lookups must be back before that.
	b.holdEvents.Store(true)
	cancel()
	select {
	case e := <-hooks:
		if e != "down" {
			t.Fatalf("hook %s on stopping", e)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("the lookups were still on the tunnel while the last events waited")
	}
	release()
	<-done
}

func TestARouterOutOfDataAsksAgainOnlyAfterItsWait(t *testing.T) {
	probeURL, _ := probe(t)
	reset := time.Now().Add(time.Hour)
	b := &backend{quota: Quota{LimitBytes: 100, UsedBytes: 100, Blocked: true, ResetsAt: &reset}}
	dir := t.TempDir()
	const wait = 300 * time.Millisecond
	ag, _ := testAgent(t, b, probeURL, dir, func(o *Options) { o.NoDataWait = wait })
	start(t, ag)
	waitFor(t, "the router says its data is used up", func() bool { return ag.Status().State == StateNoData })

	// The answer does not change, so the saved doors are not written again.
	file := filepath.Join(dir, configsFile)
	old := time.Now().Add(-time.Hour)
	if err := os.Chtimes(file, old, old); err != nil {
		t.Fatal(err)
	}
	time.Sleep(5 * wait)

	fetches := b.fetchTimes()
	if len(fetches) < 3 || len(fetches) > 8 {
		t.Fatalf("%d fetches in %v with a wait of %v", len(fetches), 5*wait, wait)
	}
	for i := 1; i < len(fetches); i++ {
		if gap := fetches[i].Sub(fetches[i-1]); gap < wait {
			t.Fatalf("fetch %d came %v after the one before, sooner than the wait of %v", i, gap, wait)
		}
	}
	if info, err := os.Stat(file); err != nil || info.ModTime().After(old.Add(time.Minute)) {
		t.Fatalf("an unchanged answer was written to the flash again (%v)", err)
	}
	if n := b.conns.Load(); n > 2 {
		t.Fatalf("%d connections to the backend for %d fetches and the calls around them: they are not reused", n, len(fetches))
	}
}

func TestEveryDoorClosedBacksOff(t *testing.T) {
	probeURL, _ := probe(t)
	closed := fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none#closed", testUUID, deadPort(t))
	b := &backend{paths: []Path{{ServerID: 1, InboundID: 1, Door: "tcp-reality", URI: closed}}, quota: Quota{Unlimited: true}}
	const first, most = 100 * time.Millisecond, 400 * time.Millisecond
	// A short check, so the waits and not the checks set the pace.
	ag, _ := testAgent(t, b, probeURL, t.TempDir(), func(o *Options) {
		o.RetryMin, o.RetryMax, o.PingTimeout = first, most, 200*time.Millisecond
	})
	start(t, ag)
	time.Sleep(3 * time.Second)

	// Rounds of a 200 ms check and a wait of 100, 200, 400, 400 ms and so
	// on: about six.
	fetches := b.fetchTimes()
	if len(fetches) < 3 || len(fetches) > 9 {
		t.Fatalf("%d fetches in 3s with waits from %v to %v", len(fetches), first, most)
	}
	for i := 1; i < len(fetches); i++ {
		want := min(first<<(i-1), most)
		if gap := fetches[i].Sub(fetches[i-1]); gap < want {
			t.Fatalf("round %d began %v after the one before, sooner than its wait of %v", i, gap, want)
		}
	}
	if n := len(b.eventTypes()); n > 2*len(fetches) {
		t.Fatalf("%d events for %d rounds", n, len(fetches))
	}
}

func TestEveryDoorClosedIsReported(t *testing.T) {
	probeURL, _ := probe(t)
	closed := fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none#closed", testUUID, deadPort(t))
	b := &backend{paths: []Path{{ServerID: 1, InboundID: 1, Door: "tcp-reality", URI: closed}}, quota: Quota{Unlimited: true}}
	ag, _ := testAgent(t, b, probeURL, t.TempDir())
	start(t, ag)
	waitFor(t, "the failure is reported", func() bool { return contains(b.eventTypes(), "connect_failed") })
	if s := ag.Status().State; s != StateOffline && s != StateSearching {
		t.Fatalf("state %s", s)
	}
}

// waiting is the number of events queued for the backend.
func (a *Agent) waiting() int {
	a.mu.Lock()
	defer a.mu.Unlock()
	return len(a.events)
}

// sentNumbers is the "n" of each event the backend took, in order.
func sentNumbers(b *backend) []int {
	var out []int
	for _, e := range b.eventList() {
		out = append(out, int(e["n"].(float64)))
	}
	return out
}

func TestEventsWaitWhateverTheBackendAnswersButA422(t *testing.T) {
	// A 403 can come from the backend's CDN for a while; a 400 or a 413 is
	// kept by the app too, which drops events only on a 422.
	answers := []int{
		http.StatusForbidden, http.StatusBadRequest, http.StatusRequestEntityTooLarge,
		http.StatusUnauthorized, http.StatusTooManyRequests, http.StatusServiceUnavailable,
	}
	b := &backend{eventAnswers: answers}
	ag, _ := testAgent(t, b, "", t.TempDir())
	for i := range 3 {
		ag.event("heartbeat", map[string]any{"n": i})
	}
	ctx := context.Background()

	for _, status := range answers {
		ag.flush(ctx)
		if n := ag.waiting(); n != 3 {
			t.Fatalf("after a %d, %d events wait for the next try, want the 3 sent", status, n)
		}
	}
	if got := b.eventList(); len(got) != 0 {
		t.Fatalf("the backend took %d events, though it answered every call with an error", len(got))
	}
	ag.flush(ctx)
	if n := ag.waiting(); n != 0 {
		t.Fatalf("%d events wait after the call was taken", n)
	}
	if got, want := fmt.Sprint(b.batchSizes()), "[3 3 3 3 3 3 3]"; got != want {
		t.Fatalf("events calls carried %s, want %s: one call a flush, with every event", got, want)
	}
	if got, want := fmt.Sprint(sentNumbers(b)), "[0 1 2]"; got != want {
		t.Fatalf("the backend took events %s, want %s", got, want)
	}
	if got := b.registerCount(); got != 0 {
		t.Fatalf("the router registered %d times, though no call was answered 404", got)
	}
}

func TestA404ForTheDoorsRegistersTheRouterAndAsksOnceMore(t *testing.T) {
	doors := []Path{path(1, 1, "a")}
	quota := Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 30}
	ctx := context.Background()

	b := &backend{paths: doors, quota: quota, unknown: true}
	ag, _ := testAgent(t, b, "", t.TempDir())
	if err := ag.fetch(ctx, true); err != nil {
		t.Fatalf("the doors did not come after the router registered: %v", err)
	}
	if got := len(ag.currentConfigs().Usable()); got != 1 {
		t.Fatalf("%d doors after the 404, want 1", got)
	}
	if calls, registers := len(b.fetchTimes()), b.registerCount(); calls != 2 || registers != 1 {
		t.Fatalf("%d calls for the doors and %d registers, want 2 and 1", calls, registers)
	}

	// A register that fails too: no second call for the doors, which the
	// backend would answer 404 again.
	b = &backend{paths: doors, quota: quota, unknown: true, failRegisters: 1}
	ag, _ = testAgent(t, b, "", t.TempDir())
	if err := ag.fetch(ctx, true); !answered(err, http.StatusNotFound) {
		t.Fatalf("the fetch ended with %v, want the 404", err)
	}
	if calls, registers := len(b.fetchTimes()), b.registerCount(); calls != 1 || registers != 1 {
		t.Fatalf("%d calls for the doors and %d registers, want 1 and 1", calls, registers)
	}
}

func TestANewRouterWhoseFirstRegisterIsLostGetsItsDoorsWithNoWait(t *testing.T) {
	b := &backend{
		paths:         []Path{path(1, 1, "a")},
		quota:         Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 30},
		unknown:       true,
		failRegisters: 1,
	}
	ag, _ := testAgent(t, b, "", t.TempDir(), func(o *Options) {
		o.RetryMin, o.RetryMax = time.Hour, time.Hour
	})
	start(t, ag)
	waitFor(t, "the doors are here", func() bool { return ag.currentConfigs() != nil })
}

func TestA404RegistersTheRouterAndSendsTheSameEventsOnceMore(t *testing.T) {
	b := &backend{eventAnswers: []int{
		http.StatusNotFound, http.StatusOK,
		http.StatusNotFound, http.StatusNotFound,
	}}
	ag, _ := testAgent(t, b, "", t.TempDir())
	ag.event("connected", nil)
	ag.event("heartbeat", nil)
	ctx := context.Background()

	ag.flush(ctx)
	if n := ag.waiting(); n != 0 {
		t.Fatalf("%d events wait after the router registered and sent them again", n)
	}
	if got := b.registerCount(); got != 1 {
		t.Fatalf("the router registered %d times after a 404, want 1", got)
	}
	if got, want := fmt.Sprint(b.eventTypes()), "[connected heartbeat]"; got != want {
		t.Fatalf("the backend took %s, want %s", got, want)
	}

	// Still unknown after it registered: one register a flush, and the
	// events wait.
	ag.event("disconnected", nil)
	ag.flush(ctx)
	if n := ag.waiting(); n != 1 {
		t.Fatalf("%d events wait after a second 404, want the 1 sent", n)
	}
	if got := b.registerCount(); got != 2 {
		t.Fatalf("the router registered %d times in two flushes, want 2", got)
	}
	if got, want := fmt.Sprint(b.batchSizes()), "[2 2 1 1]"; got != want {
		t.Fatalf("events calls carried %s, want %s", got, want)
	}
}

func TestA422DropsOnlyTheEventTheBackendRefuses(t *testing.T) {
	var mu sync.Mutex
	var lines []string
	b := &backend{refuse: func(e map[string]any) bool { return e["n"] == 1.0 }}
	ag, _ := testAgent(t, b, "", t.TempDir(), func(o *Options) {
		o.Logf = func(format string, args ...any) {
			mu.Lock()
			defer mu.Unlock()
			lines = append(lines, fmt.Sprintf(format, args...))
		}
	})
	for i := range 3 {
		ag.event("heartbeat", map[string]any{"n": i})
	}
	ctx := context.Background()

	ag.flush(ctx)
	if n := ag.waiting(); n != 0 {
		t.Fatalf("%d events wait after the backend took or refused each one", n)
	}
	if got, want := fmt.Sprint(b.batchSizes()), "[3 1 1 1]"; got != want {
		t.Fatalf("events calls carried %s, want %s: the batch, then one at a time", got, want)
	}
	if got, want := fmt.Sprint(sentNumbers(b)), "[0 2]"; got != want {
		t.Fatalf("the backend took events %s, want %s: only the refused one is dropped", got, want)
	}
	mu.Lock()
	logged := fmt.Sprint(lines)
	mu.Unlock()
	if want := "[[agent] events: the backend answered 422, 1 dropped]"; logged != want {
		t.Fatalf("logged %s, want %s", logged, want)
	}

	// The next flush goes 50 at a time again.
	for i := range 60 {
		ag.event("heartbeat", map[string]any{"n": 3 + i})
	}
	ag.flush(ctx)
	if got, want := fmt.Sprint(b.batchSizes()[4:]), "[50 10]"; got != want {
		t.Fatalf("the next flush's calls carried %s, want %s", got, want)
	}
	if n := len(b.eventList()); n != 62 {
		t.Fatalf("the backend took %d events, want 62", n)
	}
}

// flushAll flushes until no event waits. It fails when a flush makes more
// than flushCalls calls or leaves as many events waiting as before.
func flushAll(t *testing.T, ag *Agent, b *backend) {
	t.Helper()
	for flushes := 1; ag.waiting() > 0; flushes++ {
		before, calls := ag.waiting(), len(b.batchSizes())
		ag.flush(context.Background())
		if n := len(b.batchSizes()) - calls; n > flushCalls {
			t.Fatalf("flush %d made %d events calls, want at most %d", flushes, n, flushCalls)
		}
		if n := ag.waiting(); n >= before {
			t.Fatalf("flush %d left %d events waiting, from %d", flushes, n, before)
		}
	}
}

func TestEventsQueuedBehindARefusedOneAreNotLost(t *testing.T) {
	// A router back after hours offline holds 200 events, and the backend
	// refuses some of them. The loop that watches the tunnel waits for each
	// flush, so a flush makes a few calls and leaves the rest for the next.
	for _, c := range []struct {
		name    string
		refused func(n int) bool
	}{
		{"the oldest", func(n int) bool { return n == 0 }},
		{"one in the first call", func(n int) bool { return n == 10 }},
		{"the last of the first call", func(n int) bool { return n == eventsPerBatch-1 }},
		{"one in a later call", func(n int) bool { return n == 150 }},
		{"the newest", func(n int) bool { return n == eventsKept-1 }},
		{"every third", func(n int) bool { return n%3 == 0 }},
	} {
		t.Run(c.name, func(t *testing.T) {
			b := &backend{refuse: func(e map[string]any) bool { return c.refused(int(e["n"].(float64))) }}
			ag, _ := testAgent(t, b, "", t.TempDir())
			var want []int
			for i := range eventsKept {
				ag.event("heartbeat", map[string]any{"n": i})
				if !c.refused(i) {
					want = append(want, i)
				}
			}

			flushAll(t, ag, b)
			if got := sentNumbers(b); fmt.Sprint(got) != fmt.Sprint(want) {
				t.Fatalf("the backend took events %v, want every one but the refused, once each and in order: %v", got, want)
			}
		})
	}
}

func TestAFlushStopsAfterAFewCallsAndTheRestWait(t *testing.T) {
	b := &backend{refuse: func(e map[string]any) bool { return e["n"] == 10.0 }}
	ag, _ := testAgent(t, b, "", t.TempDir())
	for i := range eventsKept {
		ag.event("heartbeat", map[string]any{"n": i})
	}
	ctx := context.Background()

	// The first call is refused, then 7 go one at a time.
	ag.flush(ctx)
	if got, want := fmt.Sprint(b.batchSizes()), "[50 1 1 1 1 1 1 1]"; got != want {
		t.Fatalf("events calls carried %s, want %s", got, want)
	}
	if n := ag.waiting(); n != eventsKept-7 {
		t.Fatalf("%d events wait, want the %d not sent", n, eventsKept-7)
	}
	// The next flush finds the refused one, and the one after goes 50 at a
	// time again.
	ag.flush(ctx)
	ag.flush(ctx)
	if got, want := fmt.Sprint(b.batchSizes()[8:]), "[50 1 1 1 1 1 1 1 50 50 50 36]"; got != want {
		t.Fatalf("the next flushes' calls carried %s, want %s", got, want)
	}
	if n := ag.waiting(); n != 0 {
		t.Fatalf("%d events wait after three flushes", n)
	}
}

func TestAFlushWithoutARefusalSendsAllItKeeps(t *testing.T) {
	// A 404 and the register cost one call more, still within one flush.
	b := &backend{eventAnswers: []int{http.StatusNotFound}}
	ag, _ := testAgent(t, b, "", t.TempDir())
	for i := range eventsKept {
		ag.event("heartbeat", map[string]any{"n": i})
	}

	ag.flush(context.Background())
	if n := ag.waiting(); n != 0 {
		t.Fatalf("%d events wait after one flush without a refusal", n)
	}
	if got, want := fmt.Sprint(b.batchSizes()), "[50 50 50 50 50]"; got != want {
		t.Fatalf("events calls carried %s, want %s", got, want)
	}
}

func TestEventsAfterARefusedOneWaitWhenTheBackendStopsTakingThem(t *testing.T) {
	// One at a time after the 422: the first is refused, the second taken,
	// the third answered 503.
	b := &backend{
		refuse:       func(e map[string]any) bool { return e["n"] == 0.0 },
		eventAnswers: []int{http.StatusOK, http.StatusOK, http.StatusOK, http.StatusServiceUnavailable},
	}
	ag, _ := testAgent(t, b, "", t.TempDir())
	for i := range 5 {
		ag.event("heartbeat", map[string]any{"n": i})
	}
	ctx := context.Background()

	ag.flush(ctx)
	if n := ag.waiting(); n != 3 {
		t.Fatalf("%d events wait after the 503, want the 3 not sent", n)
	}
	ag.flush(ctx)
	if got, want := fmt.Sprint(b.batchSizes()), "[5 1 1 1 3]"; got != want {
		t.Fatalf("events calls carried %s, want %s", got, want)
	}
	if got, want := fmt.Sprint(sentNumbers(b)), "[1 2 3 4]"; got != want {
		t.Fatalf("the backend took events %s, want %s", got, want)
	}
}

func TestA422ThroughARelayIsStillA422(t *testing.T) {
	if !answered(fmt.Errorf("relay 1: %w", &APIError{Status: 422}), 422) {
		t.Error("a 422 that came through a relay is not read as one")
	}
	if answered(&APIError{Status: 400}, 422) || answered(errors.New("direct: timed out"), 422) {
		t.Error("another answer, or no answer, is read as a 422")
	}
	if answered(nil, 422) {
		t.Error("a call that was taken is read as a 422")
	}
}

func TestEventsGoFiftyAtATimeAndTheOnesNotSentWait(t *testing.T) {
	b := &backend{eventAnswers: []int{http.StatusOK, http.StatusServiceUnavailable}}
	ag, _ := testAgent(t, b, "", t.TempDir())
	for i := range 250 {
		ag.event("heartbeat", map[string]any{"n": i})
	}
	ctx := context.Background()

	// 200 are kept, the newest. The first 50 are taken, the next 50 answered
	// with a 503, so they and the 100 after them wait.
	ag.flush(ctx)
	if n := ag.waiting(); n != 150 {
		t.Fatalf("%d events wait after the second call of the flush failed, want 150", n)
	}
	ag.flush(ctx)
	if n := ag.waiting(); n != 0 {
		t.Fatalf("%d events wait after every call was taken", n)
	}
	if got, want := fmt.Sprint(b.batchSizes()), "[50 50 50 50 50]"; got != want {
		t.Fatalf("events calls carried %s, want %s", got, want)
	}
	got := b.eventList()
	if len(got) != 200 {
		t.Fatalf("the backend took %d events, want the newest 200 once each", len(got))
	}
	for i, e := range got {
		if n := e["n"].(float64); int(n) != 50+i {
			t.Fatalf("event %d is number %v, want %d: sent out of order or twice", i, n, 50+i)
		}
	}
}

func TestEventsKeptAfterAFailedCallStayWithinTheCap(t *testing.T) {
	for _, status := range []int{http.StatusServiceUnavailable, http.StatusForbidden} {
		t.Run(http.StatusText(status), func(t *testing.T) {
			b := &backend{eventAnswers: []int{status}, release: make(chan struct{})}
			ag, _ := testAgent(t, b, "", t.TempDir())
			for i := range eventsKept {
				ag.event("heartbeat", map[string]any{"n": i})
			}
			b.holdEvents.Store(true)
			done := make(chan struct{})
			go func() {
				defer close(done)
				ag.flush(context.Background())
			}()
			waitFor(t, "the events call arrives", func() bool { return b.held.Load() == 1 })
			// Recorded while the call is under way, then the call fails.
			for i := range 10 {
				ag.event("heartbeat", map[string]any{"n": eventsKept + i})
			}
			close(b.release)
			<-done

			ag.mu.Lock()
			kept := append([]map[string]any(nil), ag.events...)
			ag.mu.Unlock()
			if len(kept) != eventsKept {
				t.Fatalf("%d events wait, want the %d a router keeps", len(kept), eventsKept)
			}
			if first, last := kept[0]["n"], kept[len(kept)-1]["n"]; first != 10 || last != eventsKept+9 {
				t.Fatalf("events %v to %v wait, want the newest, 10 to %d", first, last, eventsKept+9)
			}
		})
	}
}

func contains(list []string, s string) bool {
	for _, item := range list {
		if item == s {
			return true
		}
	}
	return false
}

var _ = config.MaxAlternates
