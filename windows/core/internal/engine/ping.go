package engine

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptrace"
	"net/netip"
	"net/url"
	"os"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/xtls/xray-core/core"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/link"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

// Door checks, as Android's realPing and realPingDetail make them: the door
// alone in its own instance, two requests through it, the second on the
// first one's connection, and the faster of the two as the result. The
// whole check, the start of its instance included, has 3 seconds unless
// the app asks for another wait, and the door reads open only when both
// requests ended within it. Without the cap a TLS failure holds a check
// for about ten seconds, and the app checks up to twelve doors at once.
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
	// maxCheckURL is the longest url a check takes.
	maxCheckURL = 2048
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
	// Timed asks for the timed check: the answer also says how far the
	// check got, with "timed" true, the timeline and "phase" (timeline).
	// It needs the engine's dialer (InstallDoorTrace); without it the
	// check runs as an untimed one and its answer has no "timed".
	Timed bool `json:"timed,omitempty"`
	// URL is what the check fetches through the door, an http or https
	// address, or "" for the engine's own (Options.PingURL). The app sends
	// one for a variant test, whose address the backend sets. A check with
	// one it cannot use fails at once and dials nothing (checkURL).
	URL string `json:"url,omitempty"`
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
// (DoorCheck on Android). A timed check (Check.Timed) adds its timeline.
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
func (e *Engine) check(parent context.Context, c Check, detail bool) map[string]any {
	started := time.Now()
	out := map[string]any{"ms": int64(-1)}
	defer func() { out["elapsedMs"] = time.Since(started).Milliseconds() }()
	wait := c.wait()
	// One wait for all of it: the names, the instance and both requests.
	ctx, cancel := context.WithDeadline(parent, started.Add(wait))
	defer cancel()

	target, err := e.checkURL(c.URL)
	if err != nil {
		out["error"] = err.Error()
		return out
	}

	var tl *timeline
	if c.Timed && dialerInstalled.Load() {
		tl = &timeline{}
		defer func() { tl.write(out) }()
	}

	l, err := link.Parse(c.Link)
	if err != nil {
		out["error"] = "link could not be read"
		return out
	}

	if door := e.doorCheck(ctx, l, c, tl); door != nil {
		if inst, err := tl.boot(door.Config); err == nil {
			e.measure(ctx, parent, inst, door.Host, door.Port, target, wait, detail, out, tl)
			return out
		}
	}

	at, err := e.linkAddr(ctx, l, tl)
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
		inst, err = tl.boot(cfg)
	}
	if err != nil {
		out["error"] = shorten(err)
		if detail {
			outcome, took := e.tcpReach(parent, host, l.Port)
			out["tcp"], out["tcpMs"] = outcome, took.Milliseconds()
		}
		return out
	}
	e.measure(ctx, parent, inst, host, l.Port, target, wait, detail, out, tl)
	return out
}

// errCheckURL is a check's url that the check cannot fetch. The error never
// quotes it.
var errCheckURL = errors.New("the check's url could not be used")

// checkURL is what a check with url fetches: the engine's own address when
// url is "", else url when it is an absolute http or https address with a
// host and no user name or password in it.
func (e *Engine) checkURL(raw string) (string, error) {
	if raw == "" {
		return e.opts.PingURL, nil
	}
	u, err := url.Parse(raw)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" || u.Hostname() == "" ||
		u.User != nil || u.Opaque != "" || len(raw) > maxCheckURL {
		return "", errCheckURL
	}
	return raw, nil
}

// doorCheck is what the check of c dials with the backend's outbound, or
// nil when c has none or it cannot be used. Its server names are looked up
// as the link's are: on the checks' interface while they are bound, around
// the desktop's tunnel while it is up (checkResolver), and otherwise as the
// tunnel looks its doors up. A timed check times the lookups.
func (e *Engine) doorCheck(ctx context.Context, l *link.Link, c Check, tl *timeline) *config.DoorCheck {
	if strings.TrimSpace(c.DoorOutbound) == "" {
		return nil
	}
	if _, err := l.Outbound(config.ProxyTag); err != nil {
		return nil
	}
	resolve := e.lookups()
	if checks, ok := e.checkResolver(); ok {
		resolve = checks
	}
	door, err := config.PingDoor(ctx, c.DoorOutbound, c.Splitter, tl.timedResolver(resolve))
	if err != nil {
		tl.forgetLookups()
		return nil
	}
	return door
}

