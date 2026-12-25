package engine

import (
	"context"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"strconv"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	appstats "github.com/xtls/xray-core/app/stats"
	"github.com/xtls/xray-core/features/stats"
	"github.com/xtls/xray-core/proxy/autoselect"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// clock is a fake clock that moves only when told to, or when the check
// waits on it.
type clock struct {
	mu  sync.Mutex
	at  time.Time
	gap []time.Duration
}

func newClock() *clock { return &clock{at: time.Date(2026, 12, 3, 9, 0, 0, 0, time.UTC)} }

func (c *clock) now() time.Time {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.at
}

func (c *clock) move(d time.Duration) {
	c.mu.Lock()
	c.at = c.at.Add(d)
	c.mu.Unlock()
}

// wait is the check's wait on this clock: it notes d and moves the clock.
func (c *clock) wait(ctx context.Context, d time.Duration) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	c.mu.Lock()
	c.gap = append(c.gap, d)
	c.at = c.at.Add(d)
	c.mu.Unlock()
	return nil
}

// rig is a check with a fake clock, fake counters and fake fetches. door
// is the position of the door in use; bytes are what each door carried.
type rig struct {
	t       *testing.T
	clock   *clock
	watch   *selfWatch
	online  bool
	door    int
	bytes   map[int]doorBytes
	answers []bool
	fetches int
	kicks   int
	group   bool
	// fetchBytes are added to the door in use by each fetch, as a real
	// fetch adds to its counters.
	fetchBytes doorBytes
	// duringFetch runs inside each fetch.
	duringFetch func()
}

func newRig(t *testing.T) *rig {
	r := &rig{t: t, clock: newClock(), online: true, bytes: map[int]doorBytes{}, group: true}
	r.watch = newSelfWatch(r.clock.now, r.carried())
	r.watch.wait = r.clock.wait
	return r
}

func (r *rig) carried() map[int]doorBytes {
	out := map[int]doorBytes{}
	for k, v := range r.bytes {
		out[k] = v
	}
	return out
}

// send adds bytes to door i, as the phone's traffic would.
func (r *rig) send(i int, up, down int64) {
	b := r.bytes[i]
	b.up += up
	b.down += down
	r.bytes[i] = b
}

func (r *rig) check(ctx context.Context) SelfCheckResult {
	return r.watch.check(ctx, selfCheckSteps{
		online:  r.online,
		carried: r.carried,
		inUse:   func() int { return r.door },
		fetch: func(context.Context) bool {
			r.fetches++
			r.send(r.door, r.fetchBytes.up, r.fetchBytes.down)
			if r.duringFetch != nil {
				r.duringFetch()
			}
			if len(r.answers) == 0 {
				return false
			}
			ok := r.answers[0]
			r.answers = r.answers[1:]
			return ok
		},
		kick: func() bool {
			r.kicks++
			return r.group
		},
	})
}

// away moves the clock past the time the app counts as away.
func (r *rig) away() { r.clock.move(selfCheckAppAway) }

func TestTheCheckWaitsWhileTheAppAsksForTheCounters(t *testing.T) {
	r := newRig(t)
	// The tunnel just came up: the app that started it is there.
	r.send(0, 5000, 0)
	if got := r.check(context.Background()); got.Result != SelfCheckApp {
		t.Fatalf("right after the start: %+v, want app", got)
	}
	// The app asks a minute before the next check is due.
	r.clock.move(SelfCheckEvery - time.Minute)
	r.watch.noteApp()
	r.clock.move(time.Minute)
	r.send(0, 5000, 0)
	if got := r.check(context.Background()); got.Result != SelfCheckApp {
		t.Fatalf("five minutes on, the app asked a minute ago: %+v, want app", got)
	}
	if r.fetches != 0 {
		t.Fatalf("%d fetches while the app watches, want none", r.fetches)
	}
	// Away seven minutes: the check runs.
	r.clock.move(selfCheckAppAway - time.Minute)
	r.send(0, 5000, 0)
	r.answers = []bool{true}
	if got := r.check(context.Background()); got.Result != SelfCheckPassed {
		t.Fatalf("app away for seven minutes: %+v, want passed", got)
	}
}

func TestTheCheckRunsNoMoreOftenThanEveryFiveMinutes(t *testing.T) {
	r := newRig(t)
	r.away()
	if got := r.check(context.Background()); got.Result != SelfCheckIdle {
		t.Fatalf("first check: %+v, want idle", got)
	}
	for _, after := range []time.Duration{0, time.Second, SelfCheckEvery - time.Second} {
		r.clock.move(after - r.clock.now().Sub(r.watch.last))
		r.send(0, 5000, 0)
		if got := r.check(context.Background()); got.Result != SelfCheckEarly {
			t.Fatalf("%v after the last: %+v, want early", after, got)
		}
	}
	if r.fetches != 0 {
		t.Fatalf("%d fetches from early calls, want none", r.fetches)
	}
	r.clock.move(time.Second)
	r.answers = []bool{true}
	got := r.check(context.Background())
	if got.Result != SelfCheckPassed || got.Up != 15000 {
		t.Fatalf("five minutes after the last: %+v, want passed with the 15000 bytes sent since", got)
	}
}

