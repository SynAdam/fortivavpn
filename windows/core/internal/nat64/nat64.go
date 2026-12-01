// Package nat64 builds the IPv6 address that a NAT64 gateway maps an IPv4
// address to, as RFC 6052 lays it out.
//
// On an IPv6-only network with NAT64, such as the one App Review tests apps
// on, a socket cannot reach an IPv4 address directly. A name gets a
// synthesized IPv6 address from the network's DNS64 resolver, but an
// address written in a link, or a name already looked up, does not. The iOS
// binding learns the network's NAT64 prefix from the system and the engine
// dials the address this package builds (engine.SetNAT64).
package nat64

import (
	"errors"
	"fmt"
	"net/netip"
)

// WellKnown is the prefix RFC 6052 reserves for NAT64, 64:ff9b::/96.
var WellKnown = netip.MustParsePrefix("64:ff9b::/96")

// Valid reports why prefix cannot hold an embedded IPv4 address, or nil
// when it can. It must be an IPv6 prefix of length 32, 40, 48, 56, 64 or
// 96. RFC 6052 keeps bits 64 to 71 (the "u" octet) zero in every address,
// so a /96 prefix, the only length that covers them, must have them zero.
func Valid(prefix netip.Prefix) error {
	if !prefix.IsValid() || !prefix.Addr().Is6() || prefix.Addr().Is4In6() {
		return errors.New("a NAT64 prefix must be an IPv6 prefix")
	}
	switch prefix.Bits() {
	case 32, 40, 48, 56, 64, 96:
	default:
		return fmt.Errorf("a NAT64 prefix must be 32, 40, 48, 56, 64 or 96 bits long, not %d", prefix.Bits())
	}
	if prefix.Bits() == 96 && prefix.Addr().As16()[8] != 0 {
		return errors.New("a NAT64 prefix must have bits 64 to 71 zero")
	}
	return nil
}

// Synthesize returns the address that v4 has under prefix: the prefix's
// bits, then the 32 bits of v4 around the zero "u" octet (bits 64 to 71),
// then zeros (RFC 6052, section 2.2).
func Synthesize(prefix netip.Prefix, v4 netip.Addr) (netip.Addr, error) {
	if err := Valid(prefix); err != nil {
		return netip.Addr{}, err
	}
	v4 = v4.Unmap()
	if !v4.Is4() {
		return netip.Addr{}, errors.New("only an IPv4 address has a NAT64 address")
	}
	out := prefix.Masked().Addr().As16()
	four := v4.As4()
	// Where the four bytes of v4 go for each prefix length. Byte 8 is the
	// "u" octet and is always skipped.
	var at [4]int
	switch prefix.Bits() {
	case 32:
		at = [4]int{4, 5, 6, 7}
	case 40:
		at = [4]int{5, 6, 7, 9}
	case 48:
		at = [4]int{6, 7, 9, 10}
	case 56:
		at = [4]int{7, 9, 10, 11}
	case 64:
		at = [4]int{9, 10, 11, 12}
	case 96:
		at = [4]int{12, 13, 14, 15}
	}
	for i, b := range four {
		out[at[i]] = b
	}
	return netip.AddrFrom16(out), nil
}

// Translates reports whether a is an address a NAT64 gateway should be
// asked to reach: a public IPv4 address. Loopback, private, link-local,
// shared (100.64.0.0/10), multicast and unspecified addresses are not.
// RFC 6052 section 3.1 forbids the well-known prefix for private ones, and
// a gateway on the internet cannot reach the others for this device.
func Translates(a netip.Addr) bool {
	a = a.Unmap()
	if !a.Is4() || !a.IsGlobalUnicast() || a.IsPrivate() {
		return false
	}
	return !shared.Contains(a)
}

// shared is the carrier-grade NAT range of RFC 6598.
var shared = netip.MustParsePrefix("100.64.0.0/10")
