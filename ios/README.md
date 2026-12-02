# iOS client

Fortiva for iPhone and iPad, iOS 15 and newer. It is the same Flutter app as
Android (`lib/`), with a packet tunnel extension (`tunnel-ext`) in place of
Android's VPN service. How to build and sign it is in the root
README, under "iOS setup" and "Publishing to the App Store".

| | |
|---|---|
| App | `lib/`, as every platform has it; `ios/Runner` answers the tunnel channel |
| Tunnel | `ios/tunnel-ext`, a `NEPacketTunnelProvider` |
| Core | `LibXray.xcframework`, built by [`ios/core`](core/README.md) |
| Privacy manifests | `Runner/PrivacyInfo.xcprivacy` and `tunnel-ext/PrivacyInfo.xcprivacy`, each in its target's resources. The app's declares what the app collects, as the privacy policy says |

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
- **The tunnel's protocols.** The extension builds every server as VLESS, so
  trojan and Shadowsocks doors do not start, and it drops some transport
  settings (xhttp, kcp, the gRPC authority). It sets IPv4 routes only.
- **Standby doors and failover in the core**, the backend's door outbounds,
  the TLS ClientHello split and Iran-domestic traffic sent direct. The
  routing data for the last, built without GPL data, is in
  [`core/geo/`](core/geo/README.md); the extension bundles it when it moves
  to FortivaCore.
- **The backup network (Psiphon)** after a tap finds no open door.
- **Blocking adult content.** The switch is not shown on iOS, because the
  tunnel cannot block yet ([`core/README.md`](core/README.md)).
- **A tunnel that outlives the app.** After the app is reopened it reads
  disconnected while the VPN runs.
- **Noticing a dead tunnel** while connected, and the keeper heartbeat while
  the app is closed.
- **Always-on and a kill switch**: On Demand rules and `includeAllNetworks`.
- **Door memory per Wi-Fi network**, session bytes and speed readings.
- **An invite code entered at install.** iOS has no install referrer; a
  pasted code or an invite link would take its place.
- **The rating card** (`SKStoreReviewController`).
- **Message checks and notifications while the app is closed.**
- **A Control Center control and a home screen widget**, in place of
  Android's quick settings tile and widget.

## What iOS cannot do that Android does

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