func TestAnIdleOrOfflinePhoneOrADoorThatAnswersCostsNoFetch(t *testing.T) {
	cases := []struct {
		name     string
		up, down int64
		online   bool
		want     string
	}{
		{"nothing sent", 0, 0, true, SelfCheckIdle},
		{"under a kilobyte sent", selfCheckMinUp - 1, 0, true, SelfCheckIdle},
		{"data came back", 50_000, selfCheckMinDown, true, SelfCheckCarrying},
		{"no network", 50_000, 0, false, SelfCheckOffline},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			r := newRig(t)
			r.online = c.online
			r.away()
			r.send(0, c.up, c.down)
			got := r.check(context.Background())
			if got.Result != c.want || r.fetches != 0 || r.kicks != 0 {
				t.Fatalf("%+v with %d fetches and %d kicks, want %s and nothing else", got, r.fetches, r.kicks, c.want)
			}
		})
	}
}

func TestOneAnsweredFetchPasses(t *testing.T) {
	r := newRig(t)
	r.away()
	r.send(0, 4096, 100)
	r.answers = []bool{false, true}
	got := r.check(context.Background())
	if got.Result != SelfCheckPassed || got.Tries != 2 || got.Failed != 1 || got.Kicked {
		t.Fatalf("%+v, want passed on the second fetch with no kick", got)
	}
	if got.Up != 4096 || got.Down != 100 || got.Checks != 1 || got.Stalls != 0 {
		t.Fatalf("%+v, want the window's bytes and one check without a stall", got)
	}
	if len(r.clock.gap) != 1 || r.clock.gap[0] != selfCheckGap {
		t.Fatalf("waits %v, want one of %v", r.clock.gap, selfCheckGap)
	}
	if got.Ms != selfCheckGap.Milliseconds() {
		t.Fatalf("took %d ms on the fake clock, want %d", got.Ms, selfCheckGap.Milliseconds())
	}
}

func TestAStalledDoorIsCountedAndTheGroupMeasuresAgain(t *testing.T) {
	r := newRig(t)
	r.away()
	r.send(0, 8000, 0)
	got := r.check(context.Background())
	if got.Result != SelfCheckStalled || got.Tries != selfCheckTries || got.Failed != selfCheckTries {
		t.Fatalf("%+v, want stalled after %d failed fetches", got, selfCheckTries)
	}
	if !got.Kicked || r.kicks != 1 {
		t.Fatalf("kicked %v, %d kicks, want the group asked once", got.Kicked, r.kicks)
	}
	if got.Checks != 1 || got.Stalls != 1 {
		t.Fatalf("%+v, want one check and one stall", got)
	}
	if want := []time.Duration{selfCheckGap, selfCheckGap}; len(r.clock.gap) != 2 || r.clock.gap[0] != want[0] || r.clock.gap[1] != want[1] {
		t.Fatalf("waits %v, want %v", r.clock.gap, want)
	}

	// The next heartbeat takes the counts, and the one after has none.
	beat := r.watch.beat()
	if beat["checks"] != 1 || beat["stalls"] != 1 {
		t.Fatalf("beat %v, want one check and one stall", beat)
	}
	if again := r.watch.beat(); again != nil {
		t.Fatalf("second beat %v, want nothing", again)
	}

	// With one door there is no group to ask: still a stall, not a kick.
	one := newRig(t)
	one.group = false
	one.away()
	one.send(0, 8000, 0)
	if got := one.check(context.Background()); got.Result != SelfCheckStalled || got.Kicked {
		t.Fatalf("one door: %+v, want stalled and not kicked", got)
	}
}

func TestTheWindowIsTheDoorInUse(t *testing.T) {
	r := newRig(t)
	r.away()
	// A standby door's own measurements bring data back; the door in use
	// sends and gets nothing.
	r.door = 2
	r.send(2, 6000, 0)
	r.send(1, 500, 20_000)
	r.answers = []bool{true}
	got := r.check(context.Background())
	if got.Result != SelfCheckPassed || got.Up != 6000 || got.Down != 0 {
		t.Fatalf("%+v, want the door in use's bytes alone, and a fetch", got)
	}
}

