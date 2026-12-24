package engine

import (
	"context"
	"errors"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// The app's control fetch made by the core (Reach), against web servers in
// this process on the loopback address. An address that must not answer
// is a documentation address, and a name that must not resolve is under
// .invalid (RFC 2606).

// sites is a web server whose paths answer as the app's control fetch
// meets them: a quick 204, a slow one, one that hangs, a 200, a refusal,
// and a captive portal that sends the 204 page to its login. agents
// collects the User-Agent headers it was sent.
func sites(t *testing.T) (base string, agents func() []string) {
	t.Helper()
	var mu sync.Mutex
	var seen []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		seen = append(seen, strings.Join(r.Header.Values("User-Agent"), ","))
		mu.Unlock()
		switch r.URL.Path {
		case "/slow":
			time.Sleep(1500 * time.Millisecond)
			w.WriteHeader(http.StatusNoContent)
		case "/hangs":
			select {
			case <-r.Context().Done():
			case <-time.After(10 * time.Second):
			}
		case "/ok":
			w.WriteHeader(http.StatusOK)
		case "/refused":
			w.WriteHeader(http.StatusForbidden)
		case "/portal":
			http.Redirect(w, r, "/login", http.StatusFound)
		case "/login":
			w.WriteHeader(http.StatusOK)
		default:
			w.WriteHeader(http.StatusNoContent)
		}
	}))
	t.Cleanup(srv.Close)
	return srv.URL, func() []string {
		mu.Lock()
		defer mu.Unlock()
		return append([]string(nil), seen...)
	}
}

func reachOf(t *testing.T, r ReachRequest) map[string]any {
	t.Helper()
	out, err := Reach(context.Background(), r)
	if err != nil {
		t.Fatalf("reach: %v", err)
	}
	if _, ok := out["ms"].(int64); !ok {
		t.Fatalf("no ms: %v", out)
	}
	return out
}

func waitMs(n int64) *int64 { return &n }

func TestReachRacesTheAddresses(t *testing.T) {
	base, agents := sites(t)
	began := time.Now()
	out := reachOf(t, ReachRequest{URLs: []string{base + "/hangs", base + "/quick"}})
	if out["ok"] != true || out["url"] != base+"/quick" {
		t.Fatalf("the quick site should win: %v", out)
	}
	if took := time.Since(began); took > 2*time.Second {
		t.Errorf("the fetch waited for the site that hangs: %s", took)
	}
	for _, ua := range agents() {
		if ua != "" {
			t.Errorf("a user agent was sent: %q", ua)
		}
	}

	// A slow site still answers within the wait, after a refusal.
	out = reachOf(t, ReachRequest{URLs: []string{base + "/refused", base + "/slow"}, TimeoutMs: waitMs(4000)})
	if out["ok"] != true || out["url"] != base+"/slow" {
		t.Fatalf("the slow site within the wait: %v", out)
	}
}

func TestReachCountsTheAnswersItWasAskedFor(t *testing.T) {
	base, _ := sites(t)
	for _, c := range []struct {
		answer, path string
		ok           bool
	}{
		{"", "/quick", true},
		{"ok", "/ok", true},
		{"ok", "/portal", true}, // followed to its login page, a 200
		{"ok", "/refused", false},
		{"204", "/quick", true},
		{"204", "/ok", false},
		{"204", "/portal", false},
		{"any", "/refused", true},
		{"any", "/portal", true}, // the redirect itself counts
	} {
		out := reachOf(t, ReachRequest{URLs: []string{base + c.path}, Answer: c.answer})
		if out["ok"] != c.ok {
			t.Errorf("answer %q, %s: got %v, want ok %v", c.answer, c.path, out, c.ok)
		}
	}
}

func TestReachWithNothingAnswering(t *testing.T) {
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	closed := "http://" + l.Addr().String() + "/generate_204"
	l.Close()

	began := time.Now()
	out := reachOf(t, ReachRequest{
		URLs:      []string{closed, "http://192.0.2.1:9/generate_204", "http://site.invalid/generate_204"},
		TimeoutMs: waitMs(1000),
	})
	if out["ok"] != false || out["url"] != nil {
		t.Fatalf("nothing answers here: %v", out)
	}
	if took := time.Since(began); took > 3*time.Second {
		t.Errorf("the fetch outlived its wait: %s", took)
	}
}

