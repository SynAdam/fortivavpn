// Package config builds the Xray configuration the desktop, router and iOS
// tunnels run.
//
// A configuration holds the doors (one door, or an autoselect group that
// moves to a working door), the routing rules (routing), the sniffing and
// the TUN inbound. The parity test (parity_test.go, testdata/README.md)
// builds it for a fixed set of inputs and compares the output with the
// Android app's output for the same inputs. testdata/parity_gaps.json lists
// every difference between the two outputs with its reason, and the test
// fails on a difference that is not listed. The differences that matter
// most:
//
//   - Android's SOCKS inbound and tun2socks are replaced by the core's own
//     TUN inbound. No local proxy port is opened, so no other program on the
//     PC can find or use the tunnel through one.
//   - IPv6 is captured and refused. Android routes only IPv4 into its tunnel
//     and the system blocks IPv6 for tunnelled apps; Windows does neither, so
//     a PC with native IPv6 would send it around the tunnel.
//   - Nothing depends on the two tables the core keeps for the whole
//     process: the resolver dialers use for a host name, and the outbounds a
//     dialerProxy is looked up in. Each instance overwrites both when it
//     starts, and here the tunnel and the door checks share one process. So a
//     door's host name is looked up before the tunnel starts and its address
//     written into the door, where Android keeps the name and a hosts entry;
//     a door's TLS hello is split in its own stream with a finalmask
//     fragment mask, where Android chains a splitter outbound, for a link's
//     split and for a backend outbound's splitter alike (doors.go); and
//     "direct" dials the address it is given, which with route-only sniffing
//     is always an address. Android runs its door checks in another process
//     than its tunnel and does not meet this. The split's numbers are
//     Android's all the same: the doors of a group share one splitter per
//     tag, and the first door that brings it decides its numbers.
//
// The TUN inbound is returned apart from the rest, so the engine can check
// that a door carries traffic before it captures the PC's traffic, as Android
// does with its proxy-only start.
package config

import (
	"context"
	"errors"
	"fmt"
	"math"
	"net/netip"
	"slices"
	"sort"
	"strconv"
	"strings"

	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/link"
	"github.com/fortiva/fortiva-vpn-clients/windows/core/internal/xray"
)

// Tags the routing rules and the engine refer to.
const (
	ProxyTag  = "proxy"
	DirectTag = "direct"
	BlockTag  = "block"
	TunTag    = "tun"
)

// MaxAlternates is how many standby doors are held next to the chosen one.
// Android keeps the first four the app sends.
const MaxAlternates = 4

// DefaultDNS is the resolver the tunnel hands to Windows and asks through
// the tunnel, when the app sends none. Android's tunnel asks the same one.
const DefaultDNS = "1.1.1.1"

// FamilyDNS takes DefaultDNS's place while Request.BlockAdult is on. The same
// operator's resolver, which answers no adult name (0.0.0.0). It covers
// what AdultSites cannot see: a site the list does not hold, and one whose
// browser hides its name (ECH, which many sites behind Cloudflare offer).
// Android uses the same resolver while adult sites are blocked.
const FamilyDNS = "1.1.1.3"

// AdultSites is the list of adult sites in geosite.dat that
// Request.BlockAdult refuses. Every geosite.dat the core ships with must
// hold it (cmd/geotrim): the core refuses a configuration that names a list
// the file lacks.
const AdultSites = "geosite:category-porn"

// Probe URLs of the autoselect group, the same as Android's.
const (
	ProbeURL         = "https://www.gstatic.com/generate_204"
	FallbackProbeURL = "https://www.google.com/generate_204"
)

// OwnFirstPenalty is the penalty in milliseconds that every door of a group
// which is not one of Request.OwnDoors gets, or its own penalty when that is
// larger. A door's probes are a few hundred milliseconds apart, so the group
// keeps to our doors while any of them answers.
const OwnFirstPenalty = 30_000

// MinMoveBackEvery is the shortest interval, in seconds, at which the
// tunnel asks the group to measure its doors again (Request.MoveBackEverySec).
// With a shorter one the tunnel only counts the moves back.
const MinMoveBackEvery = 30

// MaxMoveBackEvery is the longest interval, in seconds. A longer one is cut
// to it. Android holds the interval as a 32-bit number, and in nanoseconds a
// much longer one would overflow the tunnel's timer.
const MaxMoveBackEvery = math.MaxInt32

