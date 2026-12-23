#!/usr/bin/env bash
#
# Builds the iOS app, FortivaCore included, with one command:
#
#   bash ios/build.sh --no-codesign          a release build, not signed
#   bash ios/build.sh --simulator --debug    a debug build for the simulator
#   bash ios/build.sh --archive              the App Store archive, not signed
#   bash ios/build.sh --ipa                  the App Store archive and IPA, signed
#   bash ios/build.sh --help                 how to use it
#
# Without --archive or --ipa, the arguments go to `flutter build ios`.
# FortivaCore is built from source by the app's Xcode build
# (ios/core/xcode.sh), so the first build of a clean clone takes a few
# minutes longer.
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
# After the build it runs ios/scan_build.sh on the app, with --debug for a
# debug build: the scan then leaves out the Dart kernel and does not look
# for home folder paths, which a build in this checkout has.
#
# A release build is refused while the licence hold applies: until
# LICENSING.md puts the windows/core packages FortivaCore is built from
# under the iOS terms, no iOS release may include FortivaCore
# (ios/core/licence_hold.sh says why). Debug and simulator builds are
# allowed.
#
# --archive and --ipa make the App Store build, and count as a release
# build: the clone, the pub cache, the licence hold and the scan apply.
# `flutter build ios --config-only` writes the version and the build number
# from pubspec.yaml into the Xcode project, xcodebuild archives the app
# into build/ios/archive/Runner.xcarchive with Xcode's derived data in
# build/ios/DerivedData (its intermediates, the OBJROOT, included), and
# scan_build.sh scans the archive. --archive does not sign. --ipa signs,
# exports the IPA for App Store Connect into build/ios/ipa with
# ios/ExportOptions.plist, checks its entitlements, and scans the IPA too.
#
# --ipa signs manually, with the Apple Distribution certificate and the App
# Store profiles that ios/ExportOptions.plist names, which must already be
# on this Mac: it stops before the build when they are not. For the archive
# it sets those in the Release settings of the app and the extension, in
# the build's copy of the project only, and puts the file back after
# (ios/signing.py manual). FORTIVA_SIGNING_KEYCHAIN may name the keychain
# that holds the certificate.
#
# xcodebuild runs here and not through `flutter build ipa`, because Flutter
# passes -allowProvisioningUpdates and -allowProvisioningDeviceRegistration
# to every build it signs. With them, Xcode may create certificates, app IDs
# and profiles and register devices on the Apple account. This script
# passes -allowProvisioningUpdates only when given
# --allow-provisioning-updates, and never the other one. It never uploads:
# the IPA is uploaded by hand, with Transporter.
#
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"

die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }
log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
# Wrong use: refused before anything is built or cloned.
bad() {
  printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2
  echo "bash ios/build.sh --help says how to use it." >&2
  exit 2
}

usage() {
  cat <<'EOF'
Usage:
  bash ios/build.sh [arguments of flutter build ios]
  bash ios/build.sh --archive [--no-codesign]
  bash ios/build.sh --ipa [--allow-provisioning-updates]

Without --archive or --ipa, the arguments go to `flutter build ios`, for
example --no-codesign for a release build that is not signed, or
--simulator --debug for the simulator.

  --archive   The App Store archive, not signed, for checks:
              build/ios/archive/Runner.xcarchive.
  --ipa       The App Store archive, signed, and the IPA exported from it
              for App Store Connect with ios/ExportOptions.plist:
              build/ios/ipa/. Signs manually, with the Apple Distribution
              certificate of the team in ios/ExportOptions.plist (with its
              private key, in the keychain) and the App Store profiles it
              names, installed on this Mac. Stops before the build without
              them. FORTIVA_SIGNING_KEYCHAIN may name the keychain that
              holds the certificate; unlock it first.
  --allow-provisioning-updates
              With --ipa only. Passes -allowProvisioningUpdates to
              xcodebuild for the archive and the export. It lets xcodebuild
              sign in to the Apple account and create or change
              certificates, app IDs and provisioning profiles there, which
              is a write to the account. The manual signing does not need
              it. Without this flag the script never passes it.

A release, an archive and an IPA are built in a clean clone of this commit
in /Users/Shared/fortiva-ios-<commit>, are refused while the licence hold
applies (ios/core/licence_hold.sh), and are scanned with ios/scan_build.sh.
A debug build is scanned with ios/scan_build.sh --debug, which leaves out
its Dart kernel (kernel_blob.bin) and does not look for home folder paths:
a debug build is built in this checkout and never goes to the App Store.
The version and the build number come from pubspec.yaml, so --archive and
--ipa take no other arguments. This script never uploads anything: the IPA
is uploaded by hand, with Transporter.
EOF
}

