package engine

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"os"
	"regexp"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/xtls/xray-core/core"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/link"
)

// Door checks, as Android's realPing and realPingDetail make them: the door
// alone in its own instance, one request through it, 3 seconds at most
// unless the app asks for another wait. Without the cap a TLS failure holds
// a check for about ten seconds, and the app checks up to twelve doors at
// once.
const (
	pingTimeout = 3 * time.Second
	// minPingTimeout and maxPingTimeout hold the wait the app asks for, as
	// Android holds it (TestLink.timeoutMs).
	minPingTimeout = time.Second
	maxPingTimeout = 20 * time.Second
	// tcpTimeout is under the check's default wait, so the plain connection
	// that runs next to it never makes such a check wait longer.
	tcpTimeout = 2500 * time.Millisecond
	// maxPingError keeps the end of the core's error, where it puts the
	// most specific cause.
	maxPingError = 120
)

// Check is one door check as the app asks for it: the arguments of the
// realPing and realPingDetail calls, which Android takes too
// (lib/services/ping_service.dart).
type Check struct {
	// Link is the door's link, as the app dials it.
	Link string `json:"link"`
	// DoorOutbound is the backend's outbound for the door, the JSON text
	// `{"outbound": {...}, "helper_outbounds": [...]}`, or "" for none.
	// The check dials a usable one in place of the link, as the tunnel
	// does (config.PingDoor).
	DoorOutbound string `json:"doorOutbound,omitempty"`
	// Splitter is the TLS hello split the app sends with every check,
	// "tlshello,<lengths>,<gaps>", or "". It applies to a backend outbound
	// that dials through a splitter it does not bring. A link's own
	// fragment parameter splits the link.
	Splitter string `json:"splitter,omitempty"`
	// TimeoutMs is how long the check waits for data. Without it the check
	// waits 3 seconds; a value is held between 1 and 20 seconds.
	TimeoutMs *int64 `json:"timeoutMs,omitempty"`
}

// wait is how long c waits for data.
func (c Check) wait() time.Duration {
	if c.TimeoutMs == nil {
		return pingTimeout
	}
	ms := min(max(*c.TimeoutMs, minPingTimeout.Milliseconds()), maxPingTimeout.Milliseconds())
	return time.Duration(ms) * time.Millisecond
}

// RealPing returns how long a request through the door took, in
// milliseconds, or -1 when it failed.
func (e *Engine) RealPing(ctx context.Context, raw string) int64 {
	return e.CheckDoor(ctx, Check{Link: raw})
}

// RealPingDetail is CheckDoorDetail for a door known by its link alone.
func (e *Engine) RealPingDetail(ctx context.Context, raw string) map[string]any {
	return e.CheckDoorDetail(ctx, Check{Link: raw})
}

// CheckDoor returns how long a request through the door of c took, in
// milliseconds, or -1 when it failed.
func (e *Engine) CheckDoor(ctx context.Context, c Check) int64 {
	ms, _ := e.check(ctx, c, false)["ms"].(int64)
	return ms
}

// CheckDoorDetail is CheckDoor that says why a check failed: "ms" (or -1)
// and "elapsedMs" always; on a failure "error", and when the door names an
// address, "tcp" and "tcpMs": how a plain TCP connection to the same
// address went. When that fails too, the address is blocked on this
// network; when it connects, what was cut is the handshake after it
// (DoorCheck on Android).
func (e *Engine) CheckDoorDetail(ctx context.Context, c Check) map[string]any {
	return e.check(ctx, c, true)
}

// check runs one door check. With detail, a failed check also says how a
// plain TCP connection to the door went.
//
// A door with a usable backend outbound is checked with that outbound.
// When the outbound cannot be used, or the core will not start it, the
// door is checked from its link, as the tunnel then dials it. A link the
// builder refuses fails the check either way, because the tunnel cannot
// dial that door at all (config.buildDoor). The fall back is not logged:
// the app checks up to twelve doors at once, and the log is the tunnel's
// too.
func (e *Engine) check(ctx context.Context, c Check, detail bool) map[string]any {
	started := time.Now()
	out := map[string]any{"ms": int64(-1)}
	defer func() { out["elapsedMs"] = time.Since(started).Milliseconds() }()
	wait := c.wait()

	l, err := link.Parse(c.Link)
	if err != nil {
		out["error"] = "link could not be read"
		return out
	}
	// The names one check needs, the outbound's and the link's, are looked
	// up within one wait. While the checks are bound to the phone's
	// interface, they are looked up on that interface's network first
	// (checkbind.go), and the check dials the address.
	lookupCtx, cancel := context.WithTimeout(ctx, wait)
	defer cancel()

	if door := e.doorCheck(lookupCtx, l, c); door != nil {
		if inst, err := startInstance(door.Config); err == nil {
			e.measure(ctx, inst, door.Host, door.Port, wait, detail, out)
			return out
		}
	}

	at, err := checkAddr(lookupCtx, l)
	if err != nil {
		out["error"] = err.Error()
		if detail {
			out["tcp"], out["tcpMs"] = "dns", int64(0)
		}
		return out
	}
	host := l.Address
	if at.IsValid() {
		host = at.String()
	}
	cfg, err := config.PingAt(c.Link, at)
	var inst *core.Instance
	if err == nil {
		inst, err = startInstance(cfg)
	}
	if err != nil {
		out["error"] = shorten(err)
		if detail {
			outcome, took := e.tcpReach(ctx, host, l.Port)
			out["tcp"], out["tcpMs"] = outcome, took.Milliseconds()
		}
		return out
	}
	e.measure(ctx, inst, host, l.Port, wait, detail, out)
	return out
}