// AdapterSpec is how a platform's TUN interface is named and addressed.
type AdapterSpec struct {
	Name    string
	Desc    string
	MTU     uint32
	Address []string
	Routes  []string
}

// The tunnel interface's addresses on every platform. Each one is written as
// the core's TUN inbound takes it: an address with the length of its
// network's prefix. Windows and the router give the interface these
// addresses. macOS and iOS use the IPv4 one as the far end of a
// point-to-point link and give the interface the next address (MacAdapter,
// and TunnelInterface in the iOS extension). The addresses exist only so
// that routes have an interface to point at. Nothing is addressed to them,
// and the routing refuses the IPv4 network (ownNetwork).
//
// No format or RFC picks these addresses. Any private network works if
// nothing a device needs to reach uses it. Fortiva chose two networks whose
// bytes spell its own name in ASCII, so a person reading a routing table can
// tell whose they are:
//
//   - tunnelIPv4 is in 10.102.111.0/30. The block is the private 10.0.0.0/8
//     (RFC 1918), and 102 and 111 are "f" and "o". A /30 holds the two ends
//     of a point-to-point link and nothing more, so it overlaps as few real
//     hosts as a network can. It is outside 10.10.34.0/24, and outside
//     100.64.0.0/10 (RFC 6598), where carriers put their own NAT.
//   - tunnelIPv6 is in fd66:6f72:7469:7661::/126, a unique local network
//     whose bytes after fd spell "fortiva". As the tunnel's IPv6 source
//     address it also makes Windows prefer IPv4 for everything while the
//     tunnel is up (RFC 6724, destination rule 5: a unique local source does
//     not match a global destination's label).
//
// The iOS extension must set its interface's addresses inside these
// networks. TestTheIOSExtensionSitsInsideTheTunnelNetworks checks its Swift
// constants.
const (
	tunnelIPv4 = "10.102.111.1/30"
	tunnelIPv6 = "fd66:6f72:7469:7661::1/126"
)

// Adapter is the Wintun adapter of the Windows build: its name, the
// description Windows shows for it, its addresses and its routes. The
// routes cover each address family as two halves, not as one default
// route. A more specific route wins over a default route whatever the
// metrics are, and the physical interface keeps its own default route,
// which the core's sockets use.
var Adapter = AdapterSpec{
	Name:    "Fortiva",
	Desc:    "Fortiva Tunnel",
	MTU:     1500,
	Address: []string{tunnelIPv4, tunnelIPv6},
	Routes:  []string{"0.0.0.0/1", "128.0.0.0/1", "::/1", "8000::/1"},
}

// RouterAdapter is the TUN interface of the router build (cmd/fortiva-router).
// The same addresses and routes as Windows. On Linux the routes go into the
// main table, which the router also uses for the traffic it forwards from
// its LAN, so every device behind the router reaches the tunnel without a
// rule of its own. OpenWrt's firewall needs the name: the package puts
// "fortiva0" in a zone of its own (router/files/usr/share/fortiva/firewall.sh).
// The router uses it WithoutIPv6: its tunnel carries IPv4 alone, and IPv6 is
// refused in the routing table while it is up (engine/ipv6_linux.go).
var RouterAdapter = AdapterSpec{
	Name:    "fortiva0",
	MTU:     1500,
	Address: Adapter.Address,
	Routes:  Adapter.Routes,
}

// MacAdapter is the utun interface of the macOS build. The core names a
// utun "utunN" and nothing else, so the engine fills Name with a free
// number at each connect (engine.MacAdapter). On macOS the core makes a
// point-to-point pair of the first IPv4 address: that address is the far
// end and the next one is the Mac's own (10.102.111.1 and 10.102.111.2).
// It gives the interface a link-local IPv6 address of its own. The tunnel
// carries IPv4 alone: IPv6 is refused in the routing table while it is up
// (engine/host_darwin.go), as on the router, where routing it in made the
// core answer every IPv6 connection with an HTTP 403.
var MacAdapter = AdapterSpec{
	MTU:     1500,
	Address: Adapter.Address,
	Routes:  Adapter.Routes,
}.WithoutIPv6()

