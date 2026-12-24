package engine

import (
	"context"
	"errors"
	"fmt"
	"net/netip"
	neturl "net/url"
	"strings"
	"sync/atomic"
	"testing"

	xnet "github.com/xtls/xray-core/common/net"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/link"
)

// doorName is a host that resolves nowhere (RFC 2606), so a check that
// reaches the door by it got the address from the checks' resolver.
const doorName = "door.invalid"

// named is link with its address replaced by doorName.
func named(t *testing.T, raw string) string {
	t.Helper()
	l, err := link.Parse(raw)
	if err != nil {
		t.Fatal(err)
	}
	out := strings.Replace(raw, "@"+l.Address+":", "@"+doorName+":", 1)
	if out == raw {
		t.Fatalf("no address to replace in the test link")
	}
	return out
}

// bindForTest sets the checks' binding without asking the platform, so the
// lookup path runs on every system. The index is never used for a socket
// here: every address the tests dial is a loopback one, which the hook
// leaves alone.
func bindForTest(t *testing.T, resolve func(context.Context, string) ([]netip.Addr, error)) {
	t.Helper()
	setCheckBinding(7, resolve)
	t.Cleanup(func() { setCheckBinding(0, nil) })
}

func TestBindChecksRefusesWhatItCannotDo(t *testing.T) {
	t.Cleanup(func() { setCheckBinding(0, nil) })
	if err := BindChecks(-1, nil); err == nil {
		t.Error("a negative index was taken")
	}
	err := BindChecks(1, nil)
	if checkBindSupported {
		if err != nil || CheckInterface() != 1 {
			t.Errorf("binding to index 1: %v, now %d", err, CheckInterface())
		}
	} else if !errors.Is(err, errCheckBindUnsupported) || CheckInterface() != 0 {
		t.Errorf("a platform that cannot bind took index 1: %v, now %d", err, CheckInterface())
	}
	if err := BindChecks(0, func(context.Context, string) ([]netip.Addr, error) { return nil, nil }); err != nil {
		t.Fatal(err)
	}
	if index, resolve := checkBinding(); index != 0 || resolve != nil {
		t.Errorf("index 0 should clear the binding and its resolver: %d %v", index, resolve != nil)
	}
}

func TestResetProcessClearsTheChecksBinding(t *testing.T) {
	bindForTest(t, nil)
	ResetProcess()
	if CheckInterface() != 0 {
		t.Error("a reused process kept the checks bound")
	}
}

// Unbound, or for a link that names an address, a check dials what the
// link says and asks no resolver.
func TestCheckAddrLooksUpOnlyBoundNames(t *testing.T) {
	asked := atomic.Int32{}
	resolve := func(context.Context, string) ([]netip.Addr, error) {
		asked.Add(1)
		return []netip.Addr{netip.MustParseAddr("2001:db8::7"), netip.MustParseAddr("198.51.100.7")}, nil
	}
	byName, _ := link.Parse("vless://" + testUUID + "@" + doorName + ":443?type=tcp&security=none&encryption=none#n")
	byAddr, _ := link.Parse("vless://" + testUUID + "@203.0.113.9:443?type=tcp&security=none&encryption=none#a")

	e := New(Options{})
	setCheckBinding(0, resolve)
	t.Cleanup(func() { setCheckBinding(0, nil) })
	checks, ok := e.checkResolver()
	if ok {
		t.Fatal("an index of 0 is no binding, whatever the resolver")
	}
	if at, err := checkAddr(context.Background(), byName, checks); err != nil || at.IsValid() || asked.Load() != 0 {
		t.Fatalf("unbound: %v %v, asked %d", at, err, asked.Load())
	}

	bindForTest(t, resolve)
	if checks, ok = e.checkResolver(); !ok {
		t.Fatal("bound, the checks have a resolver of their own")
	}
	if at, err := checkAddr(context.Background(), byAddr, checks); err != nil || at.IsValid() || asked.Load() != 0 {
		t.Fatalf("a link with an address: %v %v, asked %d", at, err, asked.Load())
	}
	at, err := checkAddr(context.Background(), byName, checks)
	if err != nil || at != netip.MustParseAddr("198.51.100.7") || asked.Load() != 1 {
		t.Fatalf("a bound name should be looked up and dialled at its IPv4 address: %v %v, asked %d", at, err, asked.Load())
	}
}

// A check through a door named by a host reaches it at the address the
// checks' resolver gave, and the plain connection beside a failed check
// does the same.
func TestBoundChecksDialTheAddressTheirResolverGave(t *testing.T) {
	url, addr, _ := web(t)
	raw, closeDoor := door(t, addr)
	defer closeDoor()
	l, _ := link.Parse(raw)
	doorAddr := netip.MustParseAddr(l.Address)
	link := named(t, raw)
	e := testEngine(url)

	var asked []string
	bindForTest(t, func(_ context.Context, host string) ([]netip.Addr, error) {
		asked = append(asked, host)
		return []netip.Addr{doorAddr}, nil
	})
	if ms := e.RealPing(context.Background(), link); ms < 0 {
		t.Fatalf("the check did not reach the door at its looked-up address")
	}
	detail := e.RealPingDetail(context.Background(), link)
	if ms, _ := detail["ms"].(int64); ms < 0 {
		t.Fatalf("the detailed check: %v", detail)
	}
	if len(asked) != 2 || asked[0] != doorName || asked[1] != doorName {
		t.Errorf("each check should look the door's name up once: %v", asked)
	}
	if outcome, _ := e.tcpReach(context.Background(), doorAddr.String(), l.Port); outcome != "ok" {
		t.Errorf("the plain connection while bound: %s", outcome)
	}
}

