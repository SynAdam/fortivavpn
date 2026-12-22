package main

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strconv"
	"sync"
	"testing"
	"time"

	"github.com/xtls/xray-core/core"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/calls"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/engine"
)

const testUUID = "11111111-2222-3333-4444-555555555555"

// probeHost is a name no routing list holds, so the probe goes to the door.
const probeHost = "probe.fortiva-stop-test.net"

func TestMain(m *testing.M) {
	if err := setAssetLocation("../../.assets"); err != nil {
		fmt.Fprintln(os.Stderr, "run windows/core/stage.sh first:", err)
		os.Exit(1)
	}
	os.Exit(m.Run())
}

// keptEnds stands in for the service's store (tunnelend.Store): the engine
// tells it of each run, and the app reads and marks its ends.
type keptEnds struct {
	mu   sync.Mutex
	up   bool
	runs int
	ends []map[string]any
}

func (k *keptEnds) Up() {
	k.mu.Lock()
	defer k.mu.Unlock()
	k.up = true
	k.runs++
}

func (k *keptEnds) Replaced() {
	k.mu.Lock()
	defer k.mu.Unlock()
	k.up = false
}

func (k *keptEnds) Ended(reason string) {
	k.mu.Lock()
	defer k.mu.Unlock()
	if !k.up {
		return
	}
	k.up = false
	k.ends = append(k.ends, map[string]any{"id": strconv.Itoa(k.runs), "reason": reason})
}

func (k *keptEnds) Unfiled() []map[string]any {
	k.mu.Lock()
	defer k.mu.Unlock()
	return slices.Clone(k.ends)
}

func (k *keptEnds) Filed(ids []string) {
	k.mu.Lock()
	defer k.mu.Unlock()
	k.ends = slices.DeleteFunc(k.ends, func(e map[string]any) bool { return slices.Contains(ids, e["id"].(string)) })
}

// reasons is the reason of each end not filed, oldest first.
func (k *keptEnds) reasons() []string {
	var out []string
	for _, e := range k.Unfiled() {
		out = append(out, e["reason"].(string))
	}
	return out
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

// tunnel is an engine and its store, with a door that works.
func tunnel(t *testing.T) (*engine.Engine, *keptEnds, string) {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))
	t.Cleanup(srv.Close)
	url := "http://" + probeHost + ":" + strconv.Itoa(srv.Listener.Addr().(*net.TCPAddr).Port) + "/generate_204"
	link := door(t, srv.Listener.Addr().String())
	ends := &keptEnds{}
	eng := engine.New(engine.Options{
		VerifyURLs:    []string{url},
		VerifyTimeout: 5 * time.Second,
		PingURL:       url,
		Resolve: func(context.Context, string) ([]netip.Addr, error) {
			return nil, errors.New("no lookups in this test")
		},
		Runs: ends,
	})
	t.Cleanup(func() { eng.Close() })
	return eng, ends, link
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

// pipeService serves the app's calls on a pipe of its own, as serve does. stop
// stops the service, and done gives what servePipe returned.
type pipeService struct {
	addr string
	srv  *control.Server
	stop context.CancelFunc
	done chan error
}

func startService(t *testing.T, eng *engine.Engine, ends calls.Ends) *pipeService {
	t.Helper()
	addr := `\\.\pipe\FortivaTunnelTest` + strconv.FormatInt(time.Now().UnixNano(), 10)
	if runtime.GOOS != "windows" {
		// Unix-socket paths are short on macOS, so not t.TempDir.
		dir, err := os.MkdirTemp("", "fc")
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { os.RemoveAll(dir) })
		addr = filepath.Join(dir, "s")
	}
	l, err := control.Listen(addr)
	if err != nil {
		t.Fatal(err)
	}
	logs := engine.NewLogSink(nil, false)
	s := &pipeService{
		addr: addr,
		srv:  &control.Server{Handler: calls.Handler(calls.Options{Engine: eng, Logs: logs, Ends: ends}), Logf: logs.Printf},
		done: make(chan error, 1),
	}
	ctx, stop := context.WithCancel(context.Background())
	s.stop = stop
	go func() { s.done <- servePipe(ctx, s.srv, l, eng, ends, logs.Printf) }()
	t.Cleanup(func() {
		stop()
		select {
		case <-s.done:
		case <-time.After(15 * time.Second):
		}
	})
	return s
}

func (s *pipeService) call(method string, params, out any) error {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	return control.Call(ctx, s.addr, method, params, out)
}

// stopped stops the service and says how long its stop took.
func (s *pipeService) stopped(t *testing.T) time.Duration {
	t.Helper()
	start := time.Now()
	s.stop()
	select {
	case err := <-s.done:
		if err != nil {
			t.Fatalf("the service ended with %v", err)
		}
		s.done <- nil
	case <-time.After(15 * time.Second):
		t.Fatal("the service did not stop in 15s")
	}
	return time.Since(start)
}

// watchOpen waits until the app's watch call is open on the pipe.
func (s *pipeService) watchOpen(t *testing.T) {
	t.Helper()
	for i := 0; s.srv.Open() == 0; i++ {
		if i > 500 {
			t.Fatal("no call open after 5s")
		}
		time.Sleep(10 * time.Millisecond)
	}
}

