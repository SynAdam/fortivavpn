# iOS tunnel core (FortivaCore)

`FortivaCore.xcframework` is the tunnel core of the iOS app: the shared Go
core in [`windows/core`](../../windows/core), the same one Windows, macOS and
the router run, built for iOS with the same patched Xray-core Android ships.
The packet tunnel extension runs the tunnel with it, and the app checks links
with it. It replaces LibXray and hev-socks5-tunnel
(`tunnel-parity-design.md`, iOS readiness notes, option B).

```bash
ios/core/build.sh      # builds ios/core/dist/FortivaCore.xcframework, about a minute
```

The app's Xcode build runs it by itself when `dist` is missing or its
inputs changed ([`xcode.sh`](xcode.sh), [`inputs.sh`](inputs.sh)), embeds
the framework once in the app, and links the extension against the same
copy. [`../README.md`](../README.md) says how to build the app.

## What it is built from

| | |
|---|---|
| Binding | [`windows/core/apple`](../../windows/core/apple) (C functions) and [`windows/core/internal/binding`](../../windows/core/internal/binding) (what they do) |
| Xray-core features | the ones [`windows/core/internal/engine/features.go`](../../windows/core/internal/engine/features.go) imports, not `main/distro/all` |
| Core | Xray-core at the commit `android/core/stage-xray.sh` pins, with [`android/core/patches`](../../android/core/patches), then the `xray-*.patch` files of [`patches`](patches) on top |
| golang.org/x/net | the version `windows/core/go.mod` pins, with the `x-net-*.patch` files of [`patches`](patches) |
| google.golang.org/grpc | the version `windows/core/go.mod` pins, with the `grpc-*.patch` files of [`patches`](patches) |
| Build tags | `fortiva_nogpl` ([`xray-nogpl-ss2022.patch`](patches/xray-nogpl-ss2022.patch)) and `http2legacy`. From Go 1.27, golang.org/x/net's HTTP/2 Transport wraps net/http's, which the `x-net-*.patch` files do not change; with `http2legacy` x/net keeps its own Transport, the one they patch. `build.sh` refuses a framework without it. |
| Go | the toolchain `windows/core/go.mod` pins |
| Xcode | 27.1 or later, with the iPhone and simulator SDKs |
| Slices | `ios-arm64` (iPhone and iPad) and `ios-arm64-simulator`, minimum iOS 17.0 |

[`stage.sh`](stage.sh) copies Android's patched core to `ios/core/.src/xray-core`
and applies this folder's `xray-*.patch` files there, so Android's staged
source and its `.aar` stay as they are. It copies golang.org/x/net and
google.golang.org/grpc from the Go module cache to `ios/core/.src/x-net` and
`ios/core/.src/grpc`, after checking each against `windows/core/go.sum`, and
applies the `x-net-*.patch` and `grpc-*.patch` files there. It also
writes `ios/core/.src/go.ios.mod`, a copy of `windows/core/go.mod` whose
`replace` lines point at the three iOS copies. Every Go command
for the iOS build runs from `windows/core` with
`-modfile=../../ios/core/.src/go.ios.mod -tags fortiva_nogpl,http2legacy`.

## The iOS patches

Each patch says why at its top. Each has the licence of the files it
changes: the `xray-*.patch` files are MPL-2.0, the `x-net-*.patch` files
are BSD-3-Clause, and the `grpc-*.patch` files are Apache-2.0. They are
published with the rest of this folder.