func TestTheChecksOwnFetchesAreNotTheNextWindow(t *testing.T) {
	r := newRig(t)
	r.away()
	r.send(0, 2000, 0)
	// Each fetch adds what a 204 over a door costs.
	r.fetchBytes = doorBytes{up: 400, down: 700}
	if got := r.check(context.Background()); got.Result != SelfCheckStalled {
		t.Fatalf("%+v, want stalled", got)
	}
	r.clock.move(SelfCheckEvery)
	got := r.check(context.Background())
	if got.Result != SelfCheckIdle || got.Up != 0 || got.Down != 0 {
		t.Fatalf("next check %+v, want idle with nothing from the fetches", got)
	}
}

func TestAStopDuringTheCheckCountsNothing(t *testing.T) {
	r := newRig(t)
	r.away()
	r.send(0, 8000, 0)
	ctx, cancel := context.WithCancel(context.Background())
	r.duringFetch = cancel
	got := r.check(ctx)
	if got.Result != SelfCheckStopped || got.Tries != 1 || got.Kicked || r.kicks != 0 {
		t.Fatalf("%+v with %d kicks, want stopped after one fetch and no kick", got, r.kicks)
	}
	if got.Checks != 0 || got.Stalls != 0 || r.watch.beat() != nil {
		t.Fatalf("%+v, want nothing counted", got)
	}
}

// The phone goes to sleep during the fetches: the check ends at once,
// counts nothing and asks no group, and the next check runs as before.
func TestACancelDuringTheCheckEndsItWithNoKick(t *testing.T) {
	r := newRig(t)
	if r.watch.cancelCheck() {
		t.Fatal("a cancel with no check under way reported one")
	}
	r.away()
	r.send(0, 8000, 0)
	cancelled := false
	r.duringFetch = func() { cancelled = r.watch.cancelCheck() }
	got := r.check(context.Background())
	if !cancelled {
		t.Fatal("the cancel during a fetch found no check under way")
	}
	if got.Result != SelfCheckStopped || got.Tries != 1 || got.Kicked || r.kicks != 0 {
		t.Fatalf("%+v with %d kicks, want stopped after one fetch and no kick", got, r.kicks)
	}
	if got.Checks != 0 || got.Stalls != 0 || r.watch.beat() != nil {
		t.Fatalf("%+v, want nothing counted", got)
	}
	if r.watch.cancelCheck() {
		t.Fatal("a cancel after the check ended reported one under way")
	}

	// Five minutes on, a check runs in full and asks the group.
	r.duringFetch = nil
	r.clock.move(SelfCheckEvery)
	r.send(0, 8000, 0)
	got = r.check(context.Background())
	if got.Result != SelfCheckStalled || got.Tries != selfCheckTries || !got.Kicked || r.kicks != 1 {
		t.Fatalf("the next check %+v with %d kicks, want stalled with one kick", got, r.kicks)
	}
}

// Stalls in a row ask the group once. A check that finds the door in use
// working, by a fetch that answered or by data that came back, lets the
// next stall ask again.
func TestStallsInARowAskTheGroupOnce(t *testing.T) {
	r := newRig(t)
	r.away()
	stall := func(name string, wantKick bool) {
		t.Helper()
		r.send(r.door, 8000, 0)
		before := r.kicks
		got := r.check(context.Background())
		wantKicks := 0
		if wantKick {
			wantKicks = 1
		}
		if got.Result != SelfCheckStalled || got.Kicked != wantKick || r.kicks-before != wantKicks {
			t.Fatalf("%s: %+v with %d new kicks, want stalled and kicked %v", name, got, r.kicks-before, wantKick)
		}
		r.clock.move(SelfCheckEvery)
	}
	stall("first stall", true)
	stall("second stall in a row", false)
	stall("third stall in a row", false)
	if got := r.watch.beat(); got["checks"] != 3 || got["stalls"] != 3 {
		t.Fatalf("beat %v, want every stall counted", got)
	}

	// A fetch answers: the next stall asks again.
	r.send(r.door, 8000, 0)
	r.answers = []bool{true}
	if got := r.check(context.Background()); got.Result != SelfCheckPassed {
		t.Fatalf("%+v, want passed", got)
	}
	r.clock.move(SelfCheckEvery)
	stall("stall after a pass", true)
	stall("stall after that", false)

	// The door brought data back: the next stall asks again.
	r.send(r.door, 8000, selfCheckMinDown)
	if got := r.check(context.Background()); got.Result != SelfCheckCarrying {
		t.Fatalf("%+v, want carrying", got)
	}
	r.clock.move(SelfCheckEvery)
	stall("stall after the door carried", true)

	// Checks that say nothing of the door keep the group unasked.
	r.send(r.door, 10, 0)
	if got := r.check(context.Background()); got.Result != SelfCheckIdle {
		t.Fatalf("%+v, want idle", got)
	}
	r.clock.move(SelfCheckEvery)
	r.online = false
	r.send(r.door, 8000, 0)
	if got := r.check(context.Background()); got.Result != SelfCheckOffline {
		t.Fatalf("%+v, want offline", got)
	}
	r.online = true
	r.clock.move(SelfCheckEvery)
	stall("stall after idle and offline checks", false)

	// A check ended by a cancel says nothing of the door either.
	r.send(r.door, 8000, 0)
	r.duringFetch = func() { r.watch.cancelCheck() }
	if got := r.check(context.Background()); got.Result != SelfCheckStopped {
		t.Fatalf("%+v, want stopped", got)
	}
	r.duringFetch = nil
	r.clock.move(SelfCheckEvery)
	stall("stall after a cancelled check", false)
}