// lookups is how the engine looks a door's name up: the tunnel's resolver,
// or the system's.
func (e *Engine) lookups() config.Resolver {
	if e.opts.Resolve != nil {
		return e.opts.Resolve
	}
	return func(ctx context.Context, host string) ([]netip.Addr, error) {
		return net.DefaultResolver.LookupNetIP(ctx, "ip", host)
	}
}

// linkAddr is the address the check of l dials in place of its host, or
// the zero address when the core dials the link's own address or name.
// While the checks are bound, a name is looked up on the bound interface's
// network, and while the desktop's tunnel is up, around it (checkResolver,
// checkAddr). Otherwise an untimed check leaves the name to the core, and
// a timed one looks it up as the tunnel looks its doors up, so the lookup
// is timed, and dials the address the tunnel would pick.
func (e *Engine) linkAddr(ctx context.Context, l *link.Link, tl *timeline) (netip.Addr, error) {
	checks, ok := e.checkResolver()
	if tl == nil {
		return checkAddr(ctx, l, checks)
	}
	if l.IsIP() {
		return netip.Addr{}, nil
	}
	resolve := e.lookups()
	if ok {
		resolve = checks
	}
	began := time.Now()
	addrs, err := resolve(ctx, l.Address)
	tl.looked(time.Since(began))
	if err != nil {
		return netip.Addr{}, errNameNotFound
	}
	a, ok := config.PickAddr(addrs)
	if !ok {
		return netip.Addr{}, errNameNotFound
	}
	return a, nil
}

// measure runs the two requests for target through inst within ctx, closes
// inst, and writes the outcome to out. With detail, a plain TCP connection
// to host and port runs beside them, and a failed check says how it went. A
// port of 0 leaves it out. That connection has its own wait (tcpTimeout),
// on parent, as before the check had one wait for everything.
func (e *Engine) measure(ctx, parent context.Context, inst *core.Instance, host string, port int, target string, wait time.Duration, detail bool, out map[string]any, tl *timeline) {
	defer inst.Close()
	type reach struct {
		outcome string
		ms      int64
	}
	var tcp chan reach
	if detail && host != "" && port > 0 {
		tcp = make(chan reach, 1)
		go func() {
			outcome, took := e.tcpReach(parent, host, port)
			tcp <- reach{outcome, took.Milliseconds()}
		}()
	}
	ms, err := e.fetch(ctx, inst, target, wait, tl)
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

// fetch requests target through inst twice, the second time on the first
// request's connection when the door keeps it open, and returns the faster
// of the two in milliseconds. It returns -1 and why when either failed or
// did not end before ctx's deadline, which is the check's wait. A timed
// check also records the timeline.
func (e *Engine) fetch(ctx context.Context, inst *core.Instance, target string, wait time.Duration, tl *timeline) (int64, error) {
	deadline, ok := ctx.Deadline()
	if !ok {
		deadline = time.Now().Add(wait)
	}
	client := httpThrough(inst, max(time.Until(deadline), time.Millisecond))
	defer client.CloseIdleConnections()

	reqCtx, trace := ctx, (*doorTrace)(nil)
	if tl != nil {
		trace = newDoorTrace()
		reqCtx = trace.context(ctx)
	}
	var reply struct {
		sync.Mutex
		at time.Time
	}
	firstCtx := httptrace.WithClientTrace(reqCtx, &httptrace.ClientTrace{
		GotFirstResponseByte: func() {
			reply.Lock()
			if reply.at.IsZero() {
				reply.at = time.Now()
			}
			reply.Unlock()
		},
	})
	first := time.Now()
	cold, err := fetchOnce(firstCtx, client, target)
	coldOK, warm := err == nil, cold
	if coldOK {
		warm, err = fetchOnce(reqCtx, client, target)
	}
	// Read once, so the error and the timeline's phase say the same.
	ranOut := waitRanOut(ctx, err)
	if tl != nil {
		reply.Lock()
		replied := reply.at
		reply.Unlock()
		tl.fetched(trace.end(), first, replied, cold, coldOK, ranOut)
	}
	if err != nil {
		if ranOut {
			return -1, fmt.Errorf("no answer in %d ms", wait.Milliseconds())
		}
		return -1, err
	}
	return min(cold, warm).Milliseconds(), nil
}

// waitRanOut is whether a check's requests ended because its wait ran out:
// ctx's deadline passed, or err is a timeout. The HTTP client's own
// timeouts are the same wait, and on a busy machine one of them can fire
// before ctx's timer has ended ctx.
func waitRanOut(ctx context.Context, err error) bool {
	var netErr net.Error
	return ctx.Err() != nil || errors.As(err, &netErr) && netErr.Timeout()
}

// fetchOnce fetches url with client and returns how long it took. Only 204
// and 200 count: a captive portal, or any page put in its place, answers
// too, with something else. The answer is read to its end, so the
// connection can carry the next request.
func fetchOnce(ctx context.Context, client *http.Client, url string) (time.Duration, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return 0, err
	}
	start := time.Now()
	resp, err := client.Do(req)
	if err != nil {
		return 0, err
	}
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 64<<10))
	resp.Body.Close()
	if resp.StatusCode != http.StatusNoContent && resp.StatusCode != http.StatusOK {
		return 0, fmt.Errorf("probe answered HTTP %d", resp.StatusCode)
	}
	return time.Since(start), nil
}

