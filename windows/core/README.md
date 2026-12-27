# Windows tunnel (`fortiva-core`)

The tunnel of the Windows client: one Go executable that runs as a Windows
service, carries the PC's traffic through Fortiva's doors, and takes its
orders from the app over a named pipe. The app itself never runs elevated.

The same executable is the macOS client's tunnel, run by launchd on a utun
interface ([`macos/README.md`](../../macos/README.md)), and the router
build's (below). The same packages, built as a framework, are the iOS
app's tunnel core ("The iOS build", below).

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
   nothing. When Windows refuses the adapter, the service tries again, up
   to three starts in all (`Engine.addAdapter`, below).
4. The core's own sockets are bound to the interface that holds the real
   default route, so its doors and its `direct` traffic never loop into the
   tunnel they carry.

## Links

`internal/link` reads vless, vmess (v2rayN's base64 JSON and the URI form),
trojan and ss (SIP002 and the older all-base64 form) links, from their public
formats, and builds each one's outbound. socks, WireGuard and hysteria2
links are not read. An error about a link never quotes the link, its id or
its password. The iOS build refuses Shadowsocks 2022 methods, because its
core leaves that code out (`ss2022.go`).

## What differs from Android, and why

The configuration holds the doors (one door, or an `autoselect` group with
`exits`, `penalties` and a 10 minute dwell), the routing rules (`routing` in
[`internal/config/config.go`](internal/config/config.go)), route-only
sniffing with the core patch `xray-sinkhole.patch`, and the TUN inbound. Lookups go through the
tunnel. The parity test (`internal/config/parity_test.go`) builds the
configuration for a fixed set of inputs and compares it with the Android
app's output for the same inputs.
`internal/config/testdata/parity_gaps.json` lists every difference with its
reason, and the test fails on a difference that is not listed. The
differences that come from how the platforms work:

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
  tunnel. So with a country picked under "A country's sites without the
  VPN" (`Request.DirectCountry`, [`internal/config/direct.go`](internal/config/direct.go)),
  its names are looked up through the tunnel too, and only the connection
  goes direct; Android asks its domestic resolver for them.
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
  server on an older core expects. No `kcpSettings` is written, so the
  core's mKCP defaults apply. A kcp door is never given the TLS hello split.
- **Where a public format decides, the reader follows it.** The link
  readers and the outbound builder follow Xray-core's share-link proposal
  (discussion 716 on XTLS/Xray-core), v2rayN's description of the vmess
  link, SIP002 and SIP003, and use the core's defaults where a link says
  nothing. So a vless or vmess link without a query is read with the
  defaults; the vmess JSON form gives grpc only its service name; a tcp
  http header's path is one path; a Shadowsocks plugin the core cannot run
  refuses the link, since its server cannot be reached without it; and no
  user level, gRPC keepalive or mKCP tuning is written. The TLS server name
  is the link's `sni`, then the Host of a ws, httpupgrade or xhttp request,
  which a CDN routes by, then the server's name.
  The routing rules are in Fortiva's own order (`routing` in
  [`internal/config/config.go`](internal/config/config.go)). Where this
  differs from Android, `internal/config/testdata/parity_gaps.json` lists
  each difference with its reason.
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
| Port 53, UDP and TCP, is refused except through the tunnel and to the PC itself | Windows sends each lookup to every network's resolvers and takes the first answer, which is usually the physical network's own. That network then answers for every name and sees every name. |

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
(`fortiva/tunnel`) it has that name and that shape.

| Method | Params | Result |
|---|---|---|
| `hello` | | `{protocol, core, xray, os, arch, checksAroundTunnel?}`; `checksAroundTunnel` is `true` where the door checks and `reach` were seen to go around a tunnel that is up (below, "Checks around the tunnel"): Windows only, and not from a service older than this field |
| `status` | | `{seq, state, reason?, error?, since, doors?}` |
| `watch` | `{after, timeoutMs}` | the status once `seq` passes `after`, or the current one at the timeout (25 s at most) |
| `connect` | `{link, alternates?, exits?, penalties?, dns?, blockAdult?, doorOutbounds?, ownDoors?, moveBackEverySec?, sessionSampleMs?, sessionStallMs?, sessionBusyBytes?}` | the status, `connecting`; the outcome arrives through `watch` |
| `disconnect` | `{reason?}`, the app's word for why | the status; `user`, the person's own stop, is kept with the tunnel's end as `user_stop` (below) |
| `tunnelStats` | `{beat?}` | Android's shape: `bytes_up`, `bytes_down` (since the last call), `door_index`, `door_status` (with `move_backs` behind a community link, and `in_use_down`: the bytes down the door in use carried since the tunnel started, whoever read the counters), `down_before_up` (the bytes down the doors had carried when the tunnel came up, which the first read's `bytes_down` holds too; the app takes them off for `verify_bytes`), `network`, and with `beat` and the session readings on, `session`; `null` without a tunnel |
| `realPing` | `{link, doorOutbound?, splitter?, timeoutMs?, url?}` | milliseconds, or -1 |
| `realPingDetail` | `{link, doorOutbound?, splitter?, timeoutMs?, timed?, url?}` | `{ms, elapsedMs, error?, tcp?, tcpMs?}`; with `timed`, also Android's `timed`, `phase` and timeline: `bootMs`, `coldMs`, `dnsMs`, `dialMs`, `firstByteMs`, `tlsMs`, `replyMs`, `bytesOut`, `bytesIn`, `dials`, `dialFails`, each when known |
| `reach` | `{urls, timeoutMs?, answer?}` | `{ok, ms, url?}`: the app's control fetch, as the iOS core's `reach` takes and answers it. All `urls` (8 at most, http or https) are asked at once, each for `timeoutMs` (4 s, held between 1 and 20 s); `url` is the first whose answer counts: a 204 or a 200 with `answer` `ok`, the default, only a 204 with `204`, any answer with `any`. A request it cannot make is refused with `BAD_REQUEST` |
| `place` | | `{time_zone?}`, an IANA name |
| `diagnostics` | | `{core, xray, state, failure?, failure_error?, core_crash?, core_crash_line?, core_crash_func?, network?, core_log}`; `core_crash` is `true` after a crash of the service, for the first tunnel start after it, and `core_crash_line` and `core_crash_func` are that crash's summary (below, "Crashes of the service") |
| `logs` | `{lines}` | the last lines of the log |
| `tunnelEnds` | | the ends of tunnels the app has not filed, oldest first, in Android's shape: `[{id, ended_ms, ran_s, reason}]` (below, "Tunnels that end while the app is closed"); not on a run by hand |
| `tunnelEndsFiled` | `{ids}` | `null`; the app has filed, or seen, these ends |
| `reportAs` | `{deviceId, apiBase, relays, appVersion, platform, osVersion?, attempt}`, or none | `null`; whom the service's heartbeats are for while the app is closed, for the tunnel up now (below, "Heartbeats while the app is closed"); none forgets them; `NOT_CONNECTED` with no tunnel up; not on a run by hand |
| `update` | `{manifest, path, pid}` | Windows only: `{version}` once the service has taken a signed installer of a newer version and will run it silently after process `pid` (the app) exits; refused with `UPDATE_REFUSED` otherwise (root README, "Automatic updates on Windows and macOS") |

