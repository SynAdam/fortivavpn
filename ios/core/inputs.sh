#!/usr/bin/env bash
#
# Prints one SHA-256 for everything FortivaCore.xcframework is built from:
# windows/core, ios/core (its staged sources and its output left out),
# Android's Xray-core patches and pin, and the app's version, which the
# framework's Info.plist carries. Markdown files are left out, because no
# build reads them.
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
} | shasum -a 256 | cut -d' ' -f1