// timeline is what a timed check says besides its result, in the keys and
// meanings of Android's timed check (Fortivacore.checkDoorTimed, read by
// lib/services/path_finder.dart, CheckTimeline). Times are milliseconds,
// and none of it is an address:
//
//   - bootMs: starting the check's instance.
//   - dnsMs: looking the door's name up, for a door named by a host.
//   - coldMs: the first request alone, when it got its answer.
//   - dialMs: the first TCP connect to the door that succeeded.
//   - firstByteMs: from the first request to the first byte back on a
//     connection to the door.
//   - tlsMs: from the first request to when the first TLS or REALITY
//     handshake on those connections was done. None without TLS.
//   - replyMs: from the first request to the first byte of its answer,
//     through the door.
//   - bytesOut, bytesIn: bytes written to and read from the door.
//   - dials, dialFails: TCP connects to the door, and how many failed or
//     had not connected when the check ended.
//   - phase: "ok" when the door read open; else how far it got: "tcp" (no
//     TCP connection), "tls" (connected, the TLS handshake not done),
//     "late" (an answer came, but the wait ran out first) or "proxy" (any
//     other failure after the connection and handshake). A check that made
//     no TCP connect, as over UDP, has no phase, and neither does one that
//     did not get to its requests.
//
// A nil *timeline is an untimed check: every method does nothing.
type timeline struct {
	bootTook time.Duration
	booted   bool
	dnsTook  time.Duration
	lookedUp bool
	traced   bool
	sock     sockets
	first    time.Time
	replied  time.Time
	cold     time.Duration
	coldOK   bool
	ranOut   bool
}

// boot starts cfg's instance, timing it on a timed check.
func (tl *timeline) boot(cfg *xray.Config) (*core.Instance, error) {
	began := time.Now()
	inst, err := startInstance(cfg)
	if tl != nil && err == nil {
		tl.bootTook, tl.booted = time.Since(began), true
	}
	return inst, err
}

// looked adds a lookup of the door's name that took took.
func (tl *timeline) looked(took time.Duration) {
	if tl != nil {
		tl.dnsTook += took
		tl.lookedUp = true
	}
}

// forgetLookups drops the lookups of an outbound the check did not use.
func (tl *timeline) forgetLookups() {
	if tl != nil {
		tl.dnsTook, tl.lookedUp = 0, false
	}
}

// timedResolver is resolve, timed on a timed check.
func (tl *timeline) timedResolver(resolve config.Resolver) config.Resolver {
	if tl == nil {
		return resolve
	}
	return func(ctx context.Context, host string) ([]netip.Addr, error) {
		began := time.Now()
		addrs, err := resolve(ctx, host)
		tl.looked(time.Since(began))
		return addrs, err
	}
}