States are the strings the app's status stream already uses: `connecting`,
`connected`, `failed`, `disconnecting`, `disconnected`. A failure carries a
reason: `config`, `start`, `verify` or `adapter`; a tunnel that was up when
the service stopped ends as `disconnected` with reason `killed`, and one
the service closed because no one was signed in to Windows any more with
reason `signed_out` (below).

## Checks around the tunnel

The app checks doors (`realPing`, `realPingDetail`) and asks `reach` while
the tunnel is up, to tell a tunnel that carries nothing from a network that
is down. Android's app is left out of its own tunnel, so its checks read
the phone's network at all times. The service does the same around its own
tunnel ([`internal/engine/around.go`](internal/engine/around.go)):

- **Connections.** The binder pins every socket of the service to the
  physical network while a tunnel is up (above, and
  [`internal/engine/checkbind.go`](internal/engine/checkbind.go)), so a
  check's connection to its door and the fetch's to its sites never enter
  the tunnel.
- **Names.** The system's resolver sends every lookup into the tunnel: on
  Windows the DNS Client service asks for the service, and the filters let
  port 53 out only through the tunnel; on a Mac every network service is
  pointed at the tunnel's resolvers. So while the tunnel is up, a check
  looks a name up with Go's own resolver, on sockets the binder pins to the
  physical network, asking that network's own resolvers, all at once. On
  Windows they are the physical adapter's DNS servers, which the tunnel
  never changes. On a Mac they are the ones DHCP and the router gave the
  primary network service, which the system keeps apart from the ones the
  tunnel sets. With no tunnel up, or with no such resolver, names are looked
  up as before.
- **Other programs.** Nothing changes for them. On Windows the filters let
  only the service's own sockets ask a resolver outside the tunnel, and on
  a Mac every other program asks the tunnel's resolvers as before.

The Windows e2e test sees it: with the tunnel up and its door gone, `reach`
gets the app's control sites by name, and a check of a door named by a host
looks the name up and connects around the tunnel, while another program's
lookup fails. On a Mac it was tried with no tunnel up: the network's
resolvers answered on bound sockets and `reach` got the control sites. It
has not been tried there with the tunnel up, so the Mac service does not
say `checksAroundTunnel` yet ("Not done yet").

A name the core dials by itself during a check, such as the second host of
an xhttp door's downloads, is still looked up as the tunnel looks it up.
The tunnel runs in the same process as the checks, and its own lookups are
left as they are.

