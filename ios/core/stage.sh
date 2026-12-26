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
#   .src/grpc        google.golang.org/grpc the same way, with
#                    ios/core/patches/grpc-*.patch applied.
#   .src/go.ios.mod  windows/core/go.mod with xray-core, golang.org/x/net
#   .src/go.ios.sum  and google.golang.org/grpc replaced by the copies
#                    above, for -modfile. A relative replace path is read
#                    from the module root (windows/core) wherever the file
#                    is.
#
# Every go command that builds or tests the iOS core passes
# -modfile=../../ios/core/.src/go.ios.mod -tags fortiva_nogpl,http2legacy,
# from windows/core. ios/core/build.sh and windows/core/check_ios_build.sh run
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
readonly GRPC_DEST=".src/grpc"

# Each patch names the module it changes: xray-*.patch Xray-core,
# x-net-*.patch golang.org/x/net, grpc-*.patch google.golang.org/grpc.
for p in patches/*.patch; do
  case "${p#patches/}" in
    xray-*.patch | x-net-*.patch | grpc-*.patch) ;;
    *) die "ios/core/$p: a patch's name starts with xray- (Xray-core), x-net- (golang.org/x/net) or grpc- (google.golang.org/grpc)" ;;
  esac
done

../../android/core/stage-xray.sh

# The toolchain windows/core/go.mod pins, so fetching x/net and gRPC below
# does not start another one.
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

# stage_module MODULE DEST PREFIX: MODULE at the version windows/core/go.mod
# requires, as windows/core/go.sum records it, in DEST, with
# patches/PREFIX*.patch applied in name order.
stage_module() {
  local mod=$1 dest=$2 prefix=$3 version sum want empty info src p
  local stamp="$dest/.fortiva-ios-stamp"
  version=$(awk -v m="$mod" '$1==m && $2 ~ /^v/ {print $2; exit}' "$CORE_MOD")
  [[ -n "$version" ]] || die "windows/core/go.mod requires no $mod"
  sum=$(awk -v m="$mod" -v v="$version" '$1==m && $2==v {print $3; exit}' "$CORE_SUM")
  [[ "$sum" == h1:* ]] || die "windows/core/go.sum has no sum for $mod $version"
  want="$mod $version $sum ios $(cat patches/"$prefix"*.patch | sha)"
  if [[ -f "$stamp" && "$(cat "$stamp")" == "$want" ]]; then
    log "iOS $mod already staged in ios/core/$dest"
    return
  fi
  log "fetching $mod $version"
  # Outside any module, so no go.mod's replace applies.
  empty=$(mktemp -d)
  info=$(cd "$empty" && GOFLAGS=-mod=mod go mod download -json "$mod@$version")
  rmdir "$empty"
  field() { printf '%s' "$info" | sed -n "s/^[[:space:]]*\"$1\": \"\(.*\)\",\{0,1\}$/\1/p" | head -1; }
  src=$(field Dir)
  [[ -d "$src" ]] || die "go mod download did not return a source directory for $mod"
  [[ "$(field Sum)" == "$sum" ]] || die "$mod $version has the sum $(field Sum), windows/core/go.sum records $sum"
  rm -rf "$dest" "$dest.tmp"
  cp -R "$src" "$dest.tmp"
  chmod -R u+w "$dest.tmp"
  # In name order, each on the tree the ones before it leave.
  for p in patches/"$prefix"*.patch; do
    log "applying ios/core/$p"
    patch -p1 -s -d "$dest.tmp" < "$p" || die "$p does not apply on $mod $version"
  done
  mv "$dest.tmp" "$dest"
  printf '%s\n' "$want" > "$stamp"
  log "staged ios/core/$dest"
}

stage_module golang.org/x/net "$XNET_DEST" x-net-
stage_module google.golang.org/grpc "$GRPC_DEST" grpc-

# The module file of the iOS build. Written every time, so it always
# follows windows/core/go.mod.
grep -q '=> ../../android/core/.src/xray-core$' "$CORE_MOD" || \
  die "windows/core/go.mod no longer replaces xray-core with android/core/.src/xray-core"
if grep -Eq '(^|[[:space:]])golang\.org/x/net([[:space:]]+v[^[:space:]]+)?[[:space:]]+=>' "$CORE_MOD"; then
  die "windows/core/go.mod replaces golang.org/x/net itself; the iOS build replaces it with ios/core/$XNET_DEST"
fi
if grep -Eq '(^|[[:space:]])google\.golang\.org/grpc([[:space:]]+v[^[:space:]]+)?[[:space:]]+=>' "$CORE_MOD"; then
  die "windows/core/go.mod replaces google.golang.org/grpc itself; the iOS build replaces it with ios/core/$GRPC_DEST"
fi
{
  sed 's#=> ../../android/core/.src/xray-core$#=> ../../ios/core/.src/xray-core#' "$CORE_MOD"
  printf '\nreplace golang.org/x/net => ../../ios/core/%s\n' "$XNET_DEST"
  printf '\nreplace google.golang.org/grpc => ../../ios/core/%s\n' "$GRPC_DEST"
} > .src/go.ios.mod
cp "$CORE_SUM" .src/go.ios.sum
log "wrote ios/core/.src/go.ios.mod"
