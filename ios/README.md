# iOS client

Fortiva for iPhone and iPad, iOS 15 and newer. It is the same Flutter app as
Android (`lib/`), with a packet tunnel extension (`tunnel-ext`) in place of
Android's VPN service. How to sign it is in the root README,
under "iOS setup" and "Publishing to the App Store".

| | |
|---|---|
| App | `lib/`, as every platform has it. `Runner/TunnelChannel.swift` answers the tunnel channel, `Runner/TunnelManager.swift` holds the VPN configuration and the status stream, `Runner/NetworkFacts.swift` reads the phone's network |
| Tunnel | `tunnel-ext/PacketTunnelProvider.swift`, a `NEPacketTunnelProvider` |
| Shared | `Shared/`, compiled into both: the connect payload, the extension's record, the bridge to the core, the phone's own network path |
| Core | `FortivaCore.framework`, the shared Go core of [`windows/core`](../windows/core), built from source by [`core/`](core/README.md). Embedded once in the app; the extension links the same copy |
| Routing data | [`core/geo/`](core/geo/README.md), built from permissively licensed sources only, copied into the extension |
| Privacy manifests | `Runner/PrivacyInfo.xcprivacy` and `tunnel-ext/PrivacyInfo.xcprivacy`, each in its target's resources, and FortivaCore's own. The app's declares what the app collects, as the privacy policy says |

The app uses the UIScene life cycle: `Runner/Info.plist` has a
`UIApplicationSceneManifest` with one window scene, Flutter's
`FlutterSceneDelegate` and `Main.storyboard`. Without it, an app built with
the iOS 27 SDK does not launch on iOS 27. The scene makes the Flutter view
and its engine after `didFinishLaunching`, so `Runner/AppDelegate.swift`
registers the plugins and the tunnel's two channels in
`didInitializeImplicitFlutterEngine`. The status stream starts in
`didFinishLaunching` and keeps its last line until Dart listens.

## Build

You need Xcode 27.1 or later with the iPhone and simulator SDKs, Flutter,
CocoaPods and Go. Any Go works: `windows/core/go.mod` pins the toolchain,
and Go fetches it. Nothing is in Git LFS.

```bash
bash ios/build.sh --no-codesign          # a release build, not signed
bash ios/build.sh --simulator --debug    # a debug build for the simulator
```

Xcode builds FortivaCore itself. The "FortivaCore" build phase of both
targets runs `ios/core/xcode.sh link`, which runs `ios/core/build.sh` (Go
tests, the C interface check, both slices, every binary check) when
`ios/core/dist` is missing or its inputs changed, and copies the slice for
the platform into the build products. The "Embed FortivaCore" phase of the
app copies the framework into the app, signs it when the build signs, and
runs `ios/core/check_geo.sh` on the whole app. So a plain
`flutter build ios` or a build in Xcode works on a clean clone too. The
first build takes a few minutes longer.

`ios/build.sh` builds a release in a clean clone of the commit under
`/Users/Shared/fortiva-ios-<commit>`, never in a folder under a person's
home, because the build records the folder it ran in. For the same reason
it keeps the pub cache in `/Users/Shared/fortiva-ios-pub-cache` and Xcode's
intermediates in the clone's `build/ios/obj`. It then runs
`ios/scan_build.sh` on the app, which refuses the names listed in
`tool/ios_scan_names.txt` (left out of the public copy), GPL code (sing,
Psiphon, the GPL routing data) and a home folder path.

### The licence hold

A release build checks the licence grant of the shared core.
[`LICENSING.md`](../LICENSING.md), section "The shared code", must put each
`windows/core` package FortivaCore is built from under the iOS terms, as
it has since 2026-12-02. When it does not, `ios/build.sh` refuses a release
build, and the FortivaCore build phase (`ios/core/xcode.sh`) refuses an
archive and a Release or Profile build for a device. Each says why. Debug
and simulator builds are allowed. `ios/core/licence_hold.sh` makes the
check. `ios/core/build.sh` stops when the packages it lists are not exactly
the ones of `windows/core` the binding is built from, so a new package
needs the grant too.