// With one door there is no group to ask, so no stall counts as one that
// asked, and each stall tries.
func TestWithoutAGroupEveryStallTries(t *testing.T) {
	r := newRig(t)
	r.group = false
	r.away()
	for i := 0; i < 2; i++ {
		r.send(0, 8000, 0)
		if got := r.check(context.Background()); got.Result != SelfCheckStalled || got.Kicked {
			t.Fatalf("stall %d: %+v, want stalled and not kicked", i+1, got)
		}
		r.clock.move(SelfCheckEvery)
	}
	if r.kicks != 2 {
		t.Fatalf("%d tries to ask a group, want one for each stall", r.kicks)
	}
}

func TestASecondCheckWhileOneRunsAnswersBusy(t *testing.T) {
	r := newRig(t)
	r.away()
	r.send(0, 8000, 0)
	var inner SelfCheckResult
	r.duringFetch = func() {
		if r.fetches == 1 {
			inner = r.check(context.Background())
		}
	}
	r.answers = []bool{true}
	if got := r.check(context.Background()); got.Result != SelfCheckPassed {
		t.Fatalf("%+v, want passed", got)
	}
	if inner.Result != SelfCheckBusy {
		t.Fatalf("the check made during a fetch: %+v, want busy", inner)
	}
}

// counters is a stats manager with the counters of two doors and the
// direct outbound.
func counters(t *testing.T) stats.Manager {
	t.Helper()
	m, err := appstats.NewManager(context.Background(), &appstats.Config{})
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"proxy@0", "proxy@1", "direct"} {
		for _, way := range []string{"uplink", "downlink"} {
			if _, err := m.RegisterCounter("outbound>>>" + name + ">>>traffic>>>" + way); err != nil {
				t.Fatal(err)
			}
		}
	}
	return m
}

func add(m stats.Manager, door, way string, n int64) {
	m.GetCounter("outbound>>>" + door + ">>>traffic>>>" + way).Add(n)
}

func TestTheTallyCountsWhatEveryReaderTookAndLeavesTheCountersToThem(t *testing.T) {
	m := counters(t)
	tally := newByteTally()
	add(m, "proxy@0", "uplink", 100)
	add(m, "proxy@1", "downlink", 7)
	add(m, "direct", "downlink", 999)

	// The app's read takes the bytes, as before.
	read, ok := doorTraffic(m, tally)
	if !ok || read[0].up != 100 || read[1].down != 7 {
		t.Fatalf("read %v, want 100 up on door 0 and 7 down on door 1", read)
	}
	add(m, "proxy@0", "uplink", 50)
	add(m, "proxy@0", "downlink", 30)

	// The check sees what was taken and what is there now, and takes
	// nothing.
	total := tally.total(m)
	if total[0] != (doorBytes{up: 150, down: 30}) || total[1] != (doorBytes{down: 7}) || len(total) != 2 {
		t.Fatalf("total %v, want door 0 at 150 up and 30 down, door 1 at 7 down, and not direct", total)
	}
	if again, _ := doorTraffic(m, tally); again[0] != (doorBytes{up: 50, down: 30}) {
		t.Fatalf("the next read %v, want the 50 up and 30 down the check left", again)
	}
	if after := tally.total(m); after[0] != (doorBytes{up: 150, down: 30}) {
		t.Fatalf("total after the read %v, want it unchanged", after)
	}

	// Without a tally the read is the read it always was.
	add(m, "proxy@1", "uplink", 5)
	if plain, _ := doorTraffic(m, nil); plain[1].up != 5 {
		t.Fatalf("read without a tally %v, want 5 up on door 1", plain)
	}
	if (*byteTally)(nil).total(m) == nil {
		t.Fatal("a nil tally's total is nil, want an empty map")
	}
}

// groupWeb answers 204 to every request and counts them. Once hang is
// set, it answers nothing until the request ends.
func groupWeb(t *testing.T) (url, addr string, hits *atomic.Int32, hang *atomic.Bool) {
	t.Helper()
	return serveGroupWeb(t, nil)
}