The app asks `hello` once per verified tunnel (`DesktopTunnel` answers the
channel's `checksAroundTunnel` from it), and while the service says
`checksAroundTunnel` it does what Android and iOS do:

- its stall watch runs (`lib/services/stall_watch.dart`), under the
  backend's `stall_watch` switch as on every platform. A tunnel that sends
  and gets nothing back, and fails every check through the tunnel, is filed
  as dropped, and the app searches for a working door around it
  (`lib/core/state/stall_recovery.dart`). Its download check is the app's
  own download, which the tunnel carries (`DesktopTunnel.downloadSample`).
  It answers as Android's does: the page's status when the page refuses,
  so the older check decides, the bytes timed from the headers, and no
  answer for a body that stops, with no byte for its time limit;
- a door sweep and the checks beside a dial count as the computer's network
  while connected (`lib/services/door_sweep.dart`);
- the control fetch and the check of a site inside the country go to
  `reach` (`lib/services/connect_diagnostics.dart`), so a dead door no longer
  reads as a computer without internet.

With a service that does not say it, older than the field or the Mac's
today, the app keeps all three for when no tunnel is up, as before.

## When Windows refuses the adapter

From 2.3.0 to 2.6.0, failed connects on PCs carried these refusals of the
adapter:

- "The system cannot find the file specified." and "Cannot create a file
  when that file already exists." Almost every PC that had one connected
  on a later try.
- `proxy/tun: unable to set routes` > "Element not found." Almost no PC
  that had it ever connected.
- Fewer: "The device is not ready for use.", "There is not enough space on
  the disk."

The adapter has a fixed name and GUID, and the one of the tunnel before
can take a moment to go, which is what "already exists" says. So a refused
start is tried again after 1 second, then after 2 more (`adapterBusy` in
[`internal/engine/adapter.go`](internal/engine/adapter.go)). A full disk is
not tried again.

"Element not found" comes from the adapter's IPv6 routes on a PC where
Windows gives new adapters no IPv6, for example with IPv6 turned off in the
registry (`DisabledComponents`). Those PCs never connected. When no
network on the PC has an IPv6 default route, nothing can leave around the
tunnel over IPv6, so the next try goes up at once on IPv4 alone, and the
service gives the adapter its IPv4 resolvers itself (`adapterNoIPv6`). With
an IPv6 default route somewhere, the start is only tried again.

`TestWindowsAdapterIsTriedAgain`, in the Windows e2e workflow, puts an
adapter with the tunnel's name and GUID in the way, and checks both: the
wait, and a start on IPv4 alone with pages loading through it.

## Shutdown, sleep and sign-out

The service runs as long as Windows does, so the tunnel outlives the app's
window. It closes the tunnel:

- when it stops, which a full shutdown or a restart does: reason `killed`;
- when no one is signed in to Windows any more: reason `signed_out`.

Shut down with Fast Startup, which Windows turns on by default, is not a
full shutdown. Windows signs everyone out and hibernates the system with
its services, so the service gets no stop and no shutdown. Before this
check it woke on the next start with the tunnel it had, and the app showed
it connected, timed from the day before. So the service asks Windows who is
signed in after a suspend, a resume and a sign-out
([`internal/service/signin.go`](internal/service/signin.go)), and closes
the tunnel when no session has a user. The suspend before such a shutdown
finds no one; if the system hibernates before the tunnel is closed, the
resume on the next start, which comes before the sign-in screen, finds no
one either. Sleep keeps the person signed in, so the tunnel stays up
through sleep. Signing out of the last session closes it too: the app went
with that person.

## Tunnels that end while the app is closed

Until the tray icon, closing the window quit the app and left the tunnel
up in the service (the macOS daemon's tunnel outlives the app the same
way). Now a close puts the app in the tray, and the app's Quit takes the
tunnel down first (root README, "Closing the window puts the app in the
tray"). The app still ends with a tunnel up at a sign-out, a shut down,
an update, a crash, or when Task Manager ends it. Before 2.9.0 a tunnel
that ended after that, at a sign-out, a shut down, an update or a crash
of the service, got no session end row, and its time online after the
app ended was lost.

So the service keeps each tunnel's run while it is up and its end when it
stops, in `tunnel-ends.json` next to `fortiva-core.exe` (on macOS in
`/Library/Application Support/Fortiva VPN/`):
[`internal/tunnelend`](internal/tunnelend/tunnelend.go). The engine tells
it under its lock, before any watcher can read the change, so the end is
there when the app hears the tunnel is down. At its next launch the app
asks for the ends (`tunnelEnds`), files each one from before the launch
with `found_at_launch` and its own time, and marks it (`tunnelEndsFiled`),
with the store Android's ends use (`lib/services/tunnel_ends.dart`). An
end the app saw as it happened is marked when it hears the tunnel is down,
and never filed twice.

A stop of the service, as an installer or Services makes, closes the
tunnel before the pipe (`servePipe` in
[`cmd/fortiva-core/stop.go`](cmd/fortiva-core/stop.go)). An app with its
window open hears `disconnected` with the reason `killed`, files that, and
marks the end seen. The pipe stays open until it has, for 3 seconds at
most, and the stop does not wait when no call is open.

The run notes it is alive once a minute. A service that dies with the
tunnel up leaves its run, which the next start of the service turns into
its end at its last sign of life. The words for why it ended:

| Word | When | Filed as |
|---|---|---|
| `user_stop` | the person's own stop in the app | `disconnected` |
| (none) | any other disconnect from the app, or one from an older app | `dropped`, `unknown`, when the app did not see it |
| `signed_out` | no one was signed in to Windows any more | `disconnected` |
| `phone_restart` | the service stopped, or died, before the system last started: a shut down or a restart | `disconnected` |
| `app_update` | the service stopped, or died, and the next one is of another version | `disconnected` |
| `killed` | any other stop or death of the service | `dropped`, `killed` |

A start of the service settles each end once, so an end the app has not
filed by a later update or restart keeps its word. A service stopped and
not started again before the next restart reads as ended by that restart.
The service keeps the newest 10 ends. A run by hand keeps none.

## Crashes of the service

The service writes the trace of a crash to a file, because Windows and
launchd keep nothing a service writes to stderr. The file is
`core-crash-service.txt` next to `fortiva-core.exe` (on macOS in
`/Library/Application Support/Fortiva VPN/`). It stays empty while nothing
crashes. The code is `CrashOutput` in
[`internal/engine/crash.go`](internal/engine/crash.go), which the binding
and the router use too. It is in the engine, not in a package of its own,
because the iOS build may only hold the packages that
`ios/core/licence_hold.sh` and `LICENSING.md` name.

- **At each start**, before the engine, the service reads that file. If it
  is not empty, the run before ended on a crash: the service renames it to
  `core-crash-service-last.txt`, which replaces an older one, and starts a
  new empty file. A run by hand keeps no file and prints a crash's trace to
  the console.
- **`core_crash: true`** in `diagnostics` means the start of the service
  that runs now found a crash of the run before. It covers the first
  tunnel start after the crash, as the record of one start does on iOS: it
  is true from the service's start, through the first `connect` that
  starts a tunnel and that tunnel's end, and the second such `connect`
  leaves it out for the rest of the run. A link the service refuses starts
  no tunnel. The app sends `diagnostics` with its connect reports, so the
  backend hears of the crash with the first connect after it, and not
  again with later connects. Windows starts a crashed
  service again after 1 second (`Install` in
  [`internal/service/service_windows.go`](internal/service/service_windows.go)),
  and launchd starts the macOS daemon again.
- **The crash's summary** goes beside `core_crash`, from the same start
  of the service to the same second `connect`: `core_crash_line` is the
  trace's first line that starts with `panic:` or `fatal error:` (else its
  first line), with every URL, email address, file path, UUID, IPv4 and
  IPv6 address, host name and port replaced by `<removed>`. A path goes
  with everything after it up to the `: ` in front of the error, or to the
  end of the line, because a folder's name can hold spaces (an account's
  folder, or an install folder such as `C:\Program Files\Fortiva VPN`). A
  path or a link in double quotes goes up to its closing quote.
  `core_crash_func` is the Go function the crashed goroutine stopped in,
  past the runtime's own frames, without its arguments, file or offset.
  Each is at most 120 characters, and each is left out when the trace has
  none. `CrashSummary` in
  [`internal/engine/crash_summary.go`](internal/engine/crash_summary.go)
  makes them, for the iOS binding too. The service never writes them to
  its log, whose tail the app sends whatever the backend says.
