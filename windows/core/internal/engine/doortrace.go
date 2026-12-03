package engine

import (
	"context"
	"errors"
	"net"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	xctx "github.com/xtls/xray-core/common/ctx"
	xnet "github.com/xtls/xray-core/common/net"
	xsession "github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/transport/internet"
)

// The engine's system dialer, and the timed door check's view of the
// sockets the core opens to a door.
//
// The core dials every connection of every instance through one system
// dialer per process (internet.UseAlternativeSystemDialer). The engine puts
// its own in front of the core's default dialer once, before anything
// dials. It hands the TCP connections a timed check makes to that check
// (doorTrace), looks names up on the door checks' interface while they
// are bound (checkNameDialer), translates IPv4 addresses while a NAT64
// prefix is set (nat64Dialer), and notes each TCP socket for a network
// change (openTCPDialer), in that order, so an address a name gave is
// translated too. Every other connection passes through as the default
// dialer makes it, with the dialer hooks
// (internet.RegisterDialerController) applied.
var (
	installDialerOnce sync.Once
	dialerInstalled   atomic.Bool
)

func installDialer() {
	installDialerOnce.Do(func() {
		internet.UseAlternativeSystemDialer(traceDialer{next: checkNameDialer{next: nat64Dialer{next: openTCPDialer{next: &internet.DefaultSystemDialer{}}}}})
		dialerInstalled.Store(true)
	})
}

// InstallDoorTrace puts the engine's system dialer in place for the rest
// of the process, so door checks can be timed (Check.Timed). Like
// InstallNAT64, which installs the same dialer, it must run before any
// instance starts or any door is checked. The desktop service calls it as
// it starts, and the iOS binding in Init.
func InstallDoorTrace() {
	installDialer()
}

// registerDialerHook adds ctl to the core's dialer hooks. The core says a
// hook is not supported once another system dialer is in place, but it
// keeps the hook, and the engine's dialer passes every connection to the
// core's default dialer, which runs every hook. So that answer is not an
// error here, and the order of installDialer and the binders does not
// matter.
func registerDialerHook(ctl func(network, address string, c syscall.RawConn) error) error {
	if ctl == nil {
		return errors.New("no dialer hook")
	}
	err := internet.RegisterDialerController(ctl)
	if err != nil && dialerInstalled.Load() {
		return nil
	}
	return err
}

// traces holds the timed checks running now, by the session ID their
// requests carry. The ID travels with each connection's context through
// the core to the system dialer, including the gRPC transport's dials,
// which keep the ID and drop the rest.
var traces sync.Map // xctx.ID -> *doorTrace

// traceDialer gives each TCP connection a timed check makes to that
// check's doorTrace. Other connections are not touched.
type traceDialer struct {
	next internet.SystemDialer
}

func (d traceDialer) Dial(ctx context.Context, src xnet.Address, dest xnet.Destination, sockopt *internet.SocketConfig) (net.Conn, error) {
	t := traceOf(ctx, dest)
	if t == nil {
		return d.next.Dial(ctx, src, dest, sockopt)
	}
	began := t.dialing()
	conn, err := d.next.Dial(ctx, src, dest, sockopt)
	if !t.dialed(began, err == nil) || err != nil {
		return conn, err
	}
	return &tracedConn{Conn: conn, t: t}, nil
}

func (d traceDialer) DestIpAddress() net.IP { return d.next.DestIpAddress() }

// traceOf is the timed check a dial belongs to, or nil. Only TCP is
// traced.
func traceOf(ctx context.Context, dest xnet.Destination) *doorTrace {
	if dest.Network != xnet.Network_TCP {
		return nil
	}
	id := xctx.IDFromContext(ctx)
	if id == 0 {
		return nil
	}
	if t, ok := traces.Load(id); ok {
		return t.(*doorTrace)
	}
	return nil
}

// doorTrace is what one timed check saw on the sockets the core opened for
// it. It stops counting when the check ends.
type doorTrace struct {
	id xctx.ID

	mu        sync.Mutex
	ended     bool
	dials     int
	fails     int
	pending   int
	dialTook  time.Duration
	connected bool
	firstByte time.Time
	hello     bool
	tlsDone   time.Time
	bytesOut  int64
	bytesIn   int64
}

// newDoorTrace registers a trace under an ID no running check has.
func newDoorTrace() *doorTrace {
	t := &doorTrace{}
	for {
		id := xsession.NewID()
		if _, taken := traces.LoadOrStore(id, t); !taken {
			t.id = id
			return t
		}
	}
}

// context is ctx carrying the trace's ID, for the check's requests.
func (t *doorTrace) context(ctx context.Context) context.Context {
	return xctx.ContextWithID(ctx, t.id)
}