// gatedGroupWeb is groupWeb behind a tlsGate. open opens the gate.
func gatedGroupWeb(t *testing.T) (url, addr string, hits *atomic.Int32, open func()) {
	t.Helper()
	var gate *tlsGate
	url, addr, hits, _ = serveGroupWeb(t, func(l net.Listener) net.Listener {
		gate = &tlsGate{Listener: l, opened: make(chan struct{})}
		return gate
	})
	return url, addr, hits, gate.open
}

// serveGroupWeb is groupWeb. When wrap is not nil, the server listens on
// the listener wrap returns.
func serveGroupWeb(t *testing.T, wrap func(net.Listener) net.Listener) (url, addr string, hits *atomic.Int32, hang *atomic.Bool) {
	t.Helper()
	hits, hang = new(atomic.Int32), new(atomic.Bool)
	stop := make(chan struct{})
	srv := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits.Add(1)
		if hang.Load() {
			select {
			case <-r.Context().Done():
			case <-stop:
			}
			return
		}
		w.WriteHeader(http.StatusNoContent)
	}))
	if wrap != nil {
		srv.Listener = wrap(srv.Listener)
	}
	srv.Start()
	// Cleanups run last first: the waiting requests end, then the server.
	t.Cleanup(srv.Close)
	t.Cleanup(func() { close(stop) })
	port := srv.Listener.Addr().(*net.TCPAddr).Port
	return "http://" + probeHost + ":" + strconv.Itoa(port) + "/generate_204", srv.Listener.Addr().String(), hits, hang
}

// tlsGate is a listener that holds every connection which begins with a
// TLS handshake until open is called. After that the connection goes on
// to the server, which answers it with a plain HTTP error, as it does
// without the gate.
//
// The door group checks its doors with an https page (config.ProbeURL).
// The test doors send that check to the test's web server too, and the
// server cannot answer it, so every check of the group fails. A failed
// check can mark a door dead when the group has not yet seen the door
// carry a connection. When that happens to the chosen door before the
// connect's own fetch has gone through it, the group moves to another
// door. While the gate is shut, a check can end only at its own time
// limit, 5 seconds for each of its two pages.
type tlsGate struct {
	net.Listener
	opened chan struct{}
	once   sync.Once
}

func (g *tlsGate) open() { g.once.Do(func() { close(g.opened) }) }

func (g *tlsGate) Accept() (net.Conn, error) {
	c, err := g.Listener.Accept()
	if err != nil {
		return nil, err
	}
	return &gatedConn{Conn: c, opened: g.opened, closed: make(chan struct{})}, nil
}

// gatedConn is one connection of a tlsGate. Its first read waits for the
// gate when the bytes begin a TLS handshake record (type 22), or until the
// connection is closed.
type gatedConn struct {
	net.Conn
	opened    <-chan struct{}
	closed    chan struct{}
	closeOnce sync.Once
	begun     bool
}

func (c *gatedConn) Read(b []byte) (int, error) {
	n, err := c.Conn.Read(b)
	if c.begun || n == 0 {
		return n, err
	}
	c.begun = true
	if b[0] == 0x16 {
		select {
		case <-c.opened:
		case <-c.closed:
			return 0, net.ErrClosed
		}
	}
	return n, err
}

func (c *gatedConn) Close() error {
	c.closeOnce.Do(func() { close(c.closed) })
	return c.Conn.Close()
}

// groupState is the state the running door group reports.
func groupState(t *testing.T) autoselect.GroupStatus {
	t.Helper()
	for _, g := range autoselect.Statuses() {
		if g.Tag == config.ProxyTag {
			return g
		}
	}
	t.Fatal("no door group is running")
	return autoselect.GroupStatus{}
}