mode=build # build, archive or ipa
release=1
debug=0
simulator=0
codesign=1
provisioning=0
others=()
for arg in "$@"; do
  case "$arg" in
    -h|--help) usage; exit 0 ;;
    --archive|--ipa)
      [[ $mode == build ]] || bad "give one of --archive and --ipa, once"
      mode=${arg#--} ;;
    --allow-provisioning-updates) provisioning=1 ;;
    --no-codesign) codesign=0; others+=("$arg") ;;
    --debug) release=0; debug=1; others+=("$arg") ;;
    --simulator) release=0; simulator=1; others+=("$arg") ;;
    --profile) release=0; others+=("$arg") ;;
    *) others+=("$arg") ;;
  esac
done

if [[ $provisioning == 1 && $mode != ipa ]]; then
  bad "--allow-provisioning-updates goes with --ipa only"
fi
if [[ $mode != build ]]; then
  [[ $mode == archive || $codesign == 1 ]] || \
    bad "--ipa signs the app; for an archive that is not signed, use --archive"
  for arg in ${others[@]+"${others[@]}"}; do
    case "$arg" in
      --no-codesign|--release) ;;
      --simulator|--debug|--profile)
        bad "--$mode makes the release build for the App Store; $arg is refused" ;;
      --build-name*|--build-number*)
        bad "the version and the build number come from pubspec.yaml; $arg is refused" ;;
      *)
        bad "--$mode takes no other arguments ($arg): the App Store build is made from the commit as it is" ;;
    esac
  done
fi

if [[ $release == 1 ]]; then
  bash ios/core/licence_hold.sh LICENSING.md || die "a release build is refused while the licence hold applies (above)"
fi

