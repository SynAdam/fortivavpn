package engine

import (
	"context"
	"fmt"
	"io"
	"net"
	"net/http"
	"sync"
	"time"

	xnet "github.com/xtls/xray-core/common/net"
	xsession "github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/features/stats"
	"github.com/xtls/xray-core/proxy/autoselect"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// SelfCheck is the call the iOS extension makes on a timer while the app is
// away (design PR 19), with the numbers of the app's StallWatch
// (lib/services/stall_watch.dart) and of Android's keeper
// (lib/services/keeper.dart).

const (
	// SelfCheckEvery is the least time from one check to the next. A call
	// that comes sooner answers SelfCheckEarly and does nothing.
	SelfCheckEvery = 5 * time.Minute
	// selfCheckAppAway is how long the app must go without asking for the
	// counters before the tunnel checks itself: longer than the app's
	// heartbeat, as Android's Keeper.APP_SILENT_MS.
	selfCheckAppAway = 7 * time.Minute
	// The stall watch's numbers (lib/services/stall_watch.dart): bytes sent
	// before a quiet door is worth a fetch, bytes back that say it carries,
	// and the fetches with the wait between them.
	selfCheckMinUp   = 1024
	selfCheckMinDown = 1024
	selfCheckTries   = 3
	selfCheckGap     = 10 * time.Second
	// selfCheckTimeout bounds one fetch, as Android's keeper bounds its own.
	selfCheckTimeout = 5 * time.Second
	// SelfCheckURL is what the check fetches: the page Android's keeper
	// asks for, over plain HTTP so a fetch costs a few hundred bytes. A 204,
	// or a 200, passes.
	SelfCheckURL = "http://connectivitycheck.gstatic.com/generate_204"
)

// What a check found, in its answer's "result".
const (
	// SelfCheckDown: no tunnel is up.
	SelfCheckDown = "down"
	// SelfCheckBusy: another check is under way.
	SelfCheckBusy = "busy"
	// SelfCheckEarly: the last check began less than SelfCheckEvery ago.
	SelfCheckEarly = "early"
	// SelfCheckApp: the app asked for the counters lately and watches the
	// tunnel itself.
	SelfCheckApp = "app"
	// SelfCheckOffline: the phone has no network.
	SelfCheckOffline = "offline"
	// SelfCheckCarrying: the door brought data back.
	SelfCheckCarrying = "carrying"
	// SelfCheckIdle: the phone sent almost nothing.
	SelfCheckIdle = "idle"
	// SelfCheckPassed: a fetch through the door answered.
	SelfCheckPassed = "passed"
	// SelfCheckStalled: every fetch failed.
	SelfCheckStalled = "stalled"
	// SelfCheckStopped: the tunnel stopped or changed during the check, or
	// the check was ended (SelfCheckCancel).
	SelfCheckStopped = "stopped"
)

// SelfCheckResult is the answer of one check: words and numbers only.
type SelfCheckResult struct {
	Result string `json:"result"`
	// Up and Down are the bytes the door in use carried since the last
	// check, when the check got that far.
	Up   int64 `json:"up"`
	Down int64 `json:"down"`
	// Tries is the fetches made, and Failed how many of them failed.
	Tries  int `json:"tries"`
	Failed int `json:"failed"`
	// Kicked is whether a door group was asked to measure its doors again.
	// Only the first stall in a row asks (selfWatch.kicked).
	Kicked bool `json:"kicked"`
	// Checks and Stalls count, for this tunnel, the checks that fetched and
	// the ones that found the door stalled.
	Checks int `json:"checks"`
	Stalls int `json:"stalls"`
	// Ms is how long the check took.
	Ms int64 `json:"ms"`
}

// selfCheckSteps is what one check runs on: the tunnel in the engine,
// stand-ins in the tests.
type selfCheckSteps struct {
	// online is whether the phone has a network.
	online bool
	// carried is every door's bytes since the tunnel started, by position.
	carried func() map[int]doorBytes
	// inUse is the position of the door new connections go through.
	inUse func() int
	// fetch makes one fetch through that door and reports whether it
	// answered.
	fetch func(ctx context.Context) bool
	// kick asks a door group to measure its doors again, and reports false
	// when there is no group.
	kick func() bool
}

// selfWatch is the check's memory for one tunnel. It is safe for
// concurrent use.
type selfWatch struct {
	now func() time.Time
	// wait waits d, or returns ctx's error once ctx ends first.
	wait func(ctx context.Context, d time.Duration) error

	mu sync.Mutex
	// appAsked is when the app last asked for the counters, or when the
	// tunnel came up.
	appAsked time.Time
	// last is when the last check began; zero before the first.
	last time.Time
	// seen is every door's bytes when the last check looked.
	seen map[int]doorBytes
	busy bool
	// end ends the check under way (cancelCheck); nil while none runs.
	end context.CancelFunc
	// kicked is whether a stalled check asked a door group to measure its
	// doors, and no check since found the door in use working: a fetch
	// answered, or it brought data back. The next stall then asks no
	// group.
	kicked bool
	// checks and stalls are counted for the tunnel, and beatChecks and
	// beatStalls since the last heartbeat.
	checks, stalls         int
	beatChecks, beatStalls int
}

// newSelfWatch starts the check's memory for a tunnel that came up now,
// with the bytes its doors had carried by then.
func newSelfWatch(now func() time.Time, carried map[int]doorBytes) *selfWatch {
	return &selfWatch{now: now, wait: waitFor, appAsked: now(), seen: carried}
}

// cancelCheck ends the check under way: its fetches stop, and it answers
// SelfCheckStopped, counts nothing and asks no group. It reports whether a
// check was under way. Safe on a nil watch.
func (w *selfWatch) cancelCheck() bool {
	if w == nil {
		return false
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.end == nil {
		return false
	}
	w.end()
	return true
}

// noteApp notes that the app asked for the counters. Safe on a nil watch.
func (w *selfWatch) noteApp() {
	if w == nil {
		return
	}
	w.mu.Lock()
	w.appAsked = w.now()
	w.mu.Unlock()
}

// asked is when the app last asked for the counters (noteApp), or when the
// tunnel came up.
func (w *selfWatch) asked() time.Time {
	w.mu.Lock()
	defer w.mu.Unlock()
	return w.appAsked
}

// beat hands the counts since the last heartbeat to it, or nil when no
// check fetched since. Safe on a nil watch.
func (w *selfWatch) beat() map[string]any {
	if w == nil {
		return nil
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.beatChecks == 0 {
		return nil
	}
	out := map[string]any{"checks": w.beatChecks, "stalls": w.beatStalls}
	w.beatChecks, w.beatStalls = 0, 0
	return out
}

// check runs one check. When the last one began SelfCheckEvery or more ago
// and the app has not asked for the counters for selfCheckAppAway, it reads
// the bytes of the door in use since the last check. With selfCheckMinUp or
// more sent and less than selfCheckMinDown back, it makes up to
// selfCheckTries fetches selfCheckGap apart, and calls kick when none
// answered, unless the last stall called it and no check found the door
// working since. ctx ends when the tunnel stops or changes; cancelCheck
// ends the check too.
func (w *selfWatch) check(ctx context.Context, s selfCheckSteps) (out SelfCheckResult) {
	started := w.now()
	ctx, end := context.WithCancel(ctx)
	defer end()
	w.mu.Lock()
	if w.busy {
		w.mu.Unlock()
		return SelfCheckResult{Result: SelfCheckBusy}
	}
	if !w.last.IsZero() && started.Sub(w.last) < SelfCheckEvery {
		w.mu.Unlock()
		return SelfCheckResult{Result: SelfCheckEarly}
	}
	w.last = started
	carried := s.carried()
	index := s.inUse()
	moved := since(carried[index], w.seen[index])
	w.seen = carried
	appAway := started.Sub(w.appAsked) >= selfCheckAppAway
	if moved.down >= selfCheckMinDown {
		w.kicked = false
	}
	kicked := w.kicked
	w.busy, w.end = true, end
	w.mu.Unlock()

	out = SelfCheckResult{Up: moved.up, Down: moved.down}
	defer func() {
		w.mu.Lock()
		w.busy, w.end = false, nil
		out.Checks, out.Stalls = w.checks, w.stalls
		w.mu.Unlock()
		out.Ms = w.now().Sub(started).Milliseconds()
	}()
	switch {
	case !appAway:
		out.Result = SelfCheckApp
		return out
	case !s.online:
		out.Result = SelfCheckOffline
		return out
	case moved.down >= selfCheckMinDown:
		out.Result = SelfCheckCarrying
		return out
	case moved.up < selfCheckMinUp:
		out.Result = SelfCheckIdle
		return out
	}

	passed := false
	for i := 0; i < selfCheckTries && !passed; i++ {
		if i > 0 && w.wait(ctx, selfCheckGap) != nil {
			break
		}
		if ctx.Err() != nil {
			break
		}
		out.Tries++
		if passed = s.fetch(ctx); !passed {
			out.Failed++
		}
	}
	if ctx.Err() != nil {
		out.Result = SelfCheckStopped
		return out
	}
	if !passed && !kicked {
		out.Kicked = s.kick()
	}

	w.mu.Lock()
	// The check's own fetches are not the phone's traffic: the next check
	// counts from here.
	w.seen = s.carried()
	w.checks++
	w.beatChecks++
	if passed {
		w.kicked = false
	} else {
		w.stalls++
		w.beatStalls++
		w.kicked = w.kicked || out.Kicked
	}
	w.mu.Unlock()
	if passed {
		out.Result = SelfCheckPassed
	} else {
		out.Result = SelfCheckStalled
	}
	return out
}

// since is what b carried after a, never below zero.
func since(b, a doorBytes) doorBytes {
	return doorBytes{up: max(b.up-a.up, 0), down: max(b.down-a.down, 0)}
}

// SelfCheckCancel ends the running tunnel's check under way
// (selfWatch.cancelCheck), as the phone goes to sleep, and reports whether
// one was under way. The check answers SelfCheckStopped.
func (e *Engine) SelfCheckCancel() bool {
	return e.running().watch.cancelCheck()
}

// SelfCheck runs one check on the running tunnel (selfWatch.check), with
// fetches through the door in use (fetchThroughDoor) and kick asking a
// door group to measure its doors again. online is whether the phone has a
// network. A check that is not due, or makes no fetch, returns at once.
func (e *Engine) SelfCheck(ctx context.Context, online bool) SelfCheckResult {
	run := e.running()
	if run.inst == nil || run.watch == nil {
		return SelfCheckResult{Result: SelfCheckDown}
	}
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	if run.ctx != nil {
		defer context.AfterFunc(run.ctx, cancel)()
	}
	feature := run.inst.GetFeature(stats.ManagerType())
	url := e.opts.SelfCheckURL
	return run.watch.check(ctx, selfCheckSteps{
		online:  online,
		carried: func() map[int]doorBytes { return run.tally.total(feature) },
		inUse: func() int {
			index, _ := config.MemberIndex(doorInUse(run.doors))
			return index
		},
		fetch: func(ctx context.Context) bool {
			return fetchThroughDoor(ctx, run.inst, doorInUse(run.doors), url, selfCheckTimeout) == nil
		},
		kick: func() bool {
			if len(run.doors) < 2 {
				return false
			}
			autoselect.KickAll()
			return true
		},
	})
}

// doorInUse is the tag of the door new connections go through: the door
// group's choice, or its first door before it has one. A tunnel without a
// group answers "", for its one door.
func doorInUse(doors []string) string {
	if len(doors) < 2 {
		return ""
	}
	for _, group := range autoselect.Statuses() {
		if group.Tag == config.ProxyTag && group.Selected != "" {
			return group.Selected
		}
	}
	return doors[0]
}

// fetchThroughDoor fetches url once through inst and reports why it did not
// answer 204 or 200. With a tag the fetch goes straight to that outbound,
// past the routing and past a door group, which then neither sees it nor
// counts it as traffic. Without one it is routed as the phone's traffic is.
func fetchThroughDoor(ctx context.Context, inst *core.Instance, tag, url string, timeout time.Duration) error {
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	client := &http.Client{
		Timeout: timeout,
		Transport: &http.Transport{
			TLSHandshakeTimeout:   timeout,
			ResponseHeaderTimeout: timeout,
			// The dial takes ctx rather than the context net/http gives it,
			// so that the end of the fetch also ends the door's dial.
			DialContext: func(_ context.Context, network, addr string) (net.Conn, error) {
				dest, err := xnet.ParseDestination(network + ":" + addr)
				if err != nil {
					return nil, err
				}
				dial := ctx
				if tag != "" {
					dial = xsession.ContextWithContent(dial, &xsession.Content{SkipDNSResolve: true})
					dial = xsession.SetForcedOutboundTagToContext(dial, tag)
				}
				return core.Dial(dial, inst, dest)
			},
		},
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	// Keep-alive stays on, as for the start's fetch (httpThrough), and the
	// connection is closed here once the answer is read.
	defer client.CloseIdleConnections()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return err
	}
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 4<<10))
	_ = resp.Body.Close()
	if resp.StatusCode != http.StatusNoContent && resp.StatusCode != http.StatusOK {
		return fmt.Errorf("answered %d", resp.StatusCode)
	}
	return nil
}

// waitFor waits d, or returns ctx's error once ctx ends first.
func waitFor(ctx context.Context, d time.Duration) error {
	t := time.NewTimer(d)
	defer t.Stop()
	select {
	case <-t.C:
		return nil
	case <-ctx.Done():
		return ctx.Err()
	}
}

// byteTally keeps what every reader of the door counters took from them.
// Each reader resets the counters (doorTraffic), so a check that must
// leave them to the app's heartbeat adds what the readers took to what the
// counters hold now (total). Its methods are safe on a nil *byteTally,
// which keeps nothing.
type byteTally struct {
	mu    sync.Mutex
	doors map[int]doorBytes
}

func newByteTally() *byteTally { return &byteTally{doors: map[int]doorBytes{}} }

// lock and unlock hold the tally while a reader takes the counters, so
// total never sees bytes in both places or in neither.
func (t *byteTally) lock() {
	if t != nil {
		t.mu.Lock()
	}
}

func (t *byteTally) unlock() {
	if t != nil {
		t.mu.Unlock()
	}
}

// addLocked keeps what a reader took from door index. t.mu must be held.
func (t *byteTally) addLocked(index int, b doorBytes) {
	if t == nil {
		return
	}
	kept := t.doors[index]
	kept.up += b.up
	kept.down += b.down
	t.doors[index] = kept
}

// downOf is the bytes down of every door in carried together.
func downOf(carried map[int]doorBytes) int64 {
	var down int64
	for _, b := range carried {
		down += b.down
	}
	return down
}

// total is every door's bytes since the tunnel started, by position:
// what the readers took and what the counters hold now. The counters are
// read, not reset.
func (t *byteTally) total(feature any) map[int]doorBytes {
	out := map[int]doorBytes{}
	if t == nil {
		return out
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	for index, b := range t.doors {
		out[index] = b
	}
	visitDoorCounters(feature, func(index int, up bool, counter stats.Counter) {
		b := out[index]
		if up {
			b.up += counter.Value()
		} else {
			b.down += counter.Value()
		}
		out[index] = b
	})
	return out
}
