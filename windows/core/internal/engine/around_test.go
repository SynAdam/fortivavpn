package engine

import (
	"context"
	"net"
	"net/netip"
	"reflect"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/link"
)

// Lookups and fetches around the desktop's tunnel (around.go), with a
// binder that stands in for the desktop's and resolvers on the loopback
// address. Every name is under .invalid (RFC 2606), so only these
// resolvers can answer it: the system's cannot.

// fakeResolver is a DNS server on the loopback address that answers each
// name of answers with its address, and every other name as one that does
// not exist. asked counts the questions it got.
func fakeResolver(t *testing.T, answers map[string]netip.Addr) (server netip.AddrPort, asked *atomic.Int32) {
	t.Helper()
	pc, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { pc.Close() })
	asked = new(atomic.Int32)
	go func() {
		buf := make([]byte, 1500)
		for {
			n, from, err := pc.ReadFrom(buf)
			if err != nil {
				return
			}
			var p dnsmessage.Parser
			h, err := p.Start(buf[:n])
			if err != nil {
				continue
			}
			q, err := p.Question()
			if err != nil {
				continue
			}
			asked.Add(1)
			a, known := answers[strings.TrimSuffix(q.Name.String(), ".")]
			reply := dnsmessage.Header{ID: h.ID, Response: true, Authoritative: true, RecursionDesired: h.RecursionDesired, RecursionAvailable: true}
			if !known {
				reply.RCode = dnsmessage.RCodeNameError
			}
			b := dnsmessage.NewBuilder(nil, reply)
			_ = b.StartQuestions()
			_ = b.Question(q)
			_ = b.StartAnswers()
			rh := dnsmessage.ResourceHeader{Name: q.Name, Class: dnsmessage.ClassINET, TTL: 60}
			switch {
			case known && q.Type == dnsmessage.TypeA && a.Is4():
				_ = b.AResource(rh, dnsmessage.AResource{A: a.As4()})
			case known && q.Type == dnsmessage.TypeAAAA && a.Is6():
				_ = b.AAAAResource(rh, dnsmessage.AAAAResource{AAAA: a.As16()})
			}
			if msg, err := b.Finish(); err == nil {
				_, _ = pc.WriteTo(msg, from)
			}
		}
	}()
	return netip.MustParseAddrPort(pc.LocalAddr().String()), asked
}

// deadResolver is an address on the loopback where nothing answers.
func deadResolver(t *testing.T) netip.AddrPort {
	t.Helper()
	pc, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	addr := netip.MustParseAddrPort(pc.LocalAddr().String())
	pc.Close()
	return addr
}

// fakeBinder stands in for the desktop's binder: it binds nothing, notes
// the address of each socket it was asked to bind, and names servers as
// the physical network's resolvers.
type fakeBinder struct {
	servers []netip.AddrPort
	mu      sync.Mutex
	bound   []string
}

func (b *fakeBinder) SetActive(bool)  {}
func (b *fakeBinder) Network() string { return "" }
func (b *fakeBinder) Control(_, address string, _ syscall.RawConn) error {
	b.mu.Lock()
	b.bound = append(b.bound, address)
	b.mu.Unlock()
	return nil
}
func (b *fakeBinder) Resolvers() []netip.AddrPort { return b.servers }

// boundTo says whether a socket to address was bound.
func (b *fakeBinder) boundTo(address string) bool {
	b.mu.Lock()
	defer b.mu.Unlock()
	for _, a := range b.bound {
		if a == address {
			return true
		}
	}
	return false
}

