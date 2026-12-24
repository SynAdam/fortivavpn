package engine

import (
	"fmt"
	"net/netip"
	"regexp"
	"strings"
)

// What the macOS build reads from networksetup, and the utun it takes. It
// has no build tag, so its tests run wherever the module's tests do.

// portKind names a hardware port's medium the way the app's diagnostics
// do. An iPhone over USB or Bluetooth is a phone's mobile data.
func portKind(port string) string {
	p := strings.ToLower(port)
	switch {
	case p == "wi-fi" || p == "airport":
		return "wifi"
	case strings.Contains(p, "iphone") || strings.Contains(p, "ipad") ||
		strings.Contains(p, "bluetooth pan") || strings.Contains(p, "modem"):
		return "mobile"
	case strings.Contains(p, "thunderbolt bridge") || strings.HasPrefix(p, "thunderbolt "):
		return "other"
	case strings.Contains(p, "ethernet") || strings.Contains(p, "lan"):
		return "ethernet"
	default:
		return "other"
	}
}

// parseHardwarePorts reads "networksetup -listallhardwareports": a
// "Hardware Port:" line, then its "Device:" line, for each port. The result
// maps a device ("en0") to its kind.
func parseHardwarePorts(out string) map[string]string {
	ports := map[string]string{}
	port := ""
	for _, line := range strings.Split(out, "\n") {
		line = strings.TrimSpace(line)
		if v, ok := strings.CutPrefix(line, "Hardware Port:"); ok {
			port = strings.TrimSpace(v)
			continue
		}
		if v, ok := strings.CutPrefix(line, "Device:"); ok && port != "" {
			if dev := strings.TrimSpace(v); dev != "" {
				ports[dev] = portKind(port)
			}
			port = ""
		}
	}
	return ports
}

// macService is one network service, as the Network settings list it.
type macService struct {
	Name    string
	Device  string
	Enabled bool
}

var (
	serviceLine = regexp.MustCompile(`^\((\d+|\*)\)\s+(.+)$`)
	portLine    = regexp.MustCompile(`^\(Hardware Port: (.*), Device: (.*)\)$`)
)

// parseServiceOrder reads "networksetup -listnetworkserviceorder": "(1)
// Name", or "(*) Name" for a disabled service, then its "(Hardware Port: …,
// Device: …)" line. Another VPN's service has no device.
func parseServiceOrder(out string) []macService {
	var services []macService
	for _, line := range strings.Split(out, "\n") {
		line = strings.TrimSpace(line)
		if m := serviceLine.FindStringSubmatch(line); m != nil {
			services = append(services, macService{Name: m[2], Enabled: m[1] != "*"})
			continue
		}
		if m := portLine.FindStringSubmatch(line); m != nil && len(services) > 0 {
			services[len(services)-1].Device = strings.TrimSpace(m[2])
		}
	}
	return services
}

// parseDNSServers reads "networksetup -getdnsservers": an address a line,
// or a sentence when the service uses its network's own resolvers, which
// is no address.
func parseDNSServers(out string) []string {
	var servers []string
	for _, line := range strings.Split(out, "\n") {
		line = strings.TrimSpace(line)
		if _, err := netip.ParseAddr(line); err == nil {
			servers = append(servers, line)
		}
	}
	return servers
}

// firstUtun is the lowest utun number the tunnel takes. macOS and other
// VPNs take the low ones (iCloud Private Relay, Back to My Mac, Tailscale
// and the like start at utun0), and the core refuses a name that is taken.
const firstUtun = 10

// freeUtun is the first utun name from firstUtun on that is not taken.
func freeUtun(taken map[string]bool) string {
	for n := firstUtun; ; n++ {
		if name := fmt.Sprintf("utun%d", n); !taken[name] {
			return name
		}
	}
}

// scutilValue reads one "key : value" line of a dictionary scutil shows
// ("show State:/Network/Global/IPv4"), "" when it has none.
func scutilValue(out, key string) string {
	for _, line := range strings.Split(out, "\n") {
		k, v, ok := strings.Cut(strings.TrimSpace(line), " : ")
		if ok && k == key {
			return strings.TrimSpace(v)
		}
	}
	return ""
}

// scutilAddrs reads the addresses in the array key of a dictionary scutil
// shows: a "key : <array> {" line, a "0 : address" line for each, then
// "}".
func scutilAddrs(out, key string) []netip.Addr {
	var addrs []netip.Addr
	in := false
	for _, line := range strings.Split(out, "\n") {
		line = strings.TrimSpace(line)
		switch {
		case !in:
			in = line == key+" : <array> {"
		case line == "}":
			return addrs
		default:
			if _, v, ok := strings.Cut(line, " : "); ok {
				if a, err := netip.ParseAddr(strings.TrimSpace(v)); err == nil {
					addrs = append(addrs, a)
				}
			}
		}
	}
	return addrs
}

// serviceID is what a network service's id looks like in the system's
// dynamic store, a UUID.
var serviceID = regexp.MustCompile(`^[0-9A-Za-z-]+$`)

// macNetworkResolvers are the resolvers the network itself gave device:
// those the system keeps for the primary network service
// (State:/Network/Service/<id>/DNS), which DHCP and the router's
// advertisements fill. What a person, or MacHost, sets on the service goes
// in its Setup key and leaves these as they are. show prints one key of
// the system's dynamic store. None when device is not the primary
// service's, as while another VPN is the primary network.
func macNetworkResolvers(show func(key string) string, device string) []netip.Addr {
	global := show("State:/Network/Global/IPv4")
	id := scutilValue(global, "PrimaryService")
	if device == "" || scutilValue(global, "PrimaryInterface") != device || !serviceID.MatchString(id) {
		return nil
	}
	return scutilAddrs(show("State:/Network/Service/"+id+"/DNS"), "ServerAddresses")
}
