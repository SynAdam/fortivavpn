#!/usr/bin/env bash
#
# Whether the Xcode in use is one a release of the iOS app may be built
# with: Xcode 27.1 or later, which builds with the iOS 27 SDK.
#
# Decided on 2026-12-16. Build 86 of 2.5.0 was made with Xcode 26.6, on a Mac
# that had no other, and App Store Connect answered with warning 90725: the
# app was built with the iOS 26.5 SDK, and from April 2027 an upload needs
# the iOS 27 SDK. Builds 81 to 85 were made with the iOS 27.2 SDK. A release
# is made with one Xcode line from now on, and never with whatever a Mac
# happens to have: an older SDK changes how iOS treats the app, and nobody
# tested that.
#
#   bash ios/xcode_pin.sh          prints the lowest Xcode
#   bash ios/xcode_pin.sh --check  exits 1, saying both versions, when the
#                                  Xcode in use is older or cannot be read
#   bash ios/xcode_pin.sh --dtxcode
#                                  prints the lowest as an app's Info.plist
#                                  writes it (DTXcode), for ios/signing.py
#
# The Xcode in use is the one xcodebuild runs: DEVELOPER_DIR when it is set,
# else the one xcode-select names. A Mac can keep an older Xcode beside it:
#
#   DEVELOPER_DIR=/Applications/Xcode-27.2.app/Contents/Developer bash ios/build.sh --ipa
#
# ios/build.sh runs the check before every release build, and
# ios/signing.py reads the Xcode an archive was made with.
set -euo pipefail

readonly LOWEST="27.1"

# DTXcode of a version: 27.1 is 2710, 27.2.1 is 2721.
dtxcode() {
  local major minor patch
  IFS=. read -r major minor patch <<<"$1"
  echo $((10#$major * 100 + 10#${minor:-0} * 10 + 10#${patch:-0}))
}

case "${1:-}" in
  "") echo "$LOWEST"; exit 0 ;;
  --dtxcode) dtxcode "$LOWEST"; exit 0 ;;
  --check) ;;
  *) echo "usage: xcode_pin.sh [--check | --dtxcode]" >&2; exit 2 ;;
esac

have=$(xcodebuild -version 2>/dev/null | awk '$1 == "Xcode" { print $2; exit }' || true)
if [[ ! $have =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]; then
  echo "the Xcode in use cannot be read (xcodebuild -version); a release of the iOS app is built with Xcode $LOWEST or later" >&2
  exit 1
fi
if (( $(dtxcode "$have") < $(dtxcode "$LOWEST") )); then
  echo "the Xcode in use is $have; a release of the iOS app is built with Xcode $LOWEST or later (ios/xcode_pin.sh says why and how to pick one)" >&2
  exit 1
fi