| Patch | What it does |
|---|---|
| `xray-nogpl-ss2022.patch` | Shadowsocks 2022 is built only without the `fortiva_nogpl` tag, so the iOS core refuses a Shadowsocks 2022 configuration, and the link reader refuses such links up front. It was written because Xray-core built Shadowsocks 2022 on sing and sing-shadowsocks, which are GPL-3.0, and the iOS app may hold no GPL code ([`LICENSING.md`](../../LICENSING.md)). Since v26.11.9 it is Xray-core's own code under the MPL-2.0, and the patch stays only so that the move to v26.11.9 changes nothing on iOS (["Not done yet"](../README.md#not-done-yet) in the iOS README). |
| `xray-tun-refuse-ipv6.patch` | The TUN inbound answers an IPv6 SYN with a reset, so an app falls back to IPv4 at once. Since v26.11.9 the TUN inbound and WireGuard run on Xray-core's own TCP/IP stack in place of gVisor; WireGuard's stack opens IPv6 as before. |
| `xray-tun-fd-close.patch` | The TUN inbound takes the copy of the utun descriptor it is given, in place of making a second copy as upstream does since v26.11.9, clears `xray.tun.fd`, and closes the copy when it closes. That ends its read loop, and the extension's own descriptor is never left to a Go finalizer. |
| `xray-tun-tcp-memory.patch` | The TUN inbound's TCP/IP stack gives each connection a window of 64 KiB each way (upstream: 256 KiB) and has at most 224 connections at once (upstream: no bound; here 512 until 2026-12-23). A SYN over that is dropped and counted, for `TCPCounts`. iOS ends an extension over 50 MiB. On a Mac, an open connection through an xhttp-reality door cost the core about 94 KiB, and with 400 asked for at once the core held 35 to 36 MiB with 224 open, against 52 to 55 MiB with 512 (issue #524, measured on gVisor's stack before v26.11.9; on v26.11.9's stack an open connection cost about 66 KiB). The numbers are a starting point for the memory test on a phone. |
| `xray-tun-trim-idle.patch` | The TUN inbound lists its open TCP connections, with when each last carried a byte, and its `CloseIdle` ends at most a given number of those idle for a given time, the idlest first, then waits up to a second for their handling to return. The extension asks for it with the call `trimMemory` when its footprint passes 42 MiB. Near the limit of 224 connections at once, the inbound also does it by itself: while 200 or more are open, every second, it ends those idle 10 s or more until 176 are open. Without that, idle connections could hold every place for Xray's idle time of 300 s, because 224 of them leave the core under 42 MiB. Its `TCPCounts` answers the connections open, the SYNs refused at the limit and the connections it ended near it, for the call `memory`. UDP flows are not listed. |
| `xray-tun-lookup-flows.patch` | A UDP flow to port 53 through the TUN inbound counts its queries and answers. Once every query has an answer, it ends after 1 s with no packet either way; while one still waits, after 20 s. Upstream keeps it for the idle time, 300 s by default. Each lookup comes from a port of its own, and in a test on a Mac the lookups held this way took the core past the 50 MiB at which iOS ends the extension. TCP, and UDP to other ports, keep the idle time. |
| `xray-metrics-no-pprof.patch` | The metrics app serves no `/debug/pprof/` routes and no longer imports `net/http/pprof`. That package links Go's profile writer, which calls `mach_vm_region` and `proc_regionfilename`. The iOS SDK declares neither, and Apple's upload check for non-public APIs (ITMS-90338) may refuse a binary that imports them. `infra/conf` imports the metrics app for its configuration type, so the framework links it although the app never turns it on. |
| `xray-grpc-receive-window.patch` | The gRPC transport's client fixes a link's own `initial_windows_size` at 1 MiB at most, with a connection window of 16 MiB (upstream: the link's window however large, and 64 KiB for the connection). A link without one keeps gRPC's dynamic windows, which `grpc-receive-window.patch` starts at 512 KiB and grows. |
| `x-net-http2-write-scratch.patch` | golang.org/x/net's HTTP/2 client reads each request body into a buffer of at most 16 KiB (upstream: as large as the server's largest frame, up to 512 KiB) and keeps it until the body ends. A request body of unknown length can stay open for minutes. In a test on a Mac with the extension's settings, these buffers were up to three quarters of the core's heap under heavy browsing, and the core peaked at 67 MiB. With the patch it peaked at 36 to 38 MiB, and a long upload or download ran as fast as before. |
| `x-net-http2-receive-window.patch` | golang.org/x/net's HTTP/2 client starts each response with a window of 1 MiB (upstream: 4 MiB) and keeps upstream's 1 GiB a connection. Data a reader has not read stays in memory, up to its stream's window. A response grows its window, up to 4 MiB, only while that window limits it: its reader keeps up, and in the last round trip it read more than half its window. The growth comes from a budget of 4 MiB that all responses share, and one of 8 MiB for responses with nothing to read for a second. It goes back when the response needs less, its reader falls behind, or the stream ends; a stream that ends with data its reader has not read keeps the part that data uses until the reader reads it or closes the body. In a test on a Mac with the extension's settings, 8 downloads read slower than the server sent took the core to 54.8 MiB before and 30.6 MiB after, and 16 that stopped being read to 89.2 and 40.5 MiB. One download at a round trip of 200 ms moved as fast as before, alone (19.9 MiB/s with no limit on the link, 11.9 MiB/s on a link of 100 Mbit/s) and after two other connections had downloaded fast and gone quiet (19.9 and 11.8 MiB/s). |
| `grpc-receive-window.patch` | google.golang.org/grpc's client, when it does not fix its windows, starts each stream with a window of 512 KiB and the connection with 16 MiB, and grows a stream's window by the rules of `x-net-http2-receive-window.patch`, from a budget of its own. A stream that ends with data its reader has not read keeps the growth that data uses until the reader reads it or the stream's context ends. A gRPC stream its reader does not read holds about twice its window, so it starts at half of xhttp's 1 MiB. Upstream, its estimate of the link raises every stream's window up to 16 MiB. In a test on a Mac with the extension's settings, 8 downloads read slower than the server sent took the core to 37.7 MiB before and 30.3 MiB after, 16 that stopped being read to 74.8 and 37.4 MiB, and 6 slow ones beside one fast one at a round trip of 200 ms to 204.4 and 26.0 MiB. One stream at 200 ms moved as fast as before on links of 50 and 100 Mbit/s (5.9 and 11.9 MiB/s). With no limit on the link it moved 14.7 MiB/s against 58.9, because its window stops at 4 MiB. |

