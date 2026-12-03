package engine

import (
	"context"
	"net"
	"net/netip"
	"sync"
	"weak"

	xnet "github.com/xtls/xray-core/common/net"
	xsession "github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/transport/internet"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// The TCP connections the core opens, for a network change.
//
// A TCP connection stays on the network it was opened on: its socket's
// local address belongs to that network. After a move between Wi-Fi and
// mobile data, or between a computer's networks, it waits there until it
// times out. NetworkChanged closes each one whose network a new connection
// to the same address would not use now (leftBehind), so the application
// behind it connects again on the new network.
//
// The engine's dialer (installDialer) notes each TCP socket it opens, and
// hands the socket on unchanged. The list holds weak pointers, so a
// socket the core drops is still collected, and it forgets closed sockets
// as it grows. UDP sockets are not listed: the core opens them without a
// local address. On iOS the system picks the way out for each packet; on
// the desktop a UDP socket keeps the interface the binder gave it until
// its flow ends.
var openTCP struct {
	sync.Mutex
	// conns maps each socket to whether direct traffic opened it.
	conns map[weak.Pointer[net.TCPConn]]bool
	// pruneAt is the size at which the list next forgets closed sockets.
	pruneAt int
}

// openTCPPruneMin is the smallest pruneAt.
const openTCPPruneMin = 256

// openTCPDialer notes each TCP socket the core's default dialer opens.
type openTCPDialer struct {
	next internet.SystemDialer
}

func (d openTCPDialer) Dial(ctx context.Context, src xnet.Address, dest xnet.Destination, sockopt *internet.SocketConfig) (net.Conn, error) {
	conn, err := d.next.Dial(ctx, src, dest, sockopt)
	if err == nil && dest.Network == xnet.Network_TCP {
		if c, ok := conn.(*net.TCPConn); ok {
			noteTCP(c, dialedDirect(ctx))
		}
	}
	return conn, err
}

func (d openTCPDialer) DestIpAddress() net.IP { return d.next.DestIpAddress() }

// dialedDirect reports whether direct traffic opens the socket: the
// connection was routed to the "direct" outbound. A door's socket, and a
// backend helper's on the way to a door, start at the door's outbound.
func dialedDirect(ctx context.Context) bool {
	obs := xsession.OutboundsFromContext(ctx)
	return len(obs) > 0 && obs[0].Tag == config.DirectTag
}

func noteTCP(c *net.TCPConn, direct bool) {
	openTCP.Lock()
	defer openTCP.Unlock()
	if openTCP.conns == nil {
		openTCP.conns = make(map[weak.Pointer[net.TCPConn]]bool)
	}
	if len(openTCP.conns) >= openTCP.pruneAt {
		for p := range openTCP.conns {
			if c := p.Value(); c == nil || tcpClosed(c) {
				delete(openTCP.conns, p)
			}
		}
		openTCP.pruneAt = max(openTCPPruneMin, 2*len(openTCP.conns))
	}
	openTCP.conns[weak.Make(c)] = direct
}

// tcpClosed reports whether c has been closed.
func tcpClosed(c *net.TCPConn) bool {
	rc, err := c.SyscallConn()
	if err != nil {
		return true
	}
	return rc.Control(func(uintptr) {}) != nil
}

// openTCPConns returns the sockets still open, only the ones direct
// traffic opened when onlyDirect is set.
func openTCPConns(onlyDirect bool) []*net.TCPConn {
	openTCP.Lock()
	defer openTCP.Unlock()
	var out []*net.TCPConn
	for p, direct := range openTCP.conns {
		c := p.Value()
		if c == nil || tcpClosed(c) {
			delete(openTCP.conns, p)
			continue
		}
		if direct || !onlyDirect {
			out = append(out, c)
		}
	}
	return out
}

// sourceNow is the local address the system gives a new socket to remote
// now, with the binder's hook when there is one, as the core's own sockets
// get it. A connected UDP socket sends nothing. Tests replace it.
var sourceNow = func(b Binder, remote netip.AddrPort) (netip.Addr, error) {
	d := net.Dialer{}
	if b != nil {
		d.Control = b.Control
	}
	conn, err := d.Dial("udp", remote.String())
	if err != nil {
		return netip.Addr{}, err
	}
	defer conn.Close()
	return conn.LocalAddr().(*net.UDPAddr).AddrPort().Addr().Unmap().WithZone(""), nil
}

// interfaceOf maps each address of this machine's interfaces to the
// interface's index. Tests replace it.
var interfaceOf = func() map[netip.Addr]int {
	out := make(map[netip.Addr]int)
	ifaces, err := net.Interfaces()
	if err != nil {
		return out
	}
	for _, iface := range ifaces {
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, a := range addrs {
			if p, err := netip.ParsePrefix(a.String()); err == nil {
				out[p.Addr().Unmap().WithZone("")] = iface.Index
			}
		}
	}
	return out
}

// leftBehind reports whether a socket with the local address local is on a
// network the system no longer sends to its remote address: local is on
// no interface now, or a new socket to the same address (now, nowErr)
// would leave by another interface, or by none. Only the interface counts,
// so a new temporary IPv6 address on the same network moves nothing.
func leftBehind(local, now netip.Addr, nowErr error, iface map[netip.Addr]int) bool {
	was, ok := iface[local]
	if !ok {
		return true
	}
	if nowErr != nil {
		return true
	}
	is, ok := iface[now]
	return !ok || is != was
}

// closeLeftBehind closes the open TCP sockets that leftBehind finds on the
// previous network, only the ones direct traffic opened when onlyDirect is
// set, and returns how many it closed.
func closeLeftBehind(b Binder, onlyDirect bool) int {
	conns := openTCPConns(onlyDirect)
	if len(conns) == 0 {
		return 0
	}
	iface := interfaceOf()
	type route struct {
		addr netip.Addr
		err  error
	}
	routes := make(map[netip.AddrPort]route)
	closed := 0
	for _, c := range conns {
		local, ok1 := c.LocalAddr().(*net.TCPAddr)
		remote, ok2 := c.RemoteAddr().(*net.TCPAddr)
		if !ok1 || !ok2 {
			continue
		}
		to := netip.AddrPortFrom(remote.AddrPort().Addr().Unmap().WithZone(""), remote.AddrPort().Port())
		r, seen := routes[to]
		if !seen {
			r.addr, r.err = sourceNow(b, to)
			routes[to] = r
		}
		if leftBehind(local.AddrPort().Addr().Unmap().WithZone(""), r.addr, r.err, iface) {
			_ = c.Close()
			closed++
		}
	}
	return closed
}
