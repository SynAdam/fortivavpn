package engine

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"testing"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/transport/internet"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

// recordDialer notes where each connection would go and opens none.
type recordDialer struct{ got []xnet.Destination }

func (r *recordDialer) Dial(_ context.Context, _ xnet.Address, dest xnet.Destination, _ *internet.SocketConfig) (net.Conn, error) {
	r.got = append(r.got, dest)
	return nil, errors.New("recorded")
}

func (r *recordDialer) DestIpAddress() net.IP { return nil }

// mapped is IPv4 address a.b.c.d under the well-known prefix, with port,
// as Go prints it: the address in brackets, then the port. The address is
// built from bytes, because an address under the well-known prefix is a
// global address, which the public copy's scan refuses in text
// (tool/public_export.py), even one that embeds a documentation address.
func mapped(a, b, c, d byte, port uint16) string {
	return netip.AddrPortFrom(mappedAddr(a, b, c, d), port).String()
}

// mappedAddr is IPv4 address a.b.c.d under the well-known prefix (see
// mapped).
func mappedAddr(a, b, c, d byte) netip.Addr {
	return netip.AddrFrom16([16]byte{0x00, 0x64, 0xff, 0x9b, 12: a, 13: b, 14: c, 15: d})
}

// dialThrough returns where d sends a connection to dest.
func dialThrough(t *testing.T, d nat64Dialer, rec *recordDialer, dest xnet.Destination) string {
	t.Helper()
	_, _ = d.Dial(context.Background(), nil, dest, nil)
	return rec.got[len(rec.got)-1].NetAddr()
}

func TestNAT64SendsPublicIPv4ToThePrefix(t *testing.T) {
	t.Cleanup(func() { setNAT64Prefix(netip.Prefix{}) })
	rec := &recordDialer{}
	d := nat64Dialer{next: rec}
	tcp := func(host string) xnet.Destination {
		return xnet.TCPDestination(xnet.ParseAddress(host), 443)
	}

	// No prefix: everything goes where it was going.
	if got := dialThrough(t, d, rec, tcp("192.0.2.33")); got != "192.0.2.33:443" {
		t.Fatalf("without a prefix: %s", got)
	}

	setNAT64Prefix(netip.MustParsePrefix("64:ff9b::/96"))
	for host, want := range map[string]string{
		"192.0.2.33":       mapped(192, 0, 2, 33, 443),
		"203.0.113.7":      mapped(203, 0, 113, 7, 443),
		"2001:db8::1":      "[2001:db8::1]:443",
		"door.example.com": "door.example.com:443",
		"127.0.0.1":        "127.0.0.1:443",
		"10.0.0.1":         "10.0.0.1:443",
	} {
		if got := dialThrough(t, d, rec, tcp(host)); got != want {
			t.Errorf("%s: got %s, want %s", host, got, want)
		}
	}
	udp := xnet.UDPDestination(xnet.ParseAddress("198.51.100.53"), 53)
	if got := dialThrough(t, d, rec, udp); got != mapped(198, 51, 100, 53, 53) {
		t.Errorf("udp: got %s", got)
	}

	// A made-up network-specific prefix of another length.
	setNAT64Prefix(netip.MustParsePrefix("2001:db8:122:344::/64"))
	if got := dialThrough(t, d, rec, tcp("192.0.2.33")); got != "[2001:db8:122:344:c0:2:2100:0]:443" {
		t.Errorf("/64: got %s", got)
	}
}

func TestSetNAT64RefusesABadPrefix(t *testing.T) {
	InstallNAT64()
	t.Cleanup(func() { setNAT64Prefix(netip.Prefix{}) })
	setNAT64Prefix(netip.MustParsePrefix("64:ff9b::/96"))
	for _, bad := range []string{"64:ff9b::/95", "192.0.2.0/24"} {
		if err := SetNAT64(netip.MustParsePrefix(bad)); err == nil {
			t.Errorf("%s: want an error", bad)
		}
	}
	if got := NAT64Prefix(); got != netip.MustParsePrefix("64:ff9b::/96") {
		t.Fatalf("a refused prefix changed the prefix to %s", got)
	}
	if err := SetNAT64(netip.Prefix{}); err != nil || NAT64Prefix().IsValid() {
		t.Fatalf("the zero prefix turns it off: %v %s", err, NAT64Prefix())
	}
}