// doorCheck is what the check of c dials with the backend's outbound, or
// nil when c has none or it cannot be used. Its server names are looked up
// as the link's are: on the checks' interface while they are bound, and
// otherwise as the tunnel looks its doors up.
func (e *Engine) doorCheck(ctx context.Context, l *link.Link, c Check) *config.DoorCheck {
	if strings.TrimSpace(c.DoorOutbound) == "" {
		return nil
	}
	if _, err := l.Outbound(config.ProxyTag); err != nil {
		return nil
	}
	resolve := e.opts.Resolve
	if index, bound := checkBinding(); index > 0 && bound != nil {
		resolve = bound
	}
	if resolve == nil {
		resolve = func(ctx context.Context, host string) ([]netip.Addr, error) {
			return net.DefaultResolver.LookupNetIP(ctx, "ip", host)
		}
	}
	door, err := config.PingDoor(ctx, c.DoorOutbound, c.Splitter, resolve)
	if err != nil {
		return nil
	}
	return door
}

// measure fetches the check's URL through inst within wait, closes inst,
// and writes the outcome to out. With detail, a plain TCP connection to
// host and port runs beside the fetch, and a failed check says how it
// went. A port of 0 leaves it out.
func (e *Engine) measure(ctx context.Context, inst *core.Instance, host string, port int, wait time.Duration, detail bool, out map[string]any) {
	defer inst.Close()
	type reach struct {
		outcome string
		ms      int64
	}
	var tcp chan reach
	if detail && host != "" && port > 0 {
		tcp = make(chan reach, 1)
		go func() {
			outcome, took := e.tcpReach(ctx, host, port)
			tcp <- reach{outcome, took.Milliseconds()}
		}()
	}
	ms, err := e.fetch(ctx, inst, wait)
	out["ms"] = ms
	if ms >= 0 {
		return
	}
	out["error"] = shorten(err)
	if tcp != nil {
		r := <-tcp
		out["tcp"], out["tcpMs"] = r.outcome, r.ms
	}
}

// fetch requests the check's URL through inst and returns how long it
// took in milliseconds, or -1 and why when no answer came within wait.
func (e *Engine) fetch(ctx context.Context, inst *core.Instance, wait time.Duration) (int64, error) {
	ctx, cancel := context.WithTimeout(ctx, wait)
	defer cancel()
	took, err := probe(ctx, inst, e.opts.PingURL, wait)
	if err != nil {
		// The HTTP client's own timeouts are the same wait, and one of them
		// can fire a moment before the deadline does.
		var netErr net.Error
		if ctx.Err() != nil || errors.As(err, &netErr) && netErr.Timeout() {
			return -1, fmt.Errorf("no answer in %d ms", wait.Milliseconds())
		}
		return -1, err
	}
	return took.Milliseconds(), nil
}

// tcpReach opens a plain TCP connection to the door's address and closes it
// at once. While a tunnel is up it is bound to the physical network like
// the core's own connections, so it says what that network does: by the
// engine's Binder on the desktop, and in the iOS app by the checks'
// binding (checkbind.go). An IPv4 address goes to its NAT64 address while
// one is set, as the core's own connections do (nat64.go).
func (e *Engine) tcpReach(ctx context.Context, host string, port int) (string, time.Duration) {
	if a, err := netip.ParseAddr(host); err == nil {
		host = nat64Addr(a.Unmap()).String()
	}
	dialer := net.Dialer{Timeout: tcpTimeout}
	if e.opts.Binder != nil {
		dialer.Control = e.opts.Binder.Control
	} else if CheckInterface() != 0 {
		dialer.Control = checkControl
	}
	started := time.Now()
	conn, err := dialer.DialContext(ctx, "tcp", net.JoinHostPort(host, strconv.Itoa(port)))
	took := time.Since(started)
	if err != nil {
		return tcpOutcome(err), took
	}
	_ = conn.Close()
	return "ok", took
}

// Windows' socket errors. syscall's ECONNREFUSED and friends are made-up
// numbers there, so a refused connection does not match them.
const (
	wsaENETUNREACH  syscall.Errno = 10051
	wsaECONNRESET   syscall.Errno = 10054
	wsaETIMEDOUT    syscall.Errno = 10060
	wsaECONNREFUSED syscall.Errno = 10061
	wsaEHOSTUNREACH syscall.Errno = 10065
)

// tcpOutcome is one word for a failed connect: timeout (nothing came back,
// which is what a dropped address looks like), refused, reset, unreachable,
// dns, or error.
func tcpOutcome(err error) string {
	var dnsErr *net.DNSError
	if errors.As(err, &dnsErr) {
		return "dns"
	}
	var errno syscall.Errno
	if errors.As(err, &errno) {
		switch errno {
		case syscall.ECONNREFUSED, wsaECONNREFUSED:
			return "refused"
		case syscall.ECONNRESET, wsaECONNRESET:
			return "reset"
		case syscall.ENETUNREACH, syscall.EHOSTUNREACH, wsaENETUNREACH, wsaEHOSTUNREACH:
			return "unreachable"
		case syscall.ETIMEDOUT, wsaETIMEDOUT:
			return "timeout"
		}
	}
	var netErr net.Error
	if errors.As(err, &netErr) && netErr.Timeout() || errors.Is(err, os.ErrDeadlineExceeded) || errors.Is(err, context.DeadlineExceeded) {
		return "timeout"
	}
	return "error"
}

var spaces = regexp.MustCompile(`\s+`)

// shorten puts the core's error on one line and keeps its last
// maxPingError characters.
func shorten(err error) string {
	if err == nil {
		return ""
	}
	flat := strings.TrimSpace(spaces.ReplaceAllString(err.Error(), " "))
	if len(flat) <= maxPingError {
		return flat
	}
	return "..." + flat[len(flat)-(maxPingError-3):]
}
