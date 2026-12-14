//go:build darwin

package engine

import (
	"bufio"
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"runtime"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/sys/unix"
	"gvisor.dev/gvisor/pkg/buffer"
	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/link/channel"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv4"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv6"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
	"gvisor.dev/gvisor/pkg/tcpip/transport/tcp"
	"gvisor.dev/gvisor/pkg/tcpip/transport/udp"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/control"
)

// The iOS extension's packet path, without a phone and without root.
//
// The darwin TUN inbound reads and writes its descriptor one packet at a
// time, each behind the 4-byte family header a utun uses. A Unix datagram
// socket pair does the same, so the tests give the inbound one end, as the
// extension gives it the utun's descriptor (Engine.Attach), and run a
// client network stack (gVisor's) on the other end, in place of the
// phone's apps. Every address the client dials is a documentation address;
// the door sends every connection to the test's web server.
//
// Built with the fortiva_nogpl tag the tests must run on the iOS core
// (wantIOSCore), whose patches they then check too: IPv6 is refused at
// once, and a closed tunnel closes its copy of the descriptor.
// tunfd_root_darwin_test.go does the same on a real utun, as root.

// The client's addresses: inside config.IOSAdapter's networks, as the
// extension would set them. farIPv4 is the other end of the IPv4 pair.
var (
	farIPv4    = netip.MustParsePrefix(config.IOSAdapter.Address[0]).Addr()
	clientIPv4 = farIPv4.Next()
	clientIPv6 = netip.MustParsePrefix(config.IOSAdapter.Address[1]).Addr().Next()
)

// tunPair returns the inbound's end and the client's end of a datagram
// socket pair, with room for many packets in each direction.
func tunPair(t *testing.T) (tun, client int) {
	t.Helper()
	fds, err := unix.Socketpair(unix.AF_UNIX, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	for _, fd := range fds {
		for _, opt := range []int{unix.SO_SNDBUF, unix.SO_RCVBUF} {
			if err := unix.SetsockoptInt(fd, unix.SOL_SOCKET, opt, 1<<20); err != nil {
				t.Fatal(err)
			}
		}
	}
	// The client's reads wake up every so often, so it can stop.
	tv := unix.NsecToTimeval((100 * time.Millisecond).Nanoseconds())
	if err := unix.SetsockoptTimeval(fds[1], unix.SOL_SOCKET, unix.SO_RCVTIMEO, &tv); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_ = unix.Close(fds[0])
		_ = unix.Close(fds[1])
	})
	return fds[0], fds[1]
}

// clientStack runs a network stack on fd that sends every packet into
// the tunnel, as an iPhone's apps do while the VPN is on.
func clientStack(t *testing.T, fd int) *stack.Stack {
	t.Helper()
	s := stack.New(stack.Options{
		NetworkProtocols:   []stack.NetworkProtocolFactory{ipv4.NewProtocol, ipv6.NewProtocol},
		TransportProtocols: []stack.TransportProtocolFactory{tcp.NewProtocol, udp.NewProtocol},
	})
	ep := channel.New(512, 1500, "")
	if err := s.CreateNIC(1, ep); err != nil {
		t.Fatal(err)
	}
	for _, a := range []tcpip.ProtocolAddress{
		{Protocol: ipv4.ProtocolNumber, AddressWithPrefix: tcpip.AddrFrom4(clientIPv4.As4()).WithPrefix()},
		{Protocol: ipv6.ProtocolNumber, AddressWithPrefix: tcpip.AddrFrom16(clientIPv6.As16()).WithPrefix()},
	} {
		if err := s.AddProtocolAddress(1, a, stack.AddressProperties{}); err != nil {
			t.Fatal(err)
		}
	}
	s.SetRouteTable([]tcpip.Route{
		{Destination: header.IPv4EmptySubnet, NIC: 1},
		{Destination: header.IPv6EmptySubnet, NIC: 1},
	})

	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{}, 2)
	// Out of the client: each packet behind the utun header.
	go func() {
		defer func() { done <- struct{}{} }()
		for {
			pkt := ep.ReadContext(ctx)
			if pkt == nil {
				return
			}
			family := byte(unix.AF_INET)
			if pkt.NetworkProtocolNumber == ipv6.ProtocolNumber {
				family = unix.AF_INET6
			}
			view := pkt.ToView()
			frame := append([]byte{0, 0, 0, family}, view.AsSlice()...)
			view.Release()
			pkt.DecRef()
			_, _ = unix.Write(fd, frame)
		}
	}()
	// Into the client: the header dropped.
	go func() {
		defer func() { done <- struct{}{} }()
		buf := make([]byte, 4096)
		for ctx.Err() == nil {
			n, err := unix.Read(fd, buf)
			if err != nil || n <= 4 {
				continue
			}
			data := append([]byte(nil), buf[4:n]...)
			proto := ipv4.ProtocolNumber
			if data[0]>>4 == 6 {
				proto = ipv6.ProtocolNumber
			}
			pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(data)})
			ep.InjectInbound(proto, pkt)
			pkt.DecRef()
		}
	}()
	t.Cleanup(func() {
		cancel()
		<-done
		<-done
		s.Close()
		s.Wait()
	})
	return s
}

