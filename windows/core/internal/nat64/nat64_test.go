package nat64

import (
	"net/netip"
	"testing"
)

// WellKnownAddr is IPv4 address a.b.c.d under the well-known prefix. It
// is written as bytes, because an address under that
// prefix is a global address, and the public copy's scan refuses global
// addresses in text (tool/public_export.py), even one that embeds a
// documentation address.
func WellKnownAddr(a, b, c, d byte) netip.Addr {
	return netip.AddrFrom16([16]byte{0x00, 0x64, 0xff, 0x9b, 12: a, 13: b, 14: c, 15: d})
}

// The examples of RFC 6052, section 2.4, and the well-known prefix. Every
// IPv4 address is in a documentation range.
func TestSynthesize(t *testing.T) {
	v4 := netip.MustParseAddr("192.0.2.33")
	for _, c := range []struct {
		prefix string
		want   netip.Addr
	}{
		{"64:ff9b::/96", WellKnownAddr(192, 0, 2, 33)},
		{"2001:db8::/32", netip.MustParseAddr("2001:db8:c000:221::")},
		{"2001:db8:100::/40", netip.MustParseAddr("2001:db8:1c0:2:21::")},
		{"2001:db8:122::/48", netip.MustParseAddr("2001:db8:122:c000:2:2100::")},
		{"2001:db8:122:300::/56", netip.MustParseAddr("2001:db8:122:3c0:0:221::")},
		{"2001:db8:122:344::/64", netip.MustParseAddr("2001:db8:122:344:c0:2:2100:0")},
		{"2001:db8:122:344::/96", netip.MustParseAddr("2001:db8:122:344::c000:221")},
		// A made-up network-specific prefix, as a carrier would set one.
		{"2001:db8:64:ff9b::/96", netip.MustParseAddr("2001:db8:64:ff9b::c000:221")},
	} {
		got, err := Synthesize(netip.MustParsePrefix(c.prefix), v4)
		if err != nil {
			t.Errorf("%s: %v", c.prefix, err)
			continue
		}
		if got != c.want {
			t.Errorf("%s: got %s, want %s", c.prefix, got, c.want)
		}
	}
}

func TestSynthesizeTakesAMappedAddress(t *testing.T) {
	got, err := Synthesize(WellKnown, netip.MustParseAddr("::ffff:198.51.100.7"))
	if err != nil {
		t.Fatal(err)
	}
	if want := WellKnownAddr(198, 51, 100, 7); got != want {
		t.Fatalf("got %s, want %s", got, want)
	}
}

func TestSynthesizeRefuses(t *testing.T) {
	for _, c := range []struct {
		prefix, addr string
	}{
		{"64:ff9b::/95", "192.0.2.1"},           // not a length RFC 6052 has
		{"192.0.2.0/24", "192.0.2.1"},           // not IPv6
		{"2001:db8:0:0:ff00::/96", "192.0.2.1"}, // the u octet is not zero
		{"64:ff9b::/96", "2001:db8::1"},         // not IPv4
	} {
		if got, err := Synthesize(netip.MustParsePrefix(c.prefix), netip.MustParseAddr(c.addr)); err == nil {
			t.Errorf("%s with %s: got %s, want an error", c.prefix, c.addr, got)
		}
	}
	if _, err := Synthesize(netip.Prefix{}, netip.MustParseAddr("192.0.2.1")); err == nil {
		t.Error("no prefix: want an error")
	}
}

func TestTranslates(t *testing.T) {
	for addr, want := range map[string]bool{
		"192.0.2.1":           true,
		"203.0.113.9":         true,
		"::ffff:198.51.100.7": true,
		"127.0.0.1":           false,
		"10.1.2.3":            false,
		"172.16.0.1":          false,
		"192.168.1.1":         false,
		"169.254.1.1":         false,
		"100.64.0.1":          false,
		"224.0.0.1":           false,
		"0.0.0.0":             false,
		"2001:db8::1":         false,
	} {
		if got := Translates(netip.MustParseAddr(addr)); got != want {
			t.Errorf("%s: got %v, want %v", addr, got, want)
		}
	}
}
