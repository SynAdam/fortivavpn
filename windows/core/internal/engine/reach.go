package engine

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// The app's control fetch, made by the core: whether one of a few web
// addresses answers (lib/services/connect_diagnostics.dart, controlCheck
// and homeCheck). The iOS app asks for it while Fortiva's tunnel is up,
// because its own requests would enter the tunnel, which may be the one
// that stopped answering. Android's app is left out of its own tunnel, so
// its fetch reads the phone's network at all times.
//
// The fetch takes the door checks' binding (checkbind.go): while it is
// set, every socket is bound to the phone's interface and a name is looked
// up with the checks' resolver, the interface's own DNS servers on iOS.
// IPv4 addresses go to their NAT64 address while a prefix is set, as the
// checks' do. Certificates are checked as the system checks them.
//
// The desktop service makes it too (Engine.Reach), for an app whose own
// requests enter the service's tunnel in the same way. Its sockets are
// bound by the service's Binder, and while the tunnel is up a name is
// looked up around it (around.go), as the service's door checks do.

const (
	// reachTimeout is how long each address gets when the app does not
	// say: the app's controlTimeout.
	reachTimeout = 4 * time.Second
	// maxReachURLs bounds one fetch. The app sends two or three.
	maxReachURLs = 8
	// The answers a reach may count (ReachRequest.Answer).
	reachOK  = "ok"
	reach204 = "204"
	reachAny = "any"
)

// ReachRequest is one control fetch, as the app asks for it.
type ReachRequest struct {
	// URLs are the addresses to ask, all at once. Each is http or https
	// with a host.
	URLs []string `json:"urls"`
	// TimeoutMs is how long each address gets, held between 1 and 20
	// seconds; 4 seconds without one. All start at once, so the fetch
	// takes that long at most.
	TimeoutMs *int64 `json:"timeoutMs,omitempty"`
	// Answer says what counts: "ok" (the default) a 204 or a 200, with
	// redirects followed; "204" only a 204, with no redirect followed,
	// so a captive portal does not pass; "any" any HTTP answer, a
	// redirect or an error page too, with no redirect followed.
	Answer string `json:"answer,omitempty"`
}

// wait is how long each address gets.
func (r ReachRequest) wait() time.Duration {
	if r.TimeoutMs == nil {
		return reachTimeout
	}
	ms := min(max(*r.TimeoutMs, minPingTimeout.Milliseconds()), maxPingTimeout.Milliseconds())
	return time.Duration(ms) * time.Millisecond
}

// check refuses a request the fetch cannot make. Its errors never quote
// an address.
func (r ReachRequest) check() error {
	if len(r.URLs) == 0 {
		return errors.New("no urls")
	}
	if len(r.URLs) > maxReachURLs {
		return fmt.Errorf("more than %d urls", maxReachURLs)
	}
	for i, raw := range r.URLs {
		u, err := url.Parse(raw)
		if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Hostname() == "" {
			return fmt.Errorf("url %d is not an http or https address with a host", i+1)
		}
	}
	switch r.Answer {
	case "", reachOK, reach204, reachAny:
		return nil
	}
	return errors.New(`answer must be "ok", "204" or "any"`)
}

// Reach asks every address of r at once and answers {"ok": true, "url":
// the first that answered as r.Answer counts, "ms"} or {"ok": false,
// "ms"} once none did. The others are stopped at the first answer. An
// error is a request the fetch cannot make. It takes the door checks'
// binding, as the iOS app sets it.
func Reach(ctx context.Context, r ReachRequest) (map[string]any, error) {
	var resolve config.Resolver
	if index, bound := checkBinding(); index > 0 && bound != nil {
		resolve = bound
	}
	return reach(ctx, r, reachVia{control: checkControl, resolve: resolve})
}

// Reach is the fetch the desktop service makes for the app: every socket
// bound by the engine's Binder, which pins it to the physical network
// while a tunnel is up, and names looked up there too (checkResolver).
// With no tunnel up it reads the computer's network as any program does.
func (e *Engine) Reach(ctx context.Context, r ReachRequest) (map[string]any, error) {
	via := reachVia{control: checkControl}
	if e.opts.Binder != nil {
		via.control = e.opts.Binder.Control
	}
	via.resolve, _ = e.checkResolver()
	return reach(ctx, r, via)
}