While the check fails, a device build that is not an archive goes on when
the build gets `FORTIVA_DEVICE_TEST_BUILD=1`, for a test on a phone of the
team's own. In Xcode, quit Xcode and open the workspace
with `open -a Xcode --env FORTIVA_DEVICE_TEST_BUILD=1 ios/Runner.xcworkspace`.
From a terminal, put it before `flutter run --release`. Never ship or upload
such a build.

## Tests

```bash
xcodebuild test -workspace ios/Runner.xcworkspace -scheme Runner \
  -destination 'platform=iOS Simulator,name=<a simulator of yours>'
```

`RunnerTests` holds the XCTests of design section 3.3: the connect payload
and the core request built from it, the interface's routes and resolvers,
the status lines and failure words, the error codes, the record in the app
group, the NAT64 prefix reading, the network key, the channel's threading,
the door checks while connected, the memory readings, the download
sample's shape, and FortivaCore's simulator slice on the app's door check
and the extension's start up to the utun. The Go tests of the core run in
`ios/core/build.sh`. A simulator cannot run a packet tunnel. iOS there
refuses to read or save a VPN configuration, so a connect with a readable
link answers `EXCEPTION` with `[NEVPNErrorDomain] code=5`, the status stays
`disconnected`, and the app shows its error bar.

## How the tunnel runs

- **Connect.** The app checks that FortivaCore can read the link, stores
  the whole connect map in the VPN configuration as one versioned JSON
  object, and starts the extension. A start the app did not make (the
  Settings switch, a start by iOS) rebuilds the same tunnel from it.
- **The extension's start.** `FortivaInit` (process "extension", memory
  limit 30 MiB, GC 10 %), `setNat64` from the phone's own path, `prepare`
  with the doors, `setTunnelNetworkSettings`, then `FortivaAttachTun` with
  the utun descriptor. Each step that fails writes its words to
  `state.json` first, and the app sends `failed:<step>:<reason>`. A stop
  that comes during the start ends it before its next step, and the app
  reports the stop's reason, not a failure.
- **IPv6-only networks.** `setNat64` gives the core the network's NAT64
  prefix, read from the address iOS makes for 192.0.0.170 (RFC 7050). When
  a reading finds none, the core keeps the last prefix read, or gets the
  well-known `64:ff9b::/96` (RFC 6052) when none was read, so doors with an
  IPv4 address stay reachable. The extension then reads once more after 3
  seconds.
- **Routes and DNS.** All IPv4 and all IPv6 enter the tunnel, the local
  networks too. The core sends `geoip:private` and Iran's addresses direct,
  and refuses IPv6 with a reset, so nothing leaves over IPv6 outside the
  tunnel. Every lookup goes to the tunnel's resolvers through the doors.
  The core reads a resolver only as an IPv4 address without a leading zero
  in any part. The DNS screen takes no other, and the app and the
  extension leave out any other that an older build saved
  (`lib/utils/core_resolvers.dart`, `TunnelPayload.isCoreResolver`).
- **Doors.** The core holds the chosen door and up to four standby doors
  as one group, with the backend's door outbounds, our own doors behind a
  community link, the move back to them, and the session readings. A
  change of network calls `networkChanged`, and the group measures every
  door again. The Dart side sends iOS what it sends Android and the
  desktop: the standby doors and shared spares, our own doors behind a
  community link, and the app's TLS hello split on a vless TLS link
  (`fragment`), which the core applies inside the door's own stream. One
  check names the platforms that get these:
  [`lib/core/tunnel_core.dart`](../lib/core/tunnel_core.dart).
