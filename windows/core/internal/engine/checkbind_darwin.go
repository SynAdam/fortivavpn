//go:build ios || darwin

package engine

import (
	"net"
	"net/netip"
	"syscall"
	"time"

	"golang.org/x/sys/unix"
)

// checkBindSupported: iOS and macOS bind a socket to an interface by its
// index (IP_BOUND_IF, IPV6_BOUND_IF).
const checkBindSupported = true

// bindSocket binds one socket to the interface with this index. An IPv6
// socket can carry IPv4 too (a socket of "tcp" or "udp" with no address),
// so it gets both options, and only the IPv6 one may fail it.
func bindSocket(fd int, network string, index int) error {
	switch network {
	case "tcp4", "udp4":
		return unix.SetsockoptInt(fd, unix.IPPROTO_IP, unix.IP_BOUND_IF, index)
	case "tcp6", "udp6":
		_ = unix.SetsockoptInt(fd, unix.IPPROTO_IP, unix.IP_BOUND_IF, index)
		return unix.SetsockoptInt(fd, unix.IPPROTO_IPV6, unix.IPV6_BOUND_IF, index)
	}
	return nil
}

// boundProbes are where BoundLeavesOn points its sockets: documentation
// addresses (RFC 5737, RFC 3849). A UDP socket that is connected sends
// nothing, so nothing goes to them.
var boundProbes = []struct{ network, address string }{
	{"udp4", "192.0.2.1:9"},
	{"udp6", "[2001:db8::1]:9"},
}

// BoundLeavesOn reports whether a socket bound to the interface with this
// index takes that interface's way out: connected to a documentation
// address, the address the kernel gives it is one of the interface's
// own. Unbound, while a VPN tunnel holds the default route, it would be
// the tunnel's address. Either family will do, because a network can lack
// one. It sends no packet.
//
// This is what the iOS app checks before it counts its door checks as
// reading the phone's network while its tunnel is up: a check that went
// through the tunnel would call every door open.
func BoundLeavesOn(index int) bool {
	if index <= 0 {
		return false
	}
	iface, err := net.InterfaceByIndex(index)
	if err != nil {
		return false
	}
	addrs, err := iface.Addrs()
	if err != nil {
		return false
	}
	own := map[netip.Addr]bool{}
	for _, a := range addrs {
		if p, err := netip.ParsePrefix(a.String()); err == nil {
			own[p.Addr().Unmap()] = true
		}
	}
	for _, probe := range boundProbes {
		d := net.Dialer{
			Timeout: time.Second,
			Control: func(network, _ string, c syscall.RawConn) error {
				var sockErr error
				if err := c.Control(func(fd uintptr) { sockErr = bindSocket(int(fd), network, index) }); err != nil {
					return err
				}
				return sockErr
			},
		}
		conn, err := d.Dial(probe.network, probe.address)
		if err != nil {
			continue
		}
		local, ok := conn.LocalAddr().(*net.UDPAddr)
		_ = conn.Close()
		if !ok {
			continue
		}
		if a, ok := netip.AddrFromSlice(local.IP); ok && own[a.Unmap()] {
			return true
		}
	}
	return false
}