// reachVia is how a fetch connects: control binds each socket, and resolve
// looks a name up, the system's resolver when nil.
type reachVia struct {
	control func(network, address string, c syscall.RawConn) error
	resolve config.Resolver
}

func reach(ctx context.Context, r ReachRequest, via reachVia) (map[string]any, error) {
	if err := r.check(); err != nil {
		return nil, err
	}
	started := time.Now()
	ctx, cancel := context.WithTimeout(ctx, r.wait())
	defer cancel()

	won := make(chan string, len(r.URLs))
	var wg sync.WaitGroup
	for _, u := range r.URLs {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if reachOne(ctx, u, r.Answer, via) {
				won <- u
			}
		}()
	}
	go func() {
		wg.Wait()
		close(won)
	}()
	first, ok := <-won
	cancel()
	out := map[string]any{"ok": ok, "ms": time.Since(started).Milliseconds()}
	if ok {
		out["url"] = first
	}
	return out, nil
}

// reachOne asks one address and says whether its answer counts.
func reachOne(ctx context.Context, raw, answer string, via reachVia) bool {
	transport := &http.Transport{
		Proxy:             nil,
		DialContext:       via.dial,
		DisableKeepAlives: true,
		ForceAttemptHTTP2: true,
	}
	defer transport.CloseIdleConnections()
	client := &http.Client{Transport: transport}
	if answer == reach204 || answer == reachAny {
		client.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, raw, nil)
	if err != nil {
		return false
	}
	// No user agent, as the app's own check of a site inside the
	// country sends none.
	req.Header.Set("User-Agent", "")
	resp, err := client.Do(req)
	if err != nil {
		return false
	}
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 64<<10))
	resp.Body.Close()
	switch answer {
	case reachAny:
		return true
	case reach204:
		return resp.StatusCode == http.StatusNoContent
	}
	return resp.StatusCode == http.StatusNoContent || resp.StatusCode == http.StatusOK
}

// errSiteNotFound is a name the fetch could not look up. It never names
// the host.
var errSiteNotFound = errors.New("the name did not resolve")

// dial connects to address for the fetch: to each address its host stands
// for in turn (reachTargets), until one connects, with via's binding
// applied to the socket.
func (via reachVia) dial(ctx context.Context, network, address string) (net.Conn, error) {
	host, port, err := net.SplitHostPort(address)
	if err != nil {
		return nil, err
	}
	targets, err := reachTargets(ctx, host, via.resolve)
	if err != nil {
		return nil, err
	}
	dialer := net.Dialer{Control: via.control}
	var last error
	for _, a := range targets {
		conn, err := dialer.DialContext(ctx, network, net.JoinHostPort(a.String(), port))
		if err == nil {
			return conn, nil
		}
		last = err
		if ctx.Err() != nil {
			break
		}
	}
	return nil, last
}

// reachTargets is where a connection to host goes, in the order to try:
// the address itself when host is one; otherwise what resolve gives, or
// the system's resolver when it is nil, IPv4 first, as the checks pick.
// Each IPv4 address goes to its NAT64 address while a prefix is set.
func reachTargets(ctx context.Context, host string, resolve config.Resolver) ([]netip.Addr, error) {
	var addrs []netip.Addr
	if a, err := netip.ParseAddr(strings.Trim(host, "[]")); err == nil {
		addrs = []netip.Addr{a}
	} else {
		if resolve == nil {
			resolve = func(ctx context.Context, host string) ([]netip.Addr, error) {
				return net.DefaultResolver.LookupNetIP(ctx, "ip", host)
			}
		}
		found, err := resolve(ctx, host)
		if err != nil || len(found) == 0 {
			return nil, errSiteNotFound
		}
		for _, a := range found {
			if a.Unmap().Is4() {
				addrs = append(addrs, a)
			}
		}
		for _, a := range found {
			if !a.Unmap().Is4() {
				addrs = append(addrs, a)
			}
		}
	}
	out := make([]netip.Addr, 0, len(addrs))
	for _, a := range addrs {
		if a.IsValid() {
			out = append(out, nat64Addr(a.Unmap()))
		}
	}
	if len(out) == 0 {
		return nil, errSiteNotFound
	}
	return out, nil
}