// app watches the tunnel's status from after on, as DesktopTunnel does,
// until it hears "disconnected". With mark, it then marks every end seen,
// as VpnService does when it hears the tunnel is down. It gives what it
// heard, as "disconnected:<reason>", and the first call that failed.
func (s *pipeService) app(after uint64, mark bool) (heard chan string, failed chan error) {
	heard, failed = make(chan string, 1), make(chan error, 1)
	go func() {
		defer close(failed)
		for {
			var st engine.Status
			if err := s.call("watch", map[string]any{"after": after, "timeoutMs": 25000}, &st); err != nil {
				heard <- "the pipe closed"
				failed <- fmt.Errorf("watch: %w", err)
				return
			}
			after = st.Seq
			if st.State == engine.Disconnected {
				heard <- string(st.State) + ":" + st.Reason
				break
			}
		}
		if !mark {
			return
		}
		var ends []map[string]any
		if err := s.call("tunnelEnds", nil, &ends); err != nil {
			failed <- fmt.Errorf("tunnelEnds: %w", err)
			return
		}
		var ids []string
		for _, e := range ends {
			ids = append(ids, e["id"].(string))
		}
		if err := s.call("tunnelEndsFiled", map[string]any{"ids": ids}, nil); err != nil {
			failed <- fmt.Errorf("tunnelEndsFiled: %w", err)
		}
	}()
	return heard, failed
}

// A stop of the service while the app's window is open and the tunnel is
// up, as an installer run by hand or a stop from Services does. The app
// hears the tunnel was killed and marks its end seen before the pipe
// closes, so the next launch does not file the end a second time.
func TestAStopTellsAnOpenAppAndWaitsForItToMarkTheEnd(t *testing.T) {
	eng, ends, link := tunnel(t)
	st := up(t, eng, link)
	s := startService(t, eng, ends)
	heard, failed := s.app(st.Seq, true)
	s.watchOpen(t)

	took := s.stopped(t)
	if got := <-heard; got != "disconnected:"+engine.ReasonKilled {
		t.Fatalf("the app heard %q, want disconnected:%s", got, engine.ReasonKilled)
	}
	if err := <-failed; err != nil {
		t.Fatalf("the app's %v", err)
	}
	if got := ends.reasons(); len(got) != 0 {
		t.Fatalf("ends left for the next launch: %q, want none", got)
	}
	if took >= endSeenWait {
		t.Fatalf("the stop took %s, want less than %s once the app marked the end", took, endSeenWait)
	}
	if err := s.call("status", nil, nil); err == nil {
		t.Fatal("the pipe is still open after the stop")
	}
}

// With no app open, nothing will mark the end: the stop does not wait, and
// the end waits for the app's next launch.
func TestAStopWithNoAppOpenDoesNotWait(t *testing.T) {
	eng, ends, link := tunnel(t)
	up(t, eng, link)
	s := startService(t, eng, ends)

	if took := s.stopped(t); took >= endSeenWait/2 {
		t.Fatalf("the stop took %s with no app open", took)
	}
	if got, want := ends.reasons(), []string{engine.ReasonKilled}; !slices.Equal(got, want) {
		t.Fatalf("ends kept %q, want %q", got, want)
	}
	if st := eng.Status(); st.State != engine.Disconnected || st.Reason != engine.ReasonKilled {
		t.Fatalf("status %s:%s, want disconnected:%s", st.State, st.Reason, engine.ReasonKilled)
	}
}

// An app that hears the stop and does not mark the end holds the stop no
// longer than endSeenWait.
func TestAStopWaitsForTheAppNoLongerThanTheWait(t *testing.T) {
	eng, ends, link := tunnel(t)
	st := up(t, eng, link)
	s := startService(t, eng, ends)
	heard, _ := s.app(st.Seq, false)
	s.watchOpen(t)

	took := s.stopped(t)
	if got := <-heard; got != "disconnected:"+engine.ReasonKilled {
		t.Fatalf("the app heard %q", got)
	}
	if took < endSeenWait || took > endSeenWait+2*time.Second {
		t.Fatalf("the stop took %s, want about %s", took, endSeenWait)
	}
	if got, want := ends.reasons(), []string{engine.ReasonKilled}; !slices.Equal(got, want) {
		t.Fatalf("ends kept %q, want %q", got, want)
	}
}

// The app's own disconnect says why. The person's own stop is kept as
// user_stop, so a window closed before the stop finished does not leave
// a drop for the next launch. Anything else is kept with no reason, as
// before. The status says no more than a disconnect either way.
func TestADisconnectKeepsThePersonsOwnStop(t *testing.T) {
	eng, ends, link := tunnel(t)
	s := startService(t, eng, ends)
	for _, c := range []struct {
		params any
		want   string
	}{
		{map[string]any{"reason": "user"}, engine.ReasonUserStop},
		{nil, ""},
		{map[string]any{"reason": "stalled"}, ""},
		{map[string]any{"reason": "restart"}, ""},
	} {
		up(t, eng, link)
		var st engine.Status
		if err := s.call("disconnect", c.params, &st); err != nil {
			t.Fatalf("disconnect %v: %v", c.params, err)
		}
		if st.State != engine.Disconnected || st.Reason != "" {
			t.Errorf("disconnect %v: status %s:%s, want disconnected with no reason", c.params, st.State, st.Reason)
		}
		got := ends.Unfiled()
		if n := len(got); n == 0 || got[n-1]["reason"] != c.want {
			t.Errorf("disconnect %v: ends %v, the newest with reason %q", c.params, got, c.want)
		}
	}
}
