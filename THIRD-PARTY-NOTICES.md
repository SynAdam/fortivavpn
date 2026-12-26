# Third-party notices

Fortiva VPN is built on existing open-source work. Each component below
keeps its own licence, and those licences apply to the distributed app.

**The platforms differ.** The Android, Windows and macOS builds contain
GPL-3.0 code and are GPL-3.0 as a whole. The iOS build is not GPL, so it may
contain none. The iOS builds made before FortivaCore did: their LibXray
core carried sing and sing-shadowsocks (see iOS below). FortivaCore, the
iOS tunnel core that replaced it, leaves them out. See `LICENSING.md` for what
that means for each build.

---

# Android

## v2rayNG: GPL-3.0

The native Android layer (`android/app/src/main/java/com/vpn/fortivavpn/`,
72 Kotlin files) is derived from **v2rayNG** by 2dust:

- Upstream: https://github.com/2dust/v2rayNG
- Licence: GNU General Public License v3.0

Traces of the original package remain in the source, for example the
`com.v2ray.ang.action.*` broadcast constants in `AppConfig.kt` and the
`isXray()` application-id check in `util/Utils.kt`.

Because this is a derivative work, the whole application is distributed
under GPL-3.0 and the complete corresponding source must be offered to
anyone who receives the app.

## shadowsocks-android: GPL-3.0

Files under `android/app/src/main/java/com/vpn/fortivavpn/plugin/` carry
explicit GPL-3.0 headers:

- Copyright (C) 2021 nekohasekai <contact-sagernet@sekai.icu>
- Copyright (C) 2021 Max Lv <max.c.lv@gmail.com>
- Copyright (C) 2021 Mygod Studio <contact-shadowsocks-android@mygod.be>
- Upstream: https://github.com/shadowsocks/shadowsocks-android

## libv2ray (`android/app/libs/libv2ray.aar`)

The Android VPN core. Despite the `libv2ray` name (the Java package the
binding exposes, kept for source compatibility), this embeds **Xray-core**,
not v2ray-core.

- Xray-core: Mozilla Public License 2.0, https://github.com/XTLS/Xray-core
- The `autoselect` outbound, added to Xray-core by
  `android/core/patches/xray-autoselect.patch`: Mozilla Public License 2.0.
  Written by CluvexStudio for ZedSecure, taken from
  https://github.com/CluvexStudio/Xray-core (branch `zedsecure`). The patch
  file is the source of every Xray-core file we change.
- Dialling a sinkhole address by its sniffed name, added to Xray-core by
  `android/core/patches/xray-sinkhole.patch`: Mozilla Public License 2.0.
  Written for Fortiva. It changes `app/dispatcher/default.go` and adds
  `app/dispatcher/sinkhole.go` and its test.
- A calmer failover for the autoselect outbound, added to Xray-core by
  `android/core/patches/xray-failover-calm.patch`: Mozilla Public License
  2.0. Written for Fortiva. It changes files under `proxy/autoselect/` and
  `infra/conf/autoselect.go`, and adds `proxy/autoselect/failover_calm_test.go`.
- The backend's stability penalty in the autoselect outbound's choice of
  door, added to Xray-core by
  `android/core/patches/xray-stability-penalty.patch`: Mozilla Public
  License 2.0. Written for Fortiva. It changes files under
  `proxy/autoselect/` and `infra/conf/autoselect.go`, and adds
  `proxy/autoselect/stability_penalty_test.go` and
  `proxy/autoselect/stability_penalty_integration_test.go`.
- Finding out which door failed before the autoselect outbound leaves one,
  added to Xray-core by `android/core/patches/xray-verified-failures.patch`:
  Mozilla Public License 2.0. Written for Fortiva. It changes
  `proxy/proxy.go` and files under `proxy/autoselect/`, and adds
  `proxy/autoselect/silence.go` and the tests `silence_test.go`,
  `owner_test.go`, `verified_failures_test.go` and
  `verified_failures_integration_test.go` there.
- Closing an outbound's gRPC clients when the outbound closes, added to
  Xray-core by `android/core/patches/xray-grpc-close.patch`: Mozilla Public
  License 2.0. Written for Fortiva. It changes
  `app/proxyman/outbound/handler.go`, `transport/internet/memory_settings.go`
  and `transport/internet/grpc/dial.go`, and adds
  `transport/internet/grpc/close_test.go`.
- Loading a door without TLS as before, added to Xray-core by
  `android/core/patches/xray-plain-doors.patch`: Mozilla Public License
  2.0. Written for Fortiva. It changes `infra/conf/xray.go` and adds
  `infra/conf/plain_doors_test.go`.
- Starting the Windows adapter as before, added to Xray-core by
  `android/core/patches/xray-windows-adapter.patch`: Mozilla Public License
  2.0. Written for Fortiva. It changes `proxy/tun/tun_windows.go`.
- AndroidLibXrayLite (the gomobile binding): GNU Lesser General Public
  License 3.0. https://github.com/2dust/AndroidLibXrayLite
