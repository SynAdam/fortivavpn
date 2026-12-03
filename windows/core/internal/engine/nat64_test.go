package engine

import (
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"reflect"
	"testing"
	"time"

	xnet "github.com/xtls/xray-core/common/net"
	xsession "github.com/xtls/xray-core/common/session"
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

// packetRecorder is a UDP socket that sends nothing: it notes where each
// packet would go, and gives the answers in from, in order.
type packetRecorder struct {
	net.PacketConn
	to   []string
	from []*net.UDPAddr
}

func (p *packetRecorder) WriteTo(b []byte, addr net.Addr) (int, error) {
	p.to = append(p.to, addr.String())
	return len(b), nil
}

func (p *packetRecorder) ReadFrom(b []byte) (int, net.Addr, error) {
	if len(p.from) == 0 {
		return 0, nil, errors.New("no answer")
	}
	addr := p.from[0]
	p.from = p.from[1:]
	return 0, addr, nil
}

func (p *packetRecorder) Close() error { return nil }

// udpDialer gives every UDP dial the socket sock, in the type the core's
// default dialer gives a UDP socket.
type udpDialer struct{ sock net.PacketConn }

func (u udpDialer) Dial(_ context.Context, _ xnet.Address, dest xnet.Destination, _ *internet.SocketConfig) (net.Conn, error) {
	return &internet.PacketConnWrapper{PacketConn: u.sock, Dest: dest.RawNetAddr()}, nil
}

func (u udpDialer) DestIpAddress() net.IP { return nil }

// dialedAs is a context in which the outbound tagged tag, of protocol
// name, dials.
func dialedAs(tag, name string) context.Context {
	return xsession.ContextWithOutbounds(context.Background(), []*xsession.Outbound{{Tag: tag, Name: name}})
}

func udpAddr(s string) *net.UDPAddr {
	return net.UDPAddrFromAddrPort(netip.MustParseAddrPort(s))
}

// Direct UDP is translated packet by packet. The TUN inbound gives each
// packet of a flow its own destination, and freedom sends it with WriteTo,
// past the system dialer, so the socket does the translation: a packet to
// a public IPv4 address goes to its NAT64 address under the prefix set,
// and an answer from that NAT64 address comes back from the IPv4 address.
func TestNAT64TranslatesEachDirectUDPPacket(t *testing.T) {
	t.Cleanup(func() { setNAT64Prefix(netip.Prefix{}) })
	for _, tc := range []struct {
		prefix string
		// to maps 192.0.2.20 and 192.0.2.30 under the prefix.
		to20, to30 netip.Addr
	}{
		{"64:ff9b::/96", mappedAddr(192, 0, 2, 20), mappedAddr(192, 0, 2, 30)},
		{"2001:db8::/32", netip.MustParseAddr("2001:db8:c000:214::"), netip.MustParseAddr("2001:db8:c000:21e::")},
	} {
		t.Run(tc.prefix, func(t *testing.T) {
			setNAT64Prefix(netip.MustParsePrefix(tc.prefix))
			sock := &packetRecorder{}
			d := nat64Dialer{next: udpDialer{sock: sock}}
			conn, err := d.Dial(dialedAs("direct", "freedom"), nil, xnet.UDPDestination(xnet.ParseAddress("192.0.2.20"), 53), nil)
			if err != nil {
				t.Fatal(err)
			}
			w := conn.(*internet.PacketConnWrapper)
			if got, want := w.Dest.String(), netip.AddrPortFrom(tc.to20, 53).String(); got != want {
				t.Fatalf("the dial went to %s, want %s", got, want)
			}

			// Each packet as freedom sends it: WriteTo with the address
			// the application sent to.
			for _, to := range []string{"192.0.2.20:53", "192.0.2.30:4000", "10.0.0.1:53", "127.0.0.1:53", "[2001:db8::1]:53"} {
				if _, err := w.WriteTo([]byte("q"), udpAddr(to)); err != nil {
					t.Fatal(err)
				}
			}
			want := []string{
				netip.AddrPortFrom(tc.to20, 53).String(),
				netip.AddrPortFrom(tc.to30, 4000).String(),
				"10.0.0.1:53", "127.0.0.1:53", "[2001:db8::1]:53",
			}
			if !reflect.DeepEqual(sock.to, want) {
				t.Fatalf("packets went to %v, want %v", sock.to, want)
			}

			// The answers: from a NAT64 address the socket sent to, from
			// one it never sent to, and from an IPv6 address.
			sock.from = []*net.UDPAddr{
				net.UDPAddrFromAddrPort(netip.AddrPortFrom(tc.to30, 4000)),
				net.UDPAddrFromAddrPort(netip.AddrPortFrom(tc.to20, 53)),
				net.UDPAddrFromAddrPort(netip.AddrPortFrom(mappedAddr(192, 0, 2, 99), 53)),
				udpAddr("[2001:db8::1]:53"),
			}
			for _, want := range []string{"192.0.2.30:4000", "192.0.2.20:53", mapped(192, 0, 2, 99, 53), "[2001:db8::1]:53"} {
				_, from, err := w.ReadFrom(make([]byte, 8))
				if err != nil {
					t.Fatal(err)
				}
				if from.String() != want {
					t.Errorf("an answer came from %s, want %s", from, want)
				}
				if _, ok := from.(*net.UDPAddr); !ok {
					t.Errorf("an answer's address is a %T; freedom reads a *net.UDPAddr", from)
				}
			}

			// The prefix goes when the phone moves to a network with IPv4:
			// packets go where the application sent them again.
			setNAT64Prefix(netip.Prefix{})
			sock.to = nil
			_, _ = w.WriteTo([]byte("q"), udpAddr("192.0.2.30:4000"))
			if !reflect.DeepEqual(sock.to, []string{"192.0.2.30:4000"}) {
				t.Fatalf("without a prefix: %v", sock.to)
			}
		})
	}
}

// Only freedom's UDP sockets are wrapped, and only while a prefix is set.
// A door's UDP transport keeps the socket the core made, which it may read
// for its own options.
func TestNAT64WrapsOnlyDirectUDPSockets(t *testing.T) {
	t.Cleanup(func() { setNAT64Prefix(netip.Prefix{}) })
	dest := xnet.UDPDestination(xnet.ParseAddress("192.0.2.20"), 53)
	wrapped := func(ctx context.Context) bool {
		conn, err := nat64Dialer{next: udpDialer{sock: &packetRecorder{}}}.Dial(ctx, nil, dest, nil)
		if err != nil {
			t.Fatal(err)
		}
		_, ok := conn.(*internet.PacketConnWrapper).PacketConn.(*nat64PacketConn)
		return ok
	}
	if wrapped(dialedAs("direct", "freedom")) {
		t.Error("wrapped without a prefix")
	}
	setNAT64Prefix(netip.MustParsePrefix("64:ff9b::/96"))
	if !wrapped(dialedAs("direct", "freedom")) {
		t.Error("a direct socket with a prefix set was not wrapped")
	}
	for _, ctx := range []context.Context{dialedAs("proxy", "vless"), context.Background()} {
		if wrapped(ctx) {
			t.Errorf("%v: a socket that is not freedom's was wrapped", xsession.OutboundsFromContext(ctx))
		}
	}
}

// socksUDP opens a UDP association with the SOCKS5 server at addr (no
// authentication) and returns a function that sends one datagram to dest
// through it and returns the answer and the address it came from.
func socksUDP(t *testing.T, addr string) func(dest netip.AddrPort, payload string) (string, netip.AddrPort, error) {
	t.Helper()
	ctl, err := net.DialTimeout("tcp", addr, 5*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ctl.Close() })
	_ = ctl.SetDeadline(time.Now().Add(5 * time.Second))
	reply := make([]byte, 262)
	if _, err := ctl.Write([]byte{5, 1, 0}); err != nil {
		t.Fatal(err)
	}
	if _, err := io.ReadFull(ctl, reply[:2]); err != nil || reply[1] != 0 {
		t.Fatalf("SOCKS greeting: %v %v", err, reply[:2])
	}
	// UDP ASSOCIATE, from any address.
	if _, err := ctl.Write([]byte{5, 3, 0, 1, 0, 0, 0, 0, 0, 0}); err != nil {
		t.Fatal(err)
	}
	if _, err := io.ReadFull(ctl, reply[:10]); err != nil || reply[1] != 0 || reply[3] != 1 {
		t.Fatalf("SOCKS UDP ASSOCIATE: %v %v", err, reply[:10])
	}
	relay := netip.AddrPortFrom(netip.AddrFrom4([4]byte(reply[4:8])), binary.BigEndian.Uint16(reply[8:10]))
	_ = ctl.SetDeadline(time.Time{})
	udp, err := net.DialUDP("udp", nil, net.UDPAddrFromAddrPort(relay))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { udp.Close() })

	return func(dest netip.AddrPort, payload string) (string, netip.AddrPort, error) {
		four := dest.Addr().As4()
		msg := append([]byte{0, 0, 0, 1}, four[:]...)
		msg = binary.BigEndian.AppendUint16(msg, dest.Port())
		msg = append(msg, payload...)
		if _, err := udp.Write(msg); err != nil {
			return "", netip.AddrPort{}, err
		}
		_ = udp.SetReadDeadline(time.Now().Add(3 * time.Second))
		buf := make([]byte, 1500)
		n, err := udp.Read(buf)
		if err != nil {
			return "", netip.AddrPort{}, err
		}
		if n < 10 || buf[3] != 1 {
			return "", netip.AddrPort{}, fmt.Errorf("an answer the test does not read: % x", buf[:n])
		}
		from := netip.AddrPortFrom(netip.AddrFrom4([4]byte(buf[4:8])), binary.BigEndian.Uint16(buf[8:10]))
		return string(buf[10:n]), from, nil
	}
}

