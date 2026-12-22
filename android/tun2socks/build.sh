#!/usr/bin/env bash
#
# Builds libtun2socks.so for the four ABIs the app ships, from the sources
# pinned below, and checks the four files.
#
# The files the app ships, ../app/libs/<abi>/libtun2socks.so, came out of
# the v2rayNG 1.10.8 APK. v2rayNG builds them with its compile-tun2socks.sh,
# which runs ndk-build on tun2socks.mk with two git submodules:
# XTLS/badvpn and shadowsocks/libancillary. This script does the same
# build: the same two commits, tun2socks.mk copied from v2rayNG, the same
# ndk-build arguments and NDK r28c. In the container of build-in-linux.sh
# its four files are the shipped ones, byte for byte.
#
# Usage:  ./build-in-linux.sh   build in the pinned container, the build
#                               that gives the shipped files
#         ./build.sh            build with the NDK on this machine
#
# The four files go to out/<abi>/libtun2socks.so. This script never writes
# to ../app/libs: README.md, "Replacing the shipped files", says how that
# is done. It prints the sha256 of each file, and exits 1 when any of them
# differs from checksums.txt, the sums of the shipped files.
#
# Needs the NDK below (ANDROID_NDK_HOME, or $ANDROID_HOME/ndk/<version>),
# curl, tar and access to github.com. The two archives are kept in .src/
# and checked against their sha256 on every run.
set -euo pipefail

cd "$(dirname "$0")"

# The NDK the shipped files were built with (README.md, "What is
# shipped"). The core is built with the same one (../core/build.sh).
readonly REQUIRED_NDK="28.2.13676358"
# As in v2rayNG's compile-tun2socks.sh. Also the lowest Android the app
# runs on.
readonly ANDROID_API=21
readonly ABIS=(arm64-v8a armeabi-v7a x86 x86_64)
# The ABIs Android 15 requires 16 KB alignment from, as in verify.sh.
readonly ABIS_64=(arm64-v8a x86_64)

# The two sources, at the commits v2rayNG 1.10.8 pins as submodules. Each
# archive is GitHub's tarball of that commit. Not ambrop72/badvpn, the
# project XTLS/badvpn comes from: it has no --sock-path, which the app
# needs (APP_OPTIONS below).
readonly BADVPN_COMMIT="e68480088a48c8930d29f54e30e9d6deaaf32c47"
readonly BADVPN_SHA256="b042543443328286c635c4a06523f87c4bd64faeac3eb6de3fb89dcb1bd668e4"
readonly ANCILLARY_COMMIT="232d69a5ebb4461b572bd3f3b97088091e01c243"
readonly ANCILLARY_SHA256="e1c41285aacc260e5b9b0775f7d768791e7461f441107e1e7fb0a529791579fd"

# Every option the app starts tun2socks with
# (../app/src/main/java/com/vpn/fortivavpn/service/Tun2socksArgs.kt). A
# tun2socks without one of them exits at start, so every connect fails.
readonly APP_OPTIONS=(--netif-ipaddr --netif-netmask --socks-server-addr
  --tunmtu --sock-path --socks5-udp --loglevel --username --password-file
  --password)

readonly SRC=".src"
readonly OUT="out"

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

