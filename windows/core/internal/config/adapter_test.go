package config

import (
	"errors"
	"io/fs"
	"net/netip"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"testing"
)

// The tunnel's networks are the ones the comment on tunnelIPv4 and
// tunnelIPv6 gives reasons for, and every platform's adapter uses them.
func TestEveryAdapterUsesFortivasTunnelNetworks(t *testing.T) {
	v4 := netip.MustParsePrefix(tunnelIPv4)
	v6 := netip.MustParsePrefix(tunnelIPv6)

	if v4.Masked() != netip.MustParsePrefix("10.102.111.0/30") {
		t.Errorf("IPv4 network %s, want 10.102.111.0/30", v4.Masked())
	}
	if !netip.MustParsePrefix("10.0.0.0/8").Contains(v4.Addr()) {
		t.Errorf("%s is outside the private 10.0.0.0/8", v4)
	}
	for _, avoid := range []string{"100.64.0.0/10", "10.10.34.0/24"} {
		if netip.MustParsePrefix(avoid).Overlaps(v4) {
			t.Errorf("%s overlaps %s", v4, avoid)
		}
	}
	// The macOS core makes a point-to-point pair of the address and the
	// next one, and refuses a prefix that does not hold both.
	if mac := v4.Addr().Next(); !v4.Contains(mac) {
		t.Errorf("%s cannot hold the Mac's address %s", v4, mac)
	}
	if v6.Masked() != netip.MustParsePrefix("fd66:6f72:7469:7661::/126") || !netip.MustParsePrefix("fc00::/7").Contains(v6.Addr()) {
		t.Errorf("IPv6 network %s, want the unique local fd66:6f72:7469:7661::/126", v6.Masked())
	}

	for name, a := range map[string]AdapterSpec{"windows": Adapter, "router": RouterAdapter, "macos": MacAdapter, "ios": IOSAdapter} {
		if len(a.Address) == 0 || a.Address[0] != tunnelIPv4 {
			t.Errorf("%s adapter's addresses %v, want %s first", name, a.Address, tunnelIPv4)
		}
		for _, s := range a.Address[1:] {
			if s != tunnelIPv6 {
				t.Errorf("%s adapter has address %s, want only %s and %s", name, s, tunnelIPv4, tunnelIPv6)
			}
		}
	}
}

// The iOS extension gives the interface its addresses itself, with
// NEPacketTunnelNetworkSettings, from the TunnelInterface constants in
// ios/Shared/TunnelPayload.swift. They must sit inside IOSAdapter's
// networks, or the rule that refuses the interface's own network would miss
// them. As on macOS, IOSAdapter's IPv4 address is the far end of the
// point-to-point link and the interface takes the next one. The test skips
// only when windows/core is outside the repository, with no ios folder
// next to it.
func TestTheIOSExtensionSitsInsideTheTunnelNetworks(t *testing.T) {
	iosDir := filepath.Join("..", "..", "..", "..", "ios")
	if _, err := os.Stat(iosDir); errors.Is(err, fs.ErrNotExist) {
		t.Skipf("%s is not in this tree", iosDir)
	}
	path := filepath.Join(iosDir, "Shared", "TunnelPayload.swift")
	src, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("%v; update this test to where the extension's addresses are", err)
	}
	body := regexp.MustCompile(`(?s)enum TunnelInterface \{(.*?)\n\}`).FindSubmatch(src)
	if body == nil {
		t.Fatalf("%s has no TunnelInterface enum; update this test to where the extension's addresses are", path)
	}
	consts := map[string]string{}
	for _, m := range regexp.MustCompile(`static let (\w+) = "?([^"\n]*)"?`).FindAllSubmatch(body[1], -1) {
		consts[string(m[1])] = string(m[2])
	}
	get := func(name string) string {
		v, ok := consts[name]
		if !ok {
			t.Fatalf("TunnelInterface has no %s", name)
		}
		return v
	}

	var core4, core6 netip.Prefix
	for _, s := range IOSAdapter.Address {
		p := netip.MustParsePrefix(s)
		if p.Addr().Is4() {
			core4 = p
		} else {
			core6 = p
		}
	}
	v4, v6 := core4.Masked(), core6.Masked()

	// A host address of v4: inside it, and neither its network address nor
	// its broadcast address.
	host4 := func(name string) netip.Addr {
		a, err := netip.ParseAddr(get(name))
		if err != nil || !a.Is4() || !v4.Contains(a) {
			t.Fatalf("TunnelInterface.%s = %q, want an address in %s", name, get(name), v4)
		}
		b := a.As4()
		hostBits := uint32(b[0])<<24 | uint32(b[1])<<16 | uint32(b[2])<<8 | uint32(b[3])
		hostBits &= 1<<(32-v4.Bits()) - 1
		if hostBits == 0 || hostBits == 1<<(32-v4.Bits())-1 {
			t.Errorf("TunnelInterface.%s = %s is the network or broadcast address of %s", name, a, v4)
		}
		return a
	}
	remote, local := host4("remoteAddress"), host4("ipv4Address")
	if remote != core4.Addr() {
		t.Errorf("TunnelInterface.remoteAddress = %s, want IOSAdapter's %s", remote, core4.Addr())
	}
	if local != remote.Next() {
		t.Errorf("TunnelInterface.ipv4Address = %s, want the address after remoteAddress, %s", local, remote.Next())
	}
	mask, err := netip.ParseAddr(get("ipv4Mask"))
	if err != nil || !mask.Is4() {
		t.Fatalf("TunnelInterface.ipv4Mask = %q", get("ipv4Mask"))
	}
	if maskBits(mask) != v4.Bits() {
		t.Errorf("TunnelInterface.ipv4Mask = %s, want a /%d mask", mask, v4.Bits())
	}

	a6, err := netip.ParseAddr(get("ipv6Address"))
	if err != nil || !v6.Contains(a6) {
		t.Errorf("TunnelInterface.ipv6Address = %q, want an address in %s", get("ipv6Address"), v6)
	} else if a6 == v6.Addr() || a6 == core6.Addr() {
		t.Errorf("TunnelInterface.ipv6Address = %s, want a host of %s other than IOSAdapter's %s", a6, v6, core6.Addr())
	}
	if bits, err := strconv.Atoi(get("ipv6PrefixLength")); err != nil || bits != v6.Bits() {
		t.Errorf("TunnelInterface.ipv6PrefixLength = %q, want %d", get("ipv6PrefixLength"), v6.Bits())
	}
}

// maskBits is the prefix length of a dotted IPv4 mask, or -1 when its ones
// are not contiguous.
func maskBits(mask netip.Addr) int {
	b := mask.As4()
	v := uint32(b[0])<<24 | uint32(b[1])<<16 | uint32(b[2])<<8 | uint32(b[3])
	n := 0
	for v&(1<<31) != 0 {
		n++
		v <<= 1
	}
	if v != 0 {
		return -1
	}
	return n
}
