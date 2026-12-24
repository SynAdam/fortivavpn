package engine

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"sync"
	"syscall"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/transport/internet"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/link"
)

// Door checks bound to the phone's own network interface, for a process
// whose sockets would otherwise enter a VPN tunnel: the iOS app while
// Fortiva's tunnel is up (design PR 13). Android leaves its app out of
// its own tunnel, so its checks read the phone's network at all times.
// On iOS the app's sockets go into the tunnel like any other app's, and a
// check through a dead tunnel says nothing about the door. Bound to the
// Wi-Fi or cellular interface with IP_BOUND_IF, a socket uses that
// interface's routes alone, so the check goes around the tunnel.
//
// Names are the other half. The system's resolver sends every lookup into
// the tunnel while it is up, so a door named by a host would be looked up
// through the dead tunnel. While the checks are bound, a door's name is
// looked up with the resolver BindChecks was given (the iOS binding asks
// the interface's own DNS servers) and the check dials the address. A
// name the core dials by itself, such as the second host an xhttp door's
// extra names for its downloads, is looked up the same way by the
// engine's dialer (checkNameDialer). The app's control fetch uses the
// binding too (Reach).
//
// Only the iOS binding binds, and only in the app. The packet tunnel
// extension needs none of this: iOS never sends an extension's own
// sockets into its own tunnel. The desktop binds every socket of its
// service with its own Binder instead, and looks its checks' names up
// around its tunnel (around.go).
var checkBind struct {
	sync.RWMutex
	index   int
	resolve config.Resolver
}

// installCheckBind registers checkControl once per process.
var installCheckBind sync.Once

// InstallCheckBinding puts checkControl among the core's dialer hooks for
// the rest of the process. With no interface set it changes no socket.
//
// It may come before or after the engine's dialer (InstallNAT64,
// InstallDoorTrace): the core registers a hook either way, and its default
// dialer, which the engine's dialer wraps, runs every hook
// (registerDialerHook). The iOS binding calls it first in Init.
func InstallCheckBinding() {
	installCheckBind.Do(func() {
		_ = registerDialerHook(checkControl)
	})
}

// errCheckBindUnsupported is BindChecks on a platform whose sockets cannot
// be bound to an interface by its index.
var errCheckBindUnsupported = errors.New("door checks cannot be bound to an interface on this platform")

// BindChecks binds every socket the process's door checks open to the
// interface with this index, or stops binding them with 0. resolve looks
// a door's name up on that interface's network; nil leaves names to the
// system's resolver. Loopback addresses are never bound.
//
// It applies to checks that start after it returns. The process's other
// connections are bound too, which is why only a process that runs no
// tunnel of its own may call it.
func BindChecks(index int, resolve config.Resolver) error {
	if index < 0 {
		return errors.New("an interface index cannot be negative")
	}
	if index > 0 && !checkBindSupported {
		return errCheckBindUnsupported
	}
	if index == 0 {
		resolve = nil
	}
	setCheckBinding(index, resolve)
	return nil
}

func setCheckBinding(index int, resolve config.Resolver) {
	checkBind.Lock()
	checkBind.index, checkBind.resolve = index, resolve
	checkBind.Unlock()
}

// CheckInterface is the interface index the checks are bound to, 0 when
// they are not bound.
func CheckInterface() int {
	checkBind.RLock()
	defer checkBind.RUnlock()
	return checkBind.index
}

func checkBinding() (int, config.Resolver) {
	checkBind.RLock()
	defer checkBind.RUnlock()
	return checkBind.index, checkBind.resolve
}

// checkControl is the dialer hook: it binds a socket to the checks'
// interface while one is set. A socket to a loopback address is left
// alone, because bound to Wi-Fi it could not reach the phone itself.
func checkControl(network, address string, c syscall.RawConn) error {
	index := CheckInterface()
	if index == 0 {
		return nil
	}
	if host, _, err := net.SplitHostPort(address); err == nil {
		if ip, err := netip.ParseAddr(host); err == nil && ip.IsLoopback() {
			return nil
		}
	}
	var sockErr error
	if err := c.Control(func(fd uintptr) {
		sockErr = bindSocket(int(fd), network, index)
	}); err != nil {
		return err
	}
	return sockErr
}

// errNameNotFound is a door's name that the checks' resolver answered with
// no address. The error never names the host: a check's error goes to the
// app and from there into reports.
var errNameNotFound = errors.New("the door's name did not resolve on the phone's network")

// checkNameDialer is the core's system dialer with names looked up on the
// checks' interface while they are bound with a resolver: a connection to
// a name goes to the address that resolver gave (config.PickAddr), and a
// name it cannot answer fails the connection. Unbound, or with no
// resolver, every connection passes through as it came.
//
// A check dials its door at an address already (checkAddr, PingDoor), so
// this is for the names the core dials by itself, such as the second host
// of an xhttp door's downloads. Without it the core would look such a
// name up with the system's resolvers, which go through the tunnel while
// it is up. Only the iOS app binds its checks, and the only instances in
// that process are door checks. The desktop service runs its tunnel in
// the same process as its checks, so there such names are still looked
// up as the tunnel looks them up.
//
// The name stays the TLS server name: the core sets that before it dials.
type checkNameDialer struct {
	next internet.SystemDialer
}

func (d checkNameDialer) Dial(ctx context.Context, src xnet.Address, dest xnet.Destination, sockopt *internet.SocketConfig) (net.Conn, error) {
	if dest.Address != nil && dest.Address.Family().IsDomain() {
		if index, resolve := checkBinding(); index > 0 && resolve != nil {
			addrs, err := resolve(ctx, dest.Address.Domain())
			if err != nil {
				return nil, errNameNotFound
			}
			a, ok := config.PickAddr(addrs)
			if !ok {
				return nil, errNameNotFound
			}
			dest.Address = xnet.IPAddress(a.AsSlice())
		}
	}
	return d.next.Dial(ctx, src, dest, sockopt)
}

func (d checkNameDialer) DestIpAddress() net.IP { return d.next.DestIpAddress() }

// checkAddr is the address a door check dials for l: the zero address when
// it dials the link's own address or name, and when the check has a
// resolver of its own (Engine.checkResolver) and l names a host, the
// address that resolver gave.
func checkAddr(ctx context.Context, l *link.Link, resolve config.Resolver) (netip.Addr, error) {
	if resolve == nil || l.IsIP() {
		return netip.Addr{}, nil
	}
	addrs, err := resolve(ctx, l.Address)
	if err != nil {
		return netip.Addr{}, errNameNotFound
	}
	a, ok := config.PickAddr(addrs)
	if !ok {
		return netip.Addr{}, errNameNotFound
	}
	return a, nil
}