- sing and sing-shadowsocks, in the cores built before Xray-core v26.9.30,
  whose Shadowsocks support used them: GNU General Public License v3.0,
  or (at your option) any later
  version. Copyright (C) 2022 nekohasekai. https://github.com/SagerNet/sing
  and https://github.com/SagerNet/sing-shadowsocks. Since v26.9.30,
  Shadowsocks 2022 is Xray-core's own code (MPL-2.0), and the core links
  neither.

Exact versions are pinned in `android/core/go.mod` and recorded in
`android/core/checksums.txt`; the full transitive dependency set, with
checksums, is in `android/core/go.sum`. Built from source by
`android/core/build.sh`, which `android/core/build-in-linux.sh` runs in a
pinned Linux container for the core the app ships.

MPL-2.0 is file-level copyleft: modifications to MPL-licensed files must be
published, but linking from other code is permitted. The only MPL files we
change are the Xray-core files in the patch named above, and that patch is
published with the source of the Android build.

> Before 2026-08 this artifact instead embedded `v2fly/v2ray-core` v5.38.0 via
> `2dust/AndroidLibV2rayLite`, and this notice listed both cores because the
> build could not be inspected. That is no longer what ships.

## tun2socks (`android/app/libs/*/libtun2socks.so`)

badvpn's tun2socks with libancillary linked in, as v2rayNG 1.10.8 ships it.
`android/tun2socks/build.sh` builds it from the sources below with NDK r28c,
and `android/tun2socks/build-in-linux.sh` gives the shipped files byte for
byte. `android/tun2socks/README.md` says how.

badvpn:

- Source: https://github.com/XTLS/badvpn at commit
  `e68480088a48c8930d29f54e30e9d6deaaf32c47`. XTLS/badvpn is a fork of
  https://github.com/shadowsocks/badvpn, which is a fork of
  https://github.com/ambrop72/badvpn.
- Version: BadVPN tun2socks 1.999.130
- Copyright (c) 2009, Ambroz Bizjak. `socks_udp_client/` is
  Copyright (C) 2018 Jigsaw Operations LLC, with changes by Ambroz Bizjak.
- Licence: BSD-3-Clause, the `COPYING` file in the source

lwIP, inside badvpn's source (`lwip/`) and compiled into the same file:

- Copyright (c) 2001-2004 Swedish Institute of Computer Science, and the
  other authors named in its file headers
- Licence: BSD-3-Clause, the `lwip/COPYING` file in badvpn's source

libancillary, linked into the same file:

- Source: https://github.com/shadowsocks/libancillary at commit
  `232d69a5ebb4461b572bd3f3b97088091e01c243`
