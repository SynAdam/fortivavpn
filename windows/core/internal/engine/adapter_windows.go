//go:build windows

package engine

import (
	"fmt"
	"net/netip"

	"golang.org/x/sys/windows"
	"golang.zx2c4.com/wireguard/windows/tunnel/winipcfg"
)

// adapterFaultOf reads why the TUN inbound did not start on Windows (see
// adapterFault). On 2.3.0 to 2.6.0, Windows refused the adapter with "Element
// not found" from its IPv6 routes on PCs that never connected, and with
// "Cannot create a file when that file already exists" or "The system
// cannot find the file specified" on PCs that connected on a later try.
func adapterFaultOf(err error) adapterFault {
	switch {
	case win32Is(err, windows.ERROR_DISK_FULL), win32Is(err, windows.ERROR_HANDLE_DISK_FULL):
		return adapterFinal
	case win32Is(err, windows.ERROR_NOT_FOUND) && !ipv6DefaultRoute():
		return adapterNoIPv6
	}
	return adapterBusy
}

// ipv6DefaultRoute reports whether any network has an IPv6 default route.
// Where one has, IPv6 left out of the tunnel could leave by it, so the
// tunnel does not go up on IPv4 alone. A table that cannot be read has no
// route to leave by.
func ipv6DefaultRoute() bool {
	routes, err := winipcfg.GetIPForwardTable2(windows.AF_INET6)
	if err != nil {
		return false
	}
	for i := range routes {
		if routes[i].DestinationPrefix.PrefixLength == 0 {
			return true
		}
	}
	return false
}

// setAdapterDNS gives the adapter named name the IPv4 resolvers servers,
// as the core does for a start with IPv6 (proxy/tun/tun_windows.go).
func setAdapterDNS(name string, servers []string) error {
	luid, err := adapterLUID(name)
	if err != nil {
		return err
	}
	addrs := make([]netip.Addr, 0, len(servers))
	for _, s := range servers {
		a, err := netip.ParseAddr(s)
		if err != nil {
			return fmt.Errorf("resolver %q: %w", s, err)
		}
		addrs = append(addrs, a)
	}
	return luid.SetDNS(windows.AF_INET, addrs, nil)
}
