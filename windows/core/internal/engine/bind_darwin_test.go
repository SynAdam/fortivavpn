//go:build darwin && !ios

package engine

import (
	"net"
	"net/netip"
	"reflect"
	"strings"
	"testing"

	"golang.org/x/net/route"
	"golang.org/x/sys/unix"
)

func defaultRoute(index, flags int) *route.RouteMessage {
	addrs := make([]route.Addr, unix.RTAX_MAX)
	addrs[unix.RTAX_DST] = &route.Inet4Addr{}
	addrs[unix.RTAX_NETMASK] = &route.Inet4Addr{}
	return &route.RouteMessage{Index: index, Flags: flags, Addrs: addrs}
}

func TestPickDefaultRoute(t *testing.T) {
	const up, gw, scoped = unix.RTF_UP, unix.RTF_GATEWAY, unix.RTF_IFSCOPE
	half := defaultRoute(30, up|gw)
	half.Addrs[unix.RTAX_DST] = &route.Inet4Addr{IP: [4]byte{128}}
	half.Addrs[unix.RTAX_NETMASK] = &route.Inet4Addr{IP: [4]byte{128}}

	cases := []struct {
		name string
		msgs []route.Message
		want int
	}{
		{"the primary network", []route.Message{defaultRoute(11, up|gw|scoped), defaultRoute(4, up|gw), defaultRoute(11, up|gw)}, 4},
		// What this Mac had with FoXray connected: its default route is an
		// interface route on utun4, Wi-Fi's is scoped.
		{"another VPN holds the default", []route.Message{defaultRoute(20, up|unix.RTF_STATIC), defaultRoute(11, up|gw|scoped)}, 11},
		{"the tunnel's own halves", []route.Message{half, defaultRoute(11, up|gw|scoped)}, 11},
		// macOS's own utuns hold scoped IPv6 defaults with gateways.
		{"a system tunnel's scoped default", []route.Message{defaultRoute(15, up|gw|scoped)}, 0},
		{"another VPN's default with a gateway", []route.Message{defaultRoute(20, up|gw), defaultRoute(11, up|gw|scoped)}, 11},
		{"down", []route.Message{defaultRoute(11, gw)}, 0},
		{"none", nil, 0},
	}
	names := map[int]string{4: "en5", 11: "en0", 15: "utun0", 20: "utun4", 30: "utun10"}
	nameOf := func(i int) string { return names[i] }
	for _, c := range cases {
		if got := pickDefaultRoute(c.msgs, nameOf); got != c.want {
			t.Errorf("%s: picked %d, want %d", c.name, got, c.want)
		}
	}
}

// What the binder picks on the Mac the tests run on, for a person reading
// the test's output; a Mac with no network picks nothing.
func TestDefaultRouteHere(t *testing.T) {
	b, err := NewDarwinBinder(nil)
	if err != nil {
		t.Fatal(err)
	}
	b.mu.RLock()
	defer b.mu.RUnlock()
	t.Logf("IPv4 index %d (%s, %s), IPv6 index %d", b.index4, b.device, b.network, b.index6)
}

func gatewayRoute(index, flags int, gw [4]byte) *route.RouteMessage {
	m := defaultRoute(index, flags)
	m.Addrs[unix.RTAX_GATEWAY] = &route.Inet4Addr{IP: gw}
	return m
}