// dial opens a TCP connection from the client to addr through the tunnel.
func dial(ctx context.Context, s *stack.Stack, addr netip.AddrPort) (net.Conn, error) {
	proto := ipv4.ProtocolNumber
	if addr.Addr().Is6() {
		proto = ipv6.ProtocolNumber
	}
	return gonet.DialContextTCP(ctx, s, tcpip.FullAddress{
		NIC:  1,
		Addr: tcpip.AddrFromSlice(addr.Addr().AsSlice()),
		Port: addr.Port(),
	}, proto)
}

// resolver is the resolver the tests' requests name. The routing data
// counts every documentation range as private, and private addresses go
// direct, so the one rule that sends a documentation address through the
// door is the resolver rule: port 53 of a resolver the request names.
const resolver = "203.0.113.53"

// fetch asks for the probe from the client through the tunnel, to the
// resolver's port 53, which the routing sends to the door and the door to
// the test's web server, and returns the status line.
func fetch(t *testing.T, s *stack.Stack) string {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	conn, err := dial(ctx, s, netip.MustParseAddrPort(resolver+":53"))
	if err != nil {
		t.Fatalf("dial through the tunnel: %v", err)
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(10 * time.Second))
	fmt.Fprintf(conn, "GET /generate_204 HTTP/1.1\r\nHost: probe.example.net\r\nConnection: close\r\n\r\n")
	line, err := bufio.NewReader(conn).ReadString('\n')
	if err != nil {
		t.Fatalf("read through the tunnel: %v", err)
	}
	return strings.TrimSpace(line)
}

// iosEngine is an engine as the iOS binding makes it, with the test's
// probe.
func iosEngine(url string) *Engine {
	e := testEngine(url)
	e.opts.Capture = true
	e.opts.Adapter = func() config.AdapterSpec { return config.IOSAdapter }
	return e
}

// sameFile reports whether descriptor fd is open on the same file as
// other. A closed fd is not, and neither is an fd whose number was given
// to something else since.
func sameFile(t *testing.T, fd, other int) bool {
	t.Helper()
	var a, b unix.Stat_t
	if err := unix.Fstat(fd, &a); err != nil {
		return false
	}
	if err := unix.Fstat(other, &b); err != nil {
		t.Fatal(err)
	}
	return a.Dev == b.Dev && a.Ino == b.Ino
}