# --ipa signs with what is already on this Mac: the team's Apple
# Distribution identity and the App Store profiles ios/ExportOptions.plist
# names. They are checked here, before anything is built, and nothing asks
# Apple for them.
keychain=${FORTIVA_SIGNING_KEYCHAIN:-}
if [[ $mode == ipa ]]; then
  team=$(python3 -I ios/signing.py options) || die "ios/ExportOptions.plist is not usable (above)"
  # The export finds the identity in the keychain search list only.
  if [[ -n $keychain ]]; then
    [[ $keychain == /* && -f $keychain && $keychain != *[[:space:]]* ]] || \
      die "FORTIVA_SIGNING_KEYCHAIN must be the full path of a keychain file, without spaces"
    security list-keychains -d user 2>/dev/null | grep -qF "\"$keychain\"" || \
      die "the keychain in FORTIVA_SIGNING_KEYCHAIN is not in the keychain search list, so the export would not find its identity. Add it with: security list-keychains -d user -s <the keychains listed now> \"\$FORTIVA_SIGNING_KEYCHAIN\""
  fi
  identities=$(security find-identity -v -p codesigning ${keychain:+"$keychain"} 2>/dev/null || true)
  grep -qE "\"(Apple|iPhone) Distribution: .*\\($team\\)\"" <<<"$identities" || \
    die "no Apple Distribution identity of team $team in the keychain${keychain:+ $keychain}, so the IPA cannot be signed. Nothing was built and nothing was sent. Import the team's Apple Distribution certificate with its private key into a keychain on this Mac, then run this again."
  python3 -I ios/signing.py profiles || die "nothing was built and nothing was sent"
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
# A release ships the Flutter CI pins (tool/flutter_pin.sh says why).
if [[ $release == 1 ]]; then
  bash tool/flutter_pin.sh --check || die "install that flutter first"
fi
# And it is built with Xcode 27.1 or later (ios/xcode_pin.sh says why).
if [[ $release == 1 ]]; then
  bash ios/xcode_pin.sh --check || die "build with that Xcode: set DEVELOPER_DIR to it, or pick it with xcode-select"
fi

if [[ $release == 1 ]]; then
  export PUB_CACHE="/Users/Shared/fortiva-ios-pub-cache"
  log "pub cache $PUB_CACHE"
fi

# --archive and --ipa.
app_store_build() {
  local archive=build/ios/archive/Runner.xcarchive
  local ipa_dir=build/ios/ipa
  local version name number
  version=$(awk '/^version:/ { print $2; exit }' pubspec.yaml)
  [[ $version =~ ^([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)$ ]] || \
    die "pubspec.yaml has no version of the form 1.2.3+45"
  name=${BASH_REMATCH[1]}
  number=${BASH_REMATCH[2]}

  # Only on request: it lets Xcode write to the Apple account.
  local provision=()
  if [[ $provisioning == 1 ]]; then
    provision=(-allowProvisioningUpdates)
  fi
  local signing=() signed="signed"
  if [[ $mode == archive ]]; then
    signing=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
    signed="not signed"
  elif [[ -n $keychain ]]; then
    signing=("OTHER_CODE_SIGN_FLAGS=--keychain $keychain")
  fi

  log "version $name ($number), from pubspec.yaml"
  flutter build ios --config-only --release --no-codesign

  # Manual signing for the archive, in this copy of the project only. The
  # file is put back when the script exits, whatever the outcome.
  if [[ $mode == ipa ]]; then
    project=ios/Runner.xcodeproj/project.pbxproj
    project_saved=$(mktemp -d)
    cp "$project" "$project_saved/project.pbxproj"
    trap 'cp "$project_saved/project.pbxproj" "$project"; rm -rf "$project_saved"' EXIT
    python3 -I ios/signing.py manual "$project" || die "could not set manual signing (above)"
    log "manual signing with the App Store profiles, in this build's project only"
  fi

  rm -rf "$archive" "$ipa_dir"
  log "xcodebuild archive, $signed"
  xcrun xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner \
    -configuration Release -sdk iphoneos -destination generic/platform=iOS \
    -derivedDataPath build/ios/DerivedData -archivePath "$archive" -quiet \
    ${provision[@]+"${provision[@]}"} ${signing[@]+"${signing[@]}"} \
    COMPILER_INDEX_STORE_ENABLE=NO FLUTTER_SUPPRESS_ANALYTICS=true archive
  [[ -d "$archive" ]] || die "no archive at $archive"
  python3 -I ios/signing.py version "$archive" "$name" "$number" || \
    die "the archive does not have pubspec.yaml's version (above)"
  bash ios/scan_build.sh "$archive"
  if [[ $mode == archive ]]; then
    log "archived $here/$archive, version $name ($number), $signed"
    return
  fi

  log "xcodebuild -exportArchive with ios/ExportOptions.plist"
  xcrun xcodebuild -exportArchive -archivePath "$archive" -exportPath "$ipa_dir" \
    -exportOptionsPlist ios/ExportOptions.plist ${provision[@]+"${provision[@]}"}
  local ipas=()
  shopt -s nullglob
  ipas=("$ipa_dir"/*.ipa)
  shopt -u nullglob
  [[ ${#ipas[@]} -eq 1 ]] || die "$ipa_dir holds ${#ipas[@]} IPA files, not 1"
  python3 -I ios/signing.py entitlements "${ipas[0]}" || die "the IPA is not signed as it must be (above)"
  bash ios/scan_build.sh "${ipas[0]}"
  log "built $here/${ipas[0]}, version $name ($number). This script uploads nothing: upload the IPA by hand with Transporter."
}

if [[ $mode != build ]]; then
  app_store_build
  exit 0
fi

if [[ $release == 1 ]]; then
  export FLUTTER_XCODE_OBJROOT="$here/build/ios/obj"
  log "Xcode intermediates in build/ios/obj"
fi

log "flutter build ios $*"
flutter build ios "$@"

if [[ $simulator == 1 ]]; then
  app="$here/build/ios/iphonesimulator/Runner.app"
else
  app="$here/build/ios/iphoneos/Runner.app"
fi
[[ -d "$app" ]] || die "no app at $app"
# A debug build carries its Dart kernel, which a release build does not,
# is built in this checkout, and never goes to the App Store: the scan
# leaves out the kernel and the home folder check (ios/scan_build.sh says
# why).
scan=()
if [[ $debug == 1 ]]; then
  scan=(--debug)
fi
bash ios/scan_build.sh ${scan[@]+"${scan[@]}"} "$app"
log "built $app"