func TestTheChecksFetchLeavesTheGroupIdle(t *testing.T) {
	url, webAddr, _, _ := groupWeb(t)
	a, closeA := door(t, webAddr)
	defer closeA()
	b, closeB := door(t, webAddr)
	defer closeB()
	built, err := config.Build(context.Background(), config.Request{Link: a, Alternates: []string{b}}, func(context.Context, string) ([]netip.Addr, error) {
		return nil, errors.New("no lookups in this test")
	})
	if err != nil {
		t.Fatal(err)
	}
	// The group as the tunnel builds it, with its idle time cut to 3 seconds
	// and its probes sent to the test's web server.
	for i, out := range built.Config.Outbounds {
		if out.Tag != config.ProxyTag {
			continue
		}
		raw, _ := json.Marshal(out.Settings)
		var settings map[string]any
		_ = json.Unmarshal(raw, &settings)
		settings["idleAfter"] = "3s"
		settings["probeURL"] = url
		delete(settings, "fallbackProbeURL")
		built.Config.Outbounds[i].Settings = settings
	}
	inst, err := startInstance(built.Config)
	if err != nil {
		t.Fatal(err)
	}
	defer inst.Close()

	idle := func(within time.Duration) bool {
		deadline := time.Now().Add(within)
		for time.Now().Before(deadline) {
			if groupState(t).State == "idle" {
				return true
			}
			time.Sleep(100 * time.Millisecond)
		}
		return false
	}
	if !idle(10 * time.Second) {
		t.Fatalf("the group never went idle: %s", groupState(t).State)
	}

	selected := doorInUse(built.Doors)
	if _, ok := config.MemberIndex(selected); !ok {
		t.Fatalf("the door in use is %q, want one of the group's doors", selected)
	}
	for i := 0; i < 3; i++ {
		if err := fetchThroughDoor(context.Background(), inst, selected, url, 5*time.Second); err != nil {
			t.Fatalf("fetch %d through the door in use: %v", i+1, err)
		}
	}
	// Right after the fetches the group is idle: a fetch through it would
	// have woken it at once, as the last part of this test shows.
	if st := groupState(t).State; st != "idle" {
		t.Fatalf("right after the check's fetches the group is %s, want idle", st)
	}
	// Three ticks of the group's monitor later it is still idle.
	time.Sleep(1600 * time.Millisecond)
	if st := groupState(t).State; st != "idle" {
		t.Fatalf("after the check's fetches the group is %s, want idle", st)
	}

	// The same fetch routed as the phone's traffic is, through the group,
	// wakes it: the test can tell the two apart.
	if err := fetchThroughDoor(context.Background(), inst, "", url, 5*time.Second); err != nil {
		t.Fatalf("fetch through the group: %v", err)
	}
	if st := groupState(t).State; st == "idle" {
		t.Fatal("a fetch through the group left it idle; the test cannot see the difference")
	}
}

// waitStandbyProbed waits until a door of the running group other than
// inUse has been probed once, and returns its tag.
func waitStandbyProbed(t *testing.T, inUse string) string {
	t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		for _, m := range groupState(t).Members {
			if m.Tag != inUse && m.LastProbeAgoMs >= 0 {
				return m.Tag
			}
		}
		time.Sleep(50 * time.Millisecond)
	}
	t.Fatalf("no door other than %s was probed within 10s", inUse)
	return ""
}

// probedSince reports whether the group's door tag ends a probe after
// start, waiting up to within.
func probedSince(t *testing.T, tag string, start time.Time, within time.Duration) bool {
	t.Helper()
	deadline := time.Now().Add(within)
	for time.Now().Before(deadline) {
		elapsed := time.Since(start).Milliseconds()
		for _, m := range groupState(t).Members {
			// The status's own clock reads at or after elapsed, so a probe
			// that ended less than elapsed ago ended after start.
			if m.Tag == tag && m.LastProbeAgoMs >= 0 && m.LastProbeAgoMs < elapsed {
				return true
			}
		}
		time.Sleep(50 * time.Millisecond)
	}
	return false
}