// A name the checks' resolver cannot answer fails the check at the
// lookup, says so in words that never name the host, and reads as a DNS
// failure in the plain connection's place.
func TestABoundNameThatDoesNotResolveFailsAsDNS(t *testing.T) {
	url, _, _ := web(t)
	e := testEngine(url)
	link := "vless://" + testUUID + "@" + doorName + ":443?type=tcp&security=none&encryption=none#n"
	for _, resolve := range []func(context.Context, string) ([]netip.Addr, error){
		func(context.Context, string) ([]netip.Addr, error) {
			return nil, errors.New("lookup " + doorName + ": no such host")
		},
		func(context.Context, string) ([]netip.Addr, error) { return nil, nil },
	} {
		bindForTest(t, resolve)
		if ms := e.RealPing(context.Background(), link); ms >= 0 {
			t.Fatalf("a check passed with no address: %d", ms)
		}
		detail := e.RealPingDetail(context.Background(), link)
		text, _ := detail["error"].(string)
		if detail["tcp"] != "dns" || text == "" || strings.Contains(text, doorName) || strings.Contains(text, "invalid") {
			t.Errorf("the failure should read as dns, without the host: %v", detail)
		}
	}
}

// The engine's dialer looks a name the core dials by itself up with the
// checks' resolver while they are bound, and leaves every other
// connection as it came.
func TestBoundChecksLookUpTheNamesTheCoreDials(t *testing.T) {
	rec := &recordDialer{}
	d := checkNameDialer{next: rec}
	var asked []string
	resolve := func(_ context.Context, host string) ([]netip.Addr, error) {
		asked = append(asked, host)
		if host != "dl.invalid" {
			return nil, errors.New("no such host")
		}
		return []netip.Addr{netip.MustParseAddr("2001:db8::9"), netip.MustParseAddr("198.51.100.9")}, nil
	}
	tcp := func(host string) xnet.Destination { return xnet.TCPDestination(xnet.ParseAddress(host), 443) }
	dial := func(dest xnet.Destination) (string, error) {
		before := len(rec.got)
		_, err := d.Dial(context.Background(), nil, dest, nil)
		if len(rec.got) == before {
			return "", err
		}
		return rec.got[len(rec.got)-1].NetAddr(), nil
	}

	// Unbound, and bound with no resolver: as it came.
	setCheckBinding(0, resolve)
	if got, _ := dial(tcp("dl.invalid")); got != "dl.invalid:443" || len(asked) != 0 {
		t.Fatalf("unbound: %s, asked %v", got, asked)
	}
	bindForTest(t, nil)
	if got, _ := dial(tcp("dl.invalid")); got != "dl.invalid:443" {
		t.Fatalf("no resolver: %s", got)
	}

	bindForTest(t, resolve)
	if got, _ := dial(tcp("dl.invalid")); got != "198.51.100.9:443" {
		t.Errorf("a bound name should go to its IPv4 address: %s", got)
	}
	udp := xnet.UDPDestination(xnet.ParseAddress("dl.invalid"), 443)
	if got, _ := dial(udp); got != "198.51.100.9:443" {
		t.Errorf("UDP too: %s", got)
	}
	if got, _ := dial(tcp("203.0.113.9")); got != "203.0.113.9:443" || len(asked) != 2 {
		t.Errorf("an address is not looked up: %s, asked %v", got, asked)
	}
	got, err := dial(tcp("other.invalid"))
	if got != "" || !errors.Is(err, errNameNotFound) || strings.Contains(err.Error(), "invalid") {
		t.Errorf("a name the resolver cannot answer should fail without naming the host: %q %v", got, err)
	}
}

// An xhttp door whose extra sends its downloads to a second host by name
// passes a bound check only through the checks' resolver: the system's has
// no answer for the name.
func TestABoundCheckLooksUpAnXHTTPDoorsSecondHost(t *testing.T) {
	if raceDetector {
		t.Skip("Xray-core's xhttp client has a data race of its own")
	}
	url, addr, _ := web(t)
	e := testEngine(url)
	port := transportDoor(t, addr, map[string]any{"network": "xhttp", "xhttpSettings": map[string]any{"path": "/x"}})
	extra := fmt.Sprintf(`{"downloadSettings":{"address":"dl.invalid","port":%d,"network":"xhttp","xhttpSettings":{"path":"/x"}}}`, port)
	link := fmt.Sprintf("vless://%s@127.0.0.1:%d?type=xhttp&path=%%2Fx&mode=packet-up&security=none&encryption=none&extra=%s#split",
		testUUID, port, neturl.QueryEscape(extra))

	if ms := e.CheckDoor(context.Background(), Check{Link: link}); ms >= 0 {
		t.Fatalf("unbound, the second host's name resolved: %d", ms)
	}
	var asked []string
	bindForTest(t, func(_ context.Context, host string) ([]netip.Addr, error) {
		asked = append(asked, host)
		return []netip.Addr{netip.MustParseAddr("127.0.0.1")}, nil
	})
	if ms := e.CheckDoor(context.Background(), Check{Link: link}); ms < 0 {
		t.Fatalf("bound, the check did not reach the second host: %v", e.CheckDoorDetail(context.Background(), Check{Link: link}))
	}
	if len(asked) == 0 || asked[0] != "dl.invalid" {
		t.Errorf("the second host should be looked up with the checks' resolver: %v", asked)
	}
}
