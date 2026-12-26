#!/usr/bin/env bash
#
# Writes the licence notices of what FortivaCore ships, for the iOS app to
# carry and show (design PR 11; THIRD-PARTY-NOTICES.md, "iOS"):
#
#   ios/core/notices.sh OUT
#
# OUT gets the routing data's credits and licences, then every Go module
# FortivaCore is built from, each with the full text of its own licence
# and NOTICE files as the module carries them, then the Go standard
# library's licence and the GNU GPL 3.0, whose text the LGPL-3.0 of
# juju/ratelimit asks to travel with it. build.sh puts the file in the
# framework as Notices.txt, and the app shows it on its licences page.
#
# The text names no other platform: App Review refuses an app that does.
# Run from build.sh, after stage.sh, with the same Go.
#
set -euo pipefail

readonly OUT="$1"
readonly HERE="$(cd "$(dirname "$0")" && pwd)"
readonly ROOT="$HERE/../.."
readonly CORE="$ROOT/windows/core"
readonly MODFILE="$HERE/.src/go.ios.mod"
readonly TAGS="fortiva_nogpl,http2legacy"

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

rule() { printf '\n%s\n%s\n\n' "$1" "$(printf '%*s' "${#1}" '' | tr ' ' '=')"; }

modules=$(cd "$CORE" && GOOS=ios GOARCH=arm64 CGO_ENABLED=1 GOFLAGS= go list -modfile="$MODFILE" -tags "$TAGS" -deps \
  -f '{{with .Module}}{{if not .Main}}{{.Path}}|{{.Version}}|{{if .Replace}}{{.Replace.Dir}}{{else}}{{.Dir}}{{end}}{{end}}{{end}}' ./apple \
  | sort -u) || die "go list failed"
[[ -n "$modules" ]] || die "no modules listed"
goroot=$(cd "$CORE" && go env GOROOT)

{
  cat <<'EOF'
Fortiva VPN: notices
====================

Copyright (c) 2026 The Fortiva Authors. All rights reserved.

The tunnel of this app is built from the software and data below. Each
keeps its own licence, given in full under its name.

Xray-core and REALITY are under the Mozilla Public License 2.0. Fortiva
changes Xray-core only with patches, which are themselves under the MPL
2.0, and publishes them with the source of the app at
https://github.com/SynAdam/fortivavpn. Every file the patches do not
change, and REALITY, are shipped unmodified; their source is at
https://github.com/XTLS/Xray-core and https://github.com/XTLS/REALITY.

Fortiva also changes golang.org/x/net and gRPC (google.golang.org/grpc)
with patches, published in the same place under the licences of the
files they change. Each gRPC file a patch changes says so at its top.
EOF

  rule "Routing data"
  cat <<'EOF'
Each country's address ranges: IP to Country Lite by DB-IP, November 2026
release, licensed under the Creative Commons Attribution 4.0 International
License (https://creativecommons.org/licenses/by/4.0/). IP Geolocation by
DB-IP, https://db-ip.com. Fortiva keeps each country's IPv4 ranges, joined
into prefixes, and its IPv6 ranges only when it has no IPv4 range.

Local names, Iranian and Russian sites and adult sites: the lists PRIVATE,
CATEGORY-IR, CATEGORY-RU and CATEGORY-PORN of v2fly/domain-list-community
(https://github.com/v2fly/domain-list-community), kept unchanged apart from
their order, with Iran's two top-level domains added. Its licence:

MIT License

Copyright (c) 2018-2019 V2Ray

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

Local addresses and Iran's top-level domains: written by the Fortiva authors
from the IANA special-purpose address registries and the IANA root zone
database.
EOF

  while IFS='|' read -r path version dir; do
    [[ -n "$path" ]] || continue
    rule "$path $version"
    files=$(find "$dir" -maxdepth 1 -type f \( -iname 'licen[cs]e*' -o -iname 'copying*' -o -iname 'notice*' \) | LC_ALL=C sort)
    [[ -n "$files" ]] || die "$path has no licence file"
    while IFS= read -r f; do
      [[ "$(basename "$f")" == *.go ]] && continue
      printf -- '-- %s --\n\n' "$(basename "$f")"
      cat "$f"
      printf '\n'
    done <<<"$files"
  done <<<"$modules"

  rule "The Go standard library"
  cat "$goroot/LICENSE"

  rule "GNU General Public License, version 3"
  printf 'The GNU Lesser General Public License 3.0 of juju/ratelimit, above, is a\n'
  printf 'set of additional permissions to this licence, so its text travels too.\n\n'
  cat "$ROOT/LICENSE"
} > "$OUT"

# Nothing of the machine that built it, and no other platform's name.
if grep -qi -e '/Users/' -e "$HOME" "$OUT"; then die "the notices hold a path of this machine"; fi
if grep -qiw 'android' "$OUT"; then die "the notices name another platform: $(grep -niw android "$OUT" | head -3)"; fi
grep -q "GNU LESSER GENERAL PUBLIC LICENSE" "$OUT" || die "the notices lack the LGPL-3.0 text"
grep -q "Mozilla Public License" "$OUT" || die "the notices lack the MPL-2.0 text"
grep -q "Apache License" "$OUT" || die "the notices lack the Apache License 2.0 text"
printf 'notices.sh: %s modules, %s bytes\n' "$(wc -l <<<"$modules" | tr -d ' ')" "$(wc -c <"$OUT" | tr -d ' ')"
