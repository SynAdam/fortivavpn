# macOS client

Fortiva for macOS 13 (Ventura) and newer, on Apple silicon and Intel Macs.
It is the Windows client's design on a Mac: the same Flutter app, and the
same tunnel core running as a system service. It is published since
2.4.2 (2026-11-17): fortivavpn.com/macos and the release pages on GitHub
serve a notarized disk image.

| | |
|---|---|
| App | `lib/`, as every platform has it; `flutter build macos` |
| Tunnel | `fortiva-core` from [`windows/core`](../windows/core/README.md), one universal binary |
| Capture | Xray's own `tun` inbound on a `utun` interface, IPv4 only |
| Privileges | a launchd daemon, run as root, added by the app with `SMAppService` |
| App link | `/var/run/fortiva-tunnel.sock`, root:staff 0660, the Windows pipe's protocol |
| Distribution | a Developer ID app on a disk image, from the website, not the Mac App Store |

## How it fits together

- **The app** is `Fortiva VPN.app`, built from `lib/` like Android and
  Windows. It has no tunnel code of its own:
  [`lib/services/desktop_tunnel.dart`](../lib/services/desktop_tunnel.dart)
  answers the calls the mobile platforms answer over
  `fortiva/tunnel` by asking the core over its socket, as it
  does on Windows over the pipe.
- **The core** is in the app, at `Contents/MacOS/fortiva-core`, with the
  routing data in `Contents/Resources`. `windows/core/build.sh macos` builds
  it for both processors, from the same pinned Xray-core and
  `android/core/patches` as Android and Windows.
- **The daemon.** `Contents/Library/LaunchDaemons/com.vpn.fortivavpn.tunnel.plist`
  tells launchd to run `fortiva-core service` as root and to start it again
  if it ends. The app adds it when it opens, and again before a connect or
  a door check finds it missing
  ([`Runner/TunnelDaemon.swift`](Runner/TunnelDaemon.swift),
  [`lib/services/mac_daemon.dart`](../lib/services/mac_daemon.dart)).
  macOS answers "not found" for a daemon that was never added, and the app
  adds it then too. macOS asks the person to allow it, and the app opens
  System Settings at General, Login Items & Extensions, where they do. That
  happens once.
- **Updates.** A new copy of the app brings a new core, but launchd would
  keep the old one running until the Mac restarts. The daemon looks at its
  own file every 10 seconds; once it has been replaced and no tunnel is up,
  the daemon ends and launchd starts the new core
  ([`cmd/fortiva-core/replaced_darwin.go`](../windows/core/cmd/fortiva-core/replaced_darwin.go)).
  A tunnel that is up is not taken down for an update.
- **The app updates itself.** It downloads the disk image of a newer
  version, checks the app on it (our Apple team, Developer ID, this bundle
  id, Gatekeeper, the version), swaps it in next to itself and opens it
  ([`lib/services/desktop_update.dart`](../lib/services/desktop_update.dart);
  root README, "Automatic updates on Windows and macOS"). That needs the
  app's folder to be writable by the person; otherwise the update dialog
  links the website, as before.
- **Signing.** [`embed_tunnel.sh`](embed_tunnel.sh), a build phase of the
  Runner target, puts the core, its data and the property list in the app
  and signs the core with the app's identity. launchd refuses a daemon whose
  team is not the app's.

## What the Mac does around the tunnel

Xray's `tun` inbound makes the `utun` interface (the first free one from
`utun10`), gives it 10.102.111.2 with 10.102.111.1 at the far end
(`config.MacAdapter`), and routes both IPv4 halves to it. The rest is the core's
([`internal/engine/host_darwin.go`](../windows/core/internal/engine/host_darwin.go),
[`bind_darwin.go`](../windows/core/internal/engine/bind_darwin.go)):

- **The core's own connections** are bound to the interface of the Mac's
  default route with a gateway (Wi-Fi, Ethernet, an iPhone over USB) with
  `IP_BOUND_IF`, so they do not loop into the tunnel. A tunnel's interface
  is never picked: with another VPN running, the doors still go out over
  the physical network.
