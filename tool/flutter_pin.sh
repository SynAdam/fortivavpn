#!/usr/bin/env bash
#
# Whether the flutter on PATH is the one the app ships with: the version
# .github/workflows/ci.yml pins, as every build workflow of the public copy
# does (tool/public/overlay/.github/workflows). The iOS and macOS releases are
# built on a Mac with whatever flutter is there, so they check it here.
#
# It matters beyond the build: dart:io's TLS comes with Flutter. From 3.47.8
# on, every call the app makes to the API and the relays offers the
# post-quantum key exchange X25519MLKEM768; 3.38.7 offered only X25519
# (backend docs/security/post-quantum.md). A release built with an older
# flutter would quietly lose it.
#
#   bash tool/flutter_pin.sh          prints the pinned version
#   bash tool/flutter_pin.sh --check  exits 1, saying both versions, when
#                                     the flutter on PATH is another one
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
want=$(sed -n 's/^ *flutter-version: *\([0-9.]*\) *$/\1/p' "$root/.github/workflows/ci.yml" | head -1)
[[ -n "$want" ]] || { echo "no flutter-version in .github/workflows/ci.yml" >&2; exit 2; }

if [[ "${1:-}" != "--check" ]]; then
  echo "$want"
  exit 0
fi

have=$(flutter --version --machine 2>/dev/null \
  | python3 -c 'import json, sys; print(json.load(sys.stdin)["frameworkVersion"])' 2>/dev/null || true)
if [[ "$have" != "$want" ]]; then
  echo "flutter on PATH is ${have:-unknown}; the app builds with $want (.github/workflows/ci.yml)" >&2
  exit 1
fi