// checkNow makes the running tunnel's next check due and the app away, and
// makes its window read as data sent with nothing back.
func checkNow(t *testing.T, e *Engine) {
	t.Helper()
	run := e.running()
	w := run.watch
	if w == nil {
		t.Fatal("no check for the running tunnel")
	}
	seen := run.tally.total(run.inst.GetFeature(stats.ManagerType()))
	for i := 0; i < 5; i++ {
		b := seen[i]
		b.up -= 4096
		seen[i] = b
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	w.appAsked = time.Now().Add(-selfCheckAppAway)
	w.last = time.Time{}
	w.wait = func(ctx context.Context, d time.Duration) error { return ctx.Err() }
	w.seen = seen
}

// waitCarried waits until the running group has seen its door tag carry a
// connection. Only a connection can show that here, because no check of
// the group passes in these tests (tlsGate).
func waitCarried(t *testing.T, tag string) {
	t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		for _, m := range groupState(t).Members {
			if m.Tag == tag && m.LastSuccessAgoMs >= 0 {
				return
			}
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("the group did not see %s carry a connection within 10s: %+v", tag, groupState(t))
}

func TestTheTunnelChecksTheDoorInUseThroughTheEngine(t *testing.T) {
	url, webAddr, hits, openTLS := gatedGroupWeb(t)
	a, closeA := door(t, webAddr)
	b, closeB := door(t, webAddr)
	defer closeB()
	e := testEngine(url)
	e.opts.SelfCheckURL = url

	if got := e.SelfCheck(context.Background(), true); got.Result != SelfCheckDown {
		t.Fatalf("no tunnel: %+v, want down", got)
	}

	st, err := e.Connect(config.Request{Link: a, Alternates: []string{b}})
	if err != nil {
		t.Fatal(err)
	}
	if st = settle(t, e, st.Seq); st.State != Connected || st.Doors != 2 {
		t.Fatalf("state %s with %d doors (%s: %s), want a group of two", st.State, st.Doors, st.Reason, st.Error)
	}
	defer e.Disconnect()
	// The group's checks wait at the gate until the group has seen the
	// chosen door carry the connect's fetch. For 30 seconds after that
	// fetch at least, a failed check makes the door suspect, not dead, and
	// the group keeps a suspect door while no other door has passed a
	// check.
	waitCarried(t, config.MemberTag(0))
	openTLS()

	// Right after the connect the app is there.
	if got := e.SelfCheck(context.Background(), true); got.Result != SelfCheckApp {
		t.Fatalf("after the connect: %+v, want app", got)
	}

	checkNow(t, e)
	before := hits.Load()
	got := e.SelfCheck(context.Background(), true)
	if got.Result != SelfCheckPassed || got.Tries != 1 || got.Kicked {
		t.Fatalf("door in use answers: %+v, want passed at the first fetch", got)
	}
	if hits.Load() <= before {
		t.Fatal("the web server saw no fetch")
	}

	// The door in use stops answering. The fetches go to it alone, so
	// they fail although the other door answers, and the group is asked
	// to measure its doors again.
	inUse, _ := config.MemberIndex(doorInUse(e.running().doors))
	if inUse != 0 {
		t.Fatalf("door %d in use, want the chosen door 0", inUse)
	}
	// The standby door's first probe has ended, so the group's own
	// schedule probes it next only minutes from now.
	standby := waitStandbyProbed(t, doorInUse(e.running().doors))
	closeA()
	checkNow(t, e)
	kickedAt := time.Now()
	got = e.SelfCheck(context.Background(), true)
	if got.Result != SelfCheckStalled || got.Tries != selfCheckTries || !got.Kicked {
		t.Fatalf("door in use closed: %+v, want stalled after %d fetches and a kick", got, selfCheckTries)
	}
	// The kick made the group measure its doors at once: the standby door
	// is probed within seconds, not at its next turn.
	if !probedSince(t, standby, kickedAt, 5*time.Second) {
		t.Fatalf("the group did not probe %s after the stalled check", standby)
	}
	if got.Checks != 2 || got.Stalls != 1 {
		t.Fatalf("%+v, want two checks and one stall for this tunnel", got)
	}

	// The next heartbeat carries the counts, and the app's asking holds
	// the next check back.
	beat := e.Stats(true)
	block, _ := beat["self_check"].(map[string]any)
	if block["checks"] != 2 || block["stalls"] != 1 {
		t.Fatalf("heartbeat self_check %v, want 2 checks and 1 stall", beat["self_check"])
	}
	if again := e.Stats(true); again["self_check"] != nil {
		t.Fatalf("second heartbeat carries %v, want nothing", again["self_check"])
	}
	e.running().watch.mu.Lock()
	e.running().watch.last = time.Time{}
	e.running().watch.mu.Unlock()
	if got := e.SelfCheck(context.Background(), true); got.Result != SelfCheckApp {
		t.Fatalf("after the heartbeat: %+v, want app", got)
	}
}

func TestOneDoorIsCheckedThroughTheRouting(t *testing.T) {
	url, webAddr, _, _ := groupWeb(t)
	a, closeA := door(t, webAddr)
	e := testEngine(url)
	e.opts.SelfCheckURL = url
	st, err := e.Connect(config.Request{Link: a})
	if err != nil {
		t.Fatal(err)
	}
	if st = settle(t, e, st.Seq); st.State != Connected {
		t.Fatalf("state %s (%s: %s)", st.State, st.Reason, st.Error)
	}
	defer e.Disconnect()

	checkNow(t, e)
	if got := e.SelfCheck(context.Background(), true); got.Result != SelfCheckPassed {
		t.Fatalf("one door that answers: %+v, want passed", got)
	}
	closeA()
	checkNow(t, e)
	if got := e.SelfCheck(context.Background(), true); got.Result != SelfCheckStalled || got.Kicked {
		t.Fatalf("one door closed: %+v, want stalled with no group to ask", got)
	}
}

// fetchHeld starts a check of e's tunnel and waits until its first fetch is
// at the web server that counts hits, which answers nothing. That fetch
// would wait for its whole timeout, 5 seconds.
func fetchHeld(t *testing.T, e *Engine, hits *atomic.Int32) <-chan SelfCheckResult {
	t.Helper()
	before := hits.Load()
	done := make(chan SelfCheckResult, 1)
	go func() { done <- e.SelfCheck(context.Background(), true) }()
	deadline := time.Now().Add(10 * time.Second)
	for hits.Load() == before {
		if time.Now().After(deadline) {
			t.Fatal("the check sent no fetch within 10s")
		}
		time.Sleep(10 * time.Millisecond)
	}
	return done
}

func TestAStopEndsTheCheck(t *testing.T) {
	url, webAddr, hits, hang := groupWeb(t)
	a, closeA := door(t, webAddr)
	defer closeA()
	e := testEngine(url)
	e.opts.SelfCheckURL = url
	st, err := e.Connect(config.Request{Link: a})
	if err != nil {
		t.Fatal(err)
	}
	if st = settle(t, e, st.Seq); st.State != Connected {
		t.Fatalf("state %s (%s: %s)", st.State, st.Reason, st.Error)
	}
	// The web server stops answering: each fetch would wait for its whole
	// timeout.
	hang.Store(true)
	checkNow(t, e)
	done := fetchHeld(t, e, hits)
	stopped := time.Now()
	e.Disconnect()
	select {
	case got := <-done:
		if got.Result != SelfCheckStopped {
			t.Fatalf("%+v, want stopped", got)
		}
		if took := time.Since(stopped); took > 3*time.Second {
			t.Fatalf("the check ended %v after the stop, want at once", took)
		}
	case <-time.After(10 * time.Second):
		t.Fatal("the check did not end with the tunnel")
	}
}

func TestACancelEndsTheCheckAndKeepsTheTunnel(t *testing.T) {
	url, webAddr, hits, hang := groupWeb(t)
	a, closeA := door(t, webAddr)
	defer closeA()
	e := testEngine(url)
	e.opts.SelfCheckURL = url
	if e.SelfCheckCancel() {
		t.Fatal("a cancel with no tunnel reported a check under way")
	}
	st, err := e.Connect(config.Request{Link: a})
	if err != nil {
		t.Fatal(err)
	}
	if st = settle(t, e, st.Seq); st.State != Connected {
		t.Fatalf("state %s (%s: %s)", st.State, st.Reason, st.Error)
	}
	defer e.Disconnect()
	if e.SelfCheckCancel() {
		t.Fatal("a cancel with no check under way reported one")
	}
	// The web server stops answering: each fetch would wait for its whole
	// timeout.
	hang.Store(true)
	checkNow(t, e)
	done := fetchHeld(t, e, hits)
	cancelled := time.Now()
	if !e.SelfCheckCancel() {
		t.Fatal("the cancel found no check under way")
	}
	select {
	case got := <-done:
		if got.Result != SelfCheckStopped || got.Kicked {
			t.Fatalf("%+v, want stopped with no kick", got)
		}
		if took := time.Since(cancelled); took > 3*time.Second {
			t.Fatalf("the check ended %v after the cancel, want at once", took)
		}
	case <-time.After(10 * time.Second):
		t.Fatal("the cancel did not end the check")
	}
	if st := e.Status(); st.State != Connected {
		t.Fatalf("after the cancel the tunnel is %s, want connected", st.State)
	}
	if e.SelfCheckCancel() {
		t.Fatal("a cancel after the check ended reported one under way")
	}
}

// The desktop service's keeper reads the counters as the app's heartbeat
// does, but it is not the app: its read leaves the time the app last asked
// as it was, which the keeper and the tunnel's own check wait on. The
// app's read still moves it.
func TestTheKeepersReadIsNotTheAppAsking(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	c := newClock()
	e := New(Options{
		VerifyURLs:    []string{url},
		VerifyTimeout: 5 * time.Second,
		PingURL:       url,
		Resolve: func(context.Context, string) ([]netip.Addr, error) {
			return nil, errors.New("no lookups in this test")
		},
		Clock: c.now,
	})
	defer e.Close()

	if _, up := e.AppAsked(); up {
		t.Fatal("AppAsked with no tunnel up says one is")
	}
	if e.KeeperStats() != nil {
		t.Fatal("KeeperStats with no tunnel up answered")
	}
	connected(t, e, link)
	start := c.now()
	if asked, up := e.AppAsked(); !up || !asked.Equal(start) {
		t.Fatalf("right after the start: %v %v, want %v", asked, up, start)
	}

	c.move(3 * time.Minute)
	stats := e.KeeperStats()
	if _, ok := stats["bytes_up"]; !ok {
		t.Fatalf("the keeper's read has no bytes: %v", stats)
	}
	if asked, _ := e.AppAsked(); !asked.Equal(start) {
		t.Fatalf("the keeper's read moved the app's time to %v, want %v", asked, start)
	}
	c.move(time.Minute)
	e.Stats(false)
	if asked, _ := e.AppAsked(); !asked.Equal(start.Add(4 * time.Minute)) {
		t.Fatalf("after the app's read: %v, want %v", asked, start.Add(4*time.Minute))
	}
	c.move(time.Minute)
	e.Stats(true)
	if asked, _ := e.AppAsked(); !asked.Equal(start.Add(5 * time.Minute)) {
		t.Fatalf("after the app's beat: %v, want %v", asked, start.Add(5*time.Minute))
	}

	e.Disconnect()
	if _, up := e.AppAsked(); up {
		t.Fatal("AppAsked after the disconnect says a tunnel is up")
	}
}
