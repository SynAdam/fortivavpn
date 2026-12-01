#!/usr/bin/env bash
#
# Stages the iOS copy of the tunnel core in ios/core/.src:
#
#   .src/xray-core   Android's patched Xray-core (android/core/stage-xray.sh)
#                    with ios/core/patches/*.patch applied on top. Android's
#                    staged source and its build stay untouched.
#   .src/go.ios.mod  windows/core/go.mod with xray-core replaced by the copy
#   .src/go.ios.sum  above, for -modfile. A relative replace path is read
#                    from the module root (windows/core) wherever the file is.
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

../../android/core/stage-xray.sh

sha() { shasum -a 256 | cut -d' ' -f1; }

# The Android stamp names the pinned version and Android's patches; the iOS
# patches are added to it.
want="$(cat "$ANDROID_SRC/.fortiva-stamp") ios $(cat patches/*.patch | sha)"
if [[ -f "$STAMP" && "$(cat "$STAMP")" == "$want" ]]; then
  log "iOS xray-core already staged in ios/core/$DEST"
else
  rm -rf "$DEST" "$DEST.tmp"
  mkdir -p "$(dirname "$DEST")"
  cp -R "$ANDROID_SRC" "$DEST.tmp"
  rm -f "$DEST.tmp/.fortiva-stamp"
  # In name order, each on the tree the ones before it leave.
  for p in patches/*.patch; do
    log "applying ios/core/$p"
    patch -p1 -s -d "$DEST.tmp" < "$p" || die "$p does not apply on top of Android's patched core"
  done
  mv "$DEST.tmp" "$DEST"
  printf '%s\n' "$want" > "$STAMP"
  log "staged ios/core/$DEST"
fi

# The module file of the iOS build. Written every time, so it always
# follows windows/core/go.mod.
grep -q '=> ../../android/core/.src/xray-core$' "$CORE_MOD" || \
  die "windows/core/go.mod no longer replaces xray-core with android/core/.src/xray-core"
sed 's#=> ../../android/core/.src/xray-core$#=> ../../ios/core/.src/xray-core#' "$CORE_MOD" > .src/go.ios.mod
cp ../../windows/core/go.sum .src/go.ios.sum
log "wrote ios/core/.src/go.ios.mod"