- **The trace stays on the PC or Mac.** Only `core_crash` and the summary
  leave it, and the app sends the summary only while the backend's
  `crash_summary` switch is on (root README, "A crash of the tunnel
  core"). The uninstaller removes both files on Windows
  (`windows/installer/fortiva.iss`).

A crash with the tunnel up also leaves the tunnel's run, which the next
start turns into an end with the word `killed` (above).

## Heartbeats while the app is closed

While the app is not running and the tunnel is up, the service sends the
app's heartbeats, as the Keeper does on Android
([`internal/keeper`](internal/keeper/keeper.go)). Before this the backend
lost the session's time online and its bytes from the moment the app
ended. Since the tray icon, a closed window leaves the app running, and
the app sends its own beats; the service's are for an app that ended
with the tunnel up (above).

- **Whom for.** Once a connect's traffic is verified, the app sends
  `reportAs`: the device id, the API base, the relays it uses now (url and
  pin), its version and platform, and the attempt behind the tunnel
  (`attemptId`, `door`, `strategy`, `serverHost`, `connectedMs`,
  `verifiedMs`, `moves`, `failovers`). It sends it again when the attempt
  changes, as at a move to another door, and only while "Share connection
  diagnostics" is on (`DesktopTunnel.reportAs`). Turning that off,
  deleting the account, or the app finding the tunnel dead (it then sends
  no more beats of its own for that session) sends `reportAs` with
  nothing, and the service forgets them.
- **What it keeps.** Memory only, never a file or a log line, for the
  tunnel that was up when they came. They go when that tunnel ends or is
  replaced. Any signed-in user can call the pipe, so the service takes
  only an https API base and the relays with an https URL and a pin
  (`agent.ValidRelays`), and posts only to `/api/v1/devices/{id}/events`.
- **When.** Once the app has not read the counters for 7 minutes, the
  service reads them every 5 minutes and posts one heartbeat: 7, 12, 17
  minutes after the app's last read, and so on. The app reads them at
  least every 5 minutes while it runs, so the two never both beat. The
  service's read does not count as the app's (`Engine.KeeperStats`), and
  it is the read the app's own heartbeat makes, so no byte is counted
  twice and the session readings start their next interval.
- **What it sends.** The app's heartbeat (`VpnEventReporter`): the bytes
  since the last read, the attempt's door, strategy and server, the time
  since the connect, `sent_at` and `client_ts`, and in `diag` the facts
  the Android keeper sends with `keeper: true`. It goes on the PC's own
  network, around the tunnel, and then through the app's relays, with
  `via_tunnel` false. Beats that could not go wait in memory, 6 at most,
  and go with the next one. A batch the backend refuses as invalid (422)
  is dropped, as the app drops its own.
- **Until when.** Until the app reads the counters again, the tunnel ends,
  or the service stops. A run by hand sends none, and an older service
  answers `reportAs` with `UNKNOWN_METHOD`, which the app leaves at that.

## Building

```bash
./stage.sh          # the patched core, the routing data, Wintun; tests need it too
go test ./...       # runs on any platform; the engine tests run real doors in-process
go test -race -timeout 30m ./...   # the same with the race detector, as router/README.md runs it
./build.sh          # dist/windows-amd64/, with checksums.txt
./build.sh arm64    # Windows on ARM
./check_ios_build.sh  # builds the tunnel's packages for iOS and lists each module's licence
```

go test stops a package's tests after 10 minutes unless `-timeout` says
otherwise. Under `-race` on a busy computer a package has taken longer, so
the race run gives each package 30 minutes (router/README.md, "Tests").

`internal/config/parity_test.go` compares the configuration built here with
Android's for the same inputs, and lists every difference with its reason
([`internal/config/testdata/README.md`](internal/config/testdata/README.md)).

For the iOS build ("The iOS build", below):

```bash
../../ios/core/stage.sh                                                          # the iOS copy of the core
go test -modfile=../../ios/core/.src/go.ios.mod -tags fortiva_nogpl,http2legacy ./...   # every test, on the iOS core
GOFLAGS=-tags=fortiva_nogpl,http2legacy ./check_ios_build.sh                       # builds and links the binding for iOS, exits 0
../../ios/core/build.sh                                                          # the framework itself
```

`check_ios_build.sh` compiles the binding and every package it runs for the
iPhone and the iOS simulator, with the iOS copy of the core, links the
binding into a C archive for each, fails when the binding links a
`main/distro` package of Xray-core or `net/http/pprof`, fails when a macOS
file reaches the iOS build, and fails while a GPL module is in that build,
naming the imports that bring it in. Before Xray-core v26.9.30 it failed
without the tag on sing and sing-shadowsocks, which the tag left out. Since
v26.9.30 Xray-core links neither, and without the tag it finds no GPL
module either.

The binding imports the Xray-core features listed in
`internal/engine/features.go` and no `main/distro` package. `infra/conf`,
which reads the configurations, also imports the configuration types of
most other features, and those features register too. Removing a line from
`features.go` therefore does not by itself remove a feature from the iOS
build.

`build.sh` refuses to emit a core that is not a Windows executable for the
architecture asked for, was not built from `android/core/.src/xray-core`, or
lacks REALITY, Vision, the autoselect outbound, the TUN inbound or the
finalmask fragment. Each of those otherwise fails at connect, on a user's PC.

`go.mod` pins the same Go as `android/core/go.mod`. `tool/core_vulncheck.sh`,
which `tool/release.sh` runs before it tags, refuses when the two differ. It
also scans this core's source for windows/amd64 and windows/arm64, and the
iOS core built from it (ios/arm64, `ios/core/.src/go.ios.mod`,
`-tags fortiva_nogpl,http2legacy`), and refuses while it calls code with a known
vulnerability. When it names a module on a Windows or iOS build, move that module here with `GOFLAGS= go get` and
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
back. Chrome opens the same pages before the tunnel is up, and one page that
does not open then is left out of the check with the tunnel. A page counts as
open once its tab has the site's own title.
It changes the PC's routes, so it runs only with
`FORTIVA_WINDOWS_E2E=1`, as an administrator. The `windows-e2e.yml`
workflow runs it on a hosted Windows runner for one commit, given as its
full SHA. Run it before merging a change to how the Windows tunnel
connects.

What to look at the first time: that the adapter and its four routes appear
on connect and are gone after disconnect (and after the process is killed),
that sites work with Wi-Fi and with Ethernet, that switching between the two
keeps the tunnel, that `tunnelStats` reports the network, and what a DNS leak
test shows.

## The iOS build

The iOS app's packet tunnel extension runs this core, built as
`FortivaCore.framework` by [`ios/core/build.sh`](../../ios/core/build.sh)
([`ios/core/README.md`](../../ios/core/README.md)). Swift keeps only what
needs Apple's NetworkExtension: the start and stop, the routes, the DNS
settings and the status. The app checks doors with the same framework.

- **The binding.** [`apple`](apple) exports four C functions, all JSON in
  and out: `FortivaInit`, `FortivaCall` (the pipe's framing and calls, from
  [`internal/calls`](internal/calls)), `FortivaAttachTun` and
  `FortivaFree`. [`internal/binding`](internal/binding) holds what they do,
  so it is tested on any platform. It lives here because Go lets only code
  inside `windows/core` import its `internal` packages.
- **A start in two steps.** `Engine.Prepare` builds the configuration,
  starts the doors with nothing captured and fetches through them, then
  holds the tunnel. `Engine.Attach` adds the TUN inbound on the utun
  descriptor NetworkExtension made, and reports the tunnel connected. The
  inbound gets a copy of the descriptor (dup) through `xray.tun.fd`, set
  from Go. `Connect` runs both steps, so the desktop and the router start
  as before. A panic inside an attempt fails it with reason `config`.
- **The interface.** `config.IOSAdapter`: the desktop's addresses and no
  routes, because the extension sets the routes itself. IPv6 is captured
  and refused.
- **NAT64.** On an IPv6-only network with NAT64, as App Review tests on,
  the extension passes the network's prefix with the call `setNat64`.
  `engine.SetNAT64` then sends every connection the core dials to a public
  IPv4 address to that address's NAT64 address ([`internal/nat64`](internal/nat64),
  RFC 6052): the doors, the backend's outbounds, the door checks, and the
  TCP connections and UDP packets of direct traffic. Door names are then
  looked up to their IPv6 addresses. The binding puts the translating
  dialer in place once, at `FortivaInit`, before anything dials;
  `setNat64` then changes only the prefix.
