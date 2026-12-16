#!/usr/bin/env bash
#
# Scans a built iOS app (a .app, an .xcarchive, or an .ipa) for what must
# never ship in it, and fails on the first kind found:
#
#   - a name listed in tool/ios_scan_names.txt, in any case. The public
#     copy leaves that file out, and the scan then says it skipped these
#     names. A checkout with tool/public_export.py must have the list;
#   - GPL code: sing and sing-shadowsocks (Shadowsocks 2022) and Psiphon,
#     and the GPL routing data of the other builds (Loyalsoldier, and
#     check_geo.sh on the app);
#   - an address of a site in Iran, or a name the other builds hold for a
#     site, an app or an operator there. Apple follows the U.S. sanctions
#     rules, and the App Store takes no app that holds a link to a site in
#     a country under U.S. embargo (ios/README.md, "No address of a site
#     in Iran"). The routing data is left out: its lists of sites are
#     names to match, and check_geo.sh checks those files by their sums;
#   - a path of the machine that built it, /Users/<name> or /home/<name>
#     (a release is built in /Users/Shared, ios/build.sh);
#   - a Mach-O binary that imports mach_vm_region or proc_regionfilename
#     (nm -u). The iOS SDK declares neither, and Apple's upload check for
#     non-public APIs may refuse an app that calls them. Go's profile
#     writer does (ios/core/patches/xray-metrics-no-pprof.patch).
#
#   bash ios/scan_build.sh build/ios/iphoneos/Runner.app
#
# Exits 1 when anything is found, 2 on wrong use or a missing name list.
#
set -euo pipefail

