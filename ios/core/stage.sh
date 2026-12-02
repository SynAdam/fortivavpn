#!/usr/bin/env bash
#
# Stages the iOS copy of the tunnel core in ios/core/.src:
#
#   .src/xray-core   Android's patched Xray-core (android/core/stage-xray.sh)
#                    with ios/core/patches/xray-*.patch applied on top.
#                    Android's staged source and its build stay untouched.
#   .src/x-net       golang.org/x/net at the version windows/core/go.mod
#                    requires, checked against windows/core/go.sum, with
#                    ios/core/patches/x-net-*.patch applied. The other
#                    builds use it unchanged from the module cache.
#   .src/go.ios.mod  windows/core/go.mod with xray-core and golang.org/x/net
#   .src/go.ios.sum  replaced by the copies above, for -modfile. A relative
#                    replace path is read from the module root
#                    (windows/core) wherever the file is.
#
# Every go command that builds or tests the iOS core passes
# -modfile=../../ios/core/.src/go.ios.mod -tags fortiva_nogpl, from
# windows/core. ios/core/build.sh and windows/core/check_ios_build.sh run
# this first.
#
set -euo pipefail

cd "$(dirname "$0")"

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

command -v patch >/dev/null || die "patch not found"

readonly ANDROID_SRC="../../android/core/.src/xray-core"
readonly DEST=".src/xray-core"
readonly STAMP="$DEST/.fortiva-ios-stamp"
readonly CORE_MOD="../../windows/core/go.mod"
readonly CORE_SUM="../../windows/core/go.sum"
readonly XNET_DEST=".src/x-net"
readonly XNET_STAMP="$XNET_DEST/.fortiva-ios-stamp"

# Each patch names the module it changes: xray-*.patch Xray-core,
# x-net-*.patch golang.org/x/net.
for p in patches/*.patch; do
  case "${p#patches/}" in
    xray-*.patch | x-net-*.patch) ;;
    *) die "ios/core/$p: a patch's name starts with xray- (Xray-core) or x-net- (golang.org/x/net)" ;;
  esac
done

../../android/core/stage-xray.sh

# The toolchain windows/core/go.mod pins, so fetching x/net below does not
# start another one.
if [[ -z "${GOTOOLCHAIN:-}" ]]; then
  toolchain_pin=$(awk '$1=="toolchain"{print $2}' "$CORE_MOD")
  [[ -z "$toolchain_pin" ]] || export GOTOOLCHAIN="$toolchain_pin"
fi

sha() { shasum -a 256 | cut -d' ' -f1; }

# The Android stamp names the pinned version and Android's patches; the iOS
# patches are added to it.
want="$(cat "$ANDROID_SRC/.fortiva-stamp") ios $(cat patches/xray-*.patch | sha)"
if [[ -f "$STAMP" && "$(cat "$STAMP")" == "$want" ]]; then
  log "iOS xray-core already staged in ios/core/$DEST"
else
  rm -rf "$DEST" "$DEST.tmp"
  mkdir -p "$(dirname "$DEST")"
  cp -R "$ANDROID_SRC" "$DEST.tmp"
  rm -f "$DEST.tmp/.fortiva-stamp"
  # In name order, each on the tree the ones before it leave.
  for p in patches/xray-*.patch; do
    log "applying ios/core/$p"
    patch -p1 -s -d "$DEST.tmp" < "$p" || die "$p does not apply on top of Android's patched core"
  done
  mv "$DEST.tmp" "$DEST"
  printf '%s\n' "$want" > "$STAMP"
  log "staged ios/core/$DEST"
fi

# golang.org/x/net: the version windows/core/go.mod requires, as
# windows/core/go.sum records it.
xnet_version=$(awk '$1=="golang.org/x/net" && $2 ~ /^v/ {print $2; exit}' "$CORE_MOD")
[[ -n "$xnet_version" ]] || die "windows/core/go.mod requires no golang.org/x/net"
xnet_sum=$(awk -v v="$xnet_version" '$1=="golang.org/x/net" && $2==v {print $3; exit}' "$CORE_SUM")
[[ "$xnet_sum" == h1:* ]] || die "windows/core/go.sum has no sum for golang.org/x/net $xnet_version"
want="golang.org/x/net $xnet_version $xnet_sum ios $(cat patches/x-net-*.patch | sha)"
if [[ -f "$XNET_STAMP" && "$(cat "$XNET_STAMP")" == "$want" ]]; then
  log "iOS golang.org/x/net already staged in ios/core/$XNET_DEST"
else
  log "fetching golang.org/x/net $xnet_version"
  # Outside any module, so no go.mod's replace applies.
  empty=$(mktemp -d)
  info=$(cd "$empty" && GOFLAGS=-mod=mod go mod download -json "golang.org/x/net@$xnet_version")
  rmdir "$empty"
  field() { printf '%s' "$info" | sed -n "s/^[[:space:]]*\"$1\": \"\(.*\)\",\{0,1\}$/\1/p" | head -1; }
  src=$(field Dir)
  [[ -d "$src" ]] || die "go mod download did not return a source directory for golang.org/x/net"
  [[ "$(field Sum)" == "$xnet_sum" ]] || die "golang.org/x/net $xnet_version has the sum $(field Sum), windows/core/go.sum records $xnet_sum"
  rm -rf "$XNET_DEST" "$XNET_DEST.tmp"
  cp -R "$src" "$XNET_DEST.tmp"
  chmod -R u+w "$XNET_DEST.tmp"
  # In name order, each on the tree the ones before it leave.
  for p in patches/x-net-*.patch; do
    log "applying ios/core/$p"
    patch -p1 -s -d "$XNET_DEST.tmp" < "$p" || die "$p does not apply on golang.org/x/net $xnet_version"
  done
  mv "$XNET_DEST.tmp" "$XNET_DEST"
  printf '%s\n' "$want" > "$XNET_STAMP"
  log "staged ios/core/$XNET_DEST"
fi

# The module file of the iOS build. Written every time, so it always
# follows windows/core/go.mod.
grep -q '=> ../../android/core/.src/xray-core$' "$CORE_MOD" || \
  die "windows/core/go.mod no longer replaces xray-core with android/core/.src/xray-core"
if grep -Eq '(^|[[:space:]])golang\.org/x/net([[:space:]]+v[^[:space:]]+)?[[:space:]]+=>' "$CORE_MOD"; then
  die "windows/core/go.mod replaces golang.org/x/net itself; the iOS build replaces it with ios/core/$XNET_DEST"
fi
{
  sed 's#=> ../../android/core/.src/xray-core$#=> ../../ios/core/.src/xray-core#' "$CORE_MOD"
  printf '\nreplace golang.org/x/net => ../../ios/core/%s\n' "$XNET_DEST"
} > .src/go.ios.mod
cp "$CORE_SUM" .src/go.ios.sum
log "wrote ios/core/.src/go.ios.mod"