func TestAttachCarriesThePacketPath(t *testing.T) {
	url, addr, hits := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	tun, client := tunPair(t)
	s := clientStack(t, client)

	e := iosEngine(url)
	if st, err := e.Prepare(config.Request{Link: link, DNS: []string{resolver}}); err != nil || st.State != Connecting {
		t.Fatalf("Prepare: %v %+v", err, st)
	}
	if st, err := e.Attach(tun); err != nil || st.State != Connected {
		t.Fatalf("Attach: %v %+v", err, st)
	}
	e.mu.Lock()
	iosCore, copied := e.closesCopy, e.tunCopy
	e.mu.Unlock()
	if wantIOSCore && !iosCore {
		t.Fatal("built with fortiva_nogpl, but the core is not the iOS one: it did not take the descriptor (run ios/core/stage.sh and pass -modfile)")
	}

	// A lookup goes through the door.
	verified := hits.Load()
	if got := fetch(t, s); !strings.Contains(got, "204") {
		t.Fatalf("through the tunnel: %q, want a 204", got)
	}
	if hits.Load() != verified+1 {
		t.Fatal("the request did not reach the web server through the door")
	}

	// IPv6 is refused at once, so an app tries IPv4 at once.
	if iosCore {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		start := time.Now()
		conn, err := dial(ctx, s, netip.MustParseAddrPort("[2001:db8::10]:443"))
		took := time.Since(start)
		if err == nil {
			conn.Close()
			t.Fatal("an IPv6 connection was accepted")
		}
		if took > time.Second {
			t.Fatalf("an IPv6 connection was refused after %v: %v", took, err)
		}
		// gonet reports a reset answer to its SYN as "connection was refused".
		if !strings.Contains(err.Error(), "refused") {
			t.Fatalf("an IPv6 connection: %v, want a refusal", err)
		}
	} else {
		t.Log("not the iOS core: the IPv6 refusal is not checked")
	}

	if st := e.Disconnect(); st.State != Disconnected {
		t.Fatalf("Disconnect: %s", st.State)
	}
	// The core closed its copy, and the extension's descriptor is still
	// open: closing it is NetworkExtension's business.
	if iosCore && sameFile(t, copied, tun) {
		t.Fatalf("descriptor %d, the core's copy, is still open after Disconnect", copied)
	}
	if _, err := unix.FcntlInt(uintptr(tun), unix.F_GETFD, 0); err != nil {
		t.Fatalf("the caller's descriptor was closed: %v", err)
	}
}

// iOS may start the next tunnel in the same process on the same utun.
// Each start must carry traffic, and no old read loop may take its
// packets. Only the iOS core ends the old loop, by closing its copy.
func TestAttachAgainOnTheSameDescriptor(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	tun, client := tunPair(t)
	s := clientStack(t, client)

	e := iosEngine(url)
	for round := 0; round < 5; round++ {
		if st, err := e.Prepare(config.Request{Link: link, DNS: []string{resolver}}); err != nil || st.State != Connecting {
			t.Fatalf("round %d, Prepare: %v %+v", round, err, st)
		}
		if _, err := e.Attach(tun); err != nil {
			t.Fatalf("round %d, Attach: %v", round, err)
		}
		e.mu.Lock()
		iosCore := e.closesCopy
		e.mu.Unlock()
		if !iosCore {
			e.Disconnect()
			if wantIOSCore {
				t.Fatal("built with fortiva_nogpl, but the core is not the iOS one")
			}
			t.Skip("not the iOS core: an old read loop would take the next tunnel's packets")
		}
		if got := fetch(t, s); !strings.Contains(got, "204") {
			t.Fatalf("round %d: %q, want a 204", round, got)
		}
		e.Disconnect()
		// What a finalizer would close, it closes now.
		runtime.GC()
		runtime.GC()
	}
}

// panicHost is a Host whose Up panics. It counts the Downs.
type panicHost struct{ downs int }

func (h *panicHost) Up([]string) error { panic("a bug in Host.Up") }
func (h *panicHost) Down() error {
	h.downs++
	return nil
}

