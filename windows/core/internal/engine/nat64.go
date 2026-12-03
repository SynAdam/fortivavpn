package engine

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"sync"

	xnet "github.com/xtls/xray-core/common/net"
	xsession "github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/transport/internet"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/nat64"
)

// The network's NAT64 prefix, for the whole process. While it is set,
// every connection the core dials to a public IPv4 address goes to that
// address's NAT64 address instead: the doors, whether their link names an
// address or a name looked up before the tunnel started, the backend's
// door outbounds, the door checks, and the TCP connections and UDP packets
// of "direct" traffic. The plain TCP connection beside a door check does
// the same (tcpReach).
//
// Direct UDP needs one more step. The TUN inbound gives each UDP packet
// its own destination, and the freedom outbound sends it there with
// WriteTo, which does not go through the system dialer. So the socket of
// a direct UDP flow dialled while a prefix is set is wrapped
// (nat64PacketConn), and the wrapper translates each packet's address.
//
// Only the iOS binding sets it, and only while the phone's network has no
// IPv4 (an IPv6-only network with NAT64, as App Review tests on). Names
// need no help: the network's DNS64 resolver answers them with
// synthesized addresses.
var nat64State struct {
	sync.RWMutex
	prefix netip.Prefix
}

// InstallNAT64 puts the engine's system dialer in front of the core's for
// the rest of the process (installDialer), which holds nat64Dialer. With
// no prefix set, it passes every connection through unchanged.
//
// It must run before any instance starts or any door is checked: the core
// reads its system dialer on every dial without a lock, so replacing it
// while a dial runs is a data race on a two-word interface value, which
// can crash the process. The iOS binding calls it in Init, and doorsweep
// before its first door. The desktop service installs the same dialer for
// its timed door checks (InstallDoorTrace) and never sets a prefix.
func InstallNAT64() {
	installDialer()
}

// SetNAT64 sets the network's NAT64 prefix, or turns the translation off
// with the zero prefix. A prefix that cannot hold an IPv4 address (RFC
// 6052) is refused and changes nothing, and so is any prefix before
// InstallNAT64 has run. It changes only the prefix, under its lock, so it
// is safe while the tunnel and door checks dial.
func SetNAT64(prefix netip.Prefix) error {
	if prefix.IsValid() {
		if err := nat64.Valid(prefix); err != nil {
			return err
		}
		if !dialerInstalled.Load() {
			return errors.New("the NAT64 dialer is not installed: call InstallNAT64 before anything dials")
		}
		prefix = prefix.Masked()
	}
	setNAT64Prefix(prefix)
	return nil
}

// setNAT64Prefix sets the prefix without checking it.
func setNAT64Prefix(prefix netip.Prefix) {
	nat64State.Lock()
	nat64State.prefix = prefix
	nat64State.Unlock()
}

// NAT64Prefix returns the prefix set with SetNAT64, or the zero prefix.
func NAT64Prefix() netip.Prefix {
	nat64State.RLock()
	defer nat64State.RUnlock()
	return nat64State.prefix
}

// nat64Addr is the address a connection to a should go to: its NAT64
// address while a prefix is set and a is a public IPv4 address, and a
// itself otherwise.
func nat64Addr(a netip.Addr) netip.Addr {
	prefix := NAT64Prefix()
	if !prefix.IsValid() || !nat64.Translates(a) {
		return a
	}
	out, err := nat64.Synthesize(prefix, a)
	if err != nil {
		return a
	}
	return out
}

// nat64Dialer is the core's system dialer with nat64Addr applied to the
// destination. It wraps the core's default dialer, so the dialer hooks
// (internet.RegisterDialerController) still apply.
type nat64Dialer struct {
	next internet.SystemDialer
}