- **Blocking adult content.** The switch in Settings is shown on iOS. The
  core refuses connections to the sites on `geosite:category-porn`, a list
  in the iOS routing data ([`core/geo/README.md`](core/geo/README.md)), and
  asks 1.1.1.3 when the person set no resolver. `setBlockAdult` changes the connect map stored in
  the VPN configuration, so a start from the Settings app reads the
  choice.
- **Status.** The app watches our configuration from launch and turns
  iOS's status into Android's words. After a relaunch it reads the real
  state, and a tunnel iOS ended with no stop record reads
  `disconnected:killed`.
- **Logging.** Swift logs fixed words only, the core keeps its lines in a
  ring in memory, and the app group holds only `state.json` with words and
  numbers. There is no Xray access log and no local port.
- **Memory.** The extension reads its `phys_footprint` every 10 seconds and
  keeps the peak in `state.json` and its log lines. Diagnostics carry both.

## The first release is free only

Decided on 2026-12-01. The first iOS release sells nothing and takes no
code for Premium. Users get the free daily allowance the backend sets, as
on every platform, and a device that already has Premium keeps it.

One place in the app says what the App Store allows:
[`lib/core/store_rules.dart`](../lib/core/store_rules.dart).

- `StoreRules.sellsPremium` is false on iOS. It hides the Premium screen,
  the Premium pill on home, "Enter a code", every offer of Premium, the
  reminder before Premium ends, the support chat's suggested question
  "How do I get Premium?", and the Premium days invites add: the line on
  the home invite card, the rows under How it works on the invite screen
  and the question about them in the invite questions.
- `StoreRules.namesAndroid` is false on iOS. Text that names Google Play,
  Android or an Android setting has an iOS sentence or is left out: the
  diagnostics text in Settings, the permission sentence on the error bar,
  the Google Play note in the invite tree screens and the hint on a
  required update.

The strings for paying with crypto and Telegram Stars were removed from
every language on 2026-12-01. No screen used them, but they were compiled
into every app.

## Not done yet