// With Wi-Fi the only network, en0 has no scoped default route, so a
// socket bound to it finds no route once the tunnel's halves are in. The
// binder adds one while it binds, and takes it away after.
func TestPinAddsAScopedDefaultOnlyWhenNoneExists(t *testing.T) {
	lo, err := net.InterfaceByName("lo0")
	if err != nil {
		t.Skip("no lo0")
	}
	const up, gw, scoped = unix.RTF_UP, unix.RTF_GATEWAY, unix.RTF_IFSCOPE
	var ran []string
	b := &DarwinBinder{run: func(name string, args ...string) (string, error) {
		ran = append(ran, strings.Join(args, " "))
		return "", nil
	}}

	primary := []route.Message{gatewayRoute(lo.Index, up|gw, [4]byte{10, 207, 214, 39})}
	b.pin(true, "lo0", primary)
	if want := []string{"-n add -ifscope lo0 default 10.207.214.39"}; !reflect.DeepEqual(ran, want) {
		t.Fatalf("ran %v, want %v", ran, want)
	}

	// Its own route is there now: nothing more.
	ran = nil
	withOurs := append(primary, gatewayRoute(lo.Index, up|gw|scoped, [4]byte{10, 207, 214, 39}))
	b.pin(true, "lo0", withOurs)
	if len(ran) != 0 {
		t.Fatalf("ran %v with its own route in place", ran)
	}

	// Another network on the same device: the old gateway goes.
	ran = nil
	b.pin(true, "lo0", []route.Message{gatewayRoute(lo.Index, up|gw, [4]byte{192, 168, 1, 1})})
	want := []string{"-n delete -ifscope lo0 default", "-n add -ifscope lo0 default 192.168.1.1"}
	if !reflect.DeepEqual(ran, want) {
		t.Fatalf("ran %v, want %v", ran, want)
	}

	// Binding stops: the route it added goes.
	ran = nil
	b.pin(false, "", nil)
	if want := []string{"-n delete -ifscope lo0 default"}; !reflect.DeepEqual(ran, want) {
		t.Fatalf("ran %v, want %v", ran, want)
	}

	// A scoped default macOS made itself (two networks, or another VPN
	// primary) is left alone, and never removed.
	ran = nil
	b.pin(true, "lo0", []route.Message{
		gatewayRoute(lo.Index, up|gw|scoped, [4]byte{10, 207, 214, 39}),
		gatewayRoute(lo.Index, up|gw, [4]byte{10, 207, 214, 39}),
	})
	b.pin(false, "", nil)
	if len(ran) != 0 {
		t.Fatalf("ran %v around a scoped route macOS made", ran)
	}
}

// The resolvers the binder names: the network's own for its device, read
// once for a burst of checks, none while it does not bind, and IPv6 ones
// only with an IPv6 network.
func TestDarwinBinderResolvers(t *testing.T) {
	reads := 0
	b := &DarwinBinder{device: "en0", show: func(key string) string {
		reads++
		if key == "State:/Network/Global/IPv4" {
			return globalIPv4Out
		}
		return serviceDNSOut
	}}
	if got := b.Resolvers(); got != nil || reads != 0 {
		t.Fatalf("not binding: %v, %d reads", got, reads)
	}
	b.active = true
	want := []netip.AddrPort{netip.MustParseAddrPort("192.0.2.53:53"), netip.MustParseAddrPort("198.51.100.53:53")}
	if got := b.Resolvers(); !reflect.DeepEqual(got, want) {
		t.Fatalf("got %v, want %v", got, want)
	}
	b.index6 = 4
	if got := b.Resolvers(); len(got) != 4 || got[2] != netip.MustParseAddrPort("[2001:db8::53]:53") || got[3] != netip.MustParseAddrPort("[fe80::1%en0]:53") {
		t.Fatalf("with IPv6: %v", got)
	}
	if reads != 2 {
		t.Errorf("read the store %d times for two lookups in a row, want 2 for one", reads)
	}
	b.device = "en5"
	if got := b.Resolvers(); got != nil || reads != 3 {
		t.Errorf("another device: %v, %d reads", got, reads)
	}
}

// The scutil output the tests read holds a made-up service id. A real one
// names the Mac it was copied from, and the tests are published. The
// message never prints the id.
func TestScutilOutHasNoRealServiceID(t *testing.T) {
	id := scutilValue(scutilShow("State:/Network/Global/IPv4"), "PrimaryService")
	if id == "" {
		t.Skip("this Mac has no primary network service")
	}
	if strings.Contains(globalIPv4Out, id) || strings.Contains(serviceDNSOut, id) {
		t.Fatal("the scutil output in macnet_test.go holds this Mac's own network service id: put a made-up one in its place")
	}
}