// A panic in the Guard or in Host.Up, after the TUN inbound is in, closes
// what the start made: the doors' instance with the inbound, which on the
// iOS core closes the copy of the descriptor, what the Guard put up, and
// what Host.Up did. The tunnel is reported failed, and it must not still
// capture traffic then.
func TestAPanicAfterTheInboundClosesTheTunnel(t *testing.T) {
	url, addr, _ := web(t)
	link, closeDoor := door(t, addr)
	defer closeDoor()

	for _, where := range []string{"Guard", "Host.Up"} {
		t.Run(where, func(t *testing.T) {
			tun, _ := tunPair(t)
			var p *prepared
			testHookPrepared = func(got *prepared) { p = got }
			t.Cleanup(func() { testHookPrepared = nil })

			e := iosEngine(url)
			released := 0
			e.opts.Guard = func(config.AdapterSpec) (func(), error) {
				if where == "Guard" {
					panic("a bug in the Guard")
				}
				return func() { released++ }, nil
			}
			host := &panicHost{}
			if where == "Host.Up" {
				e.opts.Host = host
			}

			if st, err := e.Prepare(config.Request{Link: link, DNS: []string{resolver}}); err != nil || st.State != Connecting {
				t.Fatalf("Prepare: %v %+v", err, st)
			}
			downs := host.downs
			_, err := e.Attach(tun)
			if !isCode(err, control.CodeStartFailed) || !strings.Contains(err.Error(), "a bug in") {
				t.Fatalf("Attach: %v, want %s naming the bug", err, control.CodeStartFailed)
			}
			if st := e.Status(); st.State != Failed || st.Reason != ReasonAdapter {
				t.Fatalf("after the panic: %s %s, want failed %s", st.State, st.Reason, ReasonAdapter)
			}
			if e.running().inst != nil {
				t.Fatal("the engine keeps the tunnel")
			}
			if where == "Host.Up" {
				if released != 1 {
					t.Errorf("the Guard's release ran %d times, want once", released)
				}
				if host.downs == downs {
					t.Error("Host.Down did not run after Host.Up panicked")
				}
			}
			if wantIOSCore && !p.closesCopy {
				t.Fatal("built with fortiva_nogpl, but the core is not the iOS one")
			}
			if p.closesCopy && sameFile(t, p.tunCopy, tun) {
				t.Fatalf("descriptor %d, the core's copy, is still open: the inbound still runs", p.tunCopy)
			}
			if _, err := unix.FcntlInt(uintptr(tun), unix.F_GETFD, 0); err != nil {
				t.Fatalf("the caller's descriptor was closed: %v", err)
			}
		})
	}
}

// The rest of the packet path the extension depends on: lookups over UDP,
// QUIC refused, a name an app holds at an address in 10.10.34.0/24, and
// IPv6 refused fast enough for a dual-stack name to load at once.
//
// Two cases of the design's list cannot run here, because tests may name
// only documentation addresses and the routing data counts every
// documentation range as private, which goes direct: a lookup to a
// resolver the request does not name, which goes to the doors only
// because a public address does; and an address of the country picked for
// Request.DirectCountry going direct.
// The device tests cover them.

// udpEcho answers every datagram to addr, the web server's address, with
// the same bytes, so that a door that sends everything to the web server
// carries UDP back too. It counts the datagrams.
func udpEcho(t *testing.T, addr string) *atomic.Int32 {
	t.Helper()
	pc, err := net.ListenPacket("udp", addr)
	if err != nil {
		t.Skipf("no UDP port beside the web server: %v", err)
	}
	t.Cleanup(func() { pc.Close() })
	got := new(atomic.Int32)
	go func() {
		buf := make([]byte, 2048)
		for {
			n, from, err := pc.ReadFrom(buf)
			if err != nil {
				return
			}
			got.Add(1)
			_, _ = pc.WriteTo(buf[:n], from)
		}
	}()
	return got
}

// udpExchange sends one datagram from the client to addr through the
// tunnel and returns the answer, or "" when none comes within wait.
func udpExchange(t *testing.T, s *stack.Stack, addr netip.AddrPort, wait time.Duration) string {
	t.Helper()
	conn, err := gonet.DialUDP(s, nil, &tcpip.FullAddress{
		NIC:  1,
		Addr: tcpip.AddrFromSlice(addr.Addr().AsSlice()),
		Port: addr.Port(),
	}, ipv4.ProtocolNumber)
	if err != nil {
		t.Fatalf("a UDP socket in the client: %v", err)
	}
	defer conn.Close()
	if _, err := conn.Write([]byte("a lookup")); err != nil {
		t.Fatalf("send through the tunnel: %v", err)
	}
	_ = conn.SetReadDeadline(time.Now().Add(wait))
	buf := make([]byte, 64)
	n, err := conn.Read(buf)
	if err != nil {
		return ""
	}
	return string(buf[:n])
}

