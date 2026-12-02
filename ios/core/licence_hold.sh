#!/usr/bin/env bash
#
# Whether LICENSING.md puts the windows/core packages FortivaCore is built
# from under the iOS terms. Until it does, no iOS release may include
# FortivaCore, because parts of those packages were written to match
# Android's GPL code and had to be checked first (LICENSING.md, "The shared
# code").
#
#   ios/core/licence_hold.sh [LICENSING.md]   exit 0: granted
#                                             exit 1: held, and it says why
#   ios/core/licence_hold.sh --packages       the packages, one per line
#
# It is granted when the section "The shared code" names each package below
# as `windows/core/<package>` and no longer says they are not under the
# iOS terms. ios/build.sh refuses a release build while it is held, and so
# does ios/core/xcode.sh for a Release or Profile build for a device, and
# always for an archive. Debug and simulator builds are allowed.
#
# ios/core/build.sh checks that this list is exactly what the binding in
# windows/core/apple imports from windows/core, so a new package cannot
# reach the app without being named here and in LICENSING.md.
#
set -euo pipefail

readonly PACKAGES=(
  apple
  internal/binding
  internal/calls
  internal/config
  internal/control
  internal/engine
  internal/link
  internal/nat64
  internal/xray
)

if [[ "${1:-}" == "--packages" ]]; then
  printf '%s\n' "${PACKAGES[@]}"
  exit 0
fi

licensing="${1:-$(cd "$(dirname "$0")/../.." && pwd)/LICENSING.md}"
[[ -f "$licensing" ]] || { echo "LICENSING.md not found at $licensing" >&2; exit 1; }

# The section, from its heading to the next heading of the same level.
section=$(awk '/^## /{inside = ($0 == "## The shared code")} inside' "$licensing")

missing=()
for package in "${PACKAGES[@]}"; do
  grep -qF "\`windows/core/$package\`" <<<"$section" || missing+=("windows/core/$package")
done
still_held=0
grep -qi "not under the iOS terms" <<<"$section" && still_held=1

if [[ ${#missing[@]} -eq 0 && $still_held -eq 0 ]]; then
  exit 0
fi

{
  echo "The licence hold on FortivaCore applies: LICENSING.md does not yet put the"
  echo "windows/core packages FortivaCore is built from under the iOS terms (section"
  echo "\"The shared code\"). Parts of them were written to match Android's GPL code,"
  echo "so no iOS release may include FortivaCore until that section names each one."
  if [[ $still_held -eq 1 ]]; then
    echo "The section still says they are not under the iOS terms."
  fi
  if [[ ${#missing[@]} -gt 0 ]]; then
    echo "Not named there: ${missing[*]}"
  fi
  echo "Debug and simulator builds are allowed."
} >&2
exit 1