- Copyright: Nicolas George
- Licence: a three-clause BSD licence, the `COPYING` file in the source:

  > Redistribution and use in source and binary forms, with or without
  > modification, are permitted provided that the following conditions are
  > met:
  >
  > 1. Redistributions of source code must retain the above copyright
  >    notice, this list of conditions and the following disclaimer.
  > 2. Redistributions in binary form must reproduce the above copyright
  >    notice, this list of conditions and the following disclaimer in the
  >    documentation and/or other materials provided with the distribution.
  > 3. The name of the author may not be used to endorse or promote products
  >    derived from this software without specific prior written permission.
  >
  > THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
  > IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES
  > OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED.
  > IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT,
  > INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT
  > NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
  > DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
  > THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
  > (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
  > THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

`android/tun2socks/tun2socks.mk`, the build file, is copied from v2rayNG
1.10.8: Copyright (C) 2009 The Android Open Source Project, Apache License
2.0.

## psiphon-tunnel-core: GPL-3.0

Psiphon's tunnel library is compiled into `libgojni.so` inside
`android/app/libs/libv2ray.aar`, next to Xray-core. The app uses it as its
last resort, when nothing else connects. We bind its `MobileLibrary/psi`
package ourselves; we do not ship Psiphon's prebuilt `ca.psiphon.aar` or its
`PsiphonTunnel.java`.

- Upstream: https://github.com/Psiphon-Labs/psiphon-tunnel-core
- Version: v2.0.44, commit `97c7eb11de4e7f5ebb3cfe7ee4c823764ca6aa21`,
  pinned in `android/core/go.mod`
- Copyright: Psiphon Inc.
- Licence: GNU General Public License v3.0, or (at your option) any later
  version, as its file headers say

Its own dependencies keep their own licences. The full set, with checksums,
is in `android/core/go.sum`. Two of them are changed for this build:

- Psiphon's fork of quic-go (https://github.com/Psiphon-Labs/quic-go, MIT).
  `android/core/patches/psiphon-quic-go/qpack-v0.6.patch` moves its `http3`
  package to the quic-go/qpack version Xray-core needs. Written for Fortiva,
  MIT. The patch file is the source of every file we change.
- `github.com/tailscale/netlink` (Apache-2.0) is built at a newer commit
  than Psiphon pins. We do not change its code.

Several more are built at newer versions than Psiphon pins, without changes
to their code, mostly because Xray-core needs the newer version.
`android/core/README.md`, section Psiphon, lists them.

The GPL covers the code. Connecting to Psiphon's network is a separate
permission, set by Psiphon's own terms.

## Android helper code: Apache-2.0

`helper/ItemTouchHelperAdapter.kt`, `helper/ItemTouchHelperViewHolder.kt`
and `helper/SimpleItemTouchHelperCallback.kt`:

- Copyright (C) 2015 Paul Burke, Apache License 2.0

## Routing data (`geoip.dat` and `geosite.dat`): GPL-3.0

Two data files that Xray-core reads for its routing rules. The Android and
Windows builds ship the files that AndroidLibXrayLite carries, at the
version pinned in `android/core/go.mod`: inside `libv2ray.aar` on Android,
and next to `fortiva-core.exe` on Windows. They are separate data files,
not code linked into the app.

- Upstream: https://github.com/Loyalsoldier/v2ray-rules-dat
- Licence: GNU General Public License v3.0
- `geoip.dat` includes GeoLite2 data created by MaxMind, available from
  https://www.maxmind.com.

## MMKV: BSD-3-Clause, with OpenSSL, Apache-2.0 and zlib parts

MMKV 1.3.14 (`com.tencent:mmkv-static`) stores settings for the native
layer.

- Upstream: https://github.com/Tencent/MMKV
- Copyright (C) 2018 THL A29 Limited, a Tencent company. BSD 3-Clause
  License.
- It contains parts of OpenSSL 1.1.0i (its AES code), under the OpenSSL
  License and the original SSLeay License. Copyright (c) 1998-2018 The
  OpenSSL Project. Copyright (C) 1995-1998 Eric Young (eay@cryptsoft.com).
  - This product includes software developed by the OpenSSL Project for use
    in the OpenSSL Toolkit. (http://www.openssl.org/)
  - This product includes cryptographic software written by Eric Young
    (eay@cryptsoft.com).
- It also contains MultiprocessSharedPreferences 1.0 (Apache License 2.0)
  and zlib 1.2.11 (zlib License, Copyright (C) 1995-2017 Jean-loup Gailly
  and Mark Adler).

## Google Play libraries: not open source

The Android build includes these libraries from Google. They are not open
source, and they are not in this repository: Gradle downloads them from
Google's Maven repository when it builds the app. Google's terms apply to
them, not the GPL.

| Library | Version | Brought in by | Terms |
| --- | --- | --- | --- |
| Google Play Billing Library, `com.android.billingclient:billing` | 8.0.0 | the Flutter package `in_app_purchase_android` | Android Software Development Kit License |
| Play Install Referrer Library, `com.android.installreferrer:installreferrer` | 2.2 | the Flutter package `play_install_referrer` | Android Software Development Kit License |
| Play In-App Review, `com.google.android.play:review` | 2.0.2 | the app (`android/app/build.gradle.kts`) | Play Core Software Development Kit Terms of Service |
| Play Core Common, `com.google.android.play:core-common` | 2.0.4 | Play In-App Review | Play Core Software Development Kit Terms of Service |
| Google Play services `play-services-base` | 18.5.0 | Play Billing | Android Software Development Kit License |
| Google Play services `play-services-basement` | 18.4.0 | Play Billing and Play In-App Review | Android Software Development Kit License |
| Google Play services `play-services-tasks` | 18.2.0 | Play Billing and Play In-App Review | Android Software Development Kit License |
| Google Play services `play-services-location` | 19.0.0 | Play Billing | Android Software Development Kit License |
| Google Play services `play-services-places-placereport` | 17.0.0 | `play-services-location` | Android Software Development Kit License |

- Android Software Development Kit License: https://developer.android.com/studio/terms
- Play Core Software Development Kit Terms of Service:
  https://developer.android.com/guide/playcore/license

Play Billing also brings in Google's data transport libraries, which are
open source under the Apache License 2.0:
`com.google.android.datatransport` `transport-api` 3.0.0,
`transport-backend-cct` 3.1.8 and `transport-runtime` 3.1.8, and
`com.google.firebase` `firebase-encoders` 17.0.0, `firebase-encoders-json`
18.0.0 and `firebase-encoders-proto` 16.0.0.

---

# iOS

The iOS build is not GPL, so it may contain no GPL-licensed code
(`LICENSING.md`, "The iOS build"). The Android native layer is not compiled
into it, and neither is Psiphon.

## FortivaCore: the tunnel core from windows/core

`ios/core/build.sh` builds `FortivaCore.xcframework` from source: the iOS
binding in `windows/core/apple` and the `windows/core` packages it runs,
which the Fortiva authors license under the iOS terms (`LICENSING.md`,
"The shared code"), with Xray-core and the Go modules below. The app and
its tunnel extension run it.

### Xray-core: MPL-2.0

The same pinned commit and the same `android/core/patches` as the Android
core (see above), and eight patches of the iOS build, the `xray-*.patch`
files in `ios/core/patches/`. All eight are Mozilla Public License 2.0 and
were written for Fortiva:

- `xray-nogpl-ss2022.patch` builds Shadowsocks 2022 only without the
  `fortiva_nogpl` tag, which the iOS build sets. It was written to keep
  sing and sing-shadowsocks out of the iOS build; since v26.9.30
  Xray-core links neither. It changes `infra/conf/shadowsocks.go` and
  `main/commands/all/api/inbound_user_add.go`, and adds
  `infra/conf/shadowsocks_2022.go` (code moved unchanged out of
  `shadowsocks.go`), `infra/conf/shadowsocks_2022_nogpl.go`,
  `infra/conf/shadowsocks_2022_nogpl_test.go`,
  `main/commands/all/api/inbound_user_add_ss2022.go` and
  `main/commands/all/api/inbound_user_add_nogpl.go`.
- `xray-tun-refuse-ipv6.patch` makes the TUN inbound answer an IPv6
  connection with a reset. It changes `proxy/tun/stack.go` and adds
  `proxy/tun/stack_refuse_ipv6_test.go`.
- `xray-tun-fd-close.patch` makes the TUN inbound close the copy of the
  tunnel's descriptor it is given. It changes `proxy/tun/tun_darwin.go`.
- `xray-tun-tcp-memory.patch` gives the TUN inbound's TCP connections a
  smaller window and takes at most 224 of them at once. It changes
  `proxy/tun/stack.go` and `proxy/tun/tcp_lightweight.go`, and adds
  `proxy/tun/stack_memory_test.go`.
- `xray-tun-trim-idle.patch` makes the TUN inbound list its open TCP
  connections and end the ones idle longest when asked. It changes
  `proxy/tun/handler.go` and adds `proxy/tun/handler_idle.go` and
  `proxy/tun/handler_idle_test.go`.
- `xray-tun-lookup-flows.patch` makes a UDP flow to port 53 through the
  TUN inbound end soon after its last answer. It changes
  `proxy/tun/handler.go` and adds `proxy/tun/handler_lookup.go` and
  `proxy/tun/handler_lookup_test.go`.
- `xray-metrics-no-pprof.patch` makes the metrics app serve no
  `/debug/pprof/` routes. It changes `app/metrics/metrics.go` and
  `app/metrics/metrics_test.go`.
- `xray-grpc-receive-window.patch` fixes a gRPC link's own receive window
  at 1 MiB at most, and the connection's at 16 MiB. It changes
  `transport/internet/grpc/dial.go` and adds
  `transport/internet/grpc/receive_window_test.go`.

The patch files are the source of every Xray-core file we change, and they
are published with this repository.

### golang.org/x/net: BSD-3-Clause

The version pinned in `windows/core/go.mod`, Copyright 2009 The Go Authors,
with two patches of the iOS build, the `x-net-*.patch` files in
`ios/core/patches/`. Both are under the BSD 3-Clause License, like the file
they change, and were written for Fortiva. Both save memory:

- `x-net-http2-write-scratch.patch` makes the HTTP/2 client read a request
  body into a buffer of at most 16 KiB, where upstream uses up to 512 KiB.
  It changes `http2/transport.go` and adds
  `http2/transport_write_scratch_test.go`.
- `x-net-http2-receive-window.patch` makes the HTTP/2 client start each
  response with a window of 1 MiB, where upstream gives 4 MiB. A response
  whose window limits it grows the window up to 4 MiB, from budgets all
  responses share. It changes `http2/transport.go` and adds
  `http2/transport_receive_window.go`,
  `http2/transport_receive_window_test.go` and
  `http2/transport_receive_window_internal_test.go`.

The patch files are the source of the files we change and add, and they
are published with this repository.

### google.golang.org/grpc: Apache-2.0

The version pinned in `windows/core/go.mod`, Copyright 2014 gRPC authors,
with one patch of the iOS build, `ios/core/patches/grpc-receive-window.patch`.
It is under the Apache License 2.0, like the files it changes, and was
written for Fortiva. Each file it changes says so at its top, as the
licence asks. It saves memory: a gRPC client that does not fix its
windows starts each stream with a window of 512 KiB and grows it up to
4 MiB only while that window limits the stream, from budgets all streams
share, where upstream grows every stream's window up to 16 MiB. It
changes `internal/transport/flowcontrol.go`,
`internal/transport/http2_client.go` and
`internal/transport/transport_test.go`, and adds
`internal/transport/fortiva_receive_window.go` and
`internal/transport/fortiva_receive_window_test.go`. gRPC's NOTICE file
is quoted under "Go modules" below.

The patch file is the source of the files we change and add, and it is
published with this repository.

### Go modules

Pinned in `windows/core/go.mod` and `windows/core/go.sum`. Each keeps its
own licence: MIT, BSD-2-Clause, BSD-3-Clause or Apache-2.0, apart from the
ones below. `windows/core/check_ios_build.sh` lists every module of the
iOS build with its licence, and fails when one is GPL or AGPL.

- **REALITY** (`github.com/xtls/reality`), which Xray-core's REALITY
  transport uses. Mozilla Public License 2.0, Copyright (c) 2023 RPRX. Its
  files that come from Go's `crypto/tls` keep Go's licence, BSD-3-Clause,
  Copyright (c) 2009 The Go Authors (its `LICENSE-Go` file). We ship it
  unmodified; its source is at https://github.com/XTLS/REALITY.
- **juju/ratelimit** v1.0.2, which REALITY uses. Copyright (C) 2015
  Canonical Ltd. GNU Lesser General Public License, version 3, with a
  special exception: a work that links it, statically or dynamically, may
  be conveyed without the Minimal Corresponding Source and Minimal
  Application Code of section 4(d) and without the installation
  information of section 4(e). The other terms of the LGPL-3.0 still
  apply, so this notice and the texts of the LGPL-3.0 and the GPL-3.0 must
  travel with the app. https://github.com/juju/ratelimit
- **gRPC** (`google.golang.org/grpc`), Apache License 2.0, with the patch
  above. Its NOTICE file reads: "Copyright 2014 gRPC authors. Licensed
  under the Apache License, Version 2.0".
- **yaml.v2** (`gopkg.in/yaml.v2`), Apache License 2.0, with parts under
  the MIT licence. Its NOTICE file reads: "Copyright 2011-2016 Canonical
  Ltd. Licensed under the Apache License, Version 2.0".
- **gopher-luar** (`layeh.com/gopher-luar`), which Xray-core's Lua
  support (`common/lua`) uses. Mozilla Public License 2.0. We ship it
  unmodified; its source is at https://github.com/layeh/gopher-luar.

### Routing data (`ios/core/geo/geoip.dat` and `geosite.dat`)

The `geoip.dat` and `geosite.dat` the other builds ship (see "Routing data"
under Android) are GPL-3.0, so the iOS app does not ship them or anything
cut from them. The iOS extension carries its own two files instead, which
`windows/core/cmd/geobuild` builds from the sources below, pinned by URL
and SHA-256 in `ios/core/geo/sources.json`. They hold only the lists the
tunnel's routing rules name.

- **geoip of each country** (the addresses of the country a person picks
  for the setting "a country's sites without the VPN"): IP to Country Lite
  by DB-IP, the November 2026 release. Licensed under the Creative Commons
  Attribution 4.0 International License,
  https://creativecommons.org/licenses/by/4.0/. IP Geolocation by DB-IP,
  https://db-ip.com. We keep the IPv4 ranges DB-IP gives each country code,
  joined into prefixes, and a country's IPv6 ranges only when it has no
  IPv4 range.
- **geosite PRIVATE, CATEGORY-IR, CATEGORY-RU and CATEGORY-PORN** (local
  names, Iranian and Russian sites, and the adult sites the setting to
  block adult content refuses): `dlc.dat` of
  v2fly/domain-list-community, release 20261201001928,
  https://github.com/v2fly/domain-list-community. We keep these four lists
  unchanged, apart from their order, and add Iran's two top-level domains
  to CATEGORY-IR. Its licence:

  ```text
  MIT License

  Copyright (c) 2018-2019 V2Ray

  Permission is hereby granted, free of charge, to any person obtaining a copy
  of this software and associated documentation files (the "Software"), to deal
  in the Software without restriction, including without limitation the rights
  to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
  copies of the Software, and to permit persons to whom the Software is
  furnished to do so, subject to the following conditions:

  The above copyright notice and this permission notice shall be included in all
  copies or substantial portions of the Software.

  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
  OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
  SOFTWARE.
  ```

- **geoip PRIVATE** and Iran's top-level domains: written by the Fortiva
  authors from public facts, the IANA special-purpose address registries
  and the IANA root zone database (`ios/core/geo/private-ip.txt` and
  `iran-tld.txt`).

The iOS app shows this notice, the DB-IP attribution included, with the
rest of this section and the full text of each licence, on its licences
page (`ios/core/notices.sh` writes the text into the framework).

## LibXray / Xray-core, in the iOS builds made before FortivaCore

`ios/Frameworks/LibXray.xcframework` (Git LFS) was the tunnel core of the
iOS builds made before FortivaCore. `ios/core/libxray/build.sh` built it
from stock upstream libXray v26.7.28, which pins the same Xray-core commit
Android pins, without Fortiva's patches. Both left the repository when the
app moved to FortivaCore.

- Xray-core: Mozilla Public License 2.0, https://github.com/XTLS/Xray-core.
  We ship its files unmodified in LibXray.
- libXray binding: https://github.com/XTLS/libXray
- sing v0.5.1 and sing-shadowsocks v0.2.7, which Xray-core's Shadowsocks
  2022 support uses: GNU General Public License v3.0, or (at your option)
  any later version. Copyright (C) 2022 nekohasekai.
  https://github.com/SagerNet/sing and
  https://github.com/SagerNet/sing-shadowsocks. We found these versions in
  the iPhone binary of each LibXray this repository has held, committed on
  2026-02-01, 2026-02-19 and 2026-08-24. These are GPL code in an iOS
  build, which `LICENSING.md` does not allow. No build with FortivaCore
  contains them.

## FortivaNetBridge / Tun2SocksKit: MIT

`ios/FortivaNetBridge/` was a vendored fork of **Tun2SocksKit**, a Swift
packaging of **hev-socks5-tunnel**, in the iOS builds made before
FortivaCore. It bridged the TUN device to the local SOCKS5 inbound that
Xray-core served, the role `libtun2socks.so` plays on Android. It left with
LibXray, because FortivaCore's TUN inbound takes the packets itself.

- Tun2SocksKit: MIT, https://github.com/EbrahimTahernejad/Tun2SocksKit
- hev-socks5-tunnel: MIT, https://github.com/heiher/hev-socks5-tunnel

Its `Package.swift` pulled the `HevSocks5Tunnel` binary target from a
pinned release URL with a recorded SHA-256 checksum.

---

# Windows

The Windows build is GPL-3.0 (`LICENSING.md`). Until Xray-core v26.11.9 its
tunnel service linked GPL-3.0 code (sing and sing-shadowsocks, below), and
since then it links neither. The service, `fortiva-core.exe`
(`windows/core/`), is our Go code around the same Xray-core as Android.

## Xray-core: MPL-2.0

The same pinned commit and the same `android/core/patches` as the Android
core (see above), compiled into `fortiva-core.exe`. Its Go dependencies are
pinned in `windows/core/go.sum`, and each keeps its own licence.

## sing and sing-shadowsocks: GPL-3.0, in the builds made before Xray-core v26.9.30

The Shadowsocks support of Xray-core used these two libraries until
v26.9.30, so the `fortiva-core.exe` of those builds links them. Since
v26.9.30, Shadowsocks 2022 is Xray-core's own code (MPL-2.0), and
`fortiva-core.exe` links neither.

- sing v0.7.13: https://github.com/SagerNet/sing
- sing-shadowsocks v0.2.9: https://github.com/SagerNet/sing-shadowsocks
- Copyright (C) 2022 nekohasekai
- Licence: GNU General Public License v3.0, or (at your option) any later
  version
- Pinned in `windows/core/go.mod` and `windows/core/go.sum` until the move
  to v26.11.9

## Routing data

The installer puts the same `geoip.dat` and `geosite.dat` as the Android
build next to the service. See "Routing data" under Android for their
source and licence.

## WireGuard for Windows: MIT

The Windows Filtering Platform types and calls in
`windows/core/internal/firewall` (`types_windows*.go`, `syscall_windows.go`,
`zsyscall_windows.go`, `mksyscall.go` and `session_windows.go`) come from the
`tunnel/firewall` package of WireGuard for Windows, with small changes listed
in that package's `doc.go`. Each of those files keeps its licence header.
`fortiva-core.exe` also links the module's `winipcfg` package.

- Upstream: https://git.zx2c4.com/wireguard-windows
- Version: golang.zx2c4.com/wireguard/windows v1.0.1, pinned in
  `windows/core/go.mod`
- Copyright (C) 2019-2026 WireGuard LLC
- Licence: MIT

## Wintun

The driver of the TUN adapter, by WireGuard LLC, shipped unmodified next to
the service with its licence (`wintun-LICENSE.txt`).

- Upstream: https://www.wintun.net
- Version: pinned in `windows/core/stage.sh` (`WINTUN_VERSION`), checked
  against a recorded SHA-256
- Licence: Prebuilt Binaries License (redistribution of the unmodified
  binaries)

---

# All platforms

## Flutter packages

The Dart layer's dependencies are listed in `pubspec.yaml` and are
permissively licensed (MIT / BSD / Apache-2.0). Run `flutter pub deps` for
the resolved set.

## Noto Sans Bengali (`assets/fonts/NotoSansBengali/`): OFL-1.1

The app draws Bengali text with **Noto Sans Bengali**, version 3.011, by the
Noto Project Authors. The file is the variable TTF of the `googlefonts`
build in Google's release `NotoSansBengali-v3.011`
(https://github.com/notofonts/bengali/releases), unchanged and renamed
`NotoSansBengali-Variable.ttf`.

The font is used under the SIL Open Font License 1.1, as its release ships
it:

```
Copyright 2022 The Noto Project Authors (https://github.com/notofonts/bengali)

This Font Software is licensed under the SIL Open Font License, Version 1.1.
This license is copied below, and is also available with a FAQ at:
https://scripts.sil.org/OFL


-----------------------------------------------------------
SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007
-----------------------------------------------------------

PREAMBLE
The goals of the Open Font License (OFL) are to stimulate worldwide
development of collaborative font projects, to support the font creation
efforts of academic and linguistic communities, and to provide a free and
open framework in which fonts may be shared and improved in partnership
with others.

The OFL allows the licensed fonts to be used, studied, modified and
redistributed freely as long as they are not sold by themselves. The
fonts, including any derivative works, can be bundled, embedded,
redistributed and/or sold with any software provided that any reserved
names are not used by derivative works. The fonts and derivatives,
however, cannot be released under any other type of license. The
requirement for fonts to remain under this license does not apply
to any document created using the fonts or their derivatives.

DEFINITIONS
"Font Software" refers to the set of files released by the Copyright
Holder(s) under this license and clearly marked as such. This may
include source files, build scripts and documentation.

"Reserved Font Name" refers to any names specified as such after the
copyright statement(s).

"Original Version" refers to the collection of Font Software components as
distributed by the Copyright Holder(s).

"Modified Version" refers to any derivative made by adding to, deleting,
or substituting -- in part or in whole -- any of the components of the
Original Version, by changing formats or by porting the Font Software to a
new environment.

"Author" refers to any designer, engineer, programmer, technical
writer or other person who contributed to the Font Software.

PERMISSION & CONDITIONS
Permission is hereby granted, free of charge, to any person obtaining
a copy of the Font Software, to use, study, copy, merge, embed, modify,
redistribute, and sell modified and unmodified copies of the Font
Software, subject to the following conditions:

1) Neither the Font Software nor any of its individual components,
in Original or Modified Versions, may be sold by itself.

2) Original or Modified Versions of the Font Software may be bundled,
redistributed and/or sold with any software, provided that each copy
contains the above copyright notice and this license. These can be
included either as stand-alone text files, human-readable headers or
in the appropriate machine-readable metadata fields within text or
binary files as long as those fields can be easily viewed by the user.

3) No Modified Version of the Font Software may use the Reserved Font
Name(s) unless explicit written permission is granted by the corresponding
Copyright Holder. This restriction only applies to the primary font name as
presented to the users.

4) The name(s) of the Copyright Holder(s) or the Author(s) of the Font
Software shall not be used to promote, endorse or advertise any
Modified Version, except to acknowledge the contribution(s) of the
Copyright Holder(s) and the Author(s) or with their explicit written
permission.

5) The Font Software, modified or unmodified, in part or in whole,
must be distributed entirely under this license, and must not be
distributed under any other license. The requirement for fonts to
remain under this license does not apply to any document created
using the Font Software.

TERMINATION
This license becomes null and void if any of the above conditions are
not met.

DISCLAIMER
THE FONT SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO ANY WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT
OF COPYRIGHT, PATENT, TRADEMARK, OR OTHER RIGHT. IN NO EVENT SHALL THE
COPYRIGHT HOLDER BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
INCLUDING ANY GENERAL, SPECIAL, INDIRECT, INCIDENTAL, OR CONSEQUENTIAL
DAMAGES, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
FROM, OUT OF THE USE OR INABILITY TO USE THE FONT SOFTWARE OR FROM
OTHER DEALINGS IN THE FONT SOFTWARE.
```

## Country, city and month names (`lib/data/country_names.dart`, `lib/data/place_names.dart`, `browser/src/dates.js`): Unicode-3.0

The names of the countries in the app's 19 languages come from the Unicode
Common Locale Data Repository (CLDR), version 48.2.3, as published in
https://github.com/unicode-org/cldr-json (`cldr-localenames-full`, the
`territories.json` of each language). The file is generated from that data;
its header says how.

Most of the city names in `lib/data/place_names.dart` come from the same
CLDR release: the exemplar city names of `cldr-dates-full` (the
`timeZoneNames.json` of each language). Its header says which rows those
are. The browser extension reads the same table when it is built.

The browser extension also reads the country names when it is built, and
keeps the short month names and the date pattern of each of the app's
languages in `browser/src/dates.js`, for a browser that has no date data
for the popup's language. Those come from the CLDR 48 data in the Dart
intl package 0.20.3 (`lib/src/data/dates`), with which the app writes its
dates. `browser/tool/dates.mjs` writes the file.

The data is used under the Unicode License V3:

```
UNICODE LICENSE V3

COPYRIGHT AND PERMISSION NOTICE

Copyright © 2015-2024 Unicode, Inc.

NOTICE TO USER: Carefully read the following legal agreement. BY
DOWNLOADING, INSTALLING, COPYING OR OTHERWISE USING DATA FILES, AND/OR
SOFTWARE, YOU UNEQUIVOCALLY ACCEPT, AND AGREE TO BE BOUND BY, ALL OF THE
TERMS AND CONDITIONS OF THIS AGREEMENT. IF YOU DO NOT AGREE, DO NOT
DOWNLOAD, INSTALL, COPY, DISTRIBUTE OR USE THE DATA FILES OR SOFTWARE.

Permission is hereby granted, free of charge, to any person obtaining a
copy of data files and any associated documentation (the "Data Files") or
software and any associated documentation (the "Software") to deal in the
Data Files or Software without restriction, including without limitation
the rights to use, copy, modify, merge, publish, distribute, and/or sell
copies of the Data Files or Software, and to permit persons to whom the
Data Files or Software are furnished to do so, provided that either (a)
this copyright and permission notice appear with all copies of the Data
Files or Software, or (b) this copyright and permission notice appear in
associated Documentation.

THE DATA FILES AND SOFTWARE ARE PROVIDED "AS IS", WITHOUT WARRANTY OF ANY
KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT OF
THIRD PARTY RIGHTS.

IN NO EVENT SHALL THE COPYRIGHT HOLDER OR HOLDERS INCLUDED IN THIS NOTICE
BE LIABLE FOR ANY CLAIM, OR ANY SPECIAL INDIRECT OR CONSEQUENTIAL DAMAGES,
OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS,
WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION,
ARISING OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THE DATA
FILES OR SOFTWARE.

Except as contained in this notice, the name of a copyright holder shall
not be used in advertising or otherwise to promote the sale, use or other
dealings in these Data Files or Software without prior written
authorization of the copyright holder.

SPDX-License-Identifier: Unicode-3.0
```

## ML-DSA-65 test cases (`test/fixtures/ml_dsa65/acvp_sigver.json`): NIST

The ML-DSA-65 verifier, `lib/utils/ml_dsa65.dart`, is the Fortiva authors'
own code, written from FIPS 204 and FIPS 202. Its tests use 12 of the
signature verification cases of NIST's Automated Cryptographic Validation
Protocol server, from
https://github.com/usnistgov/ACVP-Server (commit
c719d09ba78c58c8a2083f0967c23fafb2e088bc,
`gen-val/json-files/ML-DSA-sigVer-FIPS204/internalProjection.json`). The
Fortiva authors chose the cases and wrote their values in base64 where NIST
has hex, on 2026-12-07. The source is the National Institute of Standards
and Technology. NIST's notice:

```
NIST-developed software is provided by NIST as a public service. You may
use, copy, and distribute copies of the software in any medium, provided
that you keep intact this entire notice. You may improve, modify, and
create derivative works of the software or any portion of the software, and
you may copy and distribute such modifications or works. Modified works
should carry a notice stating that you changed the software and should note
the date and nature of any such change. Please explicitly acknowledge the
National Institute of Standards and Technology as the source of the
software.

NIST-developed software is expressly provided "AS IS." NIST MAKES NO
WARRANTY OF ANY KIND, EXPRESS, IMPLIED, IN FACT, OR ARISING BY OPERATION OF
LAW, INCLUDING, WITHOUT LIMITATION, THE IMPLIED WARRANTY OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE, NON-INFRINGEMENT, AND
DATA ACCURACY. NIST NEITHER REPRESENTS NOR WARRANTS THAT THE OPERATION OF
THE SOFTWARE WILL BE UNINTERRUPTED OR ERROR-FREE, OR THAT ANY DEFECTS WILL
BE CORRECTED. NIST DOES NOT WARRANT OR MAKE ANY REPRESENTATIONS REGARDING
THE USE OF THE SOFTWARE OR THE RESULTS THEREOF, INCLUDING BUT NOT LIMITED
TO THE CORRECTNESS, ACCURACY, RELIABILITY, OR USEFULNESS OF THE SOFTWARE.

You are solely responsible for determining the appropriateness of using and
distributing the software and you assume all risks associated with its use,
including but not limited to the risks and costs of program errors,
compliance with applicable laws, damage to or loss of data, programs or
equipment, and the unavailability or interruption of operation. This
software is not intended to be used in any situation where a failure could
cause risk of injury or damage to property. The software developed by NIST
employees is not subject to copyright protection within the United States.
```

## This project's own licence

The **Android and Windows builds** are distributed under **GPL-3.0**. The
Android native layer is a derivative of GPL-3.0 work (v2rayNG,
shadowsocks-android), the Android VPN core links psiphon-tunnel-core, and
the Windows tunnel service linked sing and sing-shadowsocks until Xray-core
v26.11.9 (see Windows above). The **iOS
build** is proprietary and may contain no GPL code. The iOS builds made so
far contain sing and sing-shadowsocks through LibXray; FortivaCore, which
replaces it, leaves them out (see iOS above). The Fortiva authors hold the
copyright of their own code in the shared Dart layer, the first-party Swift
and the first-party Go. They license the Dart layer, and the Go packages
FortivaCore is built from, under both.
Outside contributions come under the terms in `CONTRIBUTING.md`, which let
the Fortiva authors ship them in every build. See `LICENSING.md`.

## The source of the Android and Windows builds

Anyone who gets the Android or Windows app is entitled to the complete
corresponding source of that version. It is available in two ways:

- **The public copy.** The source of each release is published at
  https://github.com/SynAdam/fortivavpn, and each release is tagged
  `vX.Y.Z` there. Its history starts at version 2.2.0, with one commit for
  each change made since the previous release. Every download of the app
  links to it: the Google Play listing, fortivavpn.com and the Telegram
  channel. The public copy leaves out the addresses and keys in
  `lib/api/built_in.dart`.
- **By email, the complete source.** Write to admin@fortivavpn.com and name
  the version you have. We send the complete source of that version, with
  the values the public copy leaves out. This written offer is valid for
  three years from the date you received that version. The app shows it at
  the bottom of Settings, under Open source licence.

The email offer alone does not meet the obligation for an app that is
downloaded. For a download, the GPL asks for the source to be offered from
a server, with directions next to the download, so every download links to
the public copy.

This offer is not for the iOS build, which carries no such obligation.

---

This file records what is known from inspecting the source tree. It is not
legal advice; confirm the full obligations with a lawyer before relying on
it commercially.
