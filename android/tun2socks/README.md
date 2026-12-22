# libtun2socks.so

The second native binary in the tunnel path, next to `libv2ray.aar`.
Every packet the app tunnels passes through it.

`./build-in-linux.sh` builds it from pinned sources, and its four files
are the shipped files, byte for byte. So anyone can check the shipped
files, read the source they come from, and patch it.

## What is shipped

`../app/libs/<abi>/libtun2socks.so` for arm64-v8a, armeabi-v7a, x86 and
x86_64. They were taken from the v2rayNG 1.10.8 APK. On 2026-12-21
`build-in-linux.sh` built all four from the sources below, twice, each
time in a new container, and both times got the shipped files.
`checksums.txt` holds their sha256.

v2rayNG builds them with `compile-tun2socks.sh` and `tun2socks.mk` from
two git submodules. These are the commits its tag 1.10.8 pins:

| Source | Commit | Licence |
|---|---|---|
| [XTLS/badvpn](https://github.com/XTLS/badvpn), with lwIP inside it | `e68480088a48c8930d29f54e30e9d6deaaf32c47` | BSD-3-Clause |
| [shadowsocks/libancillary](https://github.com/shadowsocks/libancillary) | `232d69a5ebb4461b572bd3f3b97088091e01c243` | BSD three-clause, its `COPYING` |
| `tun2socks.mk`, copied from [v2rayNG](https://github.com/2dust/v2rayNG) 1.10.8 | `3bf911da9c5a7c1092e3f8594e08a5ae5d29b9bc` | Apache-2.0 |

XTLS/badvpn is a fork of shadowsocks/badvpn, which is a fork of
[ambrop72/badvpn](https://github.com/ambrop72/badvpn). Do not build from
ambrop72/badvpn. It has no `--sock-path` and no `--tunmtu`, and the app
passes both (`Tun2socksArgs.kt`), so a tun2socks built from it exits at
start and every connect fails. libancillary is linked into the same file.
The app hands the tun device to tun2socks through a Unix socket
(`--sock-path`), and libancillary receives it.

What the files say about themselves:

| Fact | Value | Where it comes from |
|---|---|---|
| Version | BadVPN tun2socks 1.999.130 | the `initializing BadVPN tun2socks 1.999.130` string |
| NDK | r28c, 28.2.13676358 | the NDK's ABI note in each file (`llvm-readelf -n`) |
| Android API | 21 | the same note |
| Compiler | Android clang 19.0.1, build 13624864, based on r530567e, of the Linux NDK | the `.comment` section |
| Build id | none | `tun2socks.mk` links with `--build-id=none` |

NDK r28c is the NDK the core is built with too (`../core/Dockerfile`).
Its clang is build 13624864. The `.comment` text says `+bolt, +mlgo`, and
only the Linux NDK's clang says that. The macOS NDK's says `-bolt, -mlgo`.
v2rayNG's workflow at tag 1.10.8 installs another NDK (29.0.13113456), but
the note in the files and the build both say r28c.

## Building

```bash
./build-in-linux.sh
```

It needs Docker and nothing else. It builds the image from `Dockerfile`
(Debian 12 by digest, NDK r28c by sha256), runs `build.sh` in a
linux/amd64 container, and copies the four files into `out/`. It exits 0
only when all four are the shipped files. On an Apple silicon Mac it took
2 minutes 20 seconds with the image already built. The first image build
downloads the 722 MB NDK, unless the core's image is on the machine:
`Dockerfile` shares its first steps with `../core/Dockerfile`, so Docker
reuses those layers.

`build.sh` does the work:

1. It downloads the two archives by commit into `.src/` and checks the
   sha256 of each on every run.
2. It runs `ndk-build` with the arguments of v2rayNG's
   `compile-tun2socks.sh` (android-21), for the four ABIs.
3. It checks the four files: every `LOAD` segment of the 64-bit ones is
   16 KB aligned; each file has every option the app passes; no file names
   a folder of the build machine.
4. It prints the sha256 of each file and compares it with
   `checksums.txt`. It exits 1 when any differs.

It never writes to `../app/libs`.

`./build.sh` alone builds with the NDK on this machine. The macOS NDK r28c
makes the same code, but the files are not the shipped ones, because the
compiler name in `.comment` differs. On arm64-v8a, x86 and x86_64 that is
2 bytes. On armeabi-v7a, `.comment` holds one more string, the later parts
of the file move, and 841 bytes differ. Use `./build-in-linux.sh` to
compare with the shipped files.

## What is checked

`./verify.sh` runs in CI, and on every pull request that changes this
folder:

1. It compares each shipped `.so` with `checksums.txt`, so a swapped
   binary fails the check instead of shipping unnoticed.
2. It checks 16 KB `LOAD` alignment on the 64-bit ABIs. An unaligned
   `.so` fails at `System.loadLibrary("tun2socks")` at runtime on an
   Android 15 device with 16 KB pages, not at build time, and then the app
   cannot connect at all on that device.

The 32-bit ABIs keep 4 KB pages and are not subject to the requirement.

`./build-in-linux.sh` is not in CI. Each run downloads the 722 MB NDK and
builds an image before it builds anything, which costs more of the monthly
Actions minutes than it is worth for a folder that rarely changes. Run it
by hand after any change to this folder.

## Replacing the shipped files

Every packet the app tunnels goes through this library. Replace a shipped
file only after a change to its source, and only after the device tests
below.

1. Change the commit and sha256 in `build.sh`, or `tun2socks.mk`.
2. Run `./build-in-linux.sh`. It exits 1 because the files differ, and
   `out/` holds the new ones.
3. Test them in a debug build, on a 32-bit Android TV (armeabi-v7a) and on
   a 64-bit phone (arm64-v8a). The emulators on an Apple silicon Mac run
   arm64 only, so they cannot test the 32-bit file. On each device:
   connect on each kind of server the app offers, keep one session up for
   an hour, use an app that sends UDP, set Private DNS to a provider and
   check that names resolve, and disconnect.
4. Copy `out/<abi>/libtun2socks.so` into `../app/libs/<abi>/`, put the new
   sums into `checksums.txt`, and update the source facts above and in
   `../../THIRD-PARTY-NOTICES.md`.
5. Run `./verify.sh` and `./build-in-linux.sh`. Both exit 0 again.
