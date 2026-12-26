#!/usr/bin/env bash
#
# Builds FortivaCore.xcframework, the tunnel core of the iOS app, from
# source: the binding in windows/core/apple, with the iOS copy of the
# patched Xray-core (stage.sh). Output, in ios/core/dist/ (ignored by git):
#
#   FortivaCore.xcframework   a dynamic framework for the iPhone (ios-arm64)
#                             and for the simulator (ios-arm64-simulator),
#                             each with its dSYM, made before the binary is
#                             stripped
#   checksums.txt             what it was built from, and the SHA-256 of each
#                             binary, to compare with a second build
#   inputs.sha256             inputs.sh's sum of the sources, written last,
#                             once every check passed; xcode.sh builds again
#                             when the sources no longer match it
#
#   ios/core/build.sh
#
# The framework is not committed: the public copy refuses Git LFS files and
# files larger than GitHub takes, and the build needs only this repository,
# Go and Xcode. The Mac that builds an iOS release runs this first.
#
# It refuses a framework that holds GPL code (sagernet/sing), a path of the
# machine that built it, or a slice for the wrong platform, or that lacks
# REALITY, Vision, the autoselect outbound, the TUN inbound, the finalmask
# fragment, x/net's own HTTP/2 Transport with the x-net patches, or one of
# the four functions. It refuses a binding that links
# main/distro/all or net/http/pprof, and a framework that calls
# mach_vm_region or proc_regionfilename, which the iOS SDK does not declare
# (patches/xray-metrics-no-pprof.patch). It also runs windows/core's Go
# tests and the patches' own tests on the iOS copy of the core (Xray-core's
# patched packages, its gRPC transport among them, golang.org/x/net's http2
# package and google.golang.org/grpc's transport), calls each
# function through the C interface on this Mac, and links a test program
# against both slices. Last, check_geo.sh refuses routing data under ios/
# or in the framework that the iOS app may not ship (the GPL-3.0 geoip.dat
# and geosite.dat of the other builds, or any without a recorded
# permissive source).
#
set -euo pipefail

cd "$(dirname "$0")"
readonly HERE="$PWD"
readonly CORE="$HERE/../../windows/core"
readonly MODFILE="$HERE/.src/go.ios.mod"
# fortiva_nogpl: patches/xray-nogpl-ss2022.patch. http2legacy: from Go 1.27,
# golang.org/x/net's HTTP/2 Transport wraps net/http's, which the x-net
# patches do not change; with the tag x/net keeps its own Transport, the one
# they patch (golang.org/x/net/http2/README.md).
readonly TAGS="fortiva_nogpl,http2legacy"
readonly MIN_IOS="17.0"
readonly NAME="FortivaCore"
readonly BUNDLE_ID="com.example.fortivavpn.FortivaCore"
readonly OUT="$HERE/dist"
readonly EXPORTS=(_FortivaInit _FortivaCall _FortivaAttachTun _FortivaFree)
# Functions the iOS SDK does not declare, which Go's profile writer calls
# (runtime/pprof/vminfo_darwin.go). Apple's upload check for non-public APIs
# may refuse a binary that imports them.
readonly UNDECLARED=(_mach_vm_region _proc_regionfilename)

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

command -v go >/dev/null || die "go not found"
command -v xcrun >/dev/null || die "Xcode not found"
xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1 || die "Xcode has no iPhone SDK"
for tool in xcodebuild plutil shasum strings otool nm ar; do
  command -v "$tool" >/dev/null || die "$tool not found"
done

# The toolchain windows/core/go.mod pins, so the build does not depend on
# the Go installed.
if [[ -z "${GOTOOLCHAIN:-}" ]]; then
  export GOTOOLCHAIN="$(awk '$1=="toolchain"{print $2}' "$CORE/go.mod")"
fi
# Only what this script passes.
export GOFLAGS=""
# An SDK or deployment target from the caller (an Xcode build phase sets
# them) would make clang build the Mac's cgo objects for another platform,
# and Go's build cache would keep those objects as the Mac's.
unset SDKROOT IPHONEOS_DEPLOYMENT_TARGET MACOSX_DEPLOYMENT_TARGET TVOS_DEPLOYMENT_TARGET \
  WATCHOS_DEPLOYMENT_TARGET XROS_DEPLOYMENT_TARGET CC CXX CFLAGS LDFLAGS CPATH LIBRARY_PATH

sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }
size() { du -sh "$1" | cut -f1 | tr -d ' '; }

version=$(awk '$1=="version:"{print $2; exit}' ../../pubspec.yaml)
[[ "$version" =~ ^([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)$ ]] || die "pubspec.yaml version $version is not X.Y.Z+N"
readonly SHORT_VERSION="${BASH_REMATCH[1]}" BUILD_NUMBER="${BASH_REMATCH[2]}"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# --- 1. the core ---------------------------------------------------------------
./stage.sh
# The sum of the sources this build starts from (xcode.sh).
inputs=$(./inputs.sh)
# The licence notices of everything the framework holds, which the app
# carries and shows (notices.sh).
./notices.sh "$work/Notices.txt" || die "the notices could not be written"

# The packages LICENSING.md must name before a release (licence_hold.sh) are
# exactly the ones of windows/core the binding is built from.
log "checking that licence_hold.sh names every windows/core package of the binding"
module=$(awk '$1=="module"{print $2; exit}' "$CORE/go.mod")
imported=$(cd "$CORE" && GOOS=ios GOARCH=arm64 CGO_ENABLED=1 go list -modfile="$MODFILE" -tags "$TAGS" \
  -deps -f '{{if not .Standard}}{{.ImportPath}}{{end}}' ./apple) || die "go list failed on the binding"
imported=$(sed -n "s|^$module/||p" <<<"$imported" | LC_ALL=C sort)
named=$(./licence_hold.sh --packages | LC_ALL=C sort)
[[ -n "$imported" && "$imported" == "$named" ]] || \
  die "the binding is built from these windows/core packages: $(echo $imported); licence_hold.sh names: $(echo $named). Update licence_hold.sh, and LICENSING.md's \"The shared code\", to match"

# The binding registers only the Xray-core features the engine imports
# (windows/core/internal/engine/features.go), and links no Go profiler.
log "checking that the binding links no Xray-core distro and no net/http/pprof"
deps=$(cd "$CORE" && GOOS=ios GOARCH=arm64 CGO_ENABLED=1 go list -modfile="$MODFILE" -tags "$TAGS" -deps ./apple) \
  || die "go list failed on the binding"
if grep -E '^github\.com/xtls/xray-core/main/distro/' <<<"$deps"; then
  die "the binding links a main/distro package; import features in windows/core/internal/engine/features.go"
fi
grep -qxF "net/http/pprof" <<<"$deps" && die "the binding links net/http/pprof (ios/core/patches/xray-metrics-no-pprof.patch)"

# --- 2. tests ------------------------------------------------------------------
log "testing windows/core on the iOS core"
(cd "$CORE" && ./stage.sh >/dev/null && go test -modfile="$MODFILE" -tags "$TAGS" -count=1 ./... | grep -v 'no test files') \
  || die "windows/core's tests fail on the iOS core"
# The Shadowsocks tests of infra/conf, the patch's own among them, and the
# TUN inbound's tests. The rest of infra/conf's tests need upstream's test
# data, which the module does not carry.
log "testing the patched packages in the iOS core"
(cd .src/xray-core && go test -tags "$TAGS" -count=1 -run Shadowsocks ./infra/conf \
  && go test -tags "$TAGS" -count=1 ./proxy/tun ./app/metrics) \
  || die "the iOS core's own tests fail"
# The gRPC patch's own test, with the rest of the gRPC transport's tests,
# with the module versions go.ios.mod builds the framework from.
log "testing the gRPC transport of the iOS core"
(cd "$CORE" && go test -modfile="$MODFILE" -tags "$TAGS" -count=1 github.com/xtls/xray-core/transport/internet/grpc) \
  || die "the iOS core's gRPC transport fails its tests"
# The x/net patches' own tests, with the rest of x/net's HTTP/2 tests, on the
# copy go.ios.mod builds the framework from.
log "testing the iOS copy of golang.org/x/net"
xnet_copy=$(cd "$CORE" && go list -modfile="$MODFILE" -m -f '{{with .Replace}}{{.Path}}{{end}}' golang.org/x/net)
[[ "$xnet_copy" == "../../ios/core/.src/x-net" ]] || \
  die "go.ios.mod builds golang.org/x/net from '$xnet_copy', not from ios/core/.src/x-net"
(cd "$CORE" && go test -modfile="$MODFILE" -tags "$TAGS" -count=1 golang.org/x/net/http2) \
  || die "the iOS copy of golang.org/x/net fails its tests"
# The gRPC patch's own tests, with the rest of gRPC's transport tests, on
# the copy go.ios.mod builds the framework from.
log "testing the iOS copy of google.golang.org/grpc"
grpc_copy=$(cd "$CORE" && go list -modfile="$MODFILE" -m -f '{{with .Replace}}{{.Path}}{{end}}' google.golang.org/grpc)
[[ "$grpc_copy" == "../../ios/core/.src/grpc" ]] || \
  die "go.ios.mod builds google.golang.org/grpc from '$grpc_copy', not from ios/core/.src/grpc"
(cd "$CORE" && go test -modfile="$MODFILE" -tags "$TAGS" -count=1 google.golang.org/grpc/internal/transport) \
  || die "the iOS copy of google.golang.org/grpc fails its tests"

# --- 3. the C interface on this Mac -------------------------------------------
log "calling each function through the C interface on this Mac"
(cd "$CORE" && CGO_ENABLED=1 go build -modfile="$MODFILE" -tags "$TAGS" -trimpath \
  -buildmode=c-archive -o "$work/mac/libfortivacore.a" ./apple) || die "the binding does not build for macOS"
xcrun clang -I "$CORE/apple" abi_check.c "$work/mac/libfortivacore.a" \
  -framework CoreFoundation -framework Security -lresolv -o "$work/mac/abi_check" \
  || die "abi_check does not link with the binding"
mkdir -p "$work/mac/state"
"$work/mac/abi_check" "$work/mac/state" || die "the C interface does not answer as it should"

# --- 4. the slices -------------------------------------------------------------
# slice NAME: the SDK and clang target of the iPhone slice or the simulator
# slice.
sdk_of() { [[ "$1" == "ios-arm64" ]] && echo iphoneos || echo iphonesimulator; }
target_of() { [[ "$1" == "ios-arm64" ]] && echo "arm64-apple-ios$MIN_IOS" || echo "arm64-apple-ios$MIN_IOS-simulator"; }
platform_of() { [[ "$1" == "ios-arm64" ]] && echo 2 || echo 7; }
plist_platform_of() { [[ "$1" == "ios-arm64" ]] && echo iPhoneOS || echo iPhoneSimulator; }

printf '%s\n' "${EXPORTS[@]}" > "$work/exports"
rm -rf "$OUT"
mkdir -p "$OUT" "$work/dSYMs"

for slice in ios-arm64 ios-arm64-simulator; do
  sdk=$(xcrun --sdk "$(sdk_of "$slice")" --show-sdk-path)
  clang=$(xcrun --sdk "$(sdk_of "$slice")" --find clang)
  flags="-isysroot $sdk -target $(target_of "$slice")"
  dir="$work/$slice"
  mkdir -p "$dir"

  log "building the $slice archive"
  # Debug information stays in for the dSYM; the binary is stripped after.
  (cd "$CORE" && GOOS=ios GOARCH=arm64 CGO_ENABLED=1 CC="$clang $flags" CGO_CFLAGS="$flags" CGO_LDFLAGS="$flags" \
    go build -modfile="$MODFILE" -tags "$TAGS" -trimpath -buildmode=c-archive -ldflags="-buildid=" \
    -o "$dir/libfortivacore.a" ./apple) || die "the $slice archive does not build"
  grep -q "FortivaAttachTun" "$dir/libfortivacore.h" || die "cgo's header lacks the binding's functions"

  # Every object of the archive must be marked for this slice's platform:
  # Xcode refuses an archive of mixed platforms.
  mkdir -p "$dir/objects"
  (cd "$dir/objects" && ar -x ../libfortivacore.a)
  want=$(platform_of "$slice")
  for o in "$dir/objects"/*.o; do
    got=$(otool -l "$o" | awk '/cmd LC_BUILD_VERSION/ {f = 1} f && $1 == "platform" {print $2; exit}')
    [[ "$got" == "$want" ]] || die "$slice: $(basename "$o") is for platform ${got:-none}, not $want"
  done

  log "linking $NAME.framework for $slice"
  fw="$dir/$NAME.framework"
  mkdir -p "$fw/Headers" "$fw/Modules"
  $clang $flags -dynamiclib \
    -install_name "@rpath/$NAME.framework/$NAME" \
    -compatibility_version 1 -current_version "$SHORT_VERSION" \
    -Wl,-exported_symbols_list,"$work/exports" \
    -Wl,-all_load "$dir/libfortivacore.a" \
    -framework CoreFoundation -framework Security -lresolv \
    -o "$fw/$NAME" || die "$slice: the framework does not link"
  # The dSYM is made from the archive's debug information before the strip.
  dsymutil "$fw/$NAME" -o "$work/dSYMs/$slice/$NAME.framework.dSYM" || die "$slice: dsymutil failed"
  strip -x "$fw/$NAME" || die "$slice: strip failed"

  cp "$CORE/apple/FortivaCore.h" "$fw/Headers/"
  cat > "$fw/Modules/module.modulemap" <<EOF
framework module $NAME {
  umbrella header "FortivaCore.h"
  export *
}
EOF
  cp PrivacyInfo.xcprivacy "$fw/"
  cp "$work/Notices.txt" "$fw/"
  plist="$fw/Info.plist"
  plutil -create xml1 "$plist"
  plutil -insert CFBundleDevelopmentRegion -string en "$plist"
  plutil -insert CFBundleExecutable -string "$NAME" "$plist"
  plutil -insert CFBundleIdentifier -string "$BUNDLE_ID" "$plist"
  plutil -insert CFBundleInfoDictionaryVersion -string 6.0 "$plist"
  plutil -insert CFBundleName -string "$NAME" "$plist"
  plutil -insert CFBundlePackageType -string FMWK "$plist"
  plutil -insert CFBundleShortVersionString -string "$SHORT_VERSION" "$plist"
  plutil -insert CFBundleVersion -string "$BUILD_NUMBER" "$plist"
  plutil -insert CFBundleSupportedPlatforms -array "$plist"
  plutil -insert CFBundleSupportedPlatforms -string "$(plist_platform_of "$slice")" -append "$plist"
  plutil -insert MinimumOSVersion -string "$MIN_IOS" "$plist"

  log "checking $NAME.framework for $slice"
  bin="$fw/$NAME"
  otool -D "$bin" | grep -q "^@rpath/$NAME.framework/$NAME$" || die "$slice: the install name is not @rpath"
  build=$(otool -l "$bin" | awk '/cmd LC_BUILD_VERSION/ {f = 1} f && ($1 == "platform" || $1 == "minos") {printf "%s ", $2} f && $1 == "minos" {exit}')
  [[ "$build" == "$want $MIN_IOS " ]] || die "$slice: built for platform and minimum '$build', want '$want $MIN_IOS'"
  exported=$(nm -gU "$bin" | awk '{print $3}' | sort | tr '\n' ' ')
  [[ "$exported" == "$(printf '%s\n' "${EXPORTS[@]}" | sort | tr '\n' ' ')" ]] || die "$slice: exports $exported"
  undefined=$(nm -u "$bin" | awk '{print $NF}') || die "$slice: nm -u failed"
  for symbol in "${UNDECLARED[@]}"; do
    grep -qxF "$symbol" <<<"$undefined" && die "$slice: the framework imports $symbol, which the iOS SDK does not declare"
  done
  strings -a "$dir/libfortivacore.a" > "$dir/strings"
  strings -a "$bin" >> "$dir/strings"
  # sing and sing-shadowsocks are GPL-3.0 (ios/core/patches/xray-nogpl-ss2022.patch).
  if grep -q "sagernet/sing" "$dir/strings"; then
    die "$slice: the framework holds GPL code: sagernet/sing"
  fi
  grep -qF "Shadowsocks 2022 is not in this build" "$dir/strings" || \
    die "$slice: built without the iOS core's patches (no fortiva_nogpl Shadowsocks)"
  grep -qF "golang.org/x/net/http2.(*clientStream).fortivaRefill" "$dir/strings" || \
    die "$slice: the core's HTTP/2 Transport is not x/net's own with the x-net patches (no http2legacy tag?)"
  for feature in realitySettings xtls-rprx-vision xray.proxy.autoselect xray.proxy.tun \
                 xray.transport.internet.finalmask.fragment FortivaAttachTun; do
    grep -qF -- "$feature" "$dir/strings" || die "$slice: the core has no '$feature'"
  done
  if strings -a "$bin" | grep -q -e "/Users/" -e "$HOME"; then
    die "$slice: the framework holds a path of this machine"
  fi

  # A program that calls the four functions links against the framework.
  $clang $flags -F "$dir" -framework "$NAME" -I "$fw/Headers" \
    -Wl,-rpath,@executable_path/Frameworks abi_check.c -o "$dir/abi_check" \
    || die "$slice: a program does not link against the framework"
done

# --- 5. the XCFramework ----------------------------------------------------------
log "making $NAME.xcframework"
xcodebuild -create-xcframework \
  -framework "$work/ios-arm64/$NAME.framework" \
  -debug-symbols "$work/dSYMs/ios-arm64/$NAME.framework.dSYM" \
  -framework "$work/ios-arm64-simulator/$NAME.framework" \
  -debug-symbols "$work/dSYMs/ios-arm64-simulator/$NAME.framework.dSYM" \
  -output "$OUT/$NAME.xcframework" >/dev/null || die "xcodebuild could not make the XCFramework"

# --- 6. routing data -------------------------------------------------------------
# The GPL-3.0 geoip.dat and geosite.dat of the other builds must never reach
# the iOS app. First the guard itself: it must refuse the file stage.sh
# staged for the desktop (step 2).
log "checking the routing data under ios/ and in the framework"
mkdir -p "$work/geo"
cp "$CORE/.assets/geosite.dat" "$work/geo/" || die "windows/core/stage.sh staged no geosite.dat to check the guard with"
if ./check_geo.sh "$work/geo" >/dev/null 2>&1; then
  die "check_geo.sh let the GPL-3.0 geosite.dat through"
fi
./check_geo.sh ../../ios "$OUT" || die "routing data the iOS app may not ship (check_geo.sh)"

# --- 7. record -------------------------------------------------------------------
{
  echo "# Generated by ios/core/build.sh. Not committed: compare it with a second build."
  echo "#"
  echo "# $NAME:   $version (ios-arm64, ios-arm64-simulator), minimum iOS $MIN_IOS"
  echo "# Xray-core:     $(awk '$1=="github.com/xtls/xray-core" && $2 ~ /^v/ {print $2; exit}' "$CORE/go.mod")"
  for p in ../../android/core/patches/xray-*.patch; do
    echo "# Patch:         ${p#../../} sha256 $(sha256 "$p")"
  done
  for p in patches/*.patch; do
    echo "# Patch:         ios/core/$p sha256 $(sha256 "$p")"
  done
  echo "# Tags:          $TAGS"
  echo "# Built with:    $(go version | awk '{print $3}'), $(xcodebuild -version | head -1)"
  echo
  for slice in ios-arm64 ios-arm64-simulator; do
    echo "$(sha256 "$OUT/$NAME.xcframework/$slice/$NAME.framework/$NAME")  $slice/$NAME.framework/$NAME"
  done
} > "$OUT/checksums.txt"

log "built ios/core/dist"
for slice in ios-arm64 ios-arm64-simulator; do
  printf '  %-22s archive %s, framework binary %s (stripped), dSYM %s\n' "$slice" \
    "$(size "$work/$slice/libfortivacore.a")" \
    "$(size "$OUT/$NAME.xcframework/$slice/$NAME.framework/$NAME")" \
    "$(size "$OUT/$NAME.xcframework/$slice/dSYMs")"
done
printf '  %-22s %s\n' "$NAME.xcframework" "$(size "$OUT/$NAME.xcframework")"
cat "$OUT/checksums.txt"
# Last: a build that stopped on the way is never taken as current.
echo "$inputs" > "$OUT/inputs.sha256"
