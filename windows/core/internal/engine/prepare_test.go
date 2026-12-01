package engine

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/xtls/xray-core/core"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
)

// The iOS extension's start: Prepare checks the doors and holds them, and
// Attach finishes. Without capture Attach adds no inbound, so these run
// anywhere; tunfd_darwin_test.go runs the inbound on a descriptor.

func TestPrepareHoldsTheDoorsUntilAttach(t *testing.T) {
	url, addr, hits := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()

	e := testEngine(url)
	st, err := e.Prepare(config.Request{Link: link})
	if err != nil {
		t.Fatal(err)
	}
	if st.State != Connecting {
		t.Fatalf("after Prepare: %s %s %s, want connecting", st.State, st.Reason, st.Error)
	}
	if hits.Load() == 0 {
		t.Fatal("Prepare did not fetch through the door")
	}
	if e.TunnelStats() != nil {
		t.Fatal("a prepared tunnel is not up, so it has no stats")
	}

	st, err = e.Attach(3)
	if err != nil {
		t.Fatal(err)
	}
	if st.State != Connected || st.Doors != 1 {
		t.Fatalf("after Attach: %+v, want connected with one door", st)
	}
	if e.TunnelStats() == nil {
		t.Fatal("a connected tunnel has stats")
	}
	if st := e.Disconnect(); st.State != Disconnected {
		t.Fatalf("after Disconnect: %s", st.State)
	}
}

func TestPrepareReportsADeadDoor(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	closeDoor()

	e := testEngine(url)
	st, err := e.Prepare(config.Request{Link: link})
	if err != nil {
		t.Fatal(err)
	}
	if st.State != Failed || st.Reason != ReasonVerify {
		t.Fatalf("got %s %s, want failed %s", st.State, st.Reason, ReasonVerify)
	}
	if _, err := e.Attach(3); !isCode(err, control.CodeNotConnected) {
		t.Fatalf("Attach after a failed Prepare: %v, want %s", err, control.CodeNotConnected)
	}
}

func TestAttachNeedsAPreparedTunnel(t *testing.T) {
	e := testEngine("http://example.com/generate_204")
	if _, err := e.Attach(3); !isCode(err, control.CodeNotConnected) {
		t.Fatalf("got %v, want %s", err, control.CodeNotConnected)
	}
	if _, err := e.Attach(-1); !isCode(err, control.CodeBadRequest) {
		t.Fatalf("a negative descriptor: got %v, want %s", err, control.CodeBadRequest)
	}
}

func TestDisconnectDropsAPreparedTunnel(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()

	e := testEngine(url)
	if st, _ := e.Prepare(config.Request{Link: link}); st.State != Connecting {
		t.Fatalf("after Prepare: %s", st.State)
	}
	if st := e.Disconnect(); st.State != Disconnected || st.Reason != "" {
		t.Fatalf("after Disconnect: %s %s", st.State, st.Reason)
	}
	if _, err := e.Attach(3); !isCode(err, control.CodeNotConnected) {
		t.Fatalf("Attach after Disconnect: %v, want %s", err, control.CodeNotConnected)
	}
}

func TestPrepareReplacesAPreparedTunnel(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()

	e := testEngine(url)
	for i := 0; i < 3; i++ {
		if st, _ := e.Prepare(config.Request{Link: link}); st.State != Connecting {
			t.Fatalf("Prepare %d: %s %s", i, st.State, st.Error)
		}
	}
	if st, err := e.Attach(3); err != nil || st.State != Connected {
		t.Fatalf("Attach: %v %+v", err, st)
	}
	e.Disconnect()
}

func isCode(err error, code string) bool {
	var coded *control.Error
	return errors.As(err, &coded) && coded.Code == code
}

// A bug in the configuration builder ends the attempt, not the process:
// on iOS the process is the whole extension.
func TestAPanicFailsTheAttempt(t *testing.T) {
	e := New(Options{
		Resolve: func(context.Context, string) ([]netip.Addr, error) {
			panic("a bug in the lookup")
		},
	})
	link := "vless://" + testUUID + "@door.example.com:443?type=tcp&security=none&encryption=none#test"
	st, err := e.Prepare(config.Request{Link: link})
	if err != nil {
		t.Fatal(err)
	}
	if st.State != Failed || st.Reason != ReasonConfig || !strings.Contains(st.Error, "a bug in the lookup") {
		t.Fatalf("got %s %s %q, want failed %s", st.State, st.Reason, st.Error, ReasonConfig)
	}
}

