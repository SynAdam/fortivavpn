// Copyright (C) 2026 The Fortiva Authors. GPL-3.0-or-later, with the
// additional terms under section 7 in LICENSING.md.

package main

import (
	"fmt"
	"io"
	"math/big"
	"net/netip"
	"os"
	"path/filepath"
	"strings"

	"google.golang.org/protobuf/proto"

	"github.com/xtls/xray-core/common/geodata"
)

// printComparison prints, for each list, how the built one differs from
// the one in dir's geoip.dat and geosite.dat: for addresses, how many each
// covers and how many both do; for sites, how many rules each has and how
// many are in only one. It reads the other files and prints counts only,
// so it can compare against the GPL-3.0 files of the other builds without
// copying anything from them.
func printComparison(w io.Writer, b *built, dir string) error {
	var ips geodata.GeoIPList
	if err := loadProto(filepath.Join(dir, geoipFile), &ips); err != nil {
		return err
	}
	var sites geodata.GeoSiteList
	if err := loadProto(filepath.Join(dir, geositeFile), &sites); err != nil {
		return err
	}
	fmt.Fprintf(w, "built from the pinned sources, compared with %s\n\n", dir)
	fmt.Fprintln(w, "geoip       prefixes (ours / theirs)   IPv4 addresses: ours / theirs / both     IPv6 /64s: ours / theirs / both")
	for _, code := range ipLists {
		ours := ipEntry(b.ips, code)
		theirs := ipEntry(&ips, code)
		if theirs == nil {
			fmt.Fprintf(w, "%-11s %d / none\n", code, len(ours.Cidr))
			continue
		}
		o, t := rangesOf(ours), rangesOf(theirs)
		fmt.Fprintf(w, "%-11s %d / %d   %s / %s / %s   %s / %s / %s\n", code, len(ours.Cidr), len(theirs.Cidr),
			count(o, true, 0), count(t, true, 0), count(intersect(o, t), true, 0),
			count(o, false, 64), count(t, false, 64), count(intersect(o, t), false, 64))
	}
	fmt.Fprintln(w, "\ngeosite         rules (ours / theirs)   in both   only ours   only theirs")
	for _, code := range siteLists {
		ours := siteEntry(b.sites, code)
		theirs := siteEntry(&sites, code)
		if theirs == nil {
			fmt.Fprintf(w, "%-15s %d / none\n", code, len(ours.Domain))
			continue
		}
		o, t := ruleSet(ours), ruleSet(theirs)
		both := 0
		for k := range o {
			if t[k] {
				both++
			}
		}
		fmt.Fprintf(w, "%-15s %d / %d   %d   %d   %d\n", code, len(o), len(t), both, len(o)-both, len(t)-both)
		for _, kind := range []geodata.Domain_Type{geodata.Domain_Domain, geodata.Domain_Full, geodata.Domain_Substr, geodata.Domain_Regex} {
			oc, tc := typeCount(o, kind), typeCount(t, kind)
			if oc+tc > 0 {
				fmt.Fprintf(w, "  %-13s %d / %d\n", strings.ToLower(kind.String()), oc, tc)
			}
		}
	}
	return nil
}

func loadProto(path string, m proto.Message) error {
	data, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	if err := proto.Unmarshal(data, m); err != nil {
		return fmt.Errorf("%s: %w", path, err)
	}
	return nil
}

func ipEntry(l *geodata.GeoIPList, code string) *geodata.GeoIP {
	for _, e := range l.Entry {
		if strings.EqualFold(e.Code, code) {
			return e
		}
	}
	return nil
}

func siteEntry(l *geodata.GeoSiteList, code string) *geodata.GeoSite {
	for _, e := range l.Entry {
		if strings.EqualFold(e.Code, code) {
			return e
		}
	}
	return nil
}

func rangesOf(e *geodata.GeoIP) []addrRange {
	var ps []netip.Prefix
	for _, c := range e.Cidr {
		a, ok := netip.AddrFromSlice(c.Ip)
		if !ok {
			continue
		}
		if p, err := a.Unmap().Prefix(int(c.Prefix)); err == nil {
			ps = append(ps, p)
		}
	}
	return merge(prefixRanges(ps))
}

// intersect is the addresses in both a and b, which merge has sorted and
// joined.
func intersect(a, b []addrRange) []addrRange {
	var out []addrRange
	i, j := 0, 0
	for i < len(a) && j < len(b) {
		x, y := a[i], b[j]
		if x.first.Is4() == y.first.Is4() {
			first, last := x.first, x.last
			if first.Less(y.first) {
				first = y.first
			}
			if y.last.Less(last) {
				last = y.last
			}
			if !last.Less(first) {
				out = append(out, addrRange{first, last})
			}
		}
		if x.last.Less(y.last) {
			i++
		} else {
			j++
		}
	}
	return out
}

// count is how many addresses of one family rs covers, in blocks of
// 2^(bits of the family - unit) addresses: unit 0 counts single IPv4
// addresses, unit 64 counts IPv6 /64s.
func count(rs []addrRange, v4 bool, unit int) string {
	total := new(big.Int)
	for _, r := range rs {
		if r.first.Is4() != v4 {
			continue
		}
		f := new(big.Int).SetBytes(r.first.AsSlice())
		l := new(big.Int).SetBytes(r.last.AsSlice())
		total.Add(total, l.Sub(l, f).Add(l, big.NewInt(1)))
	}
	if !v4 {
		total.Rsh(total, uint(128-unit))
	}
	return total.String()
}

type ruleKey struct {
	kind  geodata.Domain_Type
	value string
}

func ruleSet(e *geodata.GeoSite) map[ruleKey]bool {
	out := map[ruleKey]bool{}
	for _, d := range e.Domain {
		out[ruleKey{d.Type, strings.ToLower(d.Value)}] = true
	}
	return out
}

func typeCount(set map[ruleKey]bool, kind geodata.Domain_Type) int {
	n := 0
	for k := range set {
		if k.kind == kind {
			n++
		}
	}
	return n
}