// IOSAdapter is the utun interface of the iOS packet tunnel extension.
// NetworkExtension makes the interface and gives the extension its file
// descriptor, which the engine hands to the TUN inbound (Engine.Attach).
// The extension sets the interface's addresses, routes and resolvers with
// NEPacketTunnelNetworkSettings, so the inbound adds no routes here.
//
// The addresses are the desktop's. The extension must give the interface
// addresses inside these two networks, so that the routing rule that
// refuses the interface's own network matches what the extension sets.
// IPv6 is captured and refused, because the servers have no IPv6 to send
// it out from. The name only appears in the core's log: with a
// descriptor, the inbound never opens an interface by name, and without
// one it refuses this name rather than make a utun of its own.
var IOSAdapter = AdapterSpec{
	Name:    "utun",
	MTU:     1500,
	Address: Adapter.Address,
}

// WithoutIPv6 is a with only its IPv4 addresses and routes. A Linux kernel
// refuses an IPv6 address on an interface that has IPv6 turned off, and the
// TUN inbound then fails to start.
func (a AdapterSpec) WithoutIPv6() AdapterSpec {
	ipv4 := func(list []string) []string {
		var out []string
		for _, s := range list {
			if p, err := netip.ParsePrefix(s); err == nil && p.Addr().Is4() {
				out = append(out, s)
			}
		}
		return out
	}
	a.Address = ipv4(a.Address)
	a.Routes = ipv4(a.Routes)
	return a
}

// Request is what the app asks to connect to.
type Request struct {
	// Link is the door to connect through.
	Link string `json:"link"`
	// Alternates are other doors held next to it. With any, the doors form
	// an autoselect group that moves to a working door when one fails.
	Alternates []string `json:"alternates,omitempty"`
	// Exits names the server each door sends traffic out from, Link first.
	// Failover prefers a door on the same server, so the user's address
	// changes less. Blank entries are unknown.
	Exits []string `json:"exits,omitempty"`
	// Penalties is milliseconds the group adds to each door's score, Link
	// first: the backend's measure of how often the door fails in the middle
	// of a session, which the group's probes cannot see. 0 or less is none.
	Penalties []int64 `json:"penalties,omitempty"`
	// DNS is the resolvers the app's DNS screen chose, IPv4 only. Empty
	// means DefaultDNS, or FamilyDNS with BlockAdult.
	DNS []string `json:"dns,omitempty"`
	// BlockAdult is the app's setting to block adult content: connections to
	// AdultSites are refused and the default resolver is FamilyDNS. Resolvers
	// the person chose stay theirs. Off, the configuration is the one built
	// without the setting.
	BlockAdult bool `json:"blockAdult,omitempty"`
	// DirectCountry is the app's setting "a country's sites without the
	// VPN": the code of the country (one of DirectCountries, any case)
	// whose sites and addresses go direct, not through the doors (direct.go).
	// Empty, or a code not in the list, is off: only private addresses and
	// names go direct.
	DirectCountry string `json:"directCountry,omitempty"`
	// DoorOutbounds is the backend's outbound for each door, Link first, as
	// the app sends it: the JSON text `{"outbound": {...},
	// "helper_outbounds": [...]}`, or "" for a door without one. A door with
	// a usable one is dialled with it (doors.go).
	DoorOutbounds []string `json:"doorOutbounds,omitempty"`
	// OwnDoors are the positions of Fortiva's own doors among the doors
	// (1 is the first alternate), held behind a community Link. Every other
	// door of the group then gets OwnFirstPenalty, so the group moves to one
	// of ours as soon as it answers.
	OwnDoors []int `json:"ownDoors,omitempty"`
	// MoveBackEverySec is how often, in seconds, the tunnel asks the group
	// to measure its doors again while it carries traffic through a door
	// that is not ours. Less than MinMoveBackEvery only counts the moves
	// back, and more than MaxMoveBackEvery is cut to it. Read only with
	// OwnDoors.
	MoveBackEverySec int `json:"moveBackEverySec,omitempty"`
	// SessionSampleMs, SessionStallMs and SessionBusyBytes are the
	// backend's settings for the tunnel's session readings: how often to
	// read the byte counters, how long data sent with nothing coming back
	// counts as a stall, and how many bytes down in one reading make it a
	// busy one. 0 for the first two turns the readings off. The engine reads
	// them (engine/session.go).
	SessionSampleMs  int64 `json:"sessionSampleMs,omitempty"`
	SessionStallMs   int64 `json:"sessionStallMs,omitempty"`
	SessionBusyBytes int64 `json:"sessionBusyBytes,omitempty"`
}