// fetched records the requests: what the door's connections saw, when the
// first request began and its answer's first byte came, how long the
// first took when it got its answer, and whether the wait ran out.
func (tl *timeline) fetched(sock sockets, first, replied time.Time, cold time.Duration, coldOK, ranOut bool) {
	tl.traced, tl.sock = true, sock
	tl.first, tl.replied = first, replied
	tl.cold, tl.coldOK = cold, coldOK
	tl.ranOut = ranOut
}

// write adds the timeline to a check's answer.
func (tl *timeline) write(out map[string]any) {
	out["timed"] = true
	ms := func(d time.Duration) int64 { return max(d, 0).Milliseconds() }
	since := func(at time.Time) int64 { return ms(at.Sub(tl.first)) }
	if tl.booted {
		out["bootMs"] = ms(tl.bootTook)
	}
	if tl.lookedUp {
		out["dnsMs"] = ms(tl.dnsTook)
	}
	if tl.coldOK {
		out["coldMs"] = ms(tl.cold)
	}
	if !tl.replied.IsZero() {
		out["replyMs"] = since(tl.replied)
	}
	if tl.traced {
		s := tl.sock
		out["dials"], out["dialFails"] = int64(s.dials), int64(s.fails)
		out["bytesOut"], out["bytesIn"] = s.bytesOut, s.bytesIn
		if s.connected {
			out["dialMs"] = ms(s.dialTook)
		}
		if !s.firstByte.IsZero() {
			out["firstByteMs"] = since(s.firstByte)
		}
		if !s.tlsDone.IsZero() {
			out["tlsMs"] = since(s.tlsDone)
		}
	}
	open, _ := out["ms"].(int64)
	if phase := tl.phase(open >= 0); phase != "" {
		out["phase"] = phase
	}
}

// phase is how far the check got (see timeline).
func (tl *timeline) phase(open bool) string {
	switch {
	case open:
		return "ok"
	case !tl.traced || tl.sock.dials == 0:
		return ""
	case !tl.sock.connected:
		return "tcp"
	case tl.sock.hello && tl.sock.tlsDone.IsZero():
		return "tls"
	case !tl.replied.IsZero() && tl.ranOut:
		return "late"
	}
	return "proxy"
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

// shorten puts the core's error on one line with every IP address cut out
// (cutAddresses), and keeps its last maxPingError characters.
func shorten(err error) string {
	if err == nil {
		return ""
	}
	flat := strings.TrimSpace(spaces.ReplaceAllString(cutAddresses(err.Error()), " "))
	if len(flat) <= maxPingError {
		return flat
	}
	return "..." + flat[len(flat)-(maxPingError-3):]
}

// addressLike is a run of the characters an IP address is written with,
// holding at least one dot or colon, with an IPv6 zone.
var addressLike = regexp.MustCompile(`[0-9A-Fa-f.:]*[.:][0-9A-Fa-f.:]*(%[0-9A-Za-z._-]+)?`)

// cutAddresses replaces every IPv4 and IPv6 address in s with "<ip>",
// keeping a port after it. A check's error goes to the app and from there
// into reports, and the core's errors name the addresses of both ends of a
// connection, the phone's own among them. Android's timed check cuts them
// too.
func cutAddresses(s string) string {
	return addressLike.ReplaceAllStringFunc(s, func(m string) string {
		trimmed := strings.TrimRight(m, ":")
		tail := m[len(trimmed):]
		if isAddress(trimmed) {
			return "<ip>" + tail
		}
		if i := strings.LastIndexByte(trimmed, ':'); i > 0 && isAddress(trimmed[:i]) && isPort(trimmed[i+1:]) {
			return "<ip>" + trimmed[i:] + tail
		}
		return m
	})
}

func isAddress(s string) bool {
	_, err := netip.ParseAddr(s)
	return err == nil
}

func isPort(s string) bool {
	n, err := strconv.Atoi(s)
	return err == nil && n >= 0 && n <= 65535 && len(s) <= 5
}