- **Memory.** The call `memory` answers the Go heap in use, the stacks,
  everything the runtime has mapped, and the goroutines, read from
  `runtime/metrics` without stopping the program. The extension reads it
  every 10 seconds beside its footprint. Above 42 MiB the extension calls
  `trimMemory`, which ends the TCP connections idle longest
  (`engine.Engine.CloseIdle`, on the TUN inbound of the iOS core's
  `xray-tun-trim-idle.patch`) and gives back the memory the Go runtime
  does not use. Only the binding has that call; the desktop service has
  none, so it changes nothing on Windows and macOS. While a tunnel is up
  on the iOS core, `memory` also answers the TUN inbound's counts
  (`engine.Engine.TCPCounts`): `tcp_open`, `syn_refused`, the SYNs
  dropped at its limit of 224 at once, retries included, and `limit_closed`,
  the idle ones it ended by itself near that limit.
- **No macOS code.** `GOOS=ios` matches the `darwin` build tag, so the
  macOS host files are `darwin && !ios`. A file meant for both names `ios`
  in its constraint (`ios || darwin`), and `check_ios_build.sh` fails on
  any other darwin file in the iOS build.
- **No GPL code.** The build sets the `fortiva_nogpl` tag and uses the iOS
  copy of the core (`ios/core/.src/go.ios.mod`), whose patches leave
  Shadowsocks 2022 out (built on sing and sing-shadowsocks, which are
  GPL-3.0, until Xray-core v26.9.30, and Xray-core's own MPL-2.0 code
  since), answer an
  IPv6 SYN with a reset, and close the descriptor copy when the tunnel
  closes. With the tag, the parity test sets the two Shadowsocks 2022
  inputs aside and checks that the iOS build refuses both.

The packet path runs on a Mac without a phone:
`internal/engine/tunfd_darwin_test.go` gives `Attach` one end of a Unix
datagram socket pair, which carries packets as a utun does, and runs a
client network stack on the other end. It checks lookups over TCP and UDP
through the door, that QUIC is refused, and that a TLS connection to an
address in 10.10.34.0/24 reaches the name in its hello through the door. On the iOS
core it also checks that IPv6 is refused at once and a dual-stack name then
loads over IPv4, that a closed tunnel closes its copy, that a panic after
the inbound is in closes the tunnel, and that five starts on one descriptor
each carry traffic. Two cases need addresses a test may not name and are
left to the device tests: a lookup to a resolver the app did not set, and
an address of the country picked under "A country's sites without the VPN"
going direct. `tunfd_root_darwin_test.go`
does the same on a real utun, as root:
`sudo FORTIVA_UTUN_TEST=1 go test ./internal/engine -run Utun` (with the
`-modfile` and `-tags` above for the iOS core).