func TestReachRefusesWhatItCannotFetch(t *testing.T) {
	many := make([]string, maxReachURLs+1)
	for i := range many {
		many[i] = "http://192.0.2.1/" + strconv.Itoa(i)
	}
	for name, r := range map[string]ReachRequest{
		"no urls":       {},
		"too many":      {URLs: many},
		"not http":      {URLs: []string{"file:///etc/hosts"}},
		"no host":       {URLs: []string{"http:///generate_204"}},
		"not a url":     {URLs: []string{"http://[::1"}},
		"a bad answer":  {URLs: []string{"http://192.0.2.1/"}, Answer: "200"},
		"a ftp address": {URLs: []string{"ftp://192.0.2.1/"}},
	} {
		out, err := Reach(context.Background(), r)
		if err == nil {
			t.Errorf("%s: took it: %v", name, out)
			continue
		}
		if strings.Contains(err.Error(), "192.0.2") || strings.Contains(err.Error(), "/etc") {
			t.Errorf("%s: the error quotes the address: %v", name, err)
		}
	}
}

func TestReachHoldsItsWait(t *testing.T) {
	for _, c := range []struct {
		ask  *int64
		want time.Duration
	}{
		{nil, 4 * time.Second},
		{waitMs(10), time.Second},
		{waitMs(2500), 2500 * time.Millisecond},
		{waitMs(60_000), 20 * time.Second},
	} {
		if got := (ReachRequest{TimeoutMs: c.ask}).wait(); got != c.want {
			t.Errorf("%v: got %s, want %s", c.ask, got, c.want)
		}
	}
}

// While the checks are bound, the fetch looks a name up with their
// resolver and connects to the address it gave. Unbound, the same name
// goes to the system's resolver, which has no answer for it.
func TestABoundReachLooksNamesUpOnTheChecksInterface(t *testing.T) {
	base, _ := sites(t)
	port := base[strings.LastIndexByte(base, ':')+1:]
	named := "http://site.invalid:" + port + "/generate_204"

	if out := reachOf(t, ReachRequest{URLs: []string{named}, TimeoutMs: waitMs(2000)}); out["ok"] != false {
		t.Fatalf("unbound, the name resolved: %v", out)
	}

	var asked atomic.Int32
	bindForTest(t, func(_ context.Context, host string) ([]netip.Addr, error) {
		asked.Add(1)
		if host != "site.invalid" {
			return nil, errors.New("unknown")
		}
		return []netip.Addr{netip.MustParseAddr("127.0.0.1")}, nil
	})
	out := reachOf(t, ReachRequest{URLs: []string{named}})
	if out["ok"] != true || asked.Load() != 1 {
		t.Fatalf("bound, the checks' resolver should give the address: %v, asked %d", out, asked.Load())
	}

	// A name the checks' resolver cannot answer is not asked of the
	// system's.
	bindForTest(t, func(context.Context, string) ([]netip.Addr, error) { return nil, nil })
	if out := reachOf(t, ReachRequest{URLs: []string{named}}); out["ok"] != false {
		t.Fatalf("a name with no answer reached the site: %v", out)
	}
}

// Where the fetch connects: IPv4 first, each IPv4 address at its NAT64
// address while a prefix is set, and a loopback address as it is.
func TestReachTargets(t *testing.T) {
	t.Cleanup(func() { setNAT64Prefix(netip.Prefix{}) })
	resolve := func(context.Context, string) ([]netip.Addr, error) {
		return []netip.Addr{netip.MustParseAddr("2001:db8::5"), netip.MustParseAddr("198.51.100.5")}, nil
	}
	got, err := reachTargets(context.Background(), "site.invalid", resolve)
	if err != nil || len(got) != 2 || got[0] != netip.MustParseAddr("198.51.100.5") || got[1] != netip.MustParseAddr("2001:db8::5") {
		t.Fatalf("IPv4 first: %v %v", got, err)
	}
	if _, err := reachTargets(context.Background(), "site.invalid", nil); err == nil {
		t.Fatal("with no resolver of its own, the system's should have no answer for .invalid")
	}

	setNAT64Prefix(netip.MustParsePrefix("64:ff9b::/96"))
	got, _ = reachTargets(context.Background(), "site.invalid", resolve)
	if got[0] != mappedAddr(198, 51, 100, 5) || got[1] != netip.MustParseAddr("2001:db8::5") {
		t.Fatalf("with a prefix: %v", got)
	}
	for host, want := range map[string]netip.Addr{
		"203.0.113.4": mappedAddr(203, 0, 113, 4),
		"127.0.0.1":   netip.MustParseAddr("127.0.0.1"),
		"[::1]":       netip.MustParseAddr("::1"),
	} {
		if got, err := reachTargets(context.Background(), host, resolve); err != nil || len(got) != 1 || got[0] != want {
			t.Errorf("%s: %v %v, want %s", host, got, err, want)
		}
	}
}
