#!/usr/bin/env bash
#
# How Xcode gets FortivaCore. Two build phases of ios/Runner.xcodeproj run
# it, so a plain `flutter build ios` (or a build in Xcode) on a clean clone
# builds the core first:
#
#   ios/core/xcode.sh link    "FortivaCore" phase of the extension and the
#                             app, before their sources compile. Builds
#                             ios/core/dist/FortivaCore.xcframework with
#                             build.sh (every check included) when it is
#                             missing or its inputs changed (inputs.sh),
#                             then copies the slice for this platform to
#                             $BUILT_PRODUCTS_DIR, where both targets link
#                             it from.
#   ios/core/xcode.sh embed   "Embed FortivaCore" phase of the app, after
#                             the extension is embedded. Copies the framework
#                             into the app's Frameworks folder (the extension
#                             loads it from there), signs it when the build
#                             signs, puts its dSYM next to the app's, and
#                             runs check_geo.sh on the whole app.
#
# The framework is built from source on the Mac that builds the app, and
# never committed (README.md in this folder). The two targets share one
# lock, so the core is built once when both phases run at the same time.
#
# "link" also keeps the licence hold (licence_hold.sh): while LICENSING.md
# does not yet put FortivaCore's windows/core packages under the iOS terms,
# it refuses an archive, and a Release or Profile build for a device. A
# device build that is not an archive goes on with
# FORTIVA_DEVICE_TEST_BUILD=1 in the environment, for a test on a phone of
# the team's own (ios/README.md). Debug and simulator builds are allowed.
#
set -euo pipefail

readonly MODE="${1:-}"
readonly HERE="$(cd "$(dirname "$0")" && pwd)"
readonly DIST="$HERE/dist"
readonly XCF="$DIST/FortivaCore.xcframework"
readonly NAME="FortivaCore"

die() { echo "error: FortivaCore: $*" >&2; exit 1; }
note() { echo "FortivaCore: $*"; }

[[ -n "${BUILT_PRODUCTS_DIR:-}" ]] || die "run by Xcode only (no BUILT_PRODUCTS_DIR)"

# Xcode's script phases get a short PATH; Go is usually in one of these.
export PATH="$PATH:/opt/homebrew/bin:/usr/local/go/bin:/usr/local/bin:$HOME/go/bin"

slice_of() {
  case "${PLATFORM_NAME:-}" in
    iphoneos) echo ios-arm64 ;;
    iphonesimulator) echo ios-arm64-simulator ;;
    *) die "no FortivaCore slice for the platform '${PLATFORM_NAME:-}'" ;;
  esac
}

# --- the lock: one build of the core at a time --------------------------------
readonly LOCK="$HERE/dist.lock"
lock() {
  local waited=0
  until mkdir "$LOCK" 2>/dev/null; do
    # A lock whose process is gone is stale.
    local holder
    holder=$(cat "$LOCK/pid" 2>/dev/null || true)
    if [[ -n "$holder" ]] && ! kill -0 "$holder" 2>/dev/null; then
      rm -rf "$LOCK"
      continue
    fi
    sleep 1
    waited=$((waited + 1))
    [[ $waited -lt 1800 ]] || die "waited 30 minutes for another build of the core"
  done
  echo $$ > "$LOCK/pid"
  trap 'rm -rf "$LOCK"' EXIT
}

# The licence hold, for a build that could become a release.
licence() {
  [[ "${PLATFORM_NAME:-}" == "iphoneos" && "${CONFIGURATION:-Debug}" != Debug* ]] || return 0
  "$HERE/licence_hold.sh" && return 0
  if [[ "${ACTION:-build}" != "install" && "${FORTIVA_DEVICE_TEST_BUILD:-}" == "1" ]]; then
    echo "warning: FortivaCore: the licence hold applies. Built only because FORTIVA_DEVICE_TEST_BUILD=1, for a device test: never ship or upload this build."
    return 0
  fi
  local why="LICENSING.md does not yet put the windows/core packages FortivaCore is built from under the iOS terms, so no iOS release may include FortivaCore (ios/core/licence_hold.sh names what is missing). Debug and simulator builds are allowed."
  if [[ "${ACTION:-build}" == "install" ]]; then
    die "an archive is refused: $why"
  fi
  die "a ${CONFIGURATION} build for a device is refused: $why For a device test that is not an archive, build with FORTIVA_DEVICE_TEST_BUILD=1 (ios/README.md)."
}

