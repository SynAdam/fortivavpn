# iOS client

Fortiva for iPhone and iPad, iOS 17 and newer. It is the same Flutter app as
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

A release is built with Xcode 27.1 or later, never with whatever Xcode a Mac
happens to have ("The Xcode of a release" below). A debug or simulator
build may use an older one.

```bash
bash ios/build.sh --no-codesign          # a release build, not signed
bash ios/build.sh --simulator --debug    # a debug build for the simulator
bash ios/build.sh --archive              # the App Store archive, not signed
bash ios/build.sh --ipa                  # the App Store archive and IPA, signed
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
Psiphon, the GPL routing data), an address of a site in Iran ("No address
of a site in Iran" below), a home folder path, and a binary that imports
`mach_vm_region` or `proc_regionfilename`, which the iOS SDK does not
declare. After a debug build (`--debug`), it runs `ios/scan_build.sh
--debug`. That scan leaves out the Dart kernel, `kernel_blob.bin`, and does
not look for home folder paths; it runs every other check on the whole app.
A debug build runs its Dart code in the JIT, so its kernel holds the whole
Dart program with the lists a release build drops. It is built in the
checkout, so its debug binaries name that folder. It never goes to the App
Store. Without `--debug`, the scan refuses a `kernel_blob.bin`, because a
release build has none.

### The Xcode of a release

Decided on 2026-12-16. Every release build of the iOS app (a release build,
`--archive` and `--ipa`) is made with Xcode 27.1 or later, so with the iOS 27
SDK. [`xcode_pin.sh`](xcode_pin.sh) holds the lowest Xcode and says why:
one build of 2.5.0 was made with Xcode 26.6 on a Mac that had no other, and
App Store Connect answered that from April 2027 an upload needs the iOS 27
SDK. The builds before it came from the iOS 27.2 SDK.

Three places keep the rule:

- `ios/build.sh` runs `ios/xcode_pin.sh --check` before a release build and
  stops on an older Xcode, or on one it cannot read.
- `ios/signing.py version` reads `DTXcode` in the archive's app and
  extension, which Xcode writes into each bundle it builds, and refuses an
  archive that an older Xcode made, whatever made it.
- `ios/core/inputs.sh` counts the Xcode in use among FortivaCore's inputs,
  so the core is built again when the Xcode changes, and a core built with
  one Xcode is never linked into an app built with another.

The Xcode in use is the one `xcodebuild` runs: `DEVELOPER_DIR` when it is
set, else the one `xcode-select` names. A Mac can keep an older Xcode as its
default and build a release with a second one:

```bash
DEVELOPER_DIR=/Applications/Xcode-27.2.app/Contents/Developer bash ios/build.sh --ipa
```

To raise the lowest Xcode, change `LOWEST` in `ios/xcode_pin.sh`. Lower it
only with the owner's yes.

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

### The App Store archive and IPA

`--archive` and `--ipa` are release builds too. They build in the clean
clone under `/Users/Shared`, keep the pub cache there and Xcode's derived
data in the clone's `build/ios/DerivedData`, and are refused while the
licence hold applies. `ios/scan_build.sh` scans the archive, and with
`--ipa` the IPA too. The version and the build number come from `version:`
in `pubspec.yaml`, which every platform shares, and the script checks that
the app and the extension in the archive have them. Both modes take no other
arguments, so `--build-name` and `--build-number` are refused.

- `--archive` makes `build/ios/archive/Runner.xcarchive`, not signed. It
  needs no certificate, so it is the way to check the build and the scan.
- `--ipa` makes the same archive signed, then exports the IPA for App Store
  Connect into `build/ios/ipa/` with [`ExportOptions.plist`](ExportOptions.plist).

From a checkout under a home folder, both are in the clone, for example
`/Users/Shared/fortiva-ios-<commit>/build/ios/ipa/`. The script prints the
full path at the end.

`--ipa` signs manually, with the Apple Distribution certificate and the two
App Store profiles that `ExportOptions.plist` names. They must already be on
the Mac: the certificate with its private key in a keychain of the search
list, and the profiles installed. The script checks both before it builds
and stops when one is missing. For the archive it sets manual signing in the
Release settings of the app and the extension, in the clone's copy of the
project only (`ios/signing.py manual`), and puts the file back when it ends.
After the export it checks that the app and the extension in the IPA are
signed for the team and carry every entitlement their `.entitlements` file
asks for. `FORTIVA_SIGNING_KEYCHAIN` may name the keychain that holds the
certificate, by its full path. That keychain must be unlocked and in the
search list.

The script runs xcodebuild itself and not `flutter build ipa`, because
Flutter passes `-allowProvisioningUpdates` and
`-allowProvisioningDeviceRegistration` to every build it signs. With them,
Xcode may create certificates, app IDs and profiles and register devices on
the Apple account. `ios/build.sh` passes `-allowProvisioningUpdates` only
with `--allow-provisioning-updates`, which the manual signing does not need,
and never passes the other one.

The script never uploads. The IPA is uploaded by hand, with Transporter.
The archive has a dSYM for every framework except `objective_c.framework`.
That framework comes from the Dart package `objective_c`, whose build makes
no dSYM, so an upload warns that its dSYM is missing. The warning is
expected.

## Tests

```bash
flutter build ios --config-only --debug --simulator
xcodebuild test -workspace ios/Runner.xcworkspace -scheme Runner \
  -destination 'platform=iOS Simulator,name=<a simulator of yours>' \
  -parallel-testing-enabled NO