// Resolver looks a door's host name up before the tunnel exists. Once the
// tunnel is up the core's resolver asks through the tunnel, which for the
// door itself would be asking through a connection that does not exist yet.
// Android looks its doors' names up before its core starts too.
type Resolver func(ctx context.Context, host string) ([]netip.Addr, error)

// Built is a configuration ready to start.
type Built struct {
	// Config has no inbounds: it can dial through its doors, which is how the
	// engine checks them, and captures nothing.
	Config *xray.Config
	// Tun is the inbound that captures the PC's traffic, added once a door
	// has been seen to work.
	Tun xray.Inbound
	// Doors are the outbound tags of the doors that made it in, the chosen
	// door first. More than one means Config's proxy is an autoselect group.
	Doors []string
	// Skipped says why each door that did not make it in was left out, by
	// its position in the request (0 is Link).
	Skipped map[int]string
	// DoorOutbounds is whether a door is dialled with the backend's
	// outbound. The engine then builds the doors again from their links
	// when the core will not start this configuration.
	DoorOutbounds bool
	// OutboundsUnused says why the backend's outbound of a door that made it
	// in could not be used, by position. That door is dialled from its link.
	OutboundsUnused map[int]string
	// MoveBack is set when the group holds some of Request.OwnDoors.
	MoveBack *MoveBack
}

// MoveBack is the move back to our own doors that a group holding them
// makes (engine/moveback.go).
type MoveBack struct {
	// Own are the positions of our doors in the group, smallest first.
	Own []int `json:"own"`
	// EveryS is how often to ask the group to measure its doors again, in
	// seconds; 0 when the tunnel only counts the moves back.
	EveryS int `json:"everyS"`
}

// ErrNoDoor is returned when not even the chosen door could be used.
var ErrNoDoor = errors.New("no usable door")

// Build turns a request into a configuration. Alternates that cannot be
// used are left out and listed in Skipped; the chosen door must be usable.
func Build(ctx context.Context, req Request, resolve Resolver) (*Built, error) {
	return BuildWith(ctx, req, resolve, Adapter)
}

// BuildWith is Build with the TUN interface of another platform.
func BuildWith(ctx context.Context, req Request, resolve Resolver, adapter AdapterSpec) (*Built, error) {
	resolvers, err := dnsServers(req.DNS, defaultResolver(req.BlockAdult))
	if err != nil {
		return nil, err
	}
	built := &Built{Skipped: map[int]string{}, OutboundsUnused: map[int]string{}}
	doors, err := built.addDoors(ctx, req, resolve)
	if err != nil {
		return nil, err
	}

	// The first outbound takes what no routing rule sends elsewhere: the
	// group when there is one, else the one door, both tagged ProxyTag.
	var outbounds []xray.Outbound
	if len(built.Doors) > 1 {
		outbounds = append(outbounds, built.group(req))
	}
	outbounds = append(outbounds, doors...)
	outbounds = append(outbounds, directOutbound(), blockOutbound())

	built.Config = &xray.Config{
		// The "diagnostics" call reads the log's tail to tell why a connect
		// failed, and the core writes dial failures at info. The access
		// log, which would name every site, stays off. The app strips each
		// line that names a site or an address before a report carries it
		// (lib/services/log_privacy.dart).
		Log: &xray.Log{LogLevel: "info", Access: "none"},
		// The counters the engine reads per door (tunnelStats).
		Stats: &xray.Empty{},
		Policy: &xray.Policy{System: xray.PolicySystem{
			StatsOutboundUplink:   true,
			StatsOutboundDownlink: true,
		}},
		// There is no "dns" section: the system sends its lookups to the
		// adapter's resolvers, which the first routing rule sends through
		// the doors, and nothing here looks a name up itself.
		Outbounds: outbounds,
		Routing:   routing(resolvers, adapter, req.BlockAdult, req.DirectCountry),
	}
	built.Tun = tunInbound(adapter, resolvers)
	return built, nil
}

// defaultResolver is the resolver the tunnel uses when the app names none.
func defaultResolver(blockAdult bool) string {
	if blockAdult {
		return FamilyDNS
	}
	return DefaultDNS
}