link() {
  local slice want have
  licence
  slice=$(slice_of)
  lock
  want=$("$HERE/inputs.sh")
  have=$(cat "$DIST/inputs.sha256" 2>/dev/null || true)
  if [[ ! -d "$XCF/$slice/$NAME.framework" || "$want" != "$have" ]]; then
    command -v go >/dev/null || die "Go is not installed; FortivaCore is built from source (ios/README.md)"
    note "building ios/core/dist/$NAME.xcframework (ios/core/build.sh)"
    # In a clean environment: Xcode's (SDKROOT for this platform, its
    # compiler and linker settings) would reach build.sh's own builds for
    # the Mac and the other slice. Xcode keeps build.sh's output in its log.
    # The system's PATH, not Xcode's: Xcode's puts its toolchain's own
    # clang first, which knows no SDK, where /usr/bin/clang finds the Mac's.
    local gobin
    gobin=$(dirname "$(command -v go)")
    local keep=(HOME USER LOGNAME TMPDIR LANG DEVELOPER_DIR GOPATH GOMODCACHE GOCACHE GOPROXY GONOSUMDB GOPRIVATE GOTOOLCHAIN)
    local env_args=("PATH=/usr/bin:/bin:/usr/sbin:/sbin:$gobin:/opt/homebrew/bin:/usr/local/bin") name
    for name in "${keep[@]}"; do
      [[ -n "${!name:-}" ]] && env_args+=("$name=${!name}")
    done
    env -i "${env_args[@]}" /bin/bash "$HERE/build.sh" || die "ios/core/build.sh failed; run it in a terminal to see why"
  else
    note "ios/core/dist is current"
  fi
  # Copied only when it changed, so an unchanged core does not relink.
  local src="$XCF/$slice/$NAME.framework" dst="$BUILT_PRODUCTS_DIR/$NAME.framework"
  if ! cmp -s "$src/$NAME" "$dst/$NAME" || ! cmp -s "$src/Notices.txt" "$dst/Notices.txt" \
     || ! cmp -s "$src/Info.plist" "$dst/Info.plist"; then
    mkdir -p "$BUILT_PRODUCTS_DIR"
    rm -rf "$dst.tmp"
    cp -R "$src" "$dst.tmp"
    rm -rf "$dst"
    mv "$dst.tmp" "$dst"
    note "copied the $slice slice to the build products"
  fi
}

embed() {
  local src="$BUILT_PRODUCTS_DIR/$NAME.framework"
  local app="$TARGET_BUILD_DIR/$WRAPPER_NAME"
  local dst="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/$NAME.framework"
  [[ -f "$src/$NAME" ]] || die "no $NAME.framework in the build products; the FortivaCore phase did not run"
  mkdir -p "$(dirname "$dst")"
  rm -rf "$dst"
  cp -R "$src" "$dst"
  rm -rf "$dst/Headers" "$dst/Modules"
  if [[ "${CODE_SIGNING_ALLOWED:-NO}" == "YES" && -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]]; then
    codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" ${OTHER_CODE_SIGN_FLAGS:-} \
      --preserve-metadata=identifier,entitlements "$dst" || die "could not sign $NAME.framework"
  fi
  # The dSYM made before the binary was stripped, for crash reports.
  local slice dsym
  slice=$(slice_of)
  dsym="$XCF/$slice/dSYMs/$NAME.framework.dSYM"
  if [[ -n "${DWARF_DSYM_FOLDER_PATH:-}" && -d "$dsym" ]]; then
    mkdir -p "$DWARF_DSYM_FOLDER_PATH"
    rm -rf "$DWARF_DSYM_FOLDER_PATH/$NAME.framework.dSYM"
    cp -R "$dsym" "$DWARF_DSYM_FOLDER_PATH/"
  fi
  # The app with the extension in it may hold no routing data but the iOS
  # files (check_geo.sh, design PR 11).
  "$HERE/check_geo.sh" "$app" || die "the app holds routing data the iOS app may not ship"
}

case "$MODE" in
  link) link ;;
  embed) embed ;;
  *) die "usage: xcode.sh link|embed" ;;
esac
