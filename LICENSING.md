# Licensing

Copyright (C) 2026 The Fortiva Authors

[LICENSE](LICENSE) is the GNU General Public License, version 3. This file
says which builds of Fortiva VPN it covers, which licence each folder is
under, and which additional terms come with it.
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) lists the components from
other projects and their licences.

## Each build

| Build | Licence |
| --- | --- |
| Android, for phones and Android TV | GPL-3.0-or-later, with the additional terms below |
| Windows | GPL-3.0-or-later, with the additional terms below |
| macOS | GPL-3.0-or-later, with the additional terms below |
| iOS | Proprietary, see [The iOS build](#the-ios-build) |

### The Android, Windows and macOS builds

The Android, Windows and macOS apps are free software: you can redistribute them
and/or modify them under the terms of the GNU General Public License as
published by the Free Software Foundation, either version 3 of the License,
or (at your option) any later version, with the additional terms below.

They are distributed in the hope that they will be useful, but WITHOUT ANY
WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
FOR A PARTICULAR PURPOSE. See the GNU General Public License in
[LICENSE](LICENSE) for more details.

The Android build contains code from other projects under GPL-3.0. The
Windows and macOS builds did until their core moved to Xray-core v26.11.9:

- **Android.** The native layer under
  `android/app/src/main/java/com/vpn/fortivavpn/` is a fork of
  [v2rayNG](https://github.com/2dust/v2rayNG), and some of its files come
  from [shadowsocks-android](https://github.com/shadowsocks/shadowsocks-android).
  The core, `android/app/libs/libv2ray.aar`, links
  [psiphon-tunnel-core](https://github.com/Psiphon-Labs/psiphon-tunnel-core).
  All three are GPL-3.0.
- **Windows.** Until Xray-core v26.9.30, the tunnel service,
  `fortiva-core.exe` (`windows/core/`), linked the Shadowsocks support of
  Xray-core, which used [sing](https://github.com/SagerNet/sing) and
  [sing-shadowsocks](https://github.com/SagerNet/sing-shadowsocks). Both are
  GPL-3.0-or-later. Since v26.9.30, Shadowsocks 2022 is Xray-core's own
  code (MPL-2.0), and the service links neither. The routing data the
  build ships next to the service (`geoip.dat` and `geosite.dat`) is
  GPL-3.0.
- **macOS.** The tunnel service in the app, `Contents/MacOS/fortiva-core`,
  is the same program as the Windows one, built from `windows/core/` for
  macOS (`macos/`), so the same holds for it.

### The source of each release

The source of each release of the Android, Windows and macOS apps is published at
https://github.com/SynAdam/fortivavpn, and each release is tagged `vX.Y.Z`
there. Its history starts at version 2.2.0. At each release it gets one
commit for each change made since the previous release. Google Play,
fortivavpn.com and the Telegram channel link to it next to the download.

That copy leaves out a few addresses and keys that the app uses to reach
our service, so `lib/api/built_in.dart` is empty there. You can also get
the complete source of the version you have, with those values. Email
admin@fortivavpn.com and name the version. This offer is valid for three
years from the date you received that version.

### The iOS build

Copyright (c) 2026 The Fortiva Authors. All rights reserved.

The iOS app is not under the GPL, so it may hold no GPL-licensed code.

**A correction.** This section used to say that the iOS app held no GPL
code. That was wrong for the iOS builds made so far. They link LibXray
(`ios/Frameworks/LibXray.xcframework`), and LibXray includes the
Shadowsocks 2022 support of Xray-core, which is built on sing and
sing-shadowsocks (GPL-3.0-or-later).

If you received one of those iOS builds, you can get the complete
corresponding source of the GPL code in it: the source of sing,
sing-shadowsocks, Xray-core and LibXray as built into that build. Email
admin@fortivavpn.com and name the build. This offer is valid for three
years from the date you received that build.

**The fix.** The iOS tunnel runs FortivaCore, which `ios/core/build.sh`
builds from source with the `fortiva_nogpl` build tag, and LibXray has left
the repository. The tag leaves
Shadowsocks 2022 out of Xray-core
(`ios/core/patches/xray-nogpl-ss2022.patch`), so the iOS app cannot use
Shadowsocks 2022 links. The tag was added to keep sing and
sing-shadowsocks out of the build. Since v26.9.30, Xray-core links
neither, with or without the tag.
`ios/core/build.sh` and `windows/core/check_ios_build.sh` refuse a build
that contains them. An iOS release with FortivaCore holds these components:

```text
  The Fortiva authors' Go code from windows/core   see "The shared code"
  Xray-core, with Fortiva's patches                Mozilla Public License 2.0
  REALITY (github.com/xtls/reality)                Mozilla Public License 2.0; its
                                                   files from Go's crypto/tls under
                                                   BSD-3-Clause
  The other Go modules Xray-core uses              MIT, BSD and Apache-2.0;
                                                   juju/ratelimit under LGPL-3.0
                                                   with a linking exception
  The Go standard library                          BSD-3-Clause
  Flutter packages                                 MIT / BSD / Apache-2.0
  Routing data (ios/core/geo)                      CC BY 4.0 (DB-IP) and MIT
                                                   (v2fly/domain-list-community)
```

`windows/core/check_ios_build.sh` lists every Go module of the iOS build
with its licence.

Psiphon is not in the iOS build. Its tunnel library is GPL-3.0, so the iOS
app has no Psiphon backup network. The routing data the Android, Windows
and macOS builds ship (`geoip.dat` and `geosite.dat`) is GPL-3.0 too, so the
iOS build may not ship it. The iOS app ships its own `geoip.dat` and
`geosite.dat` instead (`ios/core/geo/`), which `windows/core/cmd/geobuild`
builds from DB-IP's IP to Country Lite (CC BY 4.0), the `dlc.dat` of
v2fly/domain-list-community (MIT) and public facts from IANA.
`THIRD-PARTY-NOTICES.md` names each source, and `ios/core/check_geo.sh`
refuses any other routing data in the iOS build.

MPL-2.0 is file-level copyleft: the source of every MPL-licensed file we
ship must be available, and linking from other code is permitted. We
change Xray-core only with the patches in `android/core/patches/` and
`ios/core/patches/`. The patch files are the source of every file they
change, and both folders are published with this repository. REALITY,
and every file of Xray-core the patches do not change, are shipped
unmodified, and their source is at https://github.com/XTLS/REALITY and
https://github.com/XTLS/Xray-core. None of the above obliges the
surrounding application to be free software.

This distinction is not cosmetic. GPL-3.0 and the Apple App Store are widely
held to be incompatible, because Apple's terms of service impose usage
restrictions that GPL section 6 forbids a distributor from adding. VLC and
GNU Go were both removed from the App Store on those grounds. Shipping the
iOS app under a repository-wide GPL-3.0 grant would have asserted exactly
that conflict.

## The shared code

`lib/` is compiled into every build. The Fortiva authors hold the copyright
of their own code in `lib/`, of the first-party Swift under `ios/` and of
the first-party Go under `windows/core/`. They license `lib/` under
GPL-3.0-or-later as part of the Android, Windows and macOS builds, and under
the proprietary terms above as part of the iOS build. A copyright holder may
license its own work in more than one way, and the two grants do not
conflict. Outside contributions come under the terms in
[CONTRIBUTING.md](CONTRIBUTING.md), which let the Fortiva authors ship them
in every build.

FortivaCore, the tunnel core of the iOS app, is built from these packages
of `windows/core/`. The Fortiva authors license their own code in each of
them under GPL-3.0-or-later, like the rest of `windows/`, and under the iOS
terms as part of the iOS build:

- `windows/core/apple`
- `windows/core/internal/binding`
- `windows/core/internal/calls`
- `windows/core/internal/config`
- `windows/core/internal/control`
- `windows/core/internal/engine`
- `windows/core/internal/link`
- `windows/core/internal/nat64`
- `windows/core/internal/xray`

The nine packages were checked against GPL-licensed code before this
grant, on 2026-12-01 and 2026-12-02. This was needed because parts of them
were written to give the same results as the Android app, whose native
layer is a fork of v2rayNG (GPL-3.0). The check had three steps:

1. A comparison read the nine packages next to v2rayNG, AndroidLibXrayLite
   (LGPL-3.0) and the Android files that came from the v2rayNG fork. It
   flagged 12 functions whose structure followed that code.
2. Those functions were deleted and written again from the public formats
   only, such as Xray-core's documentation and the share-link formats. The
   GPL sources were not opened while they were written.
3. A second comparison flagged one more function, which was written again
   in the same way. A third comparison, on 2026-12-02, flagged nothing.

Code sent for these packages must follow the rules in
[CONTRIBUTING.md](CONTRIBUTING.md) for the folders that go into the iOS
build.

## Each folder

| Folder | What it holds | Licence |
| --- | --- | --- |
| `lib/` | The Flutter app, shared by every build | GPL-3.0-or-later in the Android, Windows and macOS builds. The iOS terms in the iOS build. |
| `test/` | Tests of `lib/` | GPL-3.0-or-later |
| `android/` | The Android app: its native layer, its core and its store text | GPL-3.0-or-later. Files from other projects keep their own licence, such as the Xray-core patches in `android/core/patches/` (MPL-2.0). |
| `windows/` | The Windows app: its runner, its tunnel service (`windows/core/`) and its installer | GPL-3.0-or-later. The packages FortivaCore is built from are also under the iOS terms in the iOS build ([The shared code](#the-shared-code)). Wintun keeps its own licence. |
| `macos/` | The macOS app: its runner, the launchd daemon that runs the tunnel service from `windows/core/`, and its release script | GPL-3.0-or-later |
| `ios/` | The iOS app, and the build of its tunnel core (`ios/core/`) | The iOS terms. Components from other projects keep their own licence, such as the Xray-core patches in `ios/core/patches/` (MPL-2.0) and the routing data in `ios/core/geo/` (CC BY 4.0 and MIT). |
| `assets/` | Fonts, images and the app icon | The fonts keep their own licence, the SIL Open Font License 1.1. The rest is GPL-3.0-or-later, and the logo also falls under the additional terms below. |
| `web/` | Flutter's web files. No web build is released. | GPL-3.0-or-later |
| `tool/`, `scripts/` | Scripts that draw store images, and a device test | GPL-3.0-or-later |
| `.github/` | Issue forms and the checks of this copy | GPL-3.0-or-later |

THIRD-PARTY-NOTICES.md names each file from another project and its
licence.

## Additional terms under GPL-3.0 section 7

The Fortiva authors add these terms, under section 7 of the GNU General
Public License, to the material they hold the copyright to. They do not apply to code from
other projects.

1. **No trademark rights, section 7(e).** This licence gives no right to use
   the names Fortiva and Fortiva VPN, or the Fortiva logo, as trademarks.
   They identify the Fortiva apps.
2. **A modified version is marked as different, section 7(c).** If you
   publish a modified version, give it its own name, its own icon and its
   own application ID, and do not present it as ours. On Android the
   application ID is `applicationId` in `android/app/build.gradle.kts`.