## What build.sh checks

It refuses to finish when:

- `windows/core`'s Go tests fail on the iOS core, or the patched packages'
  tests fail (Xray-core's, its gRPC transport's among them,
  golang.org/x/net's `http2` and google.golang.org/grpc's
  `internal/transport`), or `go.ios.mod` does not build golang.org/x/net
  and google.golang.org/grpc from the iOS copies;
- the binding links a `main/distro` package of Xray-core or
  `net/http/pprof`, or a slice imports `mach_vm_region` or
  `proc_regionfilename` (`nm -u`). [`../scan_build.sh`](../scan_build.sh)
  refuses an app whose binaries import either function too;
- a call through the C interface does not answer as it should
  ([`abi_check.c`](abi_check.c), run on this Mac against a macOS build of
  the same binding);
- an object of a slice is marked for another platform, or a slice is not
  for iOS 17.0;
- the framework holds `sagernet/sing`, a path of the machine that built it,
  or exports anything but the four functions;
- it lacks a part of Xray-core the app needs (`build.sh` names each), or
  was built without the iOS patches;
- a program that calls the four functions does not link against each slice;
- a `.dat` file under `ios/` or in the framework is not on the record of
  permissively licensed routing data ([`check_geo.sh`](check_geo.sh),
  [`geo-sources.txt`](geo-sources.txt)), or is the GPL-3.0 `geoip.dat` or
  `geosite.dat` of the other builds.

Each framework has an `Info.plist` with `MinimumOSVersion` 17.0, a privacy
manifest ([`PrivacyInfo.xcprivacy`](PrivacyInfo.xcprivacy): the Go runtime
reads file timestamps and the time since boot), an `@rpath` install name, and
its dSYM, made before the binary is stripped.

## Known vulnerabilities

`tool/core_vulncheck.sh` scans this core too, in Docker: the source of the
packages the binding links, for ios/arm64, with `go.ios.mod` and
`-tags fortiva_nogpl,http2legacy`, and in query mode the base versions of the three
folders `go.ios.mod` replaces (Xray-core, golang.org/x/net and
google.golang.org/grpc). It refuses
under the same rules and accept list as the Android and Windows cores. See
"Known vulnerabilities" in
[`android/core/README.md`](../../android/core/README.md).

## Routing data

