package engine

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"strconv"
	"syscall"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/config"
)

// Lookups around the desktop's tunnel, for the app's door checks and its
// control fetch (Reach) while the tunnel is up. The service binds every
// socket of its own to the physical network (Binder), so those connections
// already leave around the tunnel. A name is the other half. The system's
// resolver sends every lookup into the tunnel while it is up: on Windows
// the DNS Client service asks for the service, and the filters let port 53
// out only through the tunnel; on macOS MacHost points every network
// service at the tunnel's resolvers. A tunnel that carries nothing then
// fails every lookup, and a door named by a host reads as closed.
//
// So while the binder binds, a check looks a name up with Go's own
// resolver, its sockets bound as the binder binds them, asking the
// resolvers the physical network gave (networkResolvers). Other programs'
// lookups still go only through the tunnel: on Windows the filters let the
// service's own sockets out and no one else's.

// networkResolvers is a Binder that can name the resolvers of the network
// it binds to.
type networkResolvers interface {
	// Resolvers are the DNS servers the physical network gave, in the
	// order to ask them (resolverOrder), while the binder binds: none
	// while it does not, or when they cannot be read.
	Resolvers() []netip.AddrPort
}

// errNoResolvers is a lookup around the tunnel with no resolver to ask.
var errNoResolvers = errors.New("no resolver of the physical network to ask")

// dnsPort is where a lookup around the tunnel asks its resolvers.
const dnsPort = 53

// lookupAround looks host up with Go's own resolver, every socket of it
// bound by control, asking all of servers at once, and answers with the
// first that gave an address. Go's resolver asks the servers it reads
// from the system; each of its dials goes to the server of its own lookup
// instead. The error never names the host.
func lookupAround(ctx context.Context, host string, servers []netip.AddrPort, control func(network, address string, c syscall.RawConn) error) ([]netip.Addr, error) {
	if len(servers) == 0 {
		return nil, errNoResolvers
	}
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	found := make(chan []netip.Addr, len(servers))
	for _, server := range servers {
		go func() {
			r := &net.Resolver{
				PreferGo: true,
				Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
					d := net.Dialer{Control: control}
					return d.DialContext(ctx, network, server.String())
				},
			}
			addrs, err := r.LookupNetIP(ctx, "ip", host)
			if err != nil {
				addrs = nil
			}
			found <- addrs
		}()
	}
	for range servers {
		if addrs := <-found; len(addrs) > 0 {
			return addrs, nil
		}
	}
	return nil, errSiteNotFound
}

// resolverOrder is the resolvers a lookup around the tunnel asks, on port
// 53, IPv4 first. IPv6 ones are kept only when the network has IPv6
// (ipv6): a bound IPv6 socket on a network without it goes nowhere. A
// link-local one gets zone, the IPv6 interface, when it has none, as its
// address alone reaches no one. fec0::/10 is what Windows makes up when
// it has no IPv6 resolver, never a real one. A resolver on the computer
// itself is left out: what it asks in turn goes where the tunnel sends
// it.
func resolverOrder(addrs []netip.Addr, ipv6 bool, zone string) []netip.AddrPort {
	siteLocal := netip.MustParsePrefix("fec0::/10")
	var v4, v6 []netip.AddrPort
	for _, a := range addrs {
		a = a.Unmap()
		switch {
		case !a.IsValid() || a.IsUnspecified() || a.IsLoopback():
		case a.Is4():
			v4 = append(v4, netip.AddrPortFrom(a, dnsPort))
		case !ipv6 || siteLocal.Contains(a.WithZone("")):
		case a.IsLinkLocalUnicast():
			if a.Zone() == "" && zone != "" {
				a = a.WithZone(zone)
			}
			if a.Zone() != "" {
				v6 = append(v6, netip.AddrPortFrom(a, dnsPort))
			}
		default:
			v6 = append(v6, netip.AddrPortFrom(a, dnsPort))
		}
	}
	return append(v4, v6...)
}

// checkResolver is how a door check or the control fetch looks a name up
// when it must not go where the tunnel's lookups go: with the resolver
// the checks were bound with (BindChecks, the iOS app), or around the
// desktop's tunnel while its binder binds (lookupAround). ok is false
// when neither applies, and the name is looked up as before.
func (e *Engine) checkResolver() (resolve config.Resolver, ok bool) {
	if index, bound := checkBinding(); index > 0 && bound != nil {
		return bound, true
	}
	b, ok := e.opts.Binder.(networkResolvers)
	if !ok {
		return nil, false
	}
	servers := b.Resolvers()
	if len(servers) == 0 {
		return nil, false
	}
	control := e.opts.Binder.Control
	return func(ctx context.Context, host string) ([]netip.Addr, error) {
		return lookupAround(ctx, host, servers, control)
	}, true
}

// zoneOf is an interface index as an IPv6 zone.
func zoneOf(index int) string {
	if index <= 0 {
		return ""
	}
	return strconv.Itoa(index)
}