// doorLinks is the request's doors, the chosen one first, with at most
// MaxAlternates standbys behind it.
func (req Request) doorLinks() []string {
	links := append([]string{req.Link}, req.Alternates...)
	return links[:min(len(links), 1+MaxAlternates)]
}

// addDoors builds the outbound of each of req's doors and returns them in
// order, recording in b which doors made it in, why the others did not, and
// which use the backend's outbound. With several doors each is tagged
// MemberTag of its position, so a tag says which door of the app's list is
// in use; a door alone is tagged ProxyTag. The chosen door must be usable.
func (b *Built) addDoors(ctx context.Context, req Request, resolve Resolver) ([]xray.Outbound, error) {
	links := req.doorLinks()
	tagAt := func(i int) string {
		if len(links) == 1 {
			return ProxyTag
		}
		return MemberTag(i)
	}
	names := &lookups{resolve: resolve}
	// The TLS hello splitters by tag, which the doors share. The first door
	// that brings one sets its numbers (doors.go).
	splitters := map[string]splitter{}

	var outs []xray.Outbound
	for i, raw := range links {
		d, err := buildDoor(ctx, raw, doorEntryAt(req.DoorOutbounds, i), tagAt(i), splitters, names)
		if err != nil {
			if i == 0 {
				return nil, fmt.Errorf("%w: %w", ErrNoDoor, err)
			}
			b.Skipped[i] = err.Error()
			continue
		}
		if d.unused != "" {
			b.OutboundsUnused[i] = d.unused
		}
		b.DoorOutbounds = b.DoorOutbounds || d.backend
		outs = append(outs, *d.out)
		b.Doors = append(b.Doors, tagAt(i))
	}

	if len(links) > 1 && len(outs) == 1 {
		// Every standby was left out. A group of one door would only add
		// probes, so the chosen door stands alone, tagged as a door alone is.
		if err := retag(&outs[0], ProxyTag); err != nil {
			return nil, err
		}
		b.Doors = []string{ProxyTag}
	}
	return outs, nil
}

// group is the autoselect outbound over b.Doors, which moves to a working
// door when the one in use fails. When it holds some of req.OwnDoors it
// also sets b.MoveBack.
func (b *Built) group(req Request) xray.Outbound {
	own := b.ownDoors(req.OwnDoors)
	if len(own) > 0 {
		b.MoveBack = &MoveBack{Own: sortedInts(own), EveryS: moveBackEvery(req.MoveBackEverySec)}
	}
	return xray.Outbound{
		Tag:      ProxyTag,
		Protocol: "autoselect",
		Settings: xray.AutoSelectSettings{
			Outbounds:        b.Doors,
			Initial:          b.Doors[0],
			ProbeURL:         ProbeURL,
			FallbackProbeURL: FallbackProbeURL,
			// With a shorter dwell two doors kept trading places
			// (2026-10-02).
			MinDwell:  "10m",
			Exits:     b.exits(req.Exits),
			Penalties: b.penalties(req.Penalties, own),
		},
	}
}

// ownDoors is the positions in positions of our own doors that made it into
// the group. Position 0 is the chosen link, which is the shared one.
func (b *Built) ownDoors(positions []int) map[int]bool {
	own := map[int]bool{}
	for _, i := range positions {
		if i > 0 && slices.Contains(b.Doors, MemberTag(i)) {
			own[i] = true
		}
	}
	return own
}

// moveBackEvery is the move-back interval in seconds, cut to
// MaxMoveBackEvery, or 0 when it is under MinMoveBackEvery.
func moveBackEvery(seconds int) int {
	if seconds < MinMoveBackEvery {
		return 0
	}
	return min(seconds, MaxMoveBackEvery)
}

// exits is the exit of each door that made it in, by tag, from the app's
// list by position. A blank entry is an unknown exit. nil when no door has
// one.
func (b *Built) exits(list []string) map[string]string {
	var out map[string]string
	for _, tag := range b.Doors {
		i, _ := MemberIndex(tag)
		if i >= len(list) {
			continue
		}
		if exit := strings.TrimSpace(list[i]); exit != "" {
			if out == nil {
				out = map[string]string{}
			}
			out[tag] = exit
		}
	}
	return out
}