func TestALookupAroundAsksTheNetworksResolversOnBoundSockets(t *testing.T) {
	server, asked := fakeResolver(t, map[string]netip.Addr{"site.invalid": netip.MustParseAddr("198.51.100.20")})
	b := &fakeBinder{}
	got, err := lookupAround(context.Background(), "site.invalid", []netip.AddrPort{server}, b.Control)
	if err != nil || !reflect.DeepEqual(got, []netip.Addr{netip.MustParseAddr("198.51.100.20")}) {
		t.Fatalf("got %v %v, want the network's resolver's answer", got, err)
	}
	if asked.Load() == 0 || !b.boundTo(server.String()) {
		t.Fatalf("the lookup should go to the network's resolver on a bound socket: asked %d, bound %v", asked.Load(), b.bound)
	}

	// A resolver that does not answer is raced, not waited for.
	began := time.Now()
	got, err = lookupAround(context.Background(), "site.invalid", []netip.AddrPort{deadResolver(t), server}, b.Control)
	if err != nil || len(got) != 1 {
		t.Fatalf("with the first resolver dead: %v %v", got, err)
	}
	if took := time.Since(began); took > 2*time.Second {
		t.Errorf("the lookup waited for the dead resolver: %s", took)
	}

	// A name no resolver knows fails, and the error does not name it.
	if _, err := lookupAround(context.Background(), "gone.invalid", []netip.AddrPort{server}, b.Control); err == nil || strings.Contains(err.Error(), "gone") {
		t.Fatalf("a name that does not exist: %v", err)
	}
	if _, err := lookupAround(context.Background(), "site.invalid", nil, b.Control); err == nil {
		t.Fatal("with no resolver to ask, the lookup answered")
	}
}

func TestResolverOrder(t *testing.T) {
	addrs := []netip.Addr{
		netip.MustParseAddr("2001:db8::53"),
		netip.MustParseAddr("192.0.2.53"),
		netip.MustParseAddr("fe80::1"),
		netip.MustParseAddr("fe80::2%en0"),
		// What Windows makes up with no IPv6 resolver, in fec0::/10.
		netip.AddrFrom16([16]byte{0: 0xfe, 1: 0xc0, 7: 0xff, 15: 1}),
		netip.MustParseAddr("127.0.0.1"),
		netip.MustParseAddr("::ffff:198.51.100.53"),
		netip.IPv4Unspecified(),
		{},
	}
	str := func(ports []netip.AddrPort) []string {
		var out []string
		for _, p := range ports {
			out = append(out, p.String())
		}
		return out
	}
	want := []string{"192.0.2.53:53", "198.51.100.53:53", "[2001:db8::53]:53", "[fe80::1%12]:53", "[fe80::2%en0]:53"}
	if got := str(resolverOrder(addrs, true, zoneOf(12))); !reflect.DeepEqual(got, want) {
		t.Errorf("with IPv6: %v, want %v", got, want)
	}
	if got := str(resolverOrder(addrs, false, zoneOf(12))); !reflect.DeepEqual(got, want[:2]) {
		t.Errorf("without IPv6: %v, want %v", got, want[:2])
	}
	// A link-local resolver with no interface to name reaches no one.
	if got := str(resolverOrder([]netip.Addr{netip.MustParseAddr("fe80::1")}, true, zoneOf(0))); got != nil {
		t.Errorf("a link-local resolver with no zone: %v", got)
	}
}

// The checks' own resolver: the iOS binding's first, then the desktop
// binder's resolvers while it names any, else none, and the name is looked
// up as the tunnel looks its doors up.
func TestTheChecksResolver(t *testing.T) {
	server, asked := fakeResolver(t, map[string]netip.Addr{"site.invalid": netip.MustParseAddr("198.51.100.21")})
	b := &fakeBinder{}
	e := New(Options{Binder: b})
	if _, ok := e.checkResolver(); ok {
		t.Fatal("a binder that names no resolver gave the checks a resolver")
	}
	if _, ok := New(Options{}).checkResolver(); ok {
		t.Fatal("an engine with no binder gave the checks a resolver")
	}

	b.servers = []netip.AddrPort{server}
	resolve, ok := e.checkResolver()
	if !ok {
		t.Fatal("the binder's resolvers should be the checks'")
	}
	if got, err := resolve(context.Background(), "site.invalid"); err != nil || len(got) != 1 || got[0] != netip.MustParseAddr("198.51.100.21") || asked.Load() == 0 {
		t.Fatalf("the checks' resolver: %v %v, asked %d", got, err, asked.Load())
	}

	var bound atomic.Int32
	bindForTest(t, func(context.Context, string) ([]netip.Addr, error) {
		bound.Add(1)
		return []netip.Addr{netip.MustParseAddr("203.0.113.21")}, nil
	})
	resolve, _ = e.checkResolver()
	if got, _ := resolve(context.Background(), "site.invalid"); len(got) != 1 || got[0] != netip.MustParseAddr("203.0.113.21") || bound.Load() != 1 {
		t.Fatalf("the iOS binding should come first: %v", got)
	}
}