// silentDoor accepts connections and never answers. accepted gets a value
// at each connection, without waiting for a reader.
func silentDoor(t *testing.T) (link string, accepted chan struct{}) {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { l.Close() })
	accepted = make(chan struct{}, 16)
	go func() {
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			t.Cleanup(func() { c.Close() })
			select {
			case accepted <- struct{}{}:
			default:
			}
		}
	}()
	return fmt.Sprintf("vless://%s@%s?type=tcp&security=none&encryption=none#silent", testUUID, l.Addr()), accepted
}

// A Prepare whose attempt another Prepare or a Disconnect replaced while it
// checked its doors says so. It must not answer with the status of the
// attempt that replaced it: the extension would then attach its interface
// to a tunnel it did not ask for.
func TestPrepareAnswersForItsOwnAttempt(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	silent, accepted := silentDoor(t)
	e := testEngine(url)

	// Replaced by another Prepare.
	first := make(chan error, 1)
	go func() {
		_, err := e.Prepare(config.Request{Link: silent})
		first <- err
	}()
	select {
	case <-accepted:
	case <-time.After(10 * time.Second):
		t.Fatal("the first Prepare never reached its door")
	}
	st, err := e.Prepare(config.Request{Link: link})
	if err != nil || st.State != Connecting {
		t.Fatalf("the second Prepare: %v %+v", err, st)
	}
	if err := <-first; !isCode(err, control.CodeNotConnected) {
		t.Fatalf("the replaced Prepare: %v, want %s", err, control.CodeNotConnected)
	}
	if st, err := e.Attach(3); err != nil || st.State != Connected {
		t.Fatalf("Attach takes the second Prepare's doors: %v %+v", err, st)
	}

	// Stopped by a Disconnect.
	go func() {
		_, err := e.Prepare(config.Request{Link: silent})
		first <- err
	}()
	select {
	case <-accepted:
	case <-time.After(10 * time.Second):
		t.Fatal("the Prepare never reached its door")
	}
	e.Disconnect()
	if err := <-first; !isCode(err, control.CodeNotConnected) {
		t.Fatalf("a Prepare stopped by a Disconnect: %v, want %s", err, control.CodeNotConnected)
	}
	if st := e.Status(); st.State != Disconnected {
		t.Fatalf("after the Disconnect: %s", st.State)
	}
}

// running reads an instance's own running flag, for which the core has no
// method. Close clears it.
func running(inst *core.Instance) bool {
	return reflect.ValueOf(inst).Elem().FieldByName("running").Bool()
}

// A panic after the doors started closes them, their instance and its
// readings, and holds nothing for Attach. Before the recover, the process
// ended and took them with it; now it stays.
func TestAPanicAfterTheDoorsStartClosesThem(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()

	var inst *core.Instance
	var sess *session
	testHookPrepared = func(p *prepared) {
		inst, sess = p.inst, p.sess
		panic("a bug after the doors started")
	}
	t.Cleanup(func() { testHookPrepared = nil })
	req := config.Request{Link: link, SessionSampleMs: 1000, SessionStallMs: 5000}

	for _, path := range []string{"Prepare", "Connect"} {
		inst, sess = nil, nil
		e := testEngine(url)
		var st Status
		var err error
		if path == "Prepare" {
			st, err = e.Prepare(req)
		} else if st, err = e.Connect(req); err == nil {
			st = settle(t, e, st.Seq)
		}
		if err != nil {
			t.Fatalf("%s: %v", path, err)
		}
		if st.State != Failed || st.Reason != ReasonConfig || !strings.Contains(st.Error, "a bug after the doors started") {
			t.Fatalf("%s: got %s %s %q, want failed %s", path, st.State, st.Reason, st.Error, ReasonConfig)
		}
		if inst == nil || sess == nil {
			t.Fatalf("%s: the doors did not start", path)
		}
		if running(inst) {
			t.Errorf("%s: the doors' instance still runs", path)
		}
		select {
		case <-sess.done:
		default:
			t.Errorf("%s: the readings still run", path)
		}
		if e.running().inst != nil {
			t.Errorf("%s: the engine keeps a tunnel", path)
		}
		if _, err := e.Attach(3); !isCode(err, control.CodeNotConnected) {
			t.Errorf("%s: Attach after the panic: %v, want %s", path, err, control.CodeNotConnected)
		}
	}
}