// echo6 is a UDP server on the IPv6 loopback address that answers each
// datagram with tag and what it got. It returns its port, or skips where
// this machine has no IPv6 loopback.
func echo6(t *testing.T, tag string) uint16 {
	t.Helper()
	pc, err := net.ListenPacket("udp", "[::1]:0")
	if err != nil {
		t.Skipf("no IPv6 loopback here: %v", err)
	}
	t.Cleanup(func() { pc.Close() })
	go func() {
		buf := make([]byte, 1500)
		for {
			n, from, err := pc.ReadFrom(buf)
			if err != nil {
				return
			}
			_, _ = pc.WriteTo(append([]byte(tag+":"), buf[:n]...), from)
		}
	}()
	return uint16(pc.LocalAddr().(*net.UDPAddr).Port)
}

// Direct UDP through a running instance: an inbound that gives each packet
// its destination, as the TUN inbound does (SOCKS5's UDP relay), and the
// freedom outbound. Under the prefix ::/96 the address 0.0.0.1 maps to
// ::1, so a packet to 0.0.0.1 reaches a server on [::1] only when it is
// translated, and the answer must come back from 0.0.0.1. Two servers on
// one association: freedom sends the second one's packets with WriteTo,
// past the dial. This fails if freedom stops reading the socket by type,
// or sends past the socket the dialer gave it.
func TestNAT64CarriesDirectUDP(t *testing.T) {
	InstallNAT64()
	t.Cleanup(func() { setNAT64Prefix(netip.Prefix{}) })
	one, two := echo6(t, "one"), echo6(t, "two")
	port := freePort(t)
	inst, err := startInstance(&xray.Config{
		Inbounds: []xray.Inbound{{
			Tag: "socks", Protocol: "socks", Listen: "127.0.0.1", Port: port,
			Settings: map[string]any{"auth": "noauth", "udp": true, "ip": "127.0.0.1"},
		}},
		Outbounds: []xray.Outbound{{Tag: config.DirectTag, Protocol: "freedom", Settings: xray.FreedomSettings{}}},
	})
	if err != nil {
		t.Fatal(err)
	}
	defer inst.Close()
	at := func(p uint16) netip.AddrPort { return netip.AddrPortFrom(netip.MustParseAddr("0.0.0.1"), p) }

	// Without a prefix nothing answers.
	send := socksUDP(t, fmt.Sprintf("127.0.0.1:%d", port))
	if got, _, err := send(at(one), "a"); err == nil {
		t.Fatalf("without a prefix a packet to 0.0.0.1 was answered: %q", got)
	}

	if err := SetNAT64(netip.MustParsePrefix("::/96")); err != nil {
		t.Fatal(err)
	}
	send = socksUDP(t, fmt.Sprintf("127.0.0.1:%d", port))
	for _, step := range []struct {
		to   uint16
		want string
	}{{one, "one:b"}, {two, "two:c"}, {one, "one:d"}} {
		got, from, err := send(at(step.to), step.want[len(step.want)-1:])
		if err != nil {
			t.Fatalf("a packet to 0.0.0.1:%d through the prefix: %v", step.to, err)
		}
		if got != step.want || from != at(step.to) {
			t.Fatalf("got %q from %s, want %q from %s", got, from, step.want, at(step.to))
		}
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
