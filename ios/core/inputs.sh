#!/usr/bin/env bash
#
# Prints one SHA-256 for everything FortivaCore.xcframework is built from:
# windows/core, ios/core (its staged sources and its output left out),
# Android's Xray-core patches and pin, the app's version, which the
# framework's Info.plist carries, and the Xcode in use, whose compiler and
# iPhone SDK build it. Markdown files are left out, because no build reads
# them.
#
# The Xcode is part of it so that a core built with one Xcode is never
# linked into an app built with another: a release is built with Xcode 27.1
# or later (ios/xcode_pin.sh), the core included.
#
#   ios/core/inputs.sh
#
# build.sh writes it to dist/inputs.sha256 once a build has passed every
# check, and xcode.sh builds again when the two differ.
#
set -euo pipefail

cd "$(dirname "$0")/../.."

{
  find windows/core ios/core android/core/patches android/core/stage-xray.sh -type f \
    -not -path 'windows/core/.assets/*' \
    -not -path 'ios/core/.src/*' \
    -not -path 'ios/core/dist/*' \
    -not -path 'ios/core/dist.lock/*' \
    -not -name '.DS_Store' \
    -not -name '*.md' \
    -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256
  grep -m1 '^version:' pubspec.yaml
  # "Xcode 27.2" and "Build version 27B52", or one fixed line where there
  # is no Xcode, so the sum can still be read there.
  xcodebuild -version 2>/dev/null || echo "no Xcode"
} | shasum -a 256 | cut -d' ' -f1