```

Pass `-parallel-testing-enabled NO`. Without it xcodebuild runs the tests on
up to four clones of the simulator at once, each one a whole booted iPhone. On
2026-12-23 that took about 15 GB of memory on a Mac. Do not pass
`IPHONEOS_DEPLOYMENT_TARGET`: the project targets iOS 17.0 and the app uses
iOS 16 APIs, so a lower value breaks the build.

Flutter 3.47.9 gives the plugins through Swift Package Manager, and the first
command rewrites `ios/Podfile.lock`, `ios/Flutter/AppFrameworkInfo.plist`,
`ios/Runner.xcodeproj/project.pbxproj` and the Runner scheme for it. The
committed project still uses CocoaPods for the plugins, so the tests need that
rewrite. Do not commit those four files with a change of your own: restore
them with `git checkout` when the tests are done.

`RunnerTests` holds the XCTests of design section 3.3: the connect payload
and the core request built from it, the tunnel interface's settings, the
status lines and failure words, the error codes, the record in the app
group, the NAT64 prefix reading, the network key, the channel's threading,
the memory readings and their pace, the drop reports, Connect On Demand's
rule and the ends kept for it, the restart after a stop iOS makes for an
internal error (on TunnelManager itself, with a fake in place of
NetworkExtension), the control fetch, the check while the
app is closed and its record, and FortivaCore's simulator slice on the
app's link check, its control fetch, the check's call and the extension's
start up to the utun. The Go tests of the core run in
`ios/core/build.sh`. A simulator cannot run a packet tunnel. iOS there
refuses to read or save a VPN configuration, so a connect with a
readable link answers `EXCEPTION` with `[NEVPNErrorDomain] code=5`, the
status stays `disconnected`, and the app shows its error bar.

## How the tunnel runs

- **Connect.** The app checks that FortivaCore can read the link, stores
  the whole connect map in the VPN configuration as one versioned JSON
  object, and starts the extension. A start the app did not make (the
  Settings switch, a start by iOS) rebuilds the same tunnel from it.
- **Another app's VPN at a tap.** iOS runs the VPN of the configuration
  chosen in Settings, one at a time, and choosing ours there ends another
  app's VPN that is up: tried on an iPhone with V2Box on 2026-12-17. A tap
  on Connect made while another app's VPN is up chooses ours the same
  way, with Connect On Demand off, before the search (`takeSlot`,
  `TunnelManager.takeSlot`), and waits up to 2.5 seconds for that VPN's
  interface to go. The door checks and the control fetch then see the
  phone's own network, as on Android. A tap with no configuration of ours
  yet leaves it to the dial, which shows the Add VPN Configurations alert
  as before. `otherVpn` says another app's VPN is up only while a VPN
  interface is up and ours is down and not chosen, so a VPN interface
  while ours is chosen is never read as one. `otherVpnCount` answers
  nothing. Device test L11 in [DEVICE-TESTS.md](DEVICE-TESTS.md).
- **Connect On Demand.** Once a connect made in the app is connected, the
  app turns on iOS's Connect On Demand for our configuration, with one
  rule: connect on any network. When iOS ends the extension without a
  stop, for example for its memory, iOS starts the tunnel again from the
  stored connect map, as Android restarts a killed tunnel. Every stop the
  app makes turns it off first, or iOS would start the tunnel again:
  Disconnect, the daily allowance, Disconnect on the required update's
  dialog, account deletion, another VPN in the slot, and the app's own
  stops while it connects. Dart sends the reason with
  `disconnect` (`TunnelStop`), and the app logs its number. The Settings
  switch, Control Center and Shortcuts turn it off at once: the extension
  saves it off at their stop, before the stop ends, because on iOS 27
  iOS's own pause of it ends in under a second (device test L7). A start
  from those places turns it on once it is connected, as the app's connect
  does, and the app takes that as its own wish when it next sees the
  tunnel or iOS's switch (`OnDemand.launchWish`). Another VPN
  configuration and a failed start the app did not make turn it off while
  the app runs or at its next launch. A down with no start since is no
  failed start (`OnDemand.newStart`). Every copy of the configuration
  the app loads posts the tunnel's status, the copy it holds too. Read as
  a failed start, that repeat of a down turned Connect On Demand off, and
  a tunnel iOS ended did not come back. A start whose own record in
  state.json says running with no stop was up, even when the app did not
  see it connect, as while the app was suspended: its end is an end with
  no stop, not a failed start. An older record says nothing of a start
  that ended before the extension wrote one. The rules are
  `OnDemand` in `Runner/TunnelManager.swift` and `OnDemandSwitch` in
  `Shared/OnDemandSwitch.swift`, and [DEVICE-TESTS.md](DEVICE-TESTS.md) has
  their device tests.
- **Account deletion.** Once the backend confirms it, the app stops the
  tunnel if it is up and saves the VPN configuration without the connect
  map (`forgetLink`). The configuration stays, so the next connect does not
  show the Add VPN Configurations alert, and a start from Settings fails
  with `bad_profile` until the next connect.
- **The extension's start.** `FortivaInit` (process "extension", memory
  limit 30 MiB, GC 10 %), `setNat64` from the phone's own path, `prepare`
  with the connect request, `setTunnelNetworkSettings`, then
  `FortivaAttachTun` with the utun descriptor. Each step that fails writes
  its words to `state.json` first, and the app sends
  `failed:<step>:<reason>`. A stop that comes during the start ends it
  before its next step, and the app reports the stop's reason, not a
  failure.
- **IPv6-only networks.** The extension reads the network's NAT64 prefix
  and gives it to the core (`Shared/PathFacts.swift`).
- **Network changes.** iOS posts a new path for small changes while the
  phone stays on the same network. The extension reads the NAT64 prefix
  again and calls the core's `networkChanged` only when a path names
  another network: other interfaces, other addresses on them, or another
  answer for IPv4, IPv6, DNS, expensive or constrained. It also does so
  for the first usable path after a loss of the network, and for the
  first usable path when no usable path came at the start. Any other usable path
  while the tunnel is up is only counted (`network unchanged N times`, at
  most once a minute by the phone's uptime), and reads the NAT64 prefix
  again only while the last reading found none and guessed it. Paths that
  are not usable, and paths while the tunnel is down, do nothing. The
  addresses are compared in memory and never logged or saved (`PathKey`
  and `PathWork` in `Shared/PathFacts.swift`, clients issue #608). The
  extension's lines, which the diagnostics send, say only `network
  changed: <type>`. What changed, and the count of paths only counted,
  go only to the phone's own log (`os_log`), because "addresses" and a
  count of the same network come from the phone's own addresses.
- **DNS settings.** The core reads a resolver only as an IPv4 address
  without a leading zero in any part. The DNS screen takes no other, and
  the app and the extension leave out any other that an older build saved
  (`lib/utils/core_resolvers.dart`, `TunnelPayload.isCoreResolver`).
- **What the core does with a connect** is in its code:
  [`windows/core`](../windows/core), the routing data in
  [`core/geo/`](core/geo/README.md), and the check that names the platforms
  whose core does what Android's does,
  [`lib/core/tunnel_core.dart`](../lib/core/tunnel_core.dart).
- **Blocking adult content.** The switch in Settings is shown on iOS.
  `setBlockAdult` changes the connect map stored in the VPN configuration,
  so a start from the Settings app reads the choice.
- **Status.** The app watches our configuration from launch and turns
  iOS's status into Android's words. After a relaunch it reads the real
  state, and a tunnel iOS ended with no stop record reads
  `disconnected:killed`.
- **Drop reports.** A drop the app sees carries what `state.json` says
  about that tunnel (`tunnelEnd`): iOS's stop code when iOS stopped it, the
  last memory reading and its age, and how long the tunnel ran. A tunnel
  iOS ended with no stop while the app was closed or suspended is filed at
  the next launch (`tunnelEndAtLaunch`), with the same numbers, at the
  time it ended. Each launch gives it again until Dart has queued the row
  (`tunnelEndAtLaunchFiled`), and a copy has the same time, so the backend
  keeps one. A tunnel the person stopped is never filed this way, and
  neither is one that was up when the phone was switched off or restarted:
  its record's last write came before the phone's current boot, which the
  app reads on the phone only. Only numbers and the record's state word
  are sent. The numbers include the trims and the core's TCP counts (see
  Memory). A drop the app saw without a record of the tunnel says why
  instead, as one word under `no_record`: `not_up` (the app's tracker did
  not have the tunnel up), `stopping` (a stop by the person or a restart
  was under way) or `unreadable` (`state.json` could not be read). Dart
  passes only those three words. When Connect On Demand starts the tunnel
  again, the new start keeps the record it replaces in
  `ended-<start id>.json` (the newest ten),
  and the app reports that end first: `disconnected:killed` before the new
  tunnel's lines, or at the next launch, where `tunnelEndAtLaunch` gives
  each kept end in turn, oldest first.
- **Logging.** Swift logs fixed words and numbers only, and the app
  group holds only `state.json` and the kept ends, with words and numbers.
- **Memory.** The extension reads its `phys_footprint` and the Go
  runtime's memory every 10 seconds, and every second once the footprint
  passes 30 MiB, until it falls below 25 MiB or has stayed at or below
  30 MiB for a minute. `state.json` keeps the last reading with its time
  and the peaks: every reading at the fast pace, and otherwise a new peak
  or one reading every 30 seconds. Diagnostics carry the readings.
  Above 42 MiB the extension asks the core to free memory (`trimMemory`,
  `MemoryTrim` in `Shared/TunnelRecord.swift`), at most every 5 seconds,
  or every 10 after a trim that closed nothing: the core closes up to 56
  TCP connections that carried nothing for 10 seconds, the longest idle
  first, and gives back the memory the Go runtime does not use. The
  record counts the trims and the connections they closed (`trims`,
  `trim_closed`). Each memory reading also carries the core's TCP counts:
  the connections open (`tcp_open`), the SYNs dropped at the limit of
  224, retries included (`syn_refused`), and the idle ones the core closed near that
  limit (`limit_closed`). A trim writes a line to diagnostics only when
  it closed a connection, at most one a minute and 10 a start
  (`TrimLines`).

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
- `StoreRules.exportsLinks` is false on iOS (decided 2026-12-05). Your
  servers shows no Copy link, so the app never puts this device's
  connection link on the clipboard. A build made with
  `--dart-define=FORTIVA_TEST_COPY_LINK=true` has it, for the device tests
  (`device-kit/kit.py link`). `ios/build.sh --archive` and `--ipa` take no
  other arguments, so the App Store build never has it. An archive made in
  Xcode is different: `flutter run` and `flutter build` write their defines
  into `ios/Flutter/Generated.xcconfig`, and Xcode builds read that file.
  Before an archive in Xcode, run `flutter build ios --config-only
  --release` without the define in the same checkout.
- `StoreRules.contactsOnTelegram` is false on iOS (decided 2026-12-05).
  While the support chat is off, Contact Us in Settings and the chat's own
  button write an email to admin@fortivavpn.com and show that address,
  instead of opening the Telegram channel, whose posts link Google Play and
  the APK.

The strings for paying with crypto and Telegram Stars were removed from
every language on 2026-12-01. No screen used them, but they were compiled
into every app.

## No address of a site in Iran

Decided on 2026-12-15. Apple follows the U.S. sanctions rules, and under App
Store guideline 5 it takes no app that holds a link to a site in a country
under U.S. embargo. `StoreRules.asksSitesInIran` is false on iOS, so the iOS
app differs from the other platforms in three ways:

- **No home check.** On the other platforms, a phone that reaches no site
  abroad asks sites inside the country, to tell a cut way abroad from no
  internet (`ConnectDiagnostics.homeCheck`). The app's own two sites are in
  Iran, and the app cannot tell where a site the backend sends is. So the
  iOS app asks none, whatever the backend sends. Such a phone is read as
  having no internet, and the tap keeps trying, as it does after a cut.
- **No site under Iran's top-level domains is asked**, whoever names it:
  not as a control site, a mirror or a test address
  (`StatePlatforms.mayAsk`).
- **The lists that name sites, apps and operators in Iran are not in the
  build**: the two home sites, the state platforms' Android packages and
  domains, the operators' spellings and the access point names of the APN
  guide. Nothing on iOS needs them: iOS gives an app no operator name, its
  share sheet takes no list of apps to hide, the rule above covers the
  state platforms' domains under Iran's top-level domains, and the backend
  keeps the others out of every list it sends. Each list is picked with
  `Platform.isIOS`, which a release build for iOS compiles as a constant,
  so the compiler drops the names. `ios/scan_build.sh` refuses a built app
  that holds one, and `test/ios_no_sites_in_iran_test.dart` reads the
  source.

The setting "a country's sites without the VPN" stays on iOS, for every
country. It routes traffic and asks no site. Its routing data
([`core/geo/`](core/geo/README.md)) holds each country's addresses and
v2fly's lists of Iranian and Russian sites, as names to match and never as
links. `ios/scan_build.sh` leaves those two files to `check_geo.sh`, which
checks them by their sums.

## Not done yet

- **Dropping a core crash report as Android does.** On Android a waiting
  crash report is removed when Share connection diagnostics is turned off
  or on, and a report of another app version or older than 7 days is
  never sent (root README, "A crash of the tunnel core"). The extension
  keeps its flag (`lastCrash` in `ios/Shared/TunnelRecord.swift`) until
  the next tunnel start, with no version or age check. So a crash from a
  time the switch was off goes out with the first connect after the
  switch is turned on, if no tunnel started in between. Nothing is sent
  while the switch is off.
- **Saying what came back when a start failed** (root README, "How many
  bytes a failed connection brought back"). The core checks its doors
  before the tunnel is up. When none answers, the app sends
  `connect_failed` without `verify_bytes` and `verify_door`, where Android
  and the router send `verify_failed` with both. The core already has the
  two values, and what is missing is in the
  [windows/core README](../windows/core/README.md), "Not done yet".
- **A phone has not run the new tunnel.** Everything above is tested on the
  simulator and on the Mac. The device tests of clients issue #497 come
  first. The team's checklist is in its research notes, and
  [`device-kit/`](device-kit) collects the results without private data.
  Apple's own validation of the framework has not run, because it sends
  the build to Apple.
- **The app on iOS 17 to 26.4, and Split View.** The app, the extension,
  the pods and FortivaCore declare iOS 17.0. Since the move to the UIScene
  life cycle the app has been launched on the iOS 26.5 and 27.2
  simulators, on an iPhone and an iPad, and on an iOS 17.5 simulator on
  2026-12-03 and 2026-12-04, with no crash. To get the iOS 17.5 runtime
  again: Xcode 27.2's
  `xcodebuild -downloadPlatform iOS -buildVersion 17.5` answers that iOS
  17.5 is not available for download, and Apple's file for that runtime
  needs a developer sign-in. Add it in Xcode's Components settings while
  signed in, or download it from developer.apple.com/download/all and
  install it with `xcrun simctl runtime add`. Split View and windowed apps
  on the iPad have not been tried.
- **Premium (in-app purchase).** App Store guideline 3.1.1 asks an app to
  sell what it unlocks inside the app through in-app purchase. Guideline
  3.1.3(b) lets it take a code bought elsewhere only when it also sells the
  same thing through in-app purchase. So the iOS app shows no way to buy
  Premium and no box for a code until it sells through in-app purchase,
  which comes in the next release. It needs StoreKit in the app and an App
  Store rail in the backend. It also needs the App Store's introductory
  offers on the plan cards, as Android shows Google Play's offers (the
  main README, "Offers"): the first price, how long it lasts and the
  price after it. It also needs the backend's discounts (`discounts` in
  `GET .../billing`, rail `app_store`) as App Store promotional offers for
  current and past subscribers, as Android sells them as Google Play
  offers and plan changes (clients issue #702).
- **A creator's data gift and discount.** The code box takes a creator's
  code on the iPhone too (clients #729), and shows its terms before it
  applies the code. On the iPhone the code only records the creator for
  now: the backend gives the data gift only while its `gift_ios` setting
  is on, and the App Store discount is not built (`discount_appstore`).
  Both wait for App Review's answer under guideline 3.1.1 and for the
  in-app purchase above (#728). The terms say when a code gives nothing
  more on this device. The box shows only while the backend takes
  creators' codes.
- **Premium days from invites.** Since 2026-12-02 the backend holds the
  Premium days an invite earns for an iOS build below its setting
  `IOS_PREMIUM_MIN_APP_VERSION` (backend PR 790). The setting is empty, so
  every iOS build is below it and no iOS device gets these days yet. The
  invite's data bonus is paid as on every platform, and the iOS app does
  not mention the Premium days. The held days are paid once the setting
  names an iOS build that sells Premium through in-app purchase. Before the
  setting is filled, check whether App Review accepts Premium days for
  invites in an app that sells through in-app purchase.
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
- **Connecting again by itself when the connection stops working.** The
  app's requests to the Fortiva service while it looks for another way in
  still work differently from Android (design PR 13), and it has not run on
  a phone yet (clients issue #497).
- **Connections after a network change, with standby servers.** A
  tunnel with standby servers keeps its connections on the previous
  network until they time out. With one server they close, and their apps
  connect again on the new network ([`windows/core`](../windows/core),
  "Not done yet").
- **Server tests as Android runs them.** The app has them (`realPingConfig`
  and the `url` argument of `realPingDetail`, design PR 18), but they are
  switched off for iOS and have not run on a phone yet.
- **Checking the connection while the app is closed**, as Android does.
  Part of it still differs from Android, and it has not run on a phone
  yet (design PR 19, clients issue #497).
- **A kill switch** (`includeAllNetworks`). While the tunnel is down, for
  example from the moment iOS ends the extension until Connect On Demand
  has started it again, the phone's traffic goes outside it.
- **Connect On Demand after iOS ends the extension, on a phone.** Device
  test L6 has not run on one yet. L7, the Settings switch, ran on an
  iPhone on 2026-12-06 (iOS 27.2.1).
- **The memory on a phone.** The core's memory was measured on a Mac only
  (`core/README.md`). A phone decides whether the core fits in the 50 MiB
  iOS gives the extension.
- **The rating card** (`SKStoreReviewController`).
- **Shadowsocks 2022 links.** Until Xray-core v26.9.30 they were built on
  sing, which is GPL-3.0, so the iOS core was built without them. Since
  v26.9.30 they are Xray-core's own code, under the Mozilla Public License
  2.0, so iOS can have them. The iOS core is still built without them and
  refuses such a link, and the app does not list, test or dial one on iOS
  (`SharedLink.ss2022`). Giving them to iOS takes out
  `core/patches/xray-nogpl-ss2022.patch` and the iOS refusals in
  `windows/core/internal/link/ss2022.go` and `lib/utils/shared_link.dart`,
  and needs a Shadowsocks 2022 server tested on a phone.
- **Message checks and notifications while the app is closed.**
- **Searching after the app is closed** (clients #753). iOS suspends an
  app that has no tunnel soon after it leaves the screen, so the search's
  waits stop there, and iOS answers the app's `SearchNotice` with nothing
  (`lib/services/search_notice.dart`). The tunnel extension with Connect
  On Demand might keep a search going instead.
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

- **China mainland.** The App Store offers a VPN app there only from a
  developer that holds a government licence for it (App Store guideline
  5.4), so the iOS app is not offered there.
- **The backup network (Psiphon).** Psiphon's tunnel library is GPL-3.0 and
  the iOS app may hold no GPL code ([`LICENSING.md`](../LICENSING.md)), so
  iOS answers `connectPsiphon` as not implemented.
- **More than 224 TCP connections at once.** iOS ends the tunnel's
  extension when it uses more than 50 MiB, with no stop, and every open
  connection holds memory in the core: on a Mac, about 94 KiB on an
  xhttp-reality door. So the iOS core takes at most 224 TCP connections
  through the tunnel at once, and a new one waits until one ends
  (`ios/core/patches/xray-tun-tcp-memory.patch`). While 200 or more are
  open, the core closes those that carried nothing for 10 seconds, until
  176 are open, and above 42 MiB the extension asks it to close idle ones
  too (see Memory). An app sees such a connection closed and opens a new
  one. Android's core has no such limit.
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
- **The SIM's operator, the cell network's country, the SIM's country and
  roaming.** From iOS 16.4 on, iOS gives apps fixed placeholder values for
  them, so the iOS app does not send them.