sha256_of() {
  if command -v sha256sum >/dev/null; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

# --- NDK ------------------------------------------------------------------
ndk_root="${ANDROID_NDK_HOME:-}"
if [[ -z "$ndk_root" ]]; then
  sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
  ndk_root="$sdk/ndk/$REQUIRED_NDK"
fi
[[ -x "$ndk_root/ndk-build" ]] || die "NDK $REQUIRED_NDK not found at $ndk_root
Install it, or set ANDROID_NDK_HOME to it. ./build-in-linux.sh needs only Docker."
ndk_version=$(sed -n 's/^Pkg.Revision = //p' "$ndk_root/source.properties")
[[ "$ndk_version" == "$REQUIRED_NDK" ]] || \
  die "the NDK at $ndk_root is ${ndk_version:-unknown}, not $REQUIRED_NDK"

llvm_bins=("$ndk_root"/toolchains/llvm/prebuilt/*/bin)
readonly READELF="${llvm_bins[0]}/llvm-readelf"
readonly STRINGS="${llvm_bins[0]}/llvm-strings"
[[ -x "$READELF" && -x "$STRINGS" ]] || die "no llvm-readelf and llvm-strings in $ndk_root"

# --- sources --------------------------------------------------------------
# fetch <name> <url> <sha256>: downloads .src/<name>.tar.gz once, and checks
# it on every run, so a file changed after the download is caught too.
fetch() {
  local name=$1 url=$2 want=$3 file got
  file="$SRC/$name.tar.gz"
  mkdir -p "$SRC"
  if [[ ! -f "$file" ]]; then
    log "fetching $url"
    curl -fsSL --retry 3 -o "$file.part" "$url" || die "could not download $url"
    mv "$file.part" "$file"
  fi
  got=$(sha256_of "$file")
  [[ "$got" == "$want" ]] || die "$file has sha256 $got, but build.sh pins $want.
Delete the file to download it again. If the new one differs too, the
archive at $url is not the source pinned here."
  log "$name: sha256 matches"
}
fetch "badvpn-$BADVPN_COMMIT" \
  "https://github.com/XTLS/badvpn/archive/$BADVPN_COMMIT.tar.gz" "$BADVPN_SHA256"
fetch "libancillary-$ANCILLARY_COMMIT" \
  "https://github.com/shadowsocks/libancillary/archive/$ANCILLARY_COMMIT.tar.gz" "$ANCILLARY_SHA256"

# The same layout as compile-tun2socks.sh: tun2socks.mk with badvpn/ and
# libancillary/ beside it. The source paths are relative to this folder,
# and the folder itself is not written into the files.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
tar -xzf "$SRC/badvpn-$BADVPN_COMMIT.tar.gz" -C "$work"
mv "$work/badvpn-$BADVPN_COMMIT" "$work/badvpn"
tar -xzf "$SRC/libancillary-$ANCILLARY_COMMIT.tar.gz" -C "$work"
mv "$work/libancillary-$ANCILLARY_COMMIT" "$work/libancillary"
cp tun2socks.mk "$work/tun2socks.mk"

# --- build ----------------------------------------------------------------
# The arguments of compile-tun2socks.sh, except APP_ABI: v2rayNG builds
# "all", which in this NDK adds riscv64, and the app ships these four.
jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)
log "ndk-build: NDK $REQUIRED_NDK, android-$ANDROID_API, ${ABIS[*]}"
(
  cd "$work"
  "$ndk_root/ndk-build" \
    NDK_PROJECT_PATH=. \
    APP_BUILD_SCRIPT=./tun2socks.mk \
    APP_ABI="${ABIS[*]}" \
    APP_PLATFORM="android-$ANDROID_API" \
    NDK_LIBS_OUT="$work/libs" \
    NDK_OUT="$work/obj" \
    APP_SHORT_COMMANDS=false LOCAL_SHORT_COMMANDS=false -B -j"$jobs"
) || die "ndk-build failed"

rm -rf "$OUT"
for abi in "${ABIS[@]}"; do
  [[ -f "$work/libs/$abi/libtun2socks.so" ]] || die "ndk-build made no $abi/libtun2socks.so"
  mkdir -p "$OUT/$abi"
  cp "$work/libs/$abi/libtun2socks.so" "$OUT/$abi/libtun2socks.so"
done

# --- verify ---------------------------------------------------------------
# Each of these fails at runtime on a phone, not at build time.
log "checking out/"

# 1. Android 15 needs 16 KB aligned LOAD segments in a 64-bit .so. An
#    unaligned one fails at System.loadLibrary("tun2socks") on a device
#    with 16 KB pages. verify.sh checks the first segment of the shipped
#    files; this checks every segment.
for abi in "${ABIS_64[@]}"; do
  so="$OUT/$abi/libtun2socks.so"
  "$READELF" -lW "$so" > "$work/$abi.elf"
  aligns=$(awk '$1 == "LOAD" { print $NF }' "$work/$abi.elf")
  [[ -n "$aligns" ]] || die "$abi: llvm-readelf found no LOAD segment in $so"
  for align in $aligns; do
    [[ "$align" == "0x4000" ]] || \
      die "$abi: a LOAD segment is aligned to $align, not 0x4000; it will not load on Android 15"
  done
  log "$abi: 16 KB aligned"
done

# 2. Every option the app passes. tun2socks compares each argument with
#    these strings, so each must be in the file as a string of its own.
for abi in "${ABIS[@]}"; do
  "$STRINGS" -a "$OUT/$abi/libtun2socks.so" > "$work/$abi.strings"
  for opt in "${APP_OPTIONS[@]}"; do
    grep -qxF -- "$opt" "$work/$abi.strings" || \
      die "$abi: this tun2socks has no $opt option, which the app passes (Tun2socksArgs.kt)"
  done
done
log "every ABI has the ${#APP_OPTIONS[@]} options the app passes"

# 3. No folder of the machine that built it. The files ship in every APK
#    and in the public copy of the source.
work_real=$(cd "$work" && pwd -P)
for abi in "${ABIS[@]}"; do
  if grep -qE '/(Users|home)/[^/[:space:]]+' "$work/$abi.strings" ||
     grep -qF -e "$work" -e "$work_real" "$work/$abi.strings"; then
    die "$abi: the file names a folder of the machine that built it"
  fi
done

# --- compare --------------------------------------------------------------
log "sha256 of each file, compared with the shipped one in checksums.txt"
differ=0
for abi in "${ABIS[@]}"; do
  got=$(sha256_of "$OUT/$abi/libtun2socks.so")
  want=$(awk -v a="$abi" '$2 == a { print $1 }' checksums.txt)
  if [[ "$got" == "$want" ]]; then
    printf '%s  %s  same as the shipped file\n' "$got" "$abi"
  else
    printf '%s  %s  differs from the shipped file (%s)\n' "$got" "$abi" "${want:-no sum recorded}"
    differ=1
  fi
done

if [[ $differ -ne 0 ]]; then
  host="$(uname -s) $(uname -m)"
  if [[ "$host" != "Linux x86_64" ]]; then
    die "the build differs from the shipped files. It ran on $host, and only the
Linux NDK gives the shipped bytes: run ./build-in-linux.sh."
  fi
  die "the build differs from the shipped files. If you changed the source on
purpose, read README.md, \"Replacing the shipped files\", before you copy
anything into ../app/libs."
fi
log "all four files are the shipped ones, byte for byte"