func (d nat64Dialer) Dial(ctx context.Context, src xnet.Address, dest xnet.Destination, sockopt *internet.SocketConfig) (net.Conn, error) {
	if dest.Address != nil && dest.Address.Family().IsIPv4() {
		if a, ok := netip.AddrFromSlice(dest.Address.IP()); ok {
			if mapped := nat64Addr(a.Unmap()); mapped.Is6() {
				dest.Address = xnet.IPAddress(mapped.AsSlice())
			}
		}
	}
	conn, err := d.next.Dial(ctx, src, dest, sockopt)
	if err == nil && dest.Network == xnet.Network_UDP && NAT64Prefix().IsValid() && dialedByFreedom(ctx) {
		// The core's default dialer gives a UDP socket in this type, and
		// freedom looks for it by type, so only the socket inside changes.
		if w, ok := conn.(*internet.PacketConnWrapper); ok {
			w.PacketConn = &nat64PacketConn{PacketConn: w.PacketConn}
		}
	}
	return conn, err
}

func (d nat64Dialer) DestIpAddress() net.IP { return d.next.DestIpAddress() }

// dialedByFreedom reports whether the freedom outbound is dialling: direct
// traffic, or a backend helper outbound. A door's own UDP transport keeps
// its socket as the core made it.
func dialedByFreedom(ctx context.Context) bool {
	obs := xsession.OutboundsFromContext(ctx)
	return len(obs) > 0 && obs[len(obs)-1].Name == "freedom"
}

// nat64Remembered bounds how many NAT64 addresses one direct UDP socket
// keeps for its answers. A full list is emptied, and each address goes
// back in with the next packet sent to it.
const nat64Remembered = 256

// nat64PacketConn is the socket of a direct UDP flow dialled while a NAT64
// prefix is set. A packet to a public IPv4 address goes to that address's
// NAT64 address, as the dial did. An answer from a NAT64 address this
// socket sent to comes back from the IPv4 address it stands for, which is
// where the application sent its packet; the TUN inbound writes it back to
// the application from that address. While no prefix is set, packets pass
// as they are.
type nat64PacketConn struct {
	net.PacketConn

	mu sync.Mutex
	// sent maps each NAT64 address this socket sent to to its IPv4 address.
	sent map[netip.Addr]netip.Addr
}

func (c *nat64PacketConn) WriteTo(p []byte, addr net.Addr) (int, error) {
	if u, ok := addr.(*net.UDPAddr); ok {
		if a, ok := netip.AddrFromSlice(u.IP); ok {
			a = a.Unmap()
			if mapped := nat64Addr(a); mapped != a {
				c.remember(mapped, a)
				addr = &net.UDPAddr{IP: mapped.AsSlice(), Port: u.Port}
			}
		}
	}
	return c.PacketConn.WriteTo(p, addr)
}

func (c *nat64PacketConn) ReadFrom(p []byte) (int, net.Addr, error) {
	n, addr, err := c.PacketConn.ReadFrom(p)
	if u, ok := addr.(*net.UDPAddr); ok {
		if a, ok := netip.AddrFromSlice(u.IP); ok {
			c.mu.Lock()
			v4, sent := c.sent[a]
			c.mu.Unlock()
			if sent {
				addr = &net.UDPAddr{IP: v4.AsSlice(), Port: u.Port}
			}
		}
	}
	return n, addr, err
}

func (c *nat64PacketConn) remember(mapped, v4 netip.Addr) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if _, ok := c.sent[mapped]; ok {
		return
	}
	if c.sent == nil || len(c.sent) >= nat64Remembered {
		c.sent = make(map[netip.Addr]netip.Addr)
	}
	c.sent[mapped] = v4
}

// ResetProcess puts back what the engine keeps for the whole process
// rather than in an Engine: a tunnel descriptor left in the environment,
// the NAT64 prefix and the door checks' interface. iOS may start the
// packet tunnel extension's next tunnel in the same process, and the iOS
// binding calls it before it makes a new engine. Closing the old engine
// closes its instances, and with them their door groups (proxy/autoselect
// keeps every live group in a list).
func ResetProcess() {
	clearTunFd()
	setNAT64Prefix(netip.Prefix{})
	setCheckBinding(0, nil)
}