func TestTheRestOfThePacketPath(t *testing.T) {
	url, addr, hits := web(t)
	echoed := udpEcho(t, addr)
	link, closeDoor := door(t, addr)
	defer closeDoor()
	tun, client := tunPair(t)
	s := clientStack(t, client)

	e := iosEngine(url)
	if st, err := e.Prepare(config.Request{Link: link, DNS: []string{resolver}}); err != nil || st.State != Connecting {
		t.Fatalf("Prepare: %v %+v", err, st)
	}
	if st, err := e.Attach(tun); err != nil || st.State != Connected {
		t.Fatalf("Attach: %v %+v", err, st)
	}
	defer e.Disconnect()
	e.mu.Lock()
	iosCore := e.closesCopy
	e.mu.Unlock()
	if wantIOSCore && !iosCore {
		t.Fatal("built with fortiva_nogpl, but the core is not the iOS one")
	}

	t.Run("a lookup over UDP goes through the door", func(t *testing.T) {
		before := echoed.Load()
		if got := udpExchange(t, s, netip.MustParseAddrPort(resolver+":53"), 5*time.Second); got != "a lookup" {
			t.Fatalf("the answer through the tunnel: %q", got)
		}
		if echoed.Load() == before {
			t.Fatal("the datagram did not reach the door's far side")
		}
	})

	// The shared block outbound answers with its HTTP 403 text, as one
	// datagram for UDP, which a QUIC client discards as not QUIC. That
	// answer is how the test tells the rule from a direct send, which a
	// documentation address would leave unanswered.
	t.Run("QUIC is refused", func(t *testing.T) {
		before := echoed.Load()
		got := udpExchange(t, s, netip.MustParseAddrPort(resolver+":443"), 2*time.Second)
		if !strings.HasPrefix(got, "HTTP/1.1 403") {
			t.Fatalf("UDP 443: %q, want the block outbound's 403", got)
		}
		if echoed.Load() != before {
			t.Fatal("UDP 443 reached the door's far side")
		}
	})

	// An app that looked a name up before the tunnel came up can hold an
	// address in 10.10.34.0/24 for it. The core dials the name its TLS
	// hello carries instead, through the door (android/core/patches/
	// xray-sinkhole.patch). The door sends it to the web server, which
	// answers the TLS hello with plain HTTP.
	t.Run("an address in 10.10.34.x reaches its name through the door", func(t *testing.T) {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		conn, err := dial(ctx, s, netip.MustParseAddrPort("10.10.34.35:443"))
		if err != nil {
			t.Fatalf("dial through the tunnel: %v", err)
		}
		defer conn.Close()
		_ = conn.SetDeadline(time.Now().Add(10 * time.Second))
		err = tls.Client(conn, &tls.Config{ServerName: probeHost, InsecureSkipVerify: true}).Handshake()
		var header tls.RecordHeaderError
		if !errors.As(err, &header) || string(header.RecordHeader[:]) != "HTTP/" {
			t.Fatalf("the TLS hello did not reach the web server through the door: %v", err)
		}
	})

	// An app tries IPv6 first. The tunnel answers its SYN with a reset, so
	// it moves to IPv4 at once and the page loads. With a blackhole the
	// connection would open and then hang.
	t.Run("a dual-stack name loads at once", func(t *testing.T) {
		if !iosCore {
			t.Skip("not the iOS core: IPv6 is not refused with a reset")
		}
		start := time.Now()
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		conn, err := dial(ctx, s, netip.MustParseAddrPort("[2001:db8::53]:53"))
		refused := time.Since(start)
		if err == nil {
			conn.Close()
			t.Fatal("an IPv6 connection was accepted")
		}
		before := hits.Load()
		if got := fetch(t, s); !strings.Contains(got, "204") {
			t.Fatalf("over IPv4 after the refusal: %q", got)
		}
		if hits.Load() != before+1 {
			t.Fatal("the IPv4 request did not reach the web server through the door")
		}
		// Packets cross a socket pair in this process, so a reset takes
		// well under a millisecond, and about 130 ms under the race
		// detector. A blackhole would take seconds. On a real utun the
		// design asks for 100 ms (tunfd_root_darwin_test.go).
		if refused > 250*time.Millisecond {
			t.Fatalf("IPv6 was refused after %v, want under 250 ms", refused)
		}
		t.Logf("IPv6 refused in %v, the page loaded over IPv4 %v after the first SYN", refused, time.Since(start))
	})
}