The core's memory on a Mac: `footprint_darwin_test.go` runs the core in a
process of its own, with the extension's memory limit, five doors and the
packet socket pair, and reads its `phys_footprint` after each step of a
load (200 open connections, large downloads and an upload) with
`footprint(1)`. It only measures, so it runs only with
`FORTIVA_FOOTPRINT=1` (`ios/core/README.md` has the numbers).

## Trying doors with doorsweep

[`cmd/doorsweep`](cmd/doorsweep) dials doors through the iOS code path
without a phone. For each door it first runs the extension's start up to
the utun, on an engine set up as the binding sets one up
(`config.IOSAdapter`): `Prepare` builds the configuration, starts the door
with nothing captured and fetches the test URL through it, and the tunnel
then stops. No utun is attached. It then runs the app's door check
(`realPingDetail`), with the door's outbound when its line has one. It never
prints a link, a key, an address, a host name or an id.

### The doors file

The file holds one door per line: a share link, or
`{"label": ..., "link": ..., "doorOutbound": ...}`. `doorOutbound` is the
backend's outbound for the door as the app gets it,
`{"outbound": ..., "helper_outbounds": [...]}`, written as text or as an
object. Blank lines and lines starting with `#` are skipped. Each door is
known by its line number.

Real links are credentials. The file must be `chmod 600` and outside every
git repository, and doorsweep refuses it otherwise. The label is the only
text doorsweep copies from the file into its results, after scrubbing the
names and addresses it can see, so a label should not name a door's address
or host.

### Options

- `-timeout 5s`: how long each fetch through a door may take on the start
  path. The door check keeps the app's 3 seconds.
- `-splitter SPLIT`: the TLS hello split the app sends with every door
  check, such as `tlshello,10-20,1-2`. Without it the check gets none.
- `-url URL`: the test URL for both paths. It must answer HTTP 204 or 200.
  Without it, the start fetches the app's two probe URLs and the check the
  first one.
- `-nat64 PREFIX`: dial every public IPv4 address through this NAT64 prefix
  and look door names up to their IPv6 addresses only, as the extension does
  on a network without IPv4. Use it on an IPv6-only network with NAT64,
  usually with `64:ff9b::/96`. A Mac can join one that another Mac makes
  with Internet Sharing's "Create NAT64 Network" option.
- `-parallel 1`: how many doors to dial at once, up to 32. The results still
  come out in the file's order. Keep 1 for timings that go into a report,
  because doors dialled at once share the network.
- `-table`: a table for people instead of JSON.
- `-assets DIR`: the folder with `geoip.dat` and `geosite.dat`, which
  `Prepare` needs. Without it doorsweep uses `.assets` when run from
  `windows/core`, or the program's own folder.

### What it writes

One JSON object per door, in the file's order:

```json
{"index":3,"label":"ws over TLS","core":"ios","scheme":"vless","transport":"ws","security":"tls","split":true,"ok":false,"ms":5012,"error":"timeout","start":{"ok":false,"ms":5012,"error":"timeout","detail":"...","reason":"verify"},"check":{"ok":true,"ms":412}}
```

- `index` is the door's line number, and `label` its label, scrubbed.
- `core` is `ios` for a build with the `fortiva_nogpl` tag, and `full`
  otherwise.
- `scheme`, `transport` and `security` say how the start dialled the door:
  from the backend's outbound when it was used, from the link otherwise.
  `split` says whether the door's TLS hello is cut, by the link's
  `fragment` or `fm`, or by the backend's splitter.
- `doorOutbound` is `used`; `unused` when the app's checks refused the
  outbound and the link was dialled; `refused` when the core would not start
  with it and the start went on from the link. It is absent for a door
  without one. The door check takes the outbound as the app's check does.
- `ok` is true when both paths passed. `ms` is the start's time. `error` is
  the class of the start's failure, or of the check's when only the check
  failed.
- `start` and `check` give each path's `ok`, `ms`, `error`, and `detail`,
  the core's words with link values, ids, addresses and names taken out.
  The start adds `reason` (`config`, `start` or `verify`). The check adds
  `tcp` and `tcpMs`: how a plain TCP connection to the door's address went.
  It runs as the app's timed check, so it also gives `coldMs` and `phase`,
  as `realPingDetail` does with `timed`.

The classes are `link`, `config`, `start`, `dns`, `refused`, `reset`,
`unreachable`, `tls`, `timeout`, `eof`, `http` and `other`. When the plain
TCP connection fails, its outcome is the class of the check, and also of a
start that dialled the link, because the core's HTTP client then sees only
a connection that closed or stayed silent. A door over mKCP is the
exception: it runs on UDP, so its port need not take TCP at all, and its
classes stay the core's own words. The plain connection is still reported
in `tcp`.

### On a Mac

Build it with the iOS core and tag, so it dials with the code the framework
has. Without them it has Shadowsocks 2022, which the iOS app does not, and
each result says `"core":"full"`.

```bash
cd windows/core
./stage.sh && ../../ios/core/stage.sh
dir=$(mktemp -d)
go build -modfile=../../ios/core/.src/go.ios.mod -tags fortiva_nogpl,http2legacy -o "$dir/doorsweep" ./cmd/doorsweep
"$dir/doorsweep" ~/fortiva-doors.txt > "$dir/results.jsonl"
"$dir/doorsweep" -table ~/fortiva-doors.txt
"$dir/doorsweep" -nat64 64:ff9b::/96 ~/fortiva-doors.txt   # on an IPv6-only network with NAT64
```