// The desktop's control fetch binds every socket with the engine's binder
// and, while the binder names the network's resolvers, looks names up
// there. A binder that names none leaves the name to the system's
// resolver, as before: here it has no answer.
func TestTheServicesReachGoesAroundTheTunnel(t *testing.T) {
	base, _ := sites(t)
	port := base[strings.LastIndexByte(base, ':')+1:]
	server, _ := fakeResolver(t, map[string]netip.Addr{"site.invalid": netip.MustParseAddr("127.0.0.1")})
	b := &fakeBinder{}
	e := New(Options{Binder: b})
	req := ReachRequest{URLs: []string{"http://site.invalid:" + port + "/generate_204"}, TimeoutMs: waitMs(2000)}

	out, err := e.Reach(context.Background(), req)
	if err != nil || out["ok"] != false {
		t.Fatalf("with no resolver of the network, the system's resolved the name: %v %v", out, err)
	}

	b.servers = []netip.AddrPort{server}
	out, err = e.Reach(context.Background(), req)
	if err != nil || out["ok"] != true {
		t.Fatalf("the network's resolver should give the site: %v %v", out, err)
	}
	if !b.boundTo(server.String()) || !b.boundTo("127.0.0.1:"+port) {
		t.Errorf("the lookup and the fetch should be bound: %v", b.bound)
	}
	if _, err := e.Reach(context.Background(), ReachRequest{}); err == nil {
		t.Error("a fetch with no urls was taken")
	}
}

// A door check on the desktop looks a door named by a host up on the
// network's resolvers and reaches the door at that address, timed or not,
// and the plain connection beside a failed detailed check goes there too,
// on a bound socket. The core binds the check's own connections with the
// hooks the real binders install (NewBinder), which this one does not.
func TestTheServicesChecksLookDoorNamesUpAroundTheTunnel(t *testing.T) {
	InstallDoorTrace()
	url, addr, _ := web(t)
	raw, closeDoor := door(t, addr)
	defer closeDoor()
	l, err := link.Parse(raw)
	if err != nil {
		t.Fatal(err)
	}
	server, asked := fakeResolver(t, map[string]netip.Addr{doorName: netip.MustParseAddr(l.Address)})
	b := &fakeBinder{}
	e := testEngine(url)
	e.opts.Binder = b
	byName := named(t, raw)

	if ms := e.RealPing(context.Background(), byName); ms >= 0 {
		t.Fatalf("with no resolver of the network, the check reached a door named %s", doorName)
	}

	b.servers = []netip.AddrPort{server}
	if ms := e.RealPing(context.Background(), byName); ms < 0 {
		t.Fatal("the check did not reach the door at the address the network's resolver gave")
	}
	timed := e.CheckDoorDetail(context.Background(), Check{Link: byName, Timed: true})
	if ms, _ := timed["ms"].(int64); ms < 0 {
		t.Fatalf("the timed check: %v", timed)
	}
	before := asked.Load()
	closeDoor()
	detail := e.RealPingDetail(context.Background(), byName)
	if detail["tcp"] != "refused" || asked.Load() == before {
		t.Fatalf("the plain connection beside a failed check should go to the looked-up address: %v", detail)
	}
	if !b.boundTo(net.JoinHostPort(l.Address, strconv.Itoa(l.Port))) {
		t.Errorf("the plain connection was not bound: %v", b.bound)
	}
}
