package engine

import (
	"context"
	"errors"
	"fmt"
	"net/netip"
	"reflect"
	"sync"
	"testing"
	"time"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// keptRuns records what the engine tells its Runs. Ended takes a moment,
// as a write to the disk does, so a watcher that could read the change
// before it finished would find it missing.
type keptRuns struct {
	mu    sync.Mutex
	calls []string
}

func (r *keptRuns) add(call string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.calls = append(r.calls, call)
}

func (r *keptRuns) Up()       { r.add("up") }
func (r *keptRuns) Replaced() { r.add("replaced") }
func (r *keptRuns) Ended(reason string) {
	time.Sleep(100 * time.Millisecond)
	r.add("ended:" + reason)
}

func (r *keptRuns) reset() {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.calls = nil
}

func (r *keptRuns) took() []string {
	r.mu.Lock()
	defer r.mu.Unlock()
	return append([]string(nil), r.calls...)
}

func runsEngine(url string, runs Runs) *Engine {
	return New(Options{
		VerifyURLs:    []string{url},
		VerifyTimeout: 5 * time.Second,
		PingURL:       url,
		Resolve: func(context.Context, string) ([]netip.Addr, error) {
			return nil, errors.New("no lookups in this test")
		},
		Runs: runs,
	})
}

func connected(t *testing.T, e *Engine, link string) Status {
	t.Helper()
	st, err := e.Connect(config.Request{Link: link})
	if err != nil {
		t.Fatal(err)
	}
	if st = settle(t, e, st.Seq); st.State != Connected {
		t.Fatalf("state %s (%s: %s), want connected", st.State, st.Reason, st.Error)
	}
	return st
}

// The service's store hears of each tunnel that comes up and of how each
// one ends: a disconnect, the person's own stop, a sign-out, the service
// stopping, a connect that replaced it. A start that fails never came up.
func TestRunsHearOfEachTunnelAndItsEnd(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	runs := &keptRuns{}
	e := runsEngine(url, runs)

	connected(t, e, link)
	e.Disconnect()
	connected(t, e, link)
	// The person's own stop: only the kept end says so.
	if st := e.UserStop(); st.State != Disconnected || st.Reason != "" {
		t.Fatalf("the person's own stop: %s:%s, want disconnected with no reason", st.State, st.Reason)
	}
	connected(t, e, link)
	e.SignedOut()
	connected(t, e, link)
	connected(t, e, link)
	e.Close()

	want := []string{
		"replaced", "up", "ended:",
		"replaced", "up", "ended:" + ReasonUserStop,
		"replaced", "up", "ended:" + ReasonSignedOut,
		"replaced", "up", "replaced", "up", "ended:" + ReasonKilled,
	}
	if got := runs.took(); !reflect.DeepEqual(got, want) {
		t.Fatalf("runs heard\n%q\nwant\n%q", got, want)
	}

	dead := fmt.Sprintf("vless://%s@127.0.0.1:%d?type=tcp&security=none#dead", testUUID, freePort(t))
	runs.reset()
	st, err := e.Connect(config.Request{Link: dead})
	if err != nil {
		t.Fatal(err)
	}
	if st = settle(t, e, st.Seq); st.State != Failed {
		t.Fatalf("a dead door: %s, want failed", st.State)
	}
	if got, want := runs.took(), []string{"replaced", "ended:" + ReasonVerify}; !reflect.DeepEqual(got, want) {
		t.Fatalf("a start that failed: %q, want %q", got, want)
	}
}

// The app marks the ends it saw when it hears the tunnel is down, so the end
// must be kept before any watcher can read the change.
func TestAWatcherHearsOfTheEndOnlyOnceItIsKept(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	runs := &keptRuns{}
	e := runsEngine(url, runs)
	up := connected(t, e, link)

	heard := make(chan []string, 1)
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
		defer cancel()
		seq := up.Seq
		for {
			st := e.Watch(ctx, seq)
			if st.State == Disconnected || ctx.Err() != nil {
				heard <- runs.took()
				return
			}
			seq = st.Seq
		}
	}()
	e.Disconnect()
	got := <-heard
	if len(got) == 0 || got[len(got)-1] != "ended:" {
		t.Fatalf("the watcher heard the tunnel down with runs at %q, before its end was kept", got)
	}
}