A Mac's network has given false failures before. Run a door that fails
only from the Mac again from a server before anyone acts on the result.

### On a Linux server

Build for the server's processor: `uname -m` prints `x86_64` for
`GOARCH=amd64` and `aarch64` for `GOARCH=arm64`. Copy the program, the
routing data and the doors file into a new folder there, run the program
with a memory cap, and delete the folder. Run only the program on the
server, never a test suite.

```bash
# $server is the server's ssh destination, and $dir the folder from the Mac steps.
GOOS=linux GOARCH=amd64 CGO_ENABLED=0 go build -modfile=../../ios/core/.src/go.ios.mod \
  -tags fortiva_nogpl,http2legacy -o "$dir/doorsweep-linux" ./cmd/doorsweep
remote=$(ssh "$server" mktemp -d)
scp "$dir/doorsweep-linux" .assets/geoip.dat .assets/geosite.dat "$server:$remote/"
scp ~/fortiva-doors.txt "$server:$remote/doors.txt"
ssh "$server" "chmod 600 $remote/doors.txt && systemd-run --scope --quiet -p MemoryMax=512M \
  $remote/doorsweep-linux $remote/doors.txt" > "$dir/results.jsonl"
ssh "$server" rm -rf "$remote"
```

`systemd-run --scope` with `MemoryMax` needs root, or `--user` on a server
whose user sessions may set memory limits.

### Where the results go

Results go in `research/`: the JSON lines, or a table made from them, with
the date, the core, where the run was made (the Mac or a server, and
whether with `-nat64`) and the options. The links and the doors file never
go there, nor into any other file in the repository. Keep the doors file in
its private folder and delete every copy on a server after the run.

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
`cmd/geotrim` cuts the routing data down to the lists the rules name, and
packs every country's addresses into a file of their own;
`internal/geopack` unpacks the one country the router is set to send
around its tunnel.
`cmd/geobuild` builds the iOS app's routing data, the same lists, from
permissively licensed sources instead of the GPL-3.0 files
([`ios/core/geo/README.md`](../../ios/core/geo/README.md)). A change
to `internal/config` or `internal/engine` reaches both platforms, so run
`go test ./...` for both.

## The terminal build

`cmd/fortiva-terminal` is Fortiva for a terminal on Linux and macOS
([`terminal/README.md`](../../terminal/README.md)): the router's engine and
agent with `Capture` off, so the tunnel only dials and nothing on the
computer changes, and a proxy port on the loopback address
(`internal/localproxy`), SOCKS5 and HTTP on one port. The port takes only
the user name and the password made for the run, because unlike the
Windows service, which has no proxy port so that no local program can use
one, this program runs as the person and other people's programs on the
computer must stay off it. `Engine.Dial` sends each connection the port
takes into the running tunnel by its routing rules, and the agent's calls
go through it too (`API.TunnelDial`) while it is up.

## Not done yet

- Moving a tunnel off a shared link that stood in for the device's own
  servers once they arrive (`ConnectFlow.moveOffStandIn`, root README,
  "Which server"). The app does not run the move on Windows, because its
  door checks while the tunnel is up can go through the tunnel. The
  service binds their sockets to the physical network, but it looks door
  host names up with the system resolver, which goes through the tunnel,
  and the app has no word from the service that its checks go around the
  tunnel (`DoorSweep.measuresRealNetwork` is false on the desktop). It
  needs the service to look those names up on the physical network and to
  tell the app so, and then a try on a Windows PC. Until then the tunnel
  stays on the link until the next tap.