// penalties is each door's penalty in milliseconds, by tag: the backend's
// figure from the app's list by position, raised to OwnFirstPenalty for a
// door that is not ours when the group holds own doors. A penalty of 0 or
// less is none. The core holds a penalty as a 32-bit number. nil when no
// door has one.
func (b *Built) penalties(list []int64, own map[int]bool) map[string]int32 {
	var out map[string]int32
	for _, tag := range b.Doors {
		i, _ := MemberIndex(tag)
		var ms int64
		if i < len(list) {
			ms = list[i]
		}
		if len(own) > 0 && !own[i] {
			ms = max(ms, OwnFirstPenalty)
		}
		if ms <= 0 {
			continue
		}
		if out == nil {
			out = map[string]int32{}
		}
		out[tag] = int32(min(ms, math.MaxInt32))
	}
	return out
}

// directOutbound sends a connection out of the device's own network. With
// route-only sniffing it is only ever given addresses, so it needs no
// resolver of its own.
func directOutbound() xray.Outbound {
	return xray.Outbound{Tag: DirectTag, Protocol: "freedom", Settings: xray.FreedomSettings{}}
}

// blockOutbound refuses what the routing sends it. Its response is "http":
// the core answers a TCP connection with "HTTP/1.1 403 Forbidden" and closes
// it about a second later. A browser that opens a refused site over plain
// HTTP then shows that the site is forbidden, where a connection closed with
// no answer reads as a broken network and may be tried again. A TLS client
// fails its handshake on the first bytes of the answer, at once.
func blockOutbound() xray.Outbound {
	return xray.Outbound{
		Tag:      BlockTag,
		Protocol: "blackhole",
		Settings: xray.BlackholeSettings{Response: &xray.BlackholeResponse{Type: "http"}},
	}
}

// tunInbound captures the device's traffic on the adapter. The resolvers it
// hands to the system are the ones the first routing rule sends through
// the doors.
func tunInbound(adapter AdapterSpec, resolvers []string) xray.Inbound {
	empty := ""
	return xray.Inbound{
		Tag:      TunTag,
		Protocol: "tun",
		Settings: xray.TunSettings{
			Name:                   adapter.Name,
			Desc:                   adapter.Desc,
			MTU:                    adapter.MTU,
			Gateway:                adapter.Address,
			DNS:                    resolvers,
			AutoSystemRoutingTable: adapter.Routes,
			// Empty, not absent: the engine binds the core's own sockets to
			// the interface that holds the real default route. The core's
			// "auto" guesses that interface from its name and address and
			// can pick a virtual machine's host-only adapter.
			AutoOutboundsInterface: &empty,
		},
		// Route-only: the name the sniffer reads decides the route, but the
		// connection still goes to the address the app asked for, because a
		// Telegram fake-TLS proxy shows a name that is not its own. One
		// patch of the core (xray-sinkhole.patch) makes the one exception.
		Sniffing: &xray.Sniffing{Enabled: true, DestOverride: []string{"http", "tls"}, RouteOnly: true},
	}
}

// MemberTag is the tag of the door at position i of the request in a group:
// "proxy@<i>", as Android tags them, so tunnelStats can say which door is in
// use by its position in the list the app sent.
func MemberTag(i int) string { return ProxyTag + "@" + strconv.Itoa(i) }

// MemberIndex reverses MemberTag. It reports false for any other tag.
func MemberIndex(tag string) (int, bool) {
	rest, ok := strings.CutPrefix(tag, ProxyTag+"@")
	if !ok {
		return 0, false
	}
	i, err := strconv.Atoi(rest)
	return i, err == nil && i >= 0
}

// builtDoor is one door as BuildWith puts it in the config.
type builtDoor struct {
	out *xray.Outbound
	// backend is whether out is the backend's outbound.
	backend bool
	// unused says why the backend's outbound could not be used, when the
	// door has one and is dialled from its link.
	unused string
}