- **A scoped default route for that interface.** A bound socket only finds
  the routes scoped to its interface, and macOS keeps a scoped default
  route for every network but the primary one. With Wi-Fi as the only
  network, `en0` has none, and every door failed with "network is
  unreachable" once the tunnel's routes were in. While it binds, the core
  adds `route add -ifscope en0 default <gateway>` when the interface has
  no scoped default, and removes it on disconnect or when the network
  moves. A scoped default that macOS made itself is left alone.
- **The resolvers.** Every network service with a device is pointed at the
  tunnel's resolvers (1.1.1.1, or what the DNS screen chose), which the
  first routing rule sends through the tunnel. Otherwise macOS would ask the
  router's or the ISP's, which are on the local network, never reach the
  tunnel's routes, and answer filtered names with the filter's addresses.
- **Door checks and the app's control fetch** go around the tunnel while it
  is up. Their sockets are bound as the core's are, and their names are
  looked up on the resolvers DHCP and the router gave the primary network
  service, which the resolver change above leaves alone
  ([windows/core README](../windows/core/README.md), "Checks around the
  tunnel").
- **IPv6 is refused** with reject routes for both halves while the tunnel is
  up, as on the router, so a site with IPv6 falls back to IPv4 at once and
  no IPv6 goes around the tunnel. Routing IPv6 into the tunnel instead, as
  Windows does, made the core answer every IPv6 connection with an HTTP
  403 on the router, where a device that preferred IPv6 lost every HTTPS
  site.
- **A kill leaves nothing behind.** What the core changes is written to
  `/Library/Application Support/Fortiva VPN/tunnel-state.json` before it
  changes it. launchd starts a killed core again, and it puts the resolvers
  and routes back first. The `utun` interface and its routes go with the
  process. The scoped default route above stays after a kill. It points
  where the Mac's own default route does, and it goes when the Mac leaves
  that network or restarts.

## Building and trying it

On a Mac with Xcode, Flutter and Go:

```bash
windows/core/build.sh macos      # the core; embed_tunnel.sh builds it when missing
flutter build macos --debug      # build/macos/Build/Products/Debug/Fortiva VPN.app
```

Since Flutter 3.47 the plugins reach Xcode as Swift packages, not as
CocoaPods: the Xcode project links one package that Flutter writes,
`Flutter/ephemeral/Packages/FlutterGeneratedPluginSwiftPackage`, and the
plugins' code is in the app's own executable, no longer in a framework
each under `Contents/Frameworks`. Flutter leaves the Podfile in place,
because it is not the stock one (it sets macOS 13.0), and `Podfile.lock`
now lists only `FlutterMacOS`.

The Xcode project signs with the team's Apple Development certificate
Open the app, tap connect, allow Fortiva in System
Settings when macOS asks, and connect again. To drive the core by hand
instead:

```bash
sudo dist/macos/fortiva-core run         # from windows/core, captures like the daemon
dist/macos/fortiva-core call hello       # the daemon's socket, or the run's
dist/macos/fortiva-core call connect '{"link":"vless://..."}'
dist/macos/fortiva-core call watch '{"after":1}'
netstat -rn -f inet | grep utun          # 0/1 and 128/1 on utun10
scutil --dns | grep nameserver           # 1.1.1.1 while the tunnel is up
curl -4 https://ifconfig.me              # the server's address, not the Mac's
dist/macos/fortiva-core call disconnect
```

Without `sudo` the core only dials through its doors and captures nothing,
on `/tmp/fortiva-tunnel.sock`.

### Tried on a Mac, 2026-11-17

The app, connected and disconnected from its own button on a MacBook on
Wi-Fi, with the daemon allowed in System Settings:

- **Connected:** `0/1` and `128/1` on `utun10`, a scoped default route for
  `en0`, the IPv6 reject routes, and 1.1.1.1 as the resolver, which goes
  through `utun10`. The public address was the server's. Google and
  YouTube opened, and no door failed with "network is unreachable".
  Asked for IPv6 only, the Mac sent the request over IPv4 through the
  tunnel; the server's IPv6 address came back, not the Mac's.
- **Disconnected:** `utun10`, its routes, the scoped default route, the
  reject routes and the state file were all gone, the router's resolver
  was back, and the public address was the Mac's own.

Not tried yet: `sudo pkill fortiva-core` while connected, moving between
Wi-Fi and Ethernet, a DNS leak test site, and a network with native IPv6
(the Wi-Fi above had none).

### Tried on a Mac, 2026-12-14

2.6.0, the first release built with the plugins as Swift packages, from
the disk image the website serves, copied over 2.5.0 in Applications on a
MacBook:

- The app opened its window, read its saved settings and its key store,
  reached Apple's store service, and registered with the backend as 2.6.0.
  It logged no missing plugin.
- The daemon moved to the new core by itself, seconds after the copy:
  `fortiva-core call hello` answered `2.6.0+87`.

Not tried that day: connecting. Another VPN was up on that Mac.

## Releasing

`macos/build.sh` builds a release: the core, the app, both signed with a
Developer ID certificate and the hardened runtime, on a disk image that
Apple notarizes and the script staples. It needs the team's Developer ID
Application certificate in the keychain and an App Store Connect API key
for `notarytool`:

```bash
MACOS_SIGN_IDENTITY="Developer ID Application" \
ASC_KEY_ID=<key id> ASC_ISSUER_ID=<issuer id> \
  macos/build.sh        # build/macos/FortivaVPN-<version>-macos.dmg and its .sha256
```

pub.dev refuses Iranian addresses. Where it cannot be reached and the
packages are already fetched, add `MACOS_FLUTTER_ARGS=--no-pub`.

A notarized image opens on any Mac without a warning. The person still
allows the daemon once in System Settings.

The image's window shows how to install: the app on the left, the
Applications folder on the right, and a background with an arrow and
"Drag Fortiva VPN to Applications" (English only, as the release page is).
[`disk_image.sh`](disk_image.sh) makes it and asks Finder to lay out the
window, so the first build on a Mac asks to let the terminal control
Finder (System Settings, Privacy & Security, Automation), and a disk named
"Fortiva VPN" must not be open while it runs. The background is
`dmg/background.png` and its `@2x` copy, drawn by
[`dmg_background.py`](dmg_background.py) (needs Pillow) in the app's
colours; change it and `disk_image.sh` together, since the icons' places
are in both. To look at the window without a release build:

```bash
DMG_VOLUME="Fortiva Try" macos/disk_image.sh "/Applications/Fortiva VPN.app" /tmp/try.dmg
open /tmp/try.dmg
```

No workflow can sign it, so the Mac that built it puts it on the release:
once the release of the tag is published on the public repository, put the
disk image (with or without its .sha256) alone in a folder and run

```bash
python3 tool/public_sync.py vX.Y.Z --macos <folder>          # checks only
python3 tool/public_sync.py vX.Y.Z --macos <folder> --push   # attaches it
```

It attaches the image and its .sha256 to the release, as the Windows
workflow does with the installer. The bot then puts it on the website,
where fortivavpn.com/macos serves the newest one, and the backend's
`macos` block in `/app/config` offers it to the app, which downloads and
installs it itself.

## The menu bar item

Closing the window keeps the app running in the menu bar, as the tray
icon does on Windows (root README, "Closing the window puts the app in
the tray"; `macos/Runner/MainFlutterWindow.swift`,
`lib/core/state/desktop_tray.dart`). The tunnel, the app's heartbeats, its
stall watch and the session's end go on.

- The item is a shield, filled while a tunnel carries and an outline
  otherwise, drawn as a template so macOS colours it for the menu bar.
- Its menu says what the home screen says, then Open, Disconnect (Stop
  during a search) and Quit.
- Quit, Cmd-Q and the Dock's Quit take the tunnel down and send the
  session's end, then the app quits, after 12 seconds at most. A log
  out, a restart and a shut down quit at once, as before, and the daemon
  keeps that tunnel.
- The first close says once, in a notification, that the app runs on.
  While the window is closed, a tunnel the stall watch finds dead gets a
  notification, "Connected, but no data is getting through", and the app
  looks for another door at once. macOS asks the person once whether the
  app may post notifications (`UNUserNotificationCenter`). The stall
  watch runs on a Mac only once the daemon says `checksAroundTunnel`
  ("Not done yet").
- While a tunnel is up or a search runs, the app holds off App Nap, so
  its timers keep their pace with no window showing.

## Heartbeats while the app is not running

When the app ends with the tunnel up, at a crash or a Force Quit, the
tunnel stays up in the daemon. The daemon then sends the app's
heartbeats, one every 5 minutes once the app has not read the counters
for 7, while "Share connection diagnostics" is on, as the Windows service
does
([windows/core README](../windows/core/README.md#heartbeats-while-the-app-is-closed)).
It also keeps each tunnel's end for the app to file at its next launch
([windows/core README](../windows/core/README.md#tunnels-that-end-while-the-app-is-closed)).

## Not done yet

- **Moving a tunnel off a shared link that stood in for the device's own
  servers** once they arrive (`ConnectFlow.moveOffStandIn`, root README,
  "Which server"). The app does not run the move on a Mac, because its
  door checks while the tunnel is up can go through the tunnel
  (`DoorSweep.measuresRealNetwork` is false on the desktop). The core is
  the Windows one, so it takes what Windows takes
  ([windows/core README](../windows/core/README.md), "Not done yet"), and
  a try on a Mac.
- **A creator's price on the website.** With a creator's code, Android
  sells the creator's price on Google Play. On a Mac, "Buy on the
  website" opens the website's Premium page as before, with nothing that
  names this computer, because the backend has no call yet that gives the
  app its link token, and the website does not sell the creator's price
  yet (clients #729). Windows and the browser extension wait for the
  same.
- **Dropping a core crash report as Android does**: removed when Share
  connection diagnostics is turned off or on, and never sent from another
  app version or after 7 days. The daemon's core is the Windows one
  ([windows/core README](../windows/core/README.md), "Not done yet").
- **Saying what came back when a start failed.** A start whose doors do not
  answer the core's own check is a `connect_failed` without `verify_bytes`
  and `verify_door`, as on Windows
  ([windows/core README](../windows/core/README.md), "Not done yet").
- **Trying the automatic update on a Mac**: the swap of an app in
  Applications by a release that has it, from one that has it too.
- **Trying the switch that blocks adult content on a Mac.** The Go tests
  refuse a listed site through a real door, without the utun interface (see
  "Blocking adult content" in the root README).
- **A build in every release.** The disk image is built and attached by
  hand from a Mac (above); `tool/release.sh` does not do it yet.
- **Translating the two macOS messages** (allow the daemon in System
  Settings; the daemon is not running), which are in English, as the
  Windows service's are.
- **Proving the IPv6 refusal on a Mac with native IPv6.** The reject routes
  are tested against a stand-in for the system's tools, not yet on a Mac
  whose network has IPv6.
- **Checking that the socket's client is the app** and the server the
  daemon. Any program of a signed-in user can reach the socket, as any can
  reach the Windows pipe; the core builds every configuration itself for
  that reason.
- **Trying the menu bar item on a Mac**: close the window with a tunnel
  up, open it from the item and from the Dock, Disconnect from the menu,
  Cmd-Q with a tunnel up (the tunnel must be down after it), and allow
  the notifications when macOS asks.
- **Ending a session and checking a tunnel while the app is not
  running.** The daemon files no end itself, so an end waits for the
  app's next launch, as on Android. With the window closed the app runs
  on and watches the tunnel itself (above, "The menu bar item"), but once
  the app has ended, the daemon checks no tunnel and shows no notice: it
  runs as root outside the person's session, where no notification
  reaches them.
- **Trying the heartbeats and the kept ends on a Mac** (above, "Heartbeats
  while the app is not running"). The Go and Dart tests cover them.
- **Checks around a tunnel that carries nothing, tried on a Mac.** The core
  looks names up and connects around its tunnel for the app's door checks
  and `reach`, as on Windows, but it has only been tried on a Mac with no
  tunnel up. Until it is tried with the tunnel up and its door gone, the
  daemon does not tell the app it can
  ([windows/core README](../windows/core/README.md), "Not done yet"). The
  app is ready for it: once the daemon says `checksAroundTunnel` in
  `hello`, its stall watch runs and a dead door no longer reads as
  "offline", as on Windows ("Checks around the tunnel" there). Until then a
  tunnel that carries nothing shows Connected on a Mac until the person
  disconnects.
- **Ending a tap when the utun interface cannot be made**, as Android ends
  a tap at the second dial that cannot make the VPN interface. The daemon
  reports such a failure as `adapter`, as the Windows service does, and
  the app does not read it yet
  ([windows/core README](../windows/core/README.md), "Not done yet").
- **The backup network (Psiphon).** Android connects through it when our
  doors and the shared links all fail (`_backupOnThisDevice` in
  `lib/core/state/connect_flow.dart`). The Mac app never does: that check
  holds only on Android, the daemon has no `connectPsiphon` call
  (`DesktopTunnel` answers it with `MissingPluginException`), and the
  backend tells only Android about Psiphon (its `psiphon.on_platform`).
  The core is the Windows one, so it takes what Windows takes
  ([windows/core README](../windows/core/README.md), "Not done yet"), and
  a try on a Mac. Psiphon's library is GPL-3.0, which the Mac app may
  ship, because the app is GPL-3.0 too (`LICENSING.md`).
- **Messages from the team as notifications.** Android phones show them as
  notifications, also while the app is closed: a background job checks for
  them (`NoticeJobService`), and Settings shows whether they can arrive
  (`lib/widgets/notices_switch.dart`). The Mac app shows them only inside
  itself, and only while it runs, which since the menu bar item goes on
  with the window closed. The app can post a notification now (it does
  for the menu bar item's notices, through `UNUserNotificationCenter`),
  so it takes a check for messages while the window is closed, and one
  while the app is not running, which would run in the daemon next to
  its heartbeats.
- **A kill switch.** While the tunnel is down, after a drop and while
  launchd starts a killed core again, the Mac's traffic goes out over its
  own network, because the routes and resolvers go back to the Mac's own.
  Android points people to its own Always-on VPN with "Block connections
  without VPN" (`lib/widgets/kill_switch_row.dart`). It takes a `pf` anchor
  of the daemon's own that passes only the utun interface, the core's
  connections to its doors and the local network, from connect until the
  person presses Disconnect, and a Settings row behind the backend flag
  Android's row has (`FeatureFlags.enableKillSwitch`). `pf` cannot tell the
  app from the person's other programs, so the app's own calls to us while
  the tunnel is down would go through the daemon.
- **Reach checks while the tunnel looks stalled.** They run inside the
  tunnel on a Mac, as on Windows, because the app's own requests go through
  it, so a dead door reads as "offline". They need a socket call that runs
  them on the physical network, bound to its interface as the core's own
  connections are. The daemon does not answer `reach` yet
  ([windows/core README](../windows/core/README.md), "Not done yet").

## What macOS cannot do that phones do

- The app cannot keep its own traffic out of the tunnel, as Android's
  per-app VPN does: its requests go through the tunnel while it is up, as
  on Windows.
- The app cannot ask for Google Play's rating card. The card is part of
  Google Play on Android, and the Mac app is installed from the website,
  not from Google Play. So it never asks and sends no rating asks.
- The app cannot read a store purchase. Google Play hands a purchase only
  to the copy of the app it installed on an Android device, and the App
  Store only to a copy it installed, which the file from the website is
  not. So Premium bought in a store does not show here, and a Premium key
  under "Enter a code" is what works.