- A creator's price on the website. With a creator's code, Android sells
  the creator's price on Google Play. On Windows, "Buy on the website"
  opens the website's Premium page as before, with nothing that names
  this PC, because the backend has no call yet that gives the app its
  link token, and the website does not sell the creator's price yet
  (clients #729). The Mac app and the browser extension wait for the
  same.
- Dropping a core crash report as Android does (root README, "A crash of
  the tunnel core"). On Android a waiting report is removed when Share
  connection diagnostics is turned off or on, and a report of another app
  version or older than 7 days is never sent. The service keeps
  `Options.CoreCrash` (`internal/calls/calls.go`) for the first tunnel
  start of its run, with no version or age check. So a crash from a time
  the switch was off goes out with the first connect after the switch is
  turned on, if no tunnel started in between. Nothing is sent while the
  switch is off. The same holds on macOS, whose daemon runs this core.
- Saying what came back when a start failed (root README, "How many bytes a
  failed connection brought back"). The core checks its doors before the
  tunnel is up. When none answers, the app sends `connect_failed` without
  `verify_bytes` and `verify_door`, where Android and the router send
  `verify_failed` with both. The core already has the two values
  (`Status.VerifyEnd` in `internal/engine/engine.go`) and gives them to the
  router's agent alone. The apps and the backend agreed on the two keys
  for `verify_failed` only, so sending them needs that to change first
  (clients #591). The same holds on iOS and macOS, which run this core.
- Trying `blockAdult` (see "Blocking adult content" in the root README) on a
  Windows PC. The Go tests refuse a listed site through a real door, with
  the TUN inbound's sniffing but without the adapter.
- Checking that the client of the pipe is the installed app, and that the
  server of the pipe is the service (pipe-name squatting). The pipe is open
  to every signed-in user, and its `logs` and `diagnostics` hold the core's
  Info lines.
- Trying the IPv4-only start on a PC with IPv6 turned off. The e2e test
  takes the refusal for one, because a hosted runner needs a restart to
  turn IPv6 off.
- The connect argument Android takes and the service does not: `take_slot`
  (`lib/services/vpn_service.dart`, `connect`).
- A backend outbound of hysteria or WireGuard is dialled from its link,
  because the lists hold only the protocols Fortiva serves today.
- The build option that dials a backend helper through `dialerProxy` inside
  the iOS extension (see "iOS will dial the helper through `dialerProxy`"
  above).
- The service does not answer `realPingConfig`, which only the iOS
  binding has, and the desktop app does not send `url` with its checks
  (design PR 18).
- The router's agent (`internal/agent`) sends no door outbounds, own doors
  or session settings yet.
- After a network change, a tunnel with standby doors keeps the
  connections through its doors on the previous network until they time
  out. With one door, the core closes the TCP connections left there
  (`Engine.NetworkChanged`), and their apps connect again on the new
  network.
- The search after a tunnel that carries nothing makes its calls to our API
  (a new list of doors, the allowance) inside the dead tunnel, as on iOS.
  Its door checks and control fetch go around it ("Checks around the
  tunnel"), and the dead tunnel is taken down when the first try opens no
  door, so the calls after that leave on the computer's network.
- The stall watch on a computer has been tried only in the Dart tests and
  the Windows e2e test of the service's part, not on a PC whose door was
  taken away while the app watched it.
- Trying the checks around the tunnel on a Mac with the tunnel up and its
  door gone: `fortiva-core call reach` with the app's control sites, and a
  `realPingDetail` of a door named by a host. Once both get around, set
  `checksAroundTunnel` for macOS in `cmd/fortiva-core/main.go`.
- The names the core dials by itself during a check (the second host of an
  xhttp door's downloads) are looked up through the tunnel ("Checks around
  the tunnel").
- Each lookup is a UDP session of its own, held for the core's idle time
  after its answer. The iOS core ends one soon after its last answer
  (`ios/core/patches/xray-tun-lookup-flows.patch`). Windows still holds
  it, which costs memory but does not end the tunnel there. Android asks
  the core's resolver instead.
- Trying "Shutdown, sleep and sign-out" (above) on a Windows PC: after Shut
  down with Fast Startup and a start, the app must show the tunnel closed;
  after sleep, still up. A hosted runner cannot shut down or sleep.
- Trying the tray icon on a Windows PC: close the window with a tunnel
  up, see the icon in colour, open the window from the icon and from a
  second start, Disconnect from the menu, and Quit with a tunnel up (the
  tunnel must be down after it). Then on Windows 11, whose taskbar hides
  new icons under its arrow at first. No hosted runner shows a taskbar.
- The service files no end itself, so an end waits for the app's next
  launch, as on Android. Since the tray icon this matters only for an app
  that ended with the tunnel up.
- While the window is closed, the app checks a tunnel that carries
  nothing and posts a notice when it is dead (root README, "Closing the
  window puts the app in the tray"), with the stall watch, which runs only
  while the service says `checksAroundTunnel`. When the app is not
  running at all, the service checks no tunnel and shows no notice: the
  service runs in session 0, where no notice reaches the person. On
  Android the Keeper does both (`lib/services/keeper.dart`, `_check`).
- Trying the heartbeats while the app is not running on a Windows PC
  (above): connect, end the app in Task Manager, wait 12 minutes, then
  look at the device in the dashboard. The Go and Dart tests cover them.
- Ending a tap when the adapter cannot be made. Android ends a tap at the
  second dial that cannot make the VPN interface, shows its own message,
  and marks no door failed for it (`interfaceFailuresEndTap` in
  `lib/core/state/connect_flow.dart`). The service reports such a failure
  as `adapter`, but `DesktopTunnel.statusLine` leaves out the reason of a
  failure, so the app dials every other door, the shared links and the
  backup network, marks each door failed, and tries again after a wait.
  Android's rule cannot be copied as it is, because most PCs with an
  adapter refusal connected on a later try (see "When Windows refuses the
  adapter"). It needs PC numbers on which refusals come back on every try,
  and the reason passed to the app.
- The backup network (Psiphon). Android connects through it when our doors
  and the shared links all fail (`_backupOnThisDevice` in
  `lib/core/state/connect_flow.dart`). The Windows app never does: that
  check holds only on Android, the service has no `connectPsiphon` call
  (`DesktopTunnel` answers it with `MissingPluginException`), and the
  backend tells only Android about Psiphon (its `psiphon.on_platform`).
  Building it takes Psiphon's `psi` package in this module, as
  `android/core` has it (its README, "Psiphon"), a `connectPsiphon` call
  on the pipe that starts Psiphon and sends the tunnel through Psiphon's
  local SOCKS port, as Android's `PsiphonSession.kt` does, Windows added to
  `_backupOnThisDevice` and to `on_platform`, and a try on a PC. Psiphon's
  library is GPL-3.0, which the Windows build may ship, because the build
  is GPL-3.0 too (`LICENSING.md`).
- Messages from the team as notifications. Android phones show them as
  notifications, also while the app is closed: a background job checks for
  them (`NoticeJobService`), and Settings shows whether they can arrive
  (`lib/widgets/notices_switch.dart`). The Windows app shows them only
  inside itself, and only while it runs. Building it takes a Windows
  notification from the app, and a check while the app is closed. That
  check would run in the service next to its heartbeats (above), which
  today post only to the events call.
- A kill switch. While the tunnel is down, after a drop and while the
  service restarts, the PC's traffic goes out over its own network. The
  filters above are in a dynamic WFP session, so Windows removes them with
  the tunnel. Android points people to its own Always-on VPN with "Block
  connections without VPN" (`lib/widgets/kill_switch_row.dart`). Building
  it takes filters of the service's own that outlive the tunnel and refuse
  every connection outside the adapter, except the service's (its doors),
  the app's (so it can still reach us and connect again), the local
  network and DHCP. They hold from connect until the person presses
  Disconnect, and go at once on that press. The app needs a Settings row
  for it, behind the backend flag Android's row has
  (`FeatureFlags.enableKillSwitch`).