// buildDoor builds one door's outbound, tagged tag: the backend's outbound
// in entry when it can be used, and the door's link otherwise.
//
// The link is read in both cases, because the tunnel dials it when the core
// will not start the backend's outbound. Its host name is looked up only
// when the link is dialled: a door whose backend outbound dials an address
// needs no answer for the link's name. Android dials that outbound however
// the link's name resolves.
func buildDoor(ctx context.Context, raw, entry, tag string, splitters map[string]splitter, names *lookups) (*builtDoor, error) {
	l, err := link.Parse(raw)
	if err != nil {
		return nil, err
	}
	// Built before any lookup, so a link the builder refuses is reported as
	// such rather than as a name that does not resolve.
	out, err := l.Outbound(tag)
	if err != nil {
		return nil, err
	}
	backend, err := doorOutbound(ctx, entry, tag, splitters, names)
	if backend != nil {
		return &builtDoor{out: backend, backend: true}, nil
	}
	unused := ""
	if err != nil {
		unused = err.Error()
	}
	out, err = dialLink(ctx, l, out, splitters, names)
	if err != nil {
		if unused != "" {
			err = fmt.Errorf("%w; the backend's outbound cannot be used either: %s", err, unused)
		}
		return nil, err
	}
	return &builtDoor{out: out, unused: unused}, nil
}

// dialLink returns the outbound the door dials from link l, given out, the
// outbound built from it. A link that names its server by a host has it
// looked up now, and the door dials the address instead (see the package
// comment); the name still gives the TLS server name and the plain HTTP
// Host (link.OutboundAt). A link's split takes the numbers of the group's
// splitter (shareLinkSplit).
func dialLink(ctx context.Context, l *link.Link, out *xray.Outbound, splitters map[string]splitter, names *lookups) (*xray.Outbound, error) {
	if !l.IsIP() {
		addr, err := names.addr(ctx, l.Address)
		if err != nil {
			return nil, fmt.Errorf("resolve %s: %w", l.Address, err)
		}
		if out, err = l.OutboundAt(out.Tag, addr); err != nil {
			return nil, err
		}
	}
	if err := shareLinkSplit(l, out, splitters); err != nil {
		return nil, err
	}
	return out, nil
}

// errNoAddresses is a lookup that answered with no address.
var errNoAddresses = errors.New("no addresses")

// lookups looks the doors' host names up, each name once per build: doors
// on one server share the answer, and a name that failed is not asked
// again, since the build has one deadline for all of them.
type lookups struct {
	resolve Resolver
	addrs   map[string]netip.Addr
	failed  map[string]error
}

// addr is the address the doors dial for host.
func (n *lookups) addr(ctx context.Context, host string) (netip.Addr, error) {
	if a, ok := n.addrs[host]; ok {
		return a, nil
	}
	if err, ok := n.failed[host]; ok {
		return netip.Addr{}, err
	}
	addrs, err := n.resolve(ctx, host)
	a, ok := pick(addrs)
	if err == nil && !ok {
		err = errNoAddresses
	}
	if err != nil {
		if n.failed == nil {
			n.failed = map[string]error{}
		}
		n.failed[host] = err
		return netip.Addr{}, err
	}
	if n.addrs == nil {
		n.addrs = map[string]netip.Addr{}
	}
	n.addrs[host] = a
	return a, nil
}

// PickAddr is the address a door with these addresses is dialled at, as
// the tunnel picks it (pick). False when there is none.
func PickAddr(addrs []netip.Addr) (netip.Addr, bool) { return pick(addrs) }

// pick prefers an IPv4 address: the doors' servers answer on IPv4, and an
// IPv6 path is the rarer and less tested one.
func pick(addrs []netip.Addr) (netip.Addr, bool) {
	for _, a := range addrs {
		if a = a.Unmap(); a.Is4() {
			return a, true
		}
	}
	for _, a := range addrs {
		if a.IsValid() {
			return a, true
		}
	}
	return netip.Addr{}, false
}

func dnsServers(requested []string, fallback string) ([]string, error) {
	var out []string
	for _, s := range requested {
		s = strings.TrimSpace(s)
		if s == "" {
			continue
		}
		addr, err := netip.ParseAddr(s)
		if err != nil || !addr.Is4() {
			return nil, fmt.Errorf("dns server %q is not an IPv4 address", s)
		}
		if !contains(out, addr.String()) {
			out = append(out, addr.String())
		}
	}
	if len(out) == 0 {
		out = []string{fallback}
	}
	return out, nil
}

