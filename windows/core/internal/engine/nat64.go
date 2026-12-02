package engine

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/transport/internet"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/nat64"
)

// The network's NAT64 prefix, for the whole process. While it is set,
// every connection the core dials to a public IPv4 address goes to that
// address's NAT64 address instead: the doors, whether their link names an
// address or a name looked up before the tunnel started, the backend's
// door outbounds, the door checks, and the TCP connections and the first
// UDP dial of "direct" traffic. The plain TCP connection beside a door
// check does the same (tcpReach).
//
// Direct UDP is not covered: the TUN inbound gives each UDP packet its
// destination, and the freedom outbound sends it there with WriteTo,
// which does not go through the system dialer. On a network without IPv4,
// direct UDP to a public IPv4 address (the geoip:ir and domain:ir rules)
// therefore fails. Lookups and UDP through the doors are not direct, and
// UDP 443 is refused anyway (windows/core/README.md, "Not done yet").
//
// Only the iOS binding sets it, and only while the phone's network has no
// IPv4 (an IPv6-only network with NAT64, as App Review tests on). Names
// need no help: the network's DNS64 resolver answers them with
// synthesized addresses.
var nat64State struct {
	sync.RWMutex
	prefix netip.Prefix
}

// installNAT64 puts nat64Dialer in front of the core's system dialer
// once, and nat64Installed says that it has. The core keeps one system
// dialer for the process; instances do not replace it when they start
// (internet.InitSystemDialer sets other tables).
var (
	installNAT64   sync.Once
	nat64Installed atomic.Bool
)

// InstallNAT64 puts nat64Dialer in front of the core's system dialer for
// the rest of the process. With no prefix set, it passes every connection
// through unchanged.
//
// It must run before any instance starts or any door is checked: the core
// reads its system dialer on every dial without a lock, so replacing it
// while a dial runs is a data race on a two-word interface value, which
// can crash the process. The iOS binding calls it in Init, and doorsweep
// before its first door. The desktop never calls it: its binders register
// a dialer hook, which the core reports as unsupported once another system
// dialer is in place, although the hook still runs.
func InstallNAT64() {
	installNAT64.Do(func() {
		internet.UseAlternativeSystemDialer(nat64Dialer{next: &internet.DefaultSystemDialer{}})
		nat64Installed.Store(true)
	})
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
		if !nat64Installed.Load() {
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
	return d.next.Dial(ctx, src, dest, sockopt)
}

func (d nat64Dialer) DestIpAddress() net.IP { return d.next.DestIpAddress() }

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