- **A phone has not run the new tunnel.** Everything above is tested on the
  simulator and on the Mac. The device tests of design section 3.4 (clients
  issue #497) come first: every door shape, IPv6, DNS, `.ir` direct, the
  memory pass mark of 40 MiB, network changes, relaunch, the Settings
  switch, refusing the VPN alert, another VPN in the slot, failover, and
  Console.app showing no link or address. Apple's own validation of the
  framework has not run, because it sends the build to Apple.
- **The app on iOS 15 to 26.4, and Split View.** The app and the extension
  declare iOS 15.0. Since the move to the UIScene life cycle the app has
  been launched only on the iOS 26.5 and 27.2 simulators, on an iPhone and
  an iPad. Launch it on the oldest iOS runtimes Xcode offers, and on a
  phone, before the deployment target is called tested. Split View and
  windowed apps on the iPad have not been tried.
- **Premium (in-app purchase).** App Store guideline 3.1.1 asks an app to
  sell what it unlocks inside the app through in-app purchase. Guideline
  3.1.3(b) lets it take a code bought elsewhere only when it also sells the
  same thing through in-app purchase. So the iOS app shows no way to buy
  Premium and no box for a code until it sells through in-app purchase,
  which comes in the next release. It needs StoreKit in the app and an App
  Store rail in the backend.
- **Premium days from invites.** The backend still adds Premium days to
  an iOS device when a friend it invited qualifies, as on every platform.
  The iOS app does not mention them. Whether an iOS device should earn them
  before the app sells Premium is not decided.
- **Support chat answers about Premium: check on a real iPhone.** Since
  2026-12-02 the assistant that answers the chat knows the device is an
  iPhone or iPad. Asked about Premium, it is to say that Premium is not in
  the iOS app yet and explain the free daily data, and never name Google
  Play, a price, a Premium key or the box for a code. No answer from it
  has been read on an iPhone yet. Before the first App Store submission,
  ask "How do I get Premium?" in English and in Persian on the test iPhone,
  and check that each answer says that and is not the reply that it has no
  answer.
- **Help a friend connect.** The QR codes are drawn by Android's encoder
  (the `qrModules` call), which iOS does not answer, and the screen's steps
  promise codes. The Settings row is hidden on iOS
  (`PeerShareScreen.offered`).
- **Get help from a friend, by photo or file.** iOS offers only "Paste what
  they sent". Photographing the codes and opening a file a friend sent are
  Android only (`PeerPick.supported`).
- **An invite code entered at install.** iOS has no install referrer; a
  pasted code or an invite link would take its place.
- **Connecting again by itself when the connection stops working.** Part
  of it still works differently from Android (design PR 13), and it has
  not run on a phone yet (clients issue #497).
- **Door checks with Android's arguments.** The core's `realPing` and
  `realPingDetail` take the link only. The splitter, the timeout and the
  door's outbound that Dart sends are not used yet, on iOS or the desktop.
  The timed check (design PR 17) and `realPingConfig` with variant tests
  (design PR 18) are not built.
- **The background check** (design PR 19). Android's keeper checks the
  tunnel while the app is closed. The iOS extension does not check its
  doors by itself yet. `sleep` does nothing and `wake` calls
  `networkChanged`.
- **Always-on and a kill switch**: On Demand rules and `includeAllNetworks`.
  An extension iOS ended stays down until the person connects again.
- **Taking the slot from another VPN on a tap.** `takeSlot` answers false
  and `otherVpnCount` nothing, as Dart expects, and the Dart side asks them
  on Android only.
- **The memory on a phone.** The core's memory was measured on a Mac only
  (`core/README.md`). A phone decides whether five doors fit in 50 MiB.
- **The rating card** (`SKStoreReviewController`).
- **Message checks and notifications while the app is closed.**
- **A Control Center control and a home screen widget**, in place of
  Android's quick settings tile and widget.
- **A refused VPN alert is told from a profile that forbids VPN by English
  words.** iOS answers both with the same error,
  `configurationReadWriteFailed`. `TunnelErrors.code` sends
  `PERMISSION_DENIED` when the error's description says "permission
  denied", and `PERMISSION_BLOCKED` otherwise. If iOS translates that
  description, a refusal on a phone in another language arrives as
  `PERMISSION_BLOCKED`, and the app files and explains it as the second
  case. Only a phone shows whether iOS translates it: refuse the alert on a
  phone set to another language (the device tests of clients issue #497)
  and record the description. A rule that reads no words needs that record.

## What iOS cannot do that Android does

- **The backup network (Psiphon).** Psiphon's tunnel library is GPL-3.0 and
  the iOS app may hold no GPL code ([`LICENSING.md`](../LICENSING.md)), so
  iOS answers `connectPsiphon` as not implemented and the backend offers
  the network to Android only.
- **Shadowsocks 2022 links.** Xray-core builds them on sing, which is
  GPL-3.0, so the iOS core is built without them and refuses such a link.
  The app does not list, test or dial one on iOS (`SharedLink.ss2022`).
- **A network key as fine as Android's.** Without the location permission
  iOS gives an app only the network's gateways, so the iOS key is made from
  those alone, and two networks behind the same router address share it.

- **The Private DNS warning and the APN guide.** iOS has no Private DNS
  switch like Android's and gives apps no APN settings screen to open.
- **Open VPN settings.** An app cannot open the VPN page of the Settings
  app. Where Android's error bar offers "Open VPN settings", the iOS bar
  offers "Try again", which asks iOS for the VPN configuration again.
- **The ongoing notification with a Stop button.** iOS shows its own VPN
  icon in the status bar, and the VPN is stopped from the app or from
  Settings, VPN.
- **Split tunneling.** `NEPacketTunnelProvider` gives no supported per-app
  routing on devices that are not managed.
- **Hiding state messengers from the share sheet.** iOS takes no list of
  apps to leave out of it, so the invite share sheet lists every app that is
  installed.
