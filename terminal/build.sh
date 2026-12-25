#!/usr/bin/env bash
#
# Builds Fortiva for the terminal into terminal/dist/:
#
#   fortiva-terminal-<os>-<arch>.tar.gz   a folder fortiva-terminal/ with the
#                                          program, its routing data, the
#                                          licence and the README
#   fortiva-terminal-SHA256SUMS           for all of them
#
# <os>-<arch> is linux-amd64, linux-arm64, darwin-amd64 or darwin-arm64.
#
#   ./build.sh                          every target
#   ./build.sh linux-amd64 darwin-arm64 only these
#
# Cross-compiles from any platform. The relays the app is built with are
# read from lib/api/built_in.dart and passed to the compiler, as
# router/build.sh does; they are never written to a file here. In the
# public copy that file holds none, and the program then reaches the
# backend directly and through the relays the backend sends.
set -euo pipefail

cd "$(dirname "$0")"
root=$(cd .. && pwd)
core="$root/windows/core"

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

targets=("$@")
[[ ${#targets[@]} -gt 0 ]] || targets=(linux-amd64 linux-arm64 darwin-amd64 darwin-arm64)
for t in "${targets[@]}"; do
  case "$t" in linux-amd64|linux-arm64|darwin-amd64|darwin-arm64) ;; *) die "unknown target $t" ;; esac
done

command -v go >/dev/null || die "go not found"
command -v python3 >/dev/null || die "python3 not found"

"$core/stage.sh"
if [[ -z "${GOTOOLCHAIN:-}" ]]; then
  export GOTOOLCHAIN="$(awk '$1=="toolchain"{print $2}' "$core/go.mod")"
fi

version=$(awk '$1=="version:"{print $2; exit}' "$root/pubspec.yaml")
version=${version%%+*}
[[ -n "$version" ]] || die "no version in pubspec.yaml"

sha256() {
  if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

# tgz OUT DIR NAMES...: a gzipped tar of NAMES inside DIR, with no owner of
# the builder's. GNU tar on Linux, bsdtar on macOS.
tgz() {
  local out=$1 dir=$2; shift 2
  if tar --version 2>/dev/null | grep -q GNU; then
    (cd "$dir" && tar --owner=0 --group=0 --numeric-owner -czf "$out" "$@")
  else
    (cd "$dir" && COPYFILE_DISABLE=1 tar --no-xattrs --uid 0 --gid 0 -czf "$out" "$@")
  fi
}

# The relays, as the JSON the agent reads (internal/agent builtinRelays),
# the same way router/build.sh reads them.
relays=$(python3 - "$root/lib/api/built_in.dart" <<'PY'
import json, re, sys
src = open(sys.argv[1], encoding="utf-8").read()
pins = dict(re.findall(r"static const (_\w+)\s*=\s*'([0-9a-fA-F]{64})';", src))
out = []
block = re.search(r"static const relays\s*=\s*<[^>]*>\[(.*?)\];", src, re.S)
for url, pin in re.findall(r"\(url:\s*'([^']+)',\s*pin:\s*([^)]+?)\s*\)", block.group(1) if block else ""):
    pin = pin.strip()
    pin = pins.get(pin, pin.strip("'"))
    if re.fullmatch(r"[0-9a-fA-F]{64}", pin) and url.startswith("https://"):
        out.append({"url": url, "pin": pin.lower()})
print(json.dumps(out, separators=(",", ":")))
PY
)
relay_count=$(python3 -c 'import json,sys; print(len(json.loads(sys.argv[1])))' "$relays")
log "fortiva-terminal $version, $relay_count built-in relays"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The routing data, cut to the lists the tunnel's rules name, and every
# country's addresses packed (countries.dat.gz), as the router ships it.
(cd "$core" && go run ./cmd/geotrim -in .assets -out "$work/geo")

dist="$PWD/dist"
rm -rf "$dist"
mkdir -p "$dist"

for t in "${targets[@]}"; do
  goos=${t%-*}; goarch=${t#*-}
  log "building for $goos/$goarch"
  tree="$work/$t/fortiva-terminal"
  mkdir -p "$tree"
  bin="$tree/fortiva-terminal"
  # -checklinkname=0: the core's TUN inbound, linked in though this build
  # never adds it, reaches runtime.procyield through go:linkname, as in the
  # router and Windows builds.
  (cd "$core" && GOOS="$goos" GOARCH="$goarch" CGO_ENABLED=0 go build \
    -trimpath \
    -ldflags="-s -w -buildid= -checklinkname=0 -X main.version=$version -X github.com/fortiva/fortiva-vpn-clients/windows/core/internal/agent.builtinRelays=$relays" \
    -o "$bin" ./cmd/fortiva-terminal)

  # --- verify -------------------------------------------------------------
  go version -m "$bin" > "$work/$t/buildinfo"
  grep -q "GOOS=$goos" "$work/$t/buildinfo" || die "$t: not built for $goos"
  grep -q "GOARCH=$goarch" "$work/$t/buildinfo" || die "$t: not built for $goarch"
  replaced=$(awk '$1=="dep" && $2=="github.com/xtls/xray-core" {getline; if ($1=="=>") print $2}' "$work/$t/buildinfo")
  [[ "$replaced" == "../../android/core/.src/xray-core" ]] || \
    die "$t: xray-core does not come from android/core/.src (the patched source): ${replaced:-not replaced}"
  strings -a "$bin" > "$work/$t/strings"
  for needle in xtls-rprx-vision autoselect reality; do
    grep -q -- "$needle" "$work/$t/strings" || die "$t: the program lacks $needle"
  done

  # --- the folder ---------------------------------------------------------
  cp "$work/geo/geoip.dat" "$work/geo/geosite.dat" "$work/geo/countries.dat.gz" "$tree/"
  cp "$root/LICENSE" "$tree/LICENSE"
  cp README.md "$tree/README.md"
  echo "$version" > "$tree/VERSION"
  find "$tree" -type d -exec chmod 755 {} +
  find "$tree" -type f -exec chmod 644 {} +
  chmod 755 "$bin"
  tgz "$dist/fortiva-terminal-$t.tar.gz" "$work/$t" ./fortiva-terminal
done

(cd "$dist" && for f in *; do [[ "$f" == fortiva-terminal-SHA256SUMS ]] || echo "$(sha256 "$f")  $f"; done > fortiva-terminal-SHA256SUMS)
log "done:"
ls -la "$dist"
