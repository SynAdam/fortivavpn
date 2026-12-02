#!/usr/bin/env bash
#
# Refuses routing data the iOS app may not ship.
#
#   ios/core/check_geo.sh FOLDER...
#
# The geoip.dat and geosite.dat the Android, Windows and macOS builds ship
# come from Loyalsoldier/v2ray-rules-dat and are GPL-3.0
# (THIRD-PARTY-NOTICES.md, "Routing data"). The iOS app is not GPL, so it
# may not ship them or anything cut from them (LICENSING.md, "The iOS
# build"). This script looks at every .dat file under each FOLDER and
# fails when one:
#
#   - is byte for byte the GPL file windows/core/stage.sh stages, or
#   - has no line in geo-sources.txt, the record of the routing data built
#     from permissively licensed sources for the iOS app.
#
# It also fails when a line of geo-sources.txt names the GPL source
# (Loyalsoldier or v2ray-rules-dat). windows/core/cmd/geobuild builds the
# iOS files, ios/core/geo/geoip.dat and geosite.dat, and writes their
# lines. Folders named .src (staged sources) are skipped, and so is
# Flutter.framework/icudtl.dat, Flutter's Unicode data, which every
# Flutter app carries and which is not routing data.
#
# ios/core/build.sh runs it on ios/ and on the framework it builds. The
# Xcode build of the app runs it on the app bundle, the extension's
# resources included, once the app carries the core (design PR 11).
#
# Exits 1 when a file is refused, 2 on wrong use.
#
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
readonly SOURCES="$here/geo-sources.txt"
readonly STAGED="$here/../../windows/core/.assets"

if [[ $# -eq 0 ]]; then
  echo "usage: check_geo.sh FOLDER..." >&2
  exit 2
fi

sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }

# The hashes of the GPL files, when stage.sh has staged them on this Mac.
gpl=()
for f in "$STAGED/geoip.dat" "$STAGED/geosite.dat"; do
  [[ -f "$f" ]] && gpl+=("$(sha256 "$f")")
done

# A record may never name the GPL source, whatever its hash.
if grep -v '^[[:space:]]*#' "$SOURCES" | grep -qi 'loyalsoldier\|v2ray-rules-dat'; then
  echo "check_geo.sh: ios/core/geo-sources.txt records routing data from Loyalsoldier/v2ray-rules-dat, which is GPL-3.0" >&2
  exit 1
fi

# The recorded hashes: the first word of each line that is not a comment.
recorded=$(grep -v '^[[:space:]]*#' "$SOURCES" | awk 'NF {print $1}' || true)

refused=0
checked=0
for folder in "$@"; do
  if [[ ! -d "$folder" ]]; then
    echo "check_geo.sh: no folder $folder" >&2
    exit 2
  fi
  while IFS= read -r -d '' file; do
    checked=$((checked + 1))
    sum=$(sha256 "$file")
    if [[ ${#gpl[@]} -gt 0 ]] && printf '%s\n' "${gpl[@]}" | grep -qx "$sum"; then
      printf '  refused: %s is the GPL-3.0 routing data of the other builds\n' "$file"
      refused=$((refused + 1))
    elif ! grep -qx "$sum" <<<"$recorded"; then
      printf '  refused: %s has no permissive source in ios/core/geo-sources.txt\n' "$file"
      refused=$((refused + 1))
    fi
  done < <(find "$folder" -name .src -prune -o -type f -iname '*.dat' -not -path '*/Flutter.framework/icudtl.dat' -print0)
done

if [[ $refused -gt 0 ]]; then
  printf 'check_geo.sh: %d of %d routing data file(s) may not ship in the iOS app\n' "$refused" "$checked" >&2
  exit 1
fi
printf 'check_geo.sh: %d routing data file(s), none refused\n' "$checked"
