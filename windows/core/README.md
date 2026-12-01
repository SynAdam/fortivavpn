# Windows tunnel (`fortiva-core`)

The tunnel of the Windows client: one Go executable that runs as a Windows
service, carries the PC's traffic through Fortiva's doors, and takes its
orders from the app over a named pipe. The app itself never runs elevated.

The same executable is the macOS client's tunnel, run by launchd on a utun
interface ([`macos/README.md`](../../macos/README.md)), and the router
build's (below).

| | |
|---|---|
| Core | [Xray-core](https://github.com/XTLS/Xray-core) (MPL-2.0) with [`android/core/patches`](../../android/core/patches), the same source and patches Android ships |
| Capture | Xray's own `tun` inbound on a [Wintun](https://www.wintun.net) adapter; no tun2socks, no local proxy port |
| Privileges | a service (`FortivaTunnel`, LocalSystem) registered once by the installer |
| App link | `\\.\pipe\FortivaTunnel`, one JSON line in, one JSON line out |
| Pinned in | `go.mod` + `go.sum`, `../../android/core/stage-xray.sh` (the core), `stage.sh` (Wintun) |

## How a connect goes

1. The app sends `connect` with the chosen door, its standby doors, the
   server each one leaves from, the backend's penalty and outbound for each,
   which of them are our own doors behind a community link, and the
   backend's settings for the session readings: the arguments Android's
   `connect` takes.
2. The service builds the configuration itself ([`internal/config`](internal/config)).
   It never accepts a ready-made one: it runs as SYSTEM, any local program can
   reach the pipe, and an Xray configuration can name files to write. The
   one piece of Xray JSON it takes is a door's outbound from the backend,
   checked key by key against lists first (see "What differs from Android,
   and why").
3. The doors start in an instance that captures nothing, and a request is
   fetched through them. Only when that works does the TUN inbound go in: the
   `Fortiva` adapter appears and the two halves of the address space, IPv4 and
   IPv6, are routed to it. This is Android's order (proxy first, then the
   VPN), for the same reason: a door can accept a connection and forward
   nothing.
4. The core's own sockets are bound to the interface that holds the real
   default route, so its doors and its `direct` traffic never loop into the
   tunnel they carry.

## Links

`internal/link` reads vless, vmess (v2rayN's base64 JSON and the URI form),
trojan and ss (SIP002 and the older all-base64 form) links, from their public
formats, and builds each one's outbound. socks, WireGuard and hysteria2
links are not read. An error about a link never quotes the link, its id or
its password.

## What differs from Android, and why

The configuration is Android's, with its default settings (the only ones it
uses): the `white_iran` routing, route-only sniffing, the sinkhole patch, the
`autoselect` door group with `exits`, `penalties` and a 10 minute dwell,
lookups sent through the tunnel. The differences:

- **No SOCKS inbound.** Android needs one for tun2socks; here the TUN inbound
  feeds the core directly, so no program on the PC can find or use a local
  proxy port.
- **IPv6 is captured and refused.** Android routes only IPv4 into its tunnel
  and the system blocks IPv6 for tunnelled apps. Windows does neither, so a
  PC with native IPv6 would send it around the tunnel. The adapter gets a
  unique local IPv6 address, which also makes Windows prefer IPv4 while the
  tunnel is up, and a filter refuses IPv6 into the tunnel when a program
  connects (see "Filters" below), so the program tries IPv4 at once.
- **Lookups go only through the tunnel.** Android's system sends every
  lookup to the VPN's resolver. Windows asks the resolvers of every network
  at the same time and takes the first answer, which is usually the
  physical network's own, so a filter refuses lookups anywhere but the
  tunnel.
- **Nothing depends on the core's process-wide tables.** Every Xray instance
  overwrites two of them when it starts: the resolver dialers use for a host
  name, and the outbounds a `dialerProxy` is looked up in. Android runs its
  door checks in another process than its tunnel; here they share one. So:
  - a door's host name is looked up before the tunnel starts and its address
    written into the door (Android keeps the name and a `hosts` entry);
  - a link's `fragment=tlshello,<lengths>,<gaps>` splits the hello inside
    the door's own stream with the core's finalmask `fragment` mask, which
    is the same splitter (Android chains a separate freedom outbound). The
    numbers are Android's: the doors of a group share one splitter, so the
    first door that brings a split, from its link or from a backend helper,
    decides the numbers for every door;
  - `direct` dials the address it is given, which with route-only sniffing is
    always an address.
- **Links the core would refuse are refused up front**, so a bad standby door
  is left out rather than failing the whole connect: `h2`/`quic` transports
  (removed from the core), an mKCP header type the core does not know,
  REALITY without a public key, and a Shadowsocks cipher the core does not
  have. A TLS split whose length range reaches 0 is left out, as on
  Android, and the hello goes whole.
- **Two settings the core removed are written the new way, as on
  Android.** `allowInsecure=1` is not passed on, because the core refuses
  the whole configuration over it; such a door is dialled with its
  certificate checked. An mKCP header and seed are written as
  `mkcp-legacy` UDP masks in the finalmask, which frame the packets as a
  server on an older core expects, and `kcpSettings` keeps only mtu 1350,
  tti 50, uplink 12 and downlink 100. A kcp door is never given the TLS
  hello split.
- **Two vmess shapes Android misreads are read**: base64 in the URL-safe
  alphabet that Android's decoder reads as garbage, and the URI form with a
  single query field, which Android takes for base64.
- **`extra` and `fm` are checked against a list.** An xhttp `extra` may set
  the transport's own fields and a `downloadSettings` stream; a finalmask may
  hold TCP `fragment` masks, which is all Fortiva sends. Anything else could
  make a SYSTEM process open files (TLS key logs, certificate files) or raw
  sockets.
- **Door outbounds are checked against lists.** Android dials a door with
  the backend's outbound as it came. Here the outbound must use a protocol
  Fortiva serves (vless, vmess, trojan, shadowsocks), every key must be on
  the list for its place, and each helper must be a TLS hello splitter,
  which becomes a finalmask fragment in the door's own stream. An outbound
  whose `kcpSettings` has a `header` or a `seed`, even an empty one, fails,
  because the core refuses both; its door is then dialled from its link,
  which writes them as `mkcp-legacy` masks. A door whose outbound fails is
  dialled from its link, and the log says why
  ([`internal/config/doors.go`](internal/config/doors.go)). A door dialled
  with the backend's outbound needs no answer for its link's host name, as
  on Android: the link's name is looked up only when the link is dialled.
  When the core will not start the backend's outbounds, the doors are built
  again from their links, then the chosen door goes alone, as on Android.
- **A backend helper becomes a finalmask, for now.** The backend sends its
  TLS hello splitter as a freedom outbound that the door reaches through
  `sockopt.dialerProxy`, and Android runs it that way. Here the helper's
  `fragment` numbers go into the door's own stream as a finalmask
  `fragment` mask, which is the same splitter. The reason is the core's
  process-wide table of outbounds that a `dialerProxy` is looked up in: the
  instance started last owns it, and on Windows, macOS and the router the
  tunnel and the door checks run in one process. After a door check, the
  tunnel's doors would dial through the check's splitter, which is closed by
  then. The helper's `mark 255` is dropped: a socket mark does nothing on
  Windows or macOS and would steer the router's own routing.
- **iOS will dial the helper through `dialerProxy`.** The iOS extension runs
  one Xray instance at a time, so the table is safe there, and design 2.14
  (`tunnel-parity-design.md`, iOS readiness notes, 2026-11-30) dials the
  helper as Android does. That needs a build option in `internal/config`
  for the extension: keep each helper as a freedom outbound, still held to
  the splitter list, and keep the door's `dialerProxy` to it. The parity
  test should then build the inputs that way too, where a helper's split
  takes Android's `dialerProxy` form. Until that option exists, iOS gets
  the finalmask, as the desktop does.
- **One log sink for the whole process.** Instances are started without Xray's
  log module, because each one would otherwise install itself as the process's
  only log handler and a door check would take the tunnel's log down with it.

## Filters

Once the adapter is up, the engine's `Guard` ([`internal/engine/guard_windows.go`](internal/engine/guard_windows.go))
puts Windows Filtering Platform filters on it ([`internal/firewall`](internal/firewall)):

| Filter | Why |
|---|---|
| IPv6 into the tunnel is refused when a program connects | The TUN inbound finishes a TCP handshake before the connection is routed. IPv6 then reached the `block` outbound, which wrote a plain-text 403 where the TLS reply should be: the browser saw a connection that worked and a broken page, with nothing to make it try IPv4. That is how Google, Yahoo and Bing failed to open for a user in 2.3.0. |
| Port 53, UDP and TCP, is refused except through the tunnel and to the PC itself | Windows sends each lookup to every network's resolvers and takes the first answer. On an Iranian network that answer forces SafeSearch on Google and Bing, gives a filtered name the filter's address (IPv6 included, which the sinkhole patch does not cover) and tells the network every name. |

Nothing else is filtered: the local network, printers and the router's page
stay reachable. The filters are in a dynamic WFP session of their own, so
Windows removes them when the tunnel closes, when a new connect replaces
it, and when the process ends, a crash included. A tunnel whose filters
cannot be added still runs without them, and the log says so.

## The pipe

`internal/control` serves one call per connection. A request is
`{"v":1,"method":"…","params":{…}}` and the answer
`{"ok":true,"result":…}` or `{"ok":false,"error":{"code":"…","message":"…"}}`.
Where a call has a twin on the app's mobile channel
(`com.vpn.fortivavpn/tunnel`) it has that name and that shape.

| Method | Params | Result |
|---|---|---|
| `hello` | | `{protocol, core, xray, os, arch}` |
| `status` | | `{seq, state, reason?, error?, since, doors?}` |
| `watch` | `{after, timeoutMs}` | the status once `seq` passes `after`, or the current one at the timeout (25 s at most) |
| `connect` | `{link, alternates?, exits?, penalties?, dns?, blockAdult?, doorOutbounds?, ownDoors?, moveBackEverySec?, sessionSampleMs?, sessionStallMs?, sessionBusyBytes?}` | the status, `connecting`; the outcome arrives through `watch` |
| `disconnect` | | the status |
| `tunnelStats` | `{beat?}` | Android's shape: `bytes_up`, `bytes_down` (since the last call), `door_index`, `door_status` (with `move_backs` behind a community link), `network`, and with `beat` and the session readings on, `session`; `null` without a tunnel |
| `realPing` | `{link}` | milliseconds, or -1 |
| `realPingDetail` | `{link}` | `{ms, elapsedMs, error?, tcp?, tcpMs?}` |
| `place` | | `{time_zone?}`, an IANA name |
| `diagnostics` | | `{core, xray, state, failure?, failure_error?, network?, core_log}` |
| `logs` | `{lines}` | the last lines of the log |

States are the strings the app's status stream already uses: `connecting`,
`connected`, `failed`, `disconnecting`, `disconnected`. A failure carries a
reason: `config`, `start`, `verify` or `adapter`; a tunnel that was up when
the service stopped ends as `disconnected` with reason `killed`.

## Building

```bash
./stage.sh          # the patched core, the routing data, Wintun; tests need it too
go test ./...       # runs on any platform; the engine tests run real doors in-process
./build.sh          # dist/windows-amd64/, with checksums.txt
./build.sh arm64    # Windows on ARM
./check_ios_build.sh  # builds the tunnel's packages for iOS and lists each module's licence
```

`internal/config/parity_test.go` compares the configuration built here with
Android's for the same inputs, and lists every difference with its reason
([`internal/config/testdata/README.md`](internal/config/testdata/README.md)).
`check_ios_build.sh` compiles `internal/link`, `internal/config`,
`internal/xray`, `internal/engine`, `internal/control` and the pinned core for
the iPhone and the iOS simulator, links them into a test C archive, and fails
while a GPL module is in that build, naming the imports that bring it in.

`build.sh` refuses to emit a core that is not a Windows executable for the
architecture asked for, was not built from `android/core/.src/xray-core`, or
lacks REALITY, Vision, the autoselect outbound, the TUN inbound or the
finalmask fragment. Each of those otherwise fails at connect, on a user's PC.

`go.mod` pins the same Go as `android/core/go.mod`. `tool/core_vulncheck.sh`,
which `tool/release.sh` runs before it tags, refuses when the two differ. It
also scans this core's source for windows/amd64 and windows/arm64 and refuses
while it calls code with a known vulnerability. When it names a module on a
Windows build, move that module here with `GOFLAGS= go get` and
`GOFLAGS= go mod tidy`, after `./stage.sh`, then run `go test ./...`. See
"Known vulnerabilities" in [`android/core/README.md`](../../android/core/README.md).

On macOS or Linux, `go build ./cmd/fortiva-core && ./fortiva-core run -assets .assets`
serves the same pipe calls on `/tmp/fortiva-tunnel.sock`, without capturing
anything, and `./fortiva-core call <method> '<json>'` drives it. On macOS
under `sudo` it captures, as the macOS client's daemon does
([`macos/README.md`](../../macos/README.md#building-and-trying-it));
`./build.sh macos` builds that core.

## Trying it on Windows

The installer puts the service in `C:\Program Files\Fortiva VPN` and starts
it (see "Building the installer" in the root README). To drive it by hand,
from an administrator PowerShell in that folder, or in one holding the
contents of `dist/windows-amd64` when trying a build without the installer:

```powershell
.\fortiva-core.exe run            # only without the installer: in one window, or .\fortiva-core.exe install
.\fortiva-core.exe call hello     # in another
.\fortiva-core.exe call connect '{\"link\":\"vless://...\"}'
.\fortiva-core.exe call watch '{\"after\":1}'
Get-NetAdapter Fortiva; Get-NetRoute -InterfaceAlias Fortiva
curl.exe https://ifconfig.me      # the server's address, not the PC's
.\fortiva-core.exe call tunnelStats
.\fortiva-core.exe call disconnect
.\fortiva-core.exe uninstall      # without the installer; with it, uninstall Fortiva VPN in Settings
```

`internal/engine/e2e_windows_test.go` does most of that on its own: it runs
the tunnel through a door in the test process, then checks curl and a
headless Chrome on Google, Bing and Yahoo, that IPv6 is refused at once, that
lookups go only through the tunnel, and that a disconnect takes everything
back. It changes the PC's routes, so it runs only with
`FORTIVA_WINDOWS_E2E=1`, as an administrator. The `windows-e2e.yml`
workflow runs it on a hosted Windows runner for one commit, given as its
full SHA. Run it before merging a change to how the Windows tunnel
connects.

What to look at the first time: that the adapter and its four routes appear
on connect and are gone after disconnect (and after the process is killed),
that sites work with Wi-Fi and with Ethernet, that switching between the two
keeps the tunnel, that `tunnelStats` reports the network, and what a DNS leak
test shows.

## The router build

This module also builds Fortiva for OpenWrt routers
([`router/README.md`](../../router/README.md)). `cmd/fortiva-router` runs the
same engine on a Linux TUN interface (`config.RouterAdapter`, without IPv6
on a router that has it turned off), binds the core's sockets to the WAN
device (`internal/engine/bind_linux.go`), and adds `internal/agent`, which
does on the router what the app does on a phone.
Its log sink writes only the core's warnings and errors to stderr, the
router's system log (`LogSink.QuietCore`), because the core's Info lines
name every device's connections.
`cmd/geotrim` cuts the routing data down to the lists the rules name. A change
to `internal/config` or `internal/engine` reaches both platforms, so run
`go test ./...` for both.

## Not done yet

- Trying `blockAdult` (see "Blocking adult content" in the root README) on a
  Windows PC. The Go tests refuse a listed site through a real door, with
  the TUN inbound's sniffing but without the adapter.
- Checking that the client of the pipe is the installed app, and that the
  server of the pipe is the service (pipe-name squatting). The pipe is open
  to every signed-in user, and its `logs` and `diagnostics` hold the core's
  Info lines.
- An adapter left behind by a crash is reused on the next connect, by name;
  confirm that on the VM.
- The connect argument Android takes and the service does not: `take_slot`
  (`lib/services/vpn_service.dart`, `connect`).
- Door checks (`realPing`, `realPingDetail`) take no backend outbound yet,
  so a door that has one is checked from its link.
- A backend outbound of hysteria or WireGuard is dialled from its link,
  because the lists hold only the protocols Fortiva serves today.
- The build option that dials a backend helper through `dialerProxy` inside
  the iOS extension (see "iOS will dial the helper through `dialerProxy`"
  above).
- The router's agent (`internal/agent`) sends no door outbounds, own doors
  or session settings yet.
- A network change re-measures a group of doors only. A single door keeps
  its connections pinned to the old interface until they time out.
- The app's reach checks while the tunnel looks stalled run inside the
  tunnel on Windows, so a dead door reads as "offline". They need a pipe call
  that runs them on the physical network, as `realPingDetail` does.
- Each lookup is a UDP session of its own through the door, held for the
  core's idle time. Android asks the core's resolver instead.
- Closing the window leaves the tunnel up, with no tray icon, and a second
  copy of the app can start.
- The service's stop closes the pipe before the tunnel reports `killed`, so
  the app files a stop as a plain disconnect.