[[ $# -eq 1 && -e "$1" ]] || { echo "usage: scan_build.sh APP|XCARCHIVE|IPA" >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
target="$1"

if [[ "$target" == *.ipa ]]; then
  unpacked=$(mktemp -d)
  trap 'rm -rf "$unpacked"' EXIT
  ditto -x -k "$target" "$unpacked"
  target="$unpacked"
fi

found=0
check() {
  local what=$1; shift
  local hits
  hits=$(grep -r -a -l "$@" "$target" 2>/dev/null || true)
  if [[ -n "$hits" ]]; then
    printf '  found %s in:\n%s\n' "$what" "$(sed 's/^/    /' <<<"$hits")"
    found=1
  else
    printf '  no %s\n' "$what"
  fi
}

echo "scan_build.sh: $(basename "$1")"
names_file="$here/../tool/ios_scan_names.txt"
if [[ -f "$names_file" ]]; then
  names=$(grep -v -e '^#' -e '^[[:space:]]*$' "$names_file" || true)
  [[ -n "$names" ]] || { echo "scan_build.sh: tool/ios_scan_names.txt lists no name" >&2; exit 2; }
  check "name from tool/ios_scan_names.txt" -i -F -e "$names"
elif [[ -f "$here/../tool/public_export.py" ]]; then
  echo "scan_build.sh: tool/ios_scan_names.txt is missing from this checkout" >&2
  exit 2
else
  printf '  names of tool/ios_scan_names.txt not checked: the public copy leaves the file out\n'
fi
check "sing (GPL)" -e 'sagernet/sing'
check "Psiphon (GPL)" -i -e 'psiphon-labs' -e 'psiphon-tunnel-core'
check "the GPL routing data's source" -e 'Loyalsoldier' -e 'v2ray-rules-dat'
# An address of a site in Iran: a host name that ends in one of Iran's two
# top-level domains (.ir, and the ASCII form of its Persian one). A bare
# host is read in lower case, as code writes one, with three characters or
# more before the dot, so that bytes that are no text do not match by
# chance. A link with its scheme is read in any case and at any length.
# Then the names the other builds hold, which Platform.isIOS leaves out of
# this one (lib/core/store_rules.dart, asksSitesInIran): the home site
# outside Iran's top-level domains, the state platforms' domains and
# Android packages, and the operators with their access point names. Each
# is read as the app's code spells it, capitals included: read in any
# case, "divar" and "rightel" are parts of names in Flutter's own symbol
# files (divArgs, rightElement). The address check above finds the other
# home site and every domain under Iran's top-level domains.
not_routing=(--exclude=geoip.dat --exclude=geosite.dat)
in_iran=(
  -e '[a-z0-9-]{3,}\.(ir|xn--mgba3a4f16a)([^a-z0-9.-]|$)'
  -e '[hH][tT][tT][pP][sS]?://[A-Za-z0-9.-]+\.([iI][rR]|[xX][nN]--[mM][gG][bB][aA]3[aA]4[fF]16[aA])([^A-Za-z0-9.-]|$)'
)
# Read as bytes (LC_ALL=C): every pattern here is ASCII, and a binary is no
# text in any encoding.
sites=$(LC_ALL=C grep -r -a -o -h -E "${not_routing[@]}" "${in_iran[@]}" "$target" 2>/dev/null \
  | LC_ALL=C sed -E 's/[^A-Za-z0-9.-]$//' | sort | uniq -c || true)
if [[ -n "$sites" ]]; then
  printf '  found an address under a top-level domain of Iran:\n%s\n' "$(sed 's/^/    /' <<<"$sites")"
  printf '  in:\n%s\n' "$(LC_ALL=C grep -r -a -l -E "${not_routing[@]}" "${in_iran[@]}" "$target" 2>/dev/null | sed 's/^/    /')"
  found=1
else
  printf '  no address under a top-level domain of Iran\n'
fi
LC_ALL=C check "name of a site, an app or an operator in Iran" -F "${not_routing[@]}" \
  -e 'digikala' \
  -e 'eitaa' -e 'rubika' -e 'iranlms' -e 'bale.ai' -e 'igap.net' -e 'net.iGap' \
  -e 'ir.resaneh1.iptv' -e 'ir.nasim' -e 'ir.medu.shad' -e 'app.rbmain' -e 'mobi.mmdt' \
  -e 'Irancell' -e 'irancell' -e 'Hamrah Aval' -e 'hamrah aval' -e 'hamrahe av' \
  -e 'Rightel' -e 'ir rightel' -e 'mcinet'
# A home folder: /Users/<name>/ or /home/<name>/. /Users/Shared is no one's.
homes=$(grep -r -a -o -h -E '/Users/[A-Za-z0-9._-]+/|/home/[a-z][A-Za-z0-9._-]*/' "$target" 2>/dev/null \
  | grep -v '^/Users/Shared/$' | sort | uniq -c || true)
if [[ -n "$homes" ]]; then
  printf '  found a home folder path:\n%s\n' "$(sed 's/^/    /' <<<"$homes")"
  found=1
else
  printf '  no home folder path\n'
fi
# Functions the iOS SDK does not declare, imported by any Mach-O file.
undeclared=(_mach_vm_region _proc_regionfilename)
binaries=0
imports=""
while IFS= read -r -d '' f; do
  kind=$(file -b "$f" 2>/dev/null || true)
  [[ "$kind" == *Mach-O* ]] || continue
  binaries=$((binaries + 1))
  imported=$(nm -u "$f" 2>/dev/null | awk '{print $NF}' || true)
  for symbol in "${undeclared[@]}"; do
    if grep -qxF "$symbol" <<<"$imported"; then
      imports+="    ${f#"$target"/}: ${symbol#_}"$'\n'
    fi
  done
done < <(find "$target" -type f -print0)
if [[ -n "$imports" ]]; then
  printf '  found an import the iOS SDK does not declare:\n%s' "$imports"
  found=1
else
  printf '  no import of %s in %d Mach-O files\n' "$(printf '%s ' "${undeclared[@]#_}" | sed 's/ $//; s/ / or /')" "$binaries"
fi
bash "$here/core/check_geo.sh" "$target" || found=1

if [[ $found == 1 ]]; then
  echo "scan_build.sh: refused" >&2
  exit 1
fi
echo "scan_build.sh: clean"