func (t *doorTrace) dialing() time.Time {
	t.mu.Lock()
	defer t.mu.Unlock()
	if !t.ended {
		t.dials++
		t.pending++
	}
	return time.Now()
}

// dialed records the end of a connect that began at began, and says
// whether the trace still counts.
func (t *doorTrace) dialed(began time.Time, ok bool) bool {
	took := time.Since(began)
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.ended {
		return false
	}
	t.pending--
	switch {
	case !ok:
		t.fails++
	case !t.connected:
		t.connected = true
		t.dialTook = took
	}
	return true
}

func (t *doorTrace) read(n int) {
	if n <= 0 {
		return
	}
	now := time.Now()
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.ended {
		return
	}
	t.bytesIn += int64(n)
	if t.firstByte.IsZero() {
		t.firstByte = now
	}
}

func (t *doorTrace) wrote(n int, hello, app bool) {
	now := time.Now()
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.ended {
		return
	}
	if n > 0 {
		t.bytesOut += int64(n)
	}
	if hello {
		t.hello = true
	}
	if app && t.tlsDone.IsZero() {
		t.tlsDone = now
	}
}

// sockets is what a trace saw, read once as its check ends.
type sockets struct {
	dials, fails      int
	connected         bool
	dialTook          time.Duration
	firstByte         time.Time
	hello             bool
	tlsDone           time.Time
	bytesOut, bytesIn int64
}

// end stops the trace and returns what it saw. A connect still running
// counts as failed: it did not connect within the check.
func (t *doorTrace) end() sockets {
	traces.Delete(t.id)
	t.mu.Lock()
	defer t.mu.Unlock()
	t.ended = true
	return sockets{
		dials:     t.dials,
		fails:     t.fails + t.pending,
		connected: t.connected,
		dialTook:  t.dialTook,
		firstByte: t.firstByte,
		hello:     t.hello,
		tlsDone:   t.tlsDone,
		bytesOut:  t.bytesOut,
		bytesIn:   t.bytesIn,
	}
}

// tracedConn is a connection to the door that reports to its check: bytes
// each way, the first byte back, and from the records the client writes,
// whether a TLS handshake went out on it and when it was done.
type tracedConn struct {
	net.Conn
	t *doorTrace

	wmu   sync.Mutex
	watch recordWatch
}

func (c *tracedConn) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	c.t.read(n)
	return n, err
}

func (c *tracedConn) Write(p []byte) (int, error) {
	n, err := c.Conn.Write(p)
	c.wmu.Lock()
	hello, app := c.watch.feed(p[:max(n, 0)])
	c.wmu.Unlock()
	c.t.wrote(n, hello, app)
	return n, err
}

// CloseWrite passes a half close on, for code that looks for it.
func (c *tracedConn) CloseWrite() error {
	if cw, ok := c.Conn.(interface{ CloseWrite() error }); ok {
		return cw.CloseWrite()
	}
	return errors.ErrUnsupported
}

// TLS record types (RFC 8446, section 5.1).
const (
	recordChangeCipherSpec = 20
	recordHandshake        = 22
	recordApplicationData  = 23
)

// recordWatch reads the TLS record headers in what a client writes on one
// connection. A connection whose first record is not a handshake record is
// not TLS, and is not read further. The handshake is done when the client
// sends its first application data record: in TLS 1.3 that record carries
// the client's Finished message, and in TLS 1.2 it follows the server's
// Finished. A split hello, in several records or several writes, reads the
// same.
type recordWatch struct {
	head  [5]byte
	held  int
	skip  int
	hello bool
	off   bool
}

// feed reads p, the next bytes the client wrote, and says whether the
// first handshake record and the first application data record were in
// it.
func (w *recordWatch) feed(p []byte) (hello, app bool) {
	for len(p) > 0 && !w.off {
		if w.skip > 0 {
			k := min(w.skip, len(p))
			w.skip -= k
			p = p[k:]
			continue
		}
		k := copy(w.head[w.held:], p)
		w.held += k
		p = p[k:]
		if w.held < len(w.head) {
			return hello, app
		}
		w.held = 0
		kind, major := w.head[0], w.head[1]
		if major != 3 || kind < recordChangeCipherSpec || kind > recordApplicationData {
			w.off = true
			break
		}
		if !w.hello {
			if kind != recordHandshake {
				w.off = true
				break
			}
			w.hello, hello = true, true
		}
		if kind == recordApplicationData {
			w.off = true
			return hello, true
		}
		w.skip = int(w.head[3])<<8 | int(w.head[4])
	}
	return hello, app
}
