#!/usr/bin/env bash
#
# Builds the iOS app, FortivaCore included, with one command:
#
#   bash ios/build.sh --no-codesign          a release build, not signed
#   bash ios/build.sh --simulator --debug    a debug build for the simulator
#
# The arguments go to `flutter build ios`. FortivaCore is built from source
# by the app's Xcode build (ios/core/xcode.sh), so the first build of a
# clean clone takes a few minutes longer.
#
# A release build is made in a clean clone of this commit in
# /Users/Shared/fortiva-ios-<commit>, never in a folder under a person's
# home: the build records the folder it ran in (the Dart code's file paths),
# and what ships must name no one. When this checkout is under a home
# folder, the script makes that clone and builds there; the checkout must
# then have no uncommitted changes, because the clone would not have them.
# Two other folders reach the binaries, so a release moves them out of the
# home folder too: the pub cache, whose plugin sources the plugins' Swift
# names in its messages (PUB_CACHE), and Xcode's intermediates, which the
# debug map of every binary names (OBJROOT, through Flutter's
# FLUTTER_XCODE_ build settings).
#
# After the build it runs ios/scan_build.sh on the app.
#
# A release build is refused while the licence hold applies: until
# LICENSING.md puts the windows/core packages FortivaCore is built from
# under the iOS terms, no iOS release may include FortivaCore
# (ios/core/licence_hold.sh says why). Debug and simulator builds are
# allowed.
#
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"

die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }
log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }

release=1
for arg in "$@"; do
  case "$arg" in
    --simulator|--debug|--profile) release=0 ;;
  esac
done

if [[ $release == 1 ]]; then
  bash ios/core/licence_hold.sh LICENSING.md || die "a release build is refused while the licence hold applies (above)"
fi

# Under a person's home folder: build the release in a neutral clone.
if [[ $release == 1 && ( "$here" == /Users/* && "$here" != /Users/Shared/* || "$here" == /home/* ) ]]; then
  command -v git >/dev/null || die "git not found"
  [[ -z "$(git status --porcelain --untracked-files=no)" ]] || \
    die "this checkout has uncommitted changes; commit them first, a release is built from a commit"
  commit=$(git rev-parse HEAD)
  dest="/Users/Shared/fortiva-ios-${commit:0:12}"
  if [[ ! -d "$dest/.git" ]]; then
    log "cloning $commit to $dest"
    git clone --quiet --no-checkout "$(git rev-parse --path-format=absolute --git-common-dir)" "$dest"
    git -C "$dest" checkout --quiet --detach "$commit"
  fi
  [[ "$(git -C "$dest" rev-parse HEAD)" == "$commit" ]] || die "$dest holds another commit; remove it first"
  exec bash "$dest/ios/build.sh" "$@"
fi

command -v flutter >/dev/null || die "flutter not found"
command -v go >/dev/null || die "go not found: FortivaCore is built from source"

if [[ $release == 1 ]]; then
  export PUB_CACHE="/Users/Shared/fortiva-ios-pub-cache"
  export FLUTTER_XCODE_OBJROOT="$here/build/ios/obj"
  log "pub cache $PUB_CACHE, Xcode intermediates in build/ios/obj"
fi

log "flutter build ios $*"
flutter build ios "$@"

if [[ $release == 1 ]]; then
  app="$here/build/ios/iphoneos/Runner.app"
else
  app="$here/build/ios/iphonesimulator/Runner.app"
fi
[[ -d "$app" ]] || die "no app at $app"
bash ios/scan_build.sh "$app"
log "built $app"
