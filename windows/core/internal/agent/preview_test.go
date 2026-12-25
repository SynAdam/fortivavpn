package agent

import (
	"context"
	"net"
	"net/http"
	"sync/atomic"
	"testing"
	"time"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

const testCode = "0123456789abcdef"

func refusalBody(word string) *string {
	body := `{"detail":{"error":"` + word + `","message":"The backend says no: ` + word + `."}}`
	return &body
}

func TestOnlyTheTwoWordsOfA403AreARefusal(t *testing.T) {
	for _, c := range []struct {
		err  error
		word string
	}{
		{&APIError{Status: 403, Body: *refusalBody(RefusedClosed)}, RefusedClosed},
		{&APIError{Status: 403, Body: *refusalBody(RefusedCode)}, RefusedCode},
		{&APIError{Status: 403, Body: `{"detail":{"error":"preview_code"}}`}, RefusedCode},
		// Through a relay the error is wrapped, and still read.
		{wrapRelay(&APIError{Status: 403, Body: *refusalBody(RefusedClosed)}), RefusedClosed},
		{&APIError{Status: 403, Body: `<html>Forbidden</html>`}, ""},
		{&APIError{Status: 403, Body: `{"detail":"Not authenticated"}`}, ""},
		{&APIError{Status: 403, Body: *refusalBody("something_else")}, ""},
		{&APIError{Status: 409, Body: *refusalBody(RefusedClosed)}, ""},
		{context.DeadlineExceeded, ""},
	} {
		r, ok := refusalOf(c.err)
		if r.Word != c.word || ok != (c.word != "") {
			t.Errorf("%v: read %+v %v, want %q", c.err, r, ok, c.word)
		}
		if ok && r.Message == "" {
			t.Errorf("%v: no message", c.err)
		}
	}
}

func wrapRelay(err *APIError) error {
	return &wrapped{err}
}

type wrapped struct{ err error }

func (w *wrapped) Error() string { return "relay 1: " + w.err.Error() }
func (w *wrapped) Unwrap() error { return w.err }

func previewing(code string) func(*Options) {
	return func(o *Options) {
		o.API.Header = http.Header{PreviewHeader: {code}}
		o.RefusedWait = 400 * time.Millisecond
	}
}

// The terminal build sends its preview code on every call. When the backend
// refuses it, the program closes its tunnel, forgets the doors it saved,
// says why, and asks again only after its wait. Once the backend takes it
// again, it connects again.
func TestARefusedProgramForgetsItsDoorsAndAsksAgainAfterItsWait(t *testing.T) {
	probeURL, probeAddr := probe(t)
	b := &backend{
		paths: []Path{{ServerID: 2, InboundID: 7, Door: "tcp-reality", URI: door(t, probeAddr)}},
		quota: Quota{LimitBytes: 1 << 30, RemainingBytes: 1 << 30},
	}
	ag, eng := testAgent(t, b, probeURL, t.TempDir(), previewing(testCode))
	start(t, ag)
	waitFor(t, "the program is connected", func() bool { return ag.Status().State == StateConnected })
	waitFor(t, "a heartbeat arrived", func() bool { return contains(b.eventTypes(), "heartbeat") })
	b.mu.Lock()
	for i, code := range b.codes {
		if code != testCode {
			t.Fatalf("call %d carried code %q", i, code)
		}
	}
	b.mu.Unlock()

	b.forbid.Store(refusalBody(RefusedCode))
	ag.Refresh()
	waitFor(t, "the program says it was refused", func() bool { return ag.Status().State == StateRefused })
	if st := ag.Status(); st.Error != "The backend says no: preview_code." || st.Doors != 0 || st.Door != nil {
		t.Fatalf("status %+v", st)
	}
	if eng.Status().State != engine.Disconnected {
		t.Fatalf("tunnel %s after the refusal", eng.Status().State)
	}
	if _, err := ag.o.Store.LoadConfigs(); err == nil {
		t.Fatal("the saved doors were kept")
	}
	waitFor(t, "the session's end was reported", func() bool {
		for _, e := range b.eventList() {
			if diag, _ := e["diag"].(map[string]any); e["type"] == "disconnected" && diag["reason"] == "refused" {
				return true
			}
		}
		return false
	})

	// While refused it asks again once a wait, not in a loop.
	refusedCalls := func() int {
		b.mu.Lock()
		defer b.mu.Unlock()
		return b.refused
	}
	before := refusedCalls()
	time.Sleep(1200 * time.Millisecond)
	if asked := refusedCalls() - before; asked < 1 || asked > 4 {
		t.Fatalf("%d refused calls in 1.2 s with a wait of 0.4 s", asked)
	}
	if st := ag.Status().State; st != StateRefused {
		t.Fatalf("state %s while the backend still refuses", st)
	}

	b.forbid.Store(nil)
	waitFor(t, "the program is connected again", func() bool { return ag.Status().State == StateConnected })
}

// A program refused at its first start never dials: it has no doors.
func TestAProgramRefusedFromTheStartDialsNothing(t *testing.T) {
	probeURL, probeAddr := probe(t)
	var dials atomic.Int32
	b := &backend{
		paths: []Path{{ServerID: 2, InboundID: 7, Door: "tcp-reality", URI: door(t, probeAddr)}},
		quota: Quota{Unlimited: true},
	}
	b.forbid.Store(refusalBody(RefusedClosed))
	ag, eng := testAgent(t, b, probeURL, t.TempDir(), previewing(testCode), func(o *Options) {
		o.Tunnel = countingTunnel{Tunnel: o.Tunnel, dials: &dials}
	})
	start(t, ag)
	waitFor(t, "the program says it was refused", func() bool { return ag.Status().State == StateRefused })
	time.Sleep(500 * time.Millisecond)
	if dials.Load() != 0 || eng.Status().State != engine.Disconnected {
		t.Fatalf("%d connects, tunnel %s", dials.Load(), eng.Status().State)
	}
}

type countingTunnel struct {
	Tunnel
	dials *atomic.Int32
}

func (c countingTunnel) RealPing(ctx context.Context, link string) int64 {
	c.dials.Add(1)
	return c.Tunnel.RealPing(ctx, link)
}

// Any other 403, as from a proxy on the way, is not a refusal: the program
// keeps its saved doors and connects through them.
func TestAnother403KeepsTheSavedDoors(t *testing.T) {
	probeURL, probeAddr := probe(t)
	dir := t.TempDir()
	store, _ := NewStore(dir)
	_ = store.SaveConfigs(&Configs{
		Paths:     []Path{{ServerID: 3, InboundID: 1, Door: "tcp-reality", URI: door(t, probeAddr)}},
		Quota:     Quota{Unlimited: true},
		FetchedAt: time.Now().Add(-48 * time.Hour),
	})
	b := &backend{}
	forbidden := `<html><body>Forbidden</body></html>`
	b.forbid.Store(&forbidden)
	ag, _ := testAgent(t, b, probeURL, dir, previewing(testCode))
	start(t, ag)
	waitFor(t, "the program is connected on its saved doors", func() bool { return ag.Status().State == StateConnected })
	if _, err := store.LoadConfigs(); err != nil {
		t.Fatalf("the saved doors are gone: %v", err)
	}
}

// With TunnelDial set, a call through the tunnel dials with it, not with the
// system's routes.
func TestACallThroughTheTunnelUsesTheTunnelsDialer(t *testing.T) {
	b := &backend{}
	ag, _ := testAgent(t, b, "http://127.0.0.1:1/", t.TempDir())
	var used atomic.Int32
	api := ag.o.API
	api.TunnelUp = func() bool { return true }
	api.TunnelDial = func(ctx context.Context, network, addr string) (net.Conn, error) {
		used.Add(1)
		var d net.Dialer
		return d.DialContext(ctx, network, addr)
	}
	var out map[string]any
	if err := api.Get(context.Background(), "/api/v1/app/config", &out, false); err != nil {
		t.Fatal(err)
	}
	if used.Load() != 1 || api.Route() != "tunnel" {
		t.Fatalf("dialled %d times via %s", used.Load(), api.Route())
	}
	if err := api.Get(context.Background(), "/api/v1/app/config", &out, true); err != nil {
		t.Fatal(err)
	}
	if api.Route() != "direct" {
		t.Fatalf("a call around the tunnel went via %s", api.Route())
	}
}