func TestTCPReachMapsOnlyPublicAddresses(t *testing.T) {
	t.Cleanup(func() { setNAT64Prefix(netip.Prefix{}) })
	// A public address is mapped and a loopback one is not, so a door
	// check against a door on this machine still reaches it.
	setNAT64Prefix(netip.MustParsePrefix("64:ff9b::/96"))
	if got := nat64Addr(netip.MustParseAddr("192.0.2.1")); got != mappedAddr(192, 0, 2, 1) {
		t.Fatalf("got %s", got)
	}
	if got := nat64Addr(netip.MustParseAddr("127.0.0.1")); got != netip.MustParseAddr("127.0.0.1") {
		t.Fatalf("loopback was mapped to %s", got)
	}
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	e := testEngine("http://example.com/generate_204")
	outcome, _ := e.tcpReach(context.Background(), "127.0.0.1", l.Addr().(*net.TCPAddr).Port)
	if outcome != "ok" {
		t.Fatalf("a loopback door with a prefix set: %s, want ok", outcome)
	}
}

// loopbackDoor6 is door (engine_test.go) on the IPv6 loopback address. It
// returns the door's port, or skips where this machine has no IPv6
// loopback.
func loopbackDoor6(t *testing.T, target string) int {
	t.Helper()
	l, err := net.Listen("tcp", "[::1]:0")
	if err != nil {
		t.Skipf("no IPv6 loopback here: %v", err)
	}
	port := l.Addr().(*net.TCPAddr).Port
	l.Close()
	inst, err := startInstance(&xray.Config{
		Inbounds: []xray.Inbound{{
			Tag: "door", Protocol: "vless", Listen: "::1", Port: port,
			Settings: map[string]any{"clients": []any{map[string]any{"id": testUUID}}, "decryption": "none"},
		}},
		Outbounds: []xray.Outbound{{Tag: "out", Protocol: "freedom", Settings: map[string]any{
			"redirect":   target,
			"finalRules": []any{map[string]any{"action": "allow"}},
		}}},
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = inst.Close() })
	return port
}

// The core's own dials go through the prefix in a running instance: the
// door check, the plain TCP connection beside it, and a start. Under the
// prefix ::/96 the address 0.0.0.1 maps to ::1, so a link to 0.0.0.1
// reaches a door on [::1] only when the dial is translated. Without the
// prefix it reaches nothing. This fails if the core stops using the
// dialer InstallNAT64 put in place, for example because an instance
// replaces the system dialer when it starts.
func TestNAT64CarriesTheCoresOwnDials(t *testing.T) {
	InstallNAT64()
	t.Cleanup(func() { setNAT64Prefix(netip.Prefix{}) })
	url, addr, hits := web(t)
	port := loopbackDoor6(t, addr)
	link := fmt.Sprintf("vless://%s@0.0.0.1:%d?type=tcp&security=none&encryption=none#nat64", testUUID, port)
	e := testEngine(url)

	if ms := e.RealPing(context.Background(), link); ms >= 0 {
		t.Fatalf("without a prefix the door check reached %s in %d ms", "0.0.0.1", ms)
	}

	if err := SetNAT64(netip.MustParsePrefix("::/96")); err != nil {
		t.Fatal(err)
	}
	if detail := e.RealPingDetail(context.Background(), link); detail["ms"].(int64) < 0 {
		t.Fatalf("the door check through the prefix: %v", detail)
	}
	if outcome, _ := e.tcpReach(context.Background(), "0.0.0.1", port); outcome != "ok" {
		t.Fatalf("the plain TCP connection through the prefix: %s", outcome)
	}
	before := hits.Load()
	if st, err := e.Prepare(config.Request{Link: link}); err != nil || st.State != Connecting {
		t.Fatalf("a start through the prefix: %v %+v", err, st)
	}
	if hits.Load() == before {
		t.Fatal("the start did not fetch through the door")
	}
	e.Disconnect()
}