// routing is the tunnel's rules. The core tries them in order and a
// connection goes where the first rule that matches it sends it; one that
// matches none goes to the first outbound, the doors. Each rule's place
// follows from what it is for:
//
//  1. Lookups sent to the tunnel's resolvers go to the doors. No rule comes
//     before it, so no lookup can leave outside the tunnel.
//  2. Refusals, before every rule that lets a connection out, so they hold
//     for the direct destinations too. The adapter's own network is
//     refused, or as a private address it would go direct and come back
//     into the tunnel. QUIC is refused because the sniffer reads names from
//     http and tls only: the rules below would see a QUIC connection by its
//     address alone. Refused everywhere, QUIC makes every browser fall back
//     to TCP the same way, where the name is read. With blockAdult, adult
//     sites are refused as well.
//  3. Direct: private addresses, then private names, then, with a country
//     picked (directCountry), its names and its addresses (direct.go). All
//     of them go direct, so their order changes nothing; it is Android's.
//  4. IPv6 is refused. It comes after the direct rules, so IPv6 they name
//     still goes direct. The servers have no IPv6 to send the rest out
//     from, and refusing it at once makes an app that tried IPv6
//     fall back to IPv4 instead of waiting.
func routing(resolvers []string, adapter AdapterSpec, blockAdult bool, directCountry string) *xray.Routing {
	lookups := xray.Rule{Type: "field", IP: resolvers, Port: "53", OutboundTag: ProxyTag}

	refused := []xray.Rule{
		{Type: "field", IP: ownNetwork(adapter), OutboundTag: BlockTag},
		{Type: "field", Network: "udp", Port: "443", OutboundTag: BlockTag},
	}
	if blockAdult {
		refused = append(refused, xray.Rule{Type: "field", Domain: []string{AdultSites}, OutboundTag: BlockTag})
	}

	direct := []xray.Rule{
		{Type: "field", IP: []string{"geoip:private"}, OutboundTag: DirectTag},
		{Type: "field", Domain: []string{"geosite:private"}, OutboundTag: DirectTag},
	}
	direct = append(direct, directRules(directCountry)...)

	noIPv6 := xray.Rule{Type: "field", IP: []string{"::/0"}, OutboundTag: BlockTag}

	rules := append([]xray.Rule{lookups}, refused...)
	rules = append(rules, direct...)
	rules = append(rules, noIPv6)
	return &xray.Routing{DomainStrategy: "AsIs", Rules: rules}
}

// ownNetwork is the adapter's own IPv4 networks, multicast and the limited
// broadcast: addresses nothing on the internet has.
func ownNetwork(adapter AdapterSpec) []string {
	var out []string
	for _, s := range adapter.Address {
		if p, err := netip.ParsePrefix(s); err == nil && p.Addr().Is4() {
			out = append(out, p.Masked().String())
		}
	}
	return append(out, "224.0.0.0/4", "255.255.255.255/32")
}

// Ping is the configuration a door check runs: the door alone, tagged
// "proxy", with no inbound and no routing. Android checks doors the same
// way, with a configuration of only outbounds. A door that dials a name
// keeps it here: the check runs while the PC's own resolver can answer, and
// the door alone does not loop through a tunnel.
func Ping(raw string) (*xray.Config, error) {
	return PingAt(raw, netip.Addr{})
}

// PingAt is Ping for a door whose name the caller has looked up: a valid
// addr is dialled in place of the link's host, which still gives the TLS
// server name and the plain HTTP Host (link.OutboundAt). A link that names
// an address dials that address whatever addr is. The iOS app looks names
// up this way while its checks go around its tunnel (engine/checkbind.go).
func PingAt(raw string, addr netip.Addr) (*xray.Config, error) {
	l, err := link.Parse(raw)
	if err != nil {
		return nil, err
	}
	var out *xray.Outbound
	if addr.IsValid() && !l.IsIP() {
		out, err = l.OutboundAt(ProxyTag, addr.Unmap())
	} else {
		out, err = l.Outbound(ProxyTag)
	}
	if err != nil {
		return nil, err
	}
	return &xray.Config{Log: &xray.Log{LogLevel: "none", Access: "none"}, Outbounds: []xray.Outbound{*out}}, nil
}

// sortedInts returns the keys of set, smallest first.
func sortedInts(set map[int]bool) []int {
	out := make([]int, 0, len(set))
	for k := range set {
		out = append(out, k)
	}
	sort.Ints(out)
	return out
}

func contains(list []string, s string) bool {
	for _, item := range list {
		if item == s {
			return true
		}
	}
	return false
}