The extension's `geoip.dat` and `geosite.dat` are committed in
[`geo/`](geo), 182 KB together. `windows/core/cmd/geobuild` builds them from
permissively licensed sources pinned by URL and SHA-256 (DB-IP's IP to
Country Lite, CC BY 4.0, and v2fly's `dlc.dat`, MIT), never from the
GPL-3.0 files the other platforms ship. The extension copies both into its
bundle and passes that folder to `FortivaInit` as `assetDir`.
[`geo/README.md`](geo/README.md) has the sources, the steps for the
extension's build, how to rebuild them, and their memory cost.

## Why the framework is not committed

The public copy refuses Git LFS pointers and files larger than GitHub takes,
and the build needs only this repository, Go and Xcode. The Mac that builds
an iOS release builds it as part of the app's build (`ios/build.sh`). `dist/checksums.txt` records the SHA-256
of each slice: two builds of the same commit with the same Go and Xcode give
the same binaries, so a second Mac can check a release build.

## The C interface

[`FortivaCore.h`](../../windows/core/apple/FortivaCore.h) declares four
functions. Each takes and returns JSON, and the caller frees each returned
string with `FortivaFree`. The answer is the desktop pipe's:
`{"ok":true,"result":...}` or `{"ok":false,"error":{"code":...,"message":...}}`.

| Function | Does |
|---|---|
| `FortivaInit(params)` | Starts afresh: stops a tunnel an earlier init left in this process, clears the process-wide state, and applies `{process, stateDir, assetDir, memoryLimitMiB, gcPercent, debug, version}`. Answers `{core, xray, assets, lastCrash, lastCrashLine, lastCrashFunc}`. The last two are the short summary of the last crash, empty unless `lastCrash`: the trace's first line with addresses and hosts taken out, and the Go function it stopped in (`CrashSummary` in [`crash_summary.go`](../../windows/core/internal/engine/crash_summary.go)). The app sends them only while the backend's `crash_summary` switch is on. It checks every parameter before it changes anything. |
| `FortivaCall(request)` | One call, `{"v":1,"method":...,"params":{...}}`. |
| `FortivaAttachTun(fd)` | Attaches the utun descriptor to the tunnel `prepare` started. The core keeps a copy and closes it itself; `fd` stays the extension's. |
| `FortivaFree(text)` | Frees a returned string. |

The calls: `hello`, `status`, `prepare` (the connect arguments of the app's
channel; answers with the state `connecting`, or with the state `failed`
and a reason, or `NOT_CONNECTED` when a `stop` or another `prepare`
replaced it meanwhile), `stop`, `tunnelStats`, `realPing` and
`realPingDetail` (`{link, doorOutbound?, splitter?, timeoutMs?, timed?, url?}`,
as the desktop pipe takes them), the app's `realPingConfig`
(`{config, url, timeoutMs, splitter?, timed?}`: checks the first outbound
of a whole config with the lists a door's outbound is held to, and answers
as `realPingDetail` does, or with `refused` and nothing dialled when it
cannot run the check), `setNat64` (`{prefixes, ipv4}`, from the system's
path), `networkChanged`, `selfCheck` (`{online?}`; answers words and
numbers only), `selfCheckCancel` (no parameters; ends a `selfCheck` under
way, which then answers `stopped`, and answers `{cancelled}`),
`memory` (the Go runtime's readings, and while a tunnel is up the TUN
inbound's `tcp_open`, `syn_refused` and `limit_closed`), the extension's
`trimMemory` (`{idleSeconds?, most?}`: ends at
most `most` TCP connections, 56 by default, that carried nothing for
`idleSeconds`, 10 by default, the idlest first, gives the memory the Go
runtime does not use back to the system, and answers `{closed, open}`),
`diagnostics`, `logs`, and the app's `reach`
(`{urls, timeoutMs?, answer?}`: asks the addresses at once and answers
`{ok, ms, url?}`).

A start in the extension: `FortivaInit` with `"process": "extension"`, the
app group's folder and a memory limit of 30 MiB, `prepare`,
`setTunnelNetworkSettings`, then `FortivaAttachTun` with the utun's
descriptor. On an IPv6-only network with NAT64, `setNat64` first, so IPv4
addresses are dialled through the network's prefix.

### Rules for the app and the extension

The app and the extension follow these since they moved to FortivaCore
(design PR 11).

- **Never on the main thread.** `FortivaInit`, `FortivaCall` and
  `FortivaAttachTun` block until they answer. `prepare` can take more than
  8 seconds and a link check up to its timeout. A blocked main thread
  freezes the app, and iOS's watchdog can end it. Run them on a background
  queue and reply to Flutter on the main thread.
- **One process name each.** The extension passes `"process": "extension"`
  and the app `"process": "app"`. The crash files in `stateDir` carry the
  name (`core-crash-extension.txt`, `core-crash-extension-last.txt`), so the
  two could share a folder. Each passes a folder of its own under
  Application Support instead, because the app group holds only
  `state.json`; the extension puts `lastCrash` and the crash's summary
  into that record, never into its log lines.
- **`setNat64` in each process.** The prefix applies to every dial in
  the process that sets it, so the app and the extension each send their
  own (`Runner/TunnelChannel.swift`, `tunnel-ext/PacketTunnelProvider.swift`).

## Licence notices in the app

[`notices.sh`](notices.sh) writes `Notices.txt` into the framework: the
routing data's credits and licences, every Go module of the build with the
full text of its licence and NOTICE files, the Go standard library's
licence and the GNU GPL 3.0, which juju/ratelimit's LGPL-3.0 asks to travel
with it. The tunnel channel answers `notices` with that text, and the app
shows it on Flutter's licences page, opened from Open source licence at the
bottom of Settings (`lib/services/tunnel_notices.dart`).

## Not done yet

- The memory of the TUN inbound inside the extension's 50 MiB has not been
  measured on a phone. On a Mac, `footprint_darwin_test.go` in
  `windows/core/internal/engine` runs the core in a process of its own with
  the extension's memory settings and reads its `phys_footprint` with
  `footprint(1)`:
  `FORTIVA_FOOTPRINT=1 go test ./internal/engine -run '^TestFootprint$' -count=1 -v`
  (with the `-modfile` and `-tags` of the iOS build). On 2026-11-30, with
  the iOS core: 11.9 MiB at start (3.5 MiB of it the load fixups of
  `__DATA_CONST`), 14.3 MiB once connected, 30.2 MiB with 200 connections
  open (about 7 goroutines and 80 KiB per connection), and a
  peak of 31.9 MiB during eight 16 MiB downloads at once, against 38.6 MiB
  for the same load on the desktop core. The extension's Swift and the
  system libraries come on top. A phone decides.
  On 2026-12-23, `TestFootprintPerConnection` (same flags, and
  `FORTIVA_FOOTPRINT_COUNTS=200,300,400` on the limit of 512) measured an
  open connection at about 94 KiB and 4 goroutines through an
  xhttp-reality door and 58 KiB through a plain VLESS door.
  `TestFootprintUnderTheConnectionLimit` needs no flag: it runs on every
  test of the iOS core, so `build.sh` runs it. It asks for 400
  connections at once and fails when the core passes 40 MiB, as it did
  with the limit of 512. Those readings were on gVisor's stack. On
  2026-12-25, on Xray-core v26.11.9's own stack, `TestFootprintPerConnection`
  (`FORTIVA_FOOTPRINT_COUNTS=100,150,190`) measured an open connection at
  about 66 KiB and 4 goroutines through an xhttp-reality door and 33 KiB
  through a plain VLESS door, and the core at 26.2 MiB with 190 open
  through the xhttp-reality door.
- The framework links the Xray-core features of `features.go` and no
  distro, but `infra/conf`, which reads the configurations, imports the
  configuration types of most other features, and with them their code.
  On 2026-12-02 the change from `main/distro/all` made the iPhone slice
  1.8% smaller (30,317,664 to 29,759,384 bytes, stripped) and left the
  footprint test's readings within their run-to-run spread (at start 11.9
  to 12.1 MiB before and 12.0 to 13.1 MiB after; peak 32.2 to 32.5 MiB
  before and 32.0 to 32.9 MiB after, three runs each). Linking fewer
  features would need a change to `infra/conf`.
- Apple's own validation of the framework has not been run, because it sends
  the build to Apple.
- `tunfd_root_darwin_test.go` in `windows/core/internal/engine` runs the
  packet path on a real utun, as root; it has not been run yet. Run
  `sudo FORTIVA_UTUN_TEST=1 go test ./internal/engine -run Utun -count=1`
  on both cores before the app moves to FortivaCore. It is the only test of
  two things on a real utun: that closing the core's copy of the descriptor
  wakes the read loop, and that setting the copy non-blocking (which also
  sets the extension's own descriptor, as upstream already does) is safe.
- No test has run on a phone on an IPv6-only network with NAT64. On a
  Mac, `internal/engine/nat64_test.go` in `windows/core` carries the
  core's dials and direct UDP through a NAT64 prefix.
- A network change has not been tried on a phone. What the core does with
  the connections left on the previous network is in
  `windows/core/README.md`, "Not done yet".
