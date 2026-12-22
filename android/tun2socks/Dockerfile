# The toolchain that builds libtun2socks.so.
#
# build-in-linux.sh builds this image and runs build.sh in a container of
# it. Every input is pinned here, so the same source gives the same four
# .so files on any machine that runs this image:
#
# - the base image by digest (Debian 12, linux/amd64),
# - Debian's packages by the snapshot.debian.org date the base image was
#   made from,
# - the NDK by version and sha256, downloaded from dl.google.com.
#
# The steps up to and including the NDK are the same as in
# ../core/Dockerfile, so Docker reuses those layers when the core's image
# is already on the machine. Keep them the same when you change either.
#
# The NDK is r28c because the shipped files say so: each one carries the
# NDK's ABI note ("r28c", "13676358"), and its .comment section names the
# clang of that NDK. The "+bolt" and "+mlgo" in that name mean the Linux
# NDK; the macOS NDK's clang says "-bolt" and "-mlgo". README.md has the
# details.
#
# Google builds the NDK for Linux for x86_64 only, so the image is
# linux/amd64 on every machine. Docker Desktop on an Apple silicon Mac runs
# it through Rosetta or QEMU.
#
# build-in-linux.sh refuses to build when NDK_VERSION differs from
# REQUIRED_NDK in build.sh. Nothing else in this image is read from the
# source tree: it is built without a context.

# debian:bookworm-slim: this digest is its linux/amd64 image, from the index
# sha256:7ff6ba31527b9e336162fa061746c366c4b2032f4d2cff2078bea43f78efe3f8.
# build-in-linux.sh builds with --platform linux/amd64.
FROM debian:bookworm-slim@sha256:ec31d744f83f4a73447ba045aaab9409997efe5cc706eca4890c1be36cc1606a

SHELL ["/bin/bash", "-euo", "pipefail", "-c"]

# build.sh needs curl to fetch the sources; the NDK step needs unzip. The
# rest of the list is the core's, kept so the layer is shared. The base
# image's apt sources name the snapshot it was made from, and apt reads that
# snapshot instead of the live archive, so these versions do not move.
ARG DEBIAN_SNAPSHOT=20261020T213255Z
RUN sources=/etc/apt/sources.list.d/debian.sources; \
    grep -qF "# http://snapshot.debian.org/archive/debian/${DEBIAN_SNAPSHOT}" "$sources"; \
    sed -i \
      -e "s|^URIs: http://deb.debian.org/debian-security\$|URIs: http://snapshot.debian.org/archive/debian-security/${DEBIAN_SNAPSHOT}|" \
      -e "s|^URIs: http://deb.debian.org/debian\$|URIs: http://snapshot.debian.org/archive/debian/${DEBIAN_SNAPSHOT}|" \
      "$sources"; \
    [[ $(grep -c "^URIs: http://snapshot.debian.org/archive/" "$sources") == 2 ]]; \
    apt-get -o Acquire::Check-Valid-Until=false update; \
    apt-get install -y --no-install-recommends \
      binutils ca-certificates curl patch perl unzip; \
    rm -rf /var/lib/apt/lists/*

# Android NDK r28c. Google's package index
# (https://dl.google.com/android/repository/repository2-3.xml) lists this
# file with sha1 a7b54a5de87fecd125a17d54f73c446199e72a64. ndk-build uses
# the NDK's own make, so the image needs no other build tools.
ARG NDK_VERSION=28.2.13676358
ARG NDK_RELEASE=r28c
ARG NDK_SHA256=dfb20d396df28ca02a8c708314b814a4d961dc9074f9a161932746f815aa552f
RUN curl -fsSLo /tmp/ndk.zip "https://dl.google.com/android/repository/android-ndk-${NDK_RELEASE}-linux.zip"; \
    echo "${NDK_SHA256}  /tmp/ndk.zip" | sha256sum -c -; \
    unzip -q /tmp/ndk.zip -d /tmp/ndk; \
    mkdir -p /opt/android-sdk/ndk; \
    mv "/tmp/ndk/android-ndk-${NDK_RELEASE}" "/opt/android-sdk/ndk/${NDK_VERSION}"; \
    rm -rf /tmp/ndk /tmp/ndk.zip; \
    grep -qx "Pkg.Revision = ${NDK_VERSION}" "/opt/android-sdk/ndk/${NDK_VERSION}/source.properties"

ENV ANDROID_NDK_HOME=/opt/android-sdk/ndk/${NDK_VERSION} \
    LC_ALL=C.UTF-8 \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

WORKDIR /build
