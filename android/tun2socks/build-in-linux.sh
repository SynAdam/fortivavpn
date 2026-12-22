#!/usr/bin/env bash
#
# Builds libtun2socks.so for the four ABIs in a linux/amd64 container, with
# the toolchain that Dockerfile pins, and copies the four files back into
# out/ in this folder.
#
# This is the build that gives the shipped files, ../app/libs/<abi>/
# libtun2socks.so, byte for byte. Anyone who runs it on the same commit
# gets the same four files. build.sh prints the sha256 of each and compares
# it with checksums.txt, and this script exits with build.sh's exit code:
# 0 when all four are the shipped files, 1 when one differs or a check
# fails. It never writes to ../app/libs.
#
# Usage:  ./build-in-linux.sh
#
# Needs Docker, and network access for the image's downloads and the two
# source archives. Google builds the NDK for Linux for x86_64 only, so the
# container is linux/amd64 on every machine. Docker Desktop on an Apple
# silicon Mac runs it through Rosetta or QEMU.
#
# The container gets a copy of this folder as git sees it: tracked files and
# new files that .gitignore does not hide, with their uncommitted changes.
# It does not get .src/ or out/, so it downloads the archives itself, and
# nothing else from this machine goes in.
#
set -euo pipefail

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

cd "$(dirname "$0")"

readonly BUILD_DIR="/build/fortiva-tun2socks"
readonly PLATFORM="linux/amd64"
readonly IMAGE_NAME="fortiva-tun2socks-builder"

sha256_of() {
  if command -v sha256sum >/dev/null; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

command -v docker >/dev/null || die "docker not found"
docker info >/dev/null 2>&1 || die "cannot reach the Docker daemon. Is Docker running?"

# --- pins -----------------------------------------------------------------
# The image must hold the NDK that build.sh requires, or build.sh stops.
ndk_pin=$(sed -n 's/^readonly REQUIRED_NDK="\(.*\)"$/\1/p' build.sh)
image_ndk=$(sed -n 's/^ARG NDK_VERSION=//p' Dockerfile)
[[ "$image_ndk" == "$ndk_pin" ]] || die "build.sh requires NDK $ndk_pin, but Dockerfile installs $image_ndk.
Set NDK_VERSION, NDK_RELEASE and NDK_SHA256 in Dockerfile to the NDK in build.sh."

# --- image ----------------------------------------------------------------
# Built without a context, so nothing from this machine goes into it.
dockerfile_sum=$(sha256_of Dockerfile)
image="$IMAGE_NAME:${dockerfile_sum:0:12}"
log "building image $image from Dockerfile"
docker build --platform "$PLATFORM" -t "$image" - < Dockerfile

# --- source ---------------------------------------------------------------
stage=$(mktemp -d)
cid=""
cleanup() {
  if [[ -n "$cid" ]]; then
    docker rm -f "$cid" >/dev/null 2>&1 || true
  fi
  rm -rf "$stage"
}
trap cleanup EXIT

# The files of this folder as git sees them, or all of it without .src/
# and out/ when it is not in a git tree.
dest="$stage/android/tun2socks"
mkdir -p "$dest"
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  while IFS= read -r -d '' f; do
    # A tracked file deleted in the working tree is left out.
    [[ -f "$f" ]] || continue
    mkdir -p "$dest/$(dirname "$f")"
    cp -p "$f" "$dest/$f"
  done < <(git ls-files -z --cached --others --exclude-standard .)
else
  cp -Rp . "$dest/"
  rm -rf "$dest/.src" "$dest/out"
fi
[[ -x "$dest/build.sh" ]] || die "no build.sh in the copy of $(pwd)"

# --- build ----------------------------------------------------------------
cid=$(docker create --platform "$PLATFORM" -w "$BUILD_DIR/android/tun2socks" "$image" ./build.sh)
docker cp "$stage/." "$cid:$BUILD_DIR"
log "running build.sh in $BUILD_DIR/android/tun2socks ($PLATFORM container)"
rc=0
docker start -a "$cid" || rc=$?

# Copied after a difference too, so the new files can be read and tested.
rm -rf out
if docker cp "$cid:$BUILD_DIR/android/tun2socks/out" out 2>/dev/null; then
  log "copied the four files into $(pwd)/out"
fi
[[ $rc -eq 0 ]] || die "build.sh exited $rc in the container"
