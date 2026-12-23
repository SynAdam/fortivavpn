# iOS device tests: Connect On Demand and network changes

These tests need a real iPhone or iPad, because a simulator cannot run a
VPN tunnel. They are tests L6, L7, L10, L11 and L12 of the team's device
checklist. Run them
on both devices, with a debug build that Xcode installed on the device
([README.md](README.md), "Build"), so that Xcode can attach to the tunnel
extension. Keep the device connected to the Mac by cable.

`python3 ios/device-kit/kit.py collect --label <test> --last <minutes>`
prints the lines named below, with no private data
([`device-kit/`](device-kit)).

What the app does, so you know what to expect:

- Once a connect made in the app is connected, the app turns on Connect On
  Demand for its VPN configuration, with one rule: connect on any network.
  The app writes `on demand 1 after event 1`.
- When iOS ends the tunnel extension without a stop, iOS starts the tunnel
  again from the stored configuration. The new start writes
  `kept the end of the last start`, and the app still reports the end.
- Every stop the app makes turns Connect On Demand off before the stop:
  Disconnect, the daily allowance, Disconnect on the required update's
  dialog, account deletion, and another VPN in the slot. The app writes
  `on demand 0 after event N`.
- When the person turns the VPN off in Settings, Connect On Demand must end
  up off, so the VPN stays off. iOS only pauses it for that stop, and on
  iOS 27 the pause ends at once: the tunnel going down is a network change
  for iOS, and the next request of any app starts the tunnel again. So the
  extension turns it off before it ends a stop the person made, and writes
  `on demand off after stop 1`. After the app's own stop it finds it off
  already and writes `on demand already off at stop 1`.
- iOS can stop the tunnel for an internal error of its own (`stop 17` in the
  tunnel's lines), and its Connect On Demand does not always start it again.
  Then the app starts it once it runs, also when the tunnel was started
  from Settings, Control Center or Shortcuts: it writes `restart after stop 17`,
  waits 3 seconds for iOS to start it first, turns Connect On Demand on, and
  starts the tunnel. It writes `restart connected`, `restart failed` or
  `restart skipped N`. After a failed restart Connect On Demand is off, and
  the app shows that the tunnel did not start, with Connect.

The switch called Connect On Demand is iOS's own. Find it in Settings > VPN
(on the first page of Settings, or under General > VPN & Device Management >
VPN): tap the (i) next to Fortiva VPN.

## L6. iOS ends the extension, and the tunnel comes back

1. Connect in the app and wait for Connected.
2. Open the (i) screen of Fortiva VPN in Settings. Connect On Demand is on.
3. In Xcode, choose Debug > Attach to Process and pick `tunnel-ext`. Wait
   until the debug bar shows it attached.
4. Choose Product > Stop. Xcode ends the extension without a stop, as iOS
   does when it ends one for its memory. Note the time.
5. Open a page in Safari. Within 30 seconds the VPN icon is back in the
   status bar, Settings shows Connected, and the page loads. The app shows
   Connected again with no tap.
6. On the Mac: `python3 ios/device-kit/kit.py collect --label L6 --last 5`.
   After the time of step 4 the tunnel's lines show `start`,
   `kept the end of the last start` and `connected`, and no `stop N` line.
7. Swipe the app away in the App Switcher. Run steps 3 to 6 again.
8. Open the app. It shows Connected, with no error.

Pass: the tunnel comes back with no tap in both runs, and `collect` shows
`kept the end of the last start` in both.

Record: the seconds from step 4 to the VPN icon, with the app open and with
it swiped away. If the tunnel does not come back, record what Settings shows
and whether Connect On Demand is still on.

## L7. The VPN turned off in Settings stays off

1. Connect in the app and wait for Connected.
2. Open Settings > VPN and turn the Status switch off.
3. Open the (i) screen of Fortiva VPN and note whether Connect On Demand is
   on or off. The extension turns it off at this stop
   (`on demand off after stop 1` in step 6).
4. For 2 minutes, open pages in Safari now and then. The VPN icon does not
   come back, and Settings shows Not Connected.
5. Open the app. It shows Disconnected and no error. On the (i) screen,
   Connect On Demand is off.
6. On the Mac: `python3 ios/device-kit/kit.py collect --label L7 --last 5`.
   The tunnel's lines show `stop 1` and `on demand off after stop 1` for
   step 2.
7. Swipe the app away in the App Switcher, then run steps 1 to 6 again,
   with the app swiped away before step 2.
8. Connect in the app, then tap Disconnect in the app. On the (i) screen,
   Connect On Demand is off, and the VPN stays off for 2 minutes of pages in
   Safari. On the Mac:
   `python3 ios/device-kit/kit.py collect --label L7-app --last 5`. The
   tunnel's lines show `stop 1` and `on demand already off at stop 1`. If
   the app's lines show `on demand save failed`, the extension turned it
   off itself, and the line is `on demand off after stop 1`.
9. Swipe the app away. In Settings > VPN, turn the Status switch on and
   wait for Connected. On the (i) screen, Connect On Demand is on. On the
   Mac: `python3 ios/device-kit/kit.py collect --label L7-start --last 5`.
   The tunnel's lines show `connected`, then
   `on demand on after a start outside the app`.
10. Turn the Status switch off again. The VPN stays off for 2 minutes of
    pages in Safari, as in step 4.

Pass: the VPN stays off in every run, Connect On Demand is off at step 3,
before the app is opened, and it is on at step 9.

Record: what step 3 showed in each run, the number in the `stop N` line of
step 6, and what step 9 showed. If the tunnel came back by itself, the test
fails: record after how many seconds, and whether the app was open.

## L10. A stop iOS makes for an internal error, and the app starts the tunnel again

iOS 18.1 or later names this stop: the tunnel's line `stop 17`. No setting
or tool makes iOS do it, so steps 1 and 2 check that no other stop comes
back by itself, steps 3 and 4 give iOS the chance, and step 5 is what to
check when it happens.

1. Connect in the app and wait for Connected. On the (i) screen of Fortiva
   VPN, Connect On Demand is on.
2. Turn the VPN off in Settings. It stays off, and once the app is opened,
   Connect On Demand is off. Connect in the app again, then tap Disconnect
   in the app. It stays off too. `collect` shows no `restart` line.
3. Run this 10 times: connect in the app, start a video in Brave or Safari,
   swipe Fortiva away in the App Switcher, open it again about 5 minutes
   after the connect, and let the video play 2 more minutes.
4. Then leave a video playing for 60 minutes with the screen on.
5. After each step, on the Mac:
   `python3 ios/device-kit/kit.py collect --label L10 --last <minutes>`.
   Look for `stop 17` in the tunnel's lines. After one, open the app. Within
   10 seconds `collect` shows `restart after stop 17`, then a new `start`
   from the tunnel within 6 seconds of it, then `restart connected`. The app
   shows Connected with no tap. Within 10 minutes of the stop, take a
   sysdiagnose (press both volume buttons and the side button for a
   second) and keep it for the team.

Pass: no stop of step 2 comes back by itself, and every `stop 17` is
followed by `restart connected` once the app is open.

Record: the number of `stop 17` lines, the time of each, the `restart`
lines after each, and whether the app was open when it came.

## L11. Another app's VPN is up at a tap

1. Connect in Fortiva once and tap Disconnect, so the phone has a
   configuration of ours.
2. Connect another VPN app, such as V2Box, and wait for its Connected.
3. Open Fortiva and tap Connect. Within about 3 seconds, before the app
   checks any server, the other app's VPN goes off: Settings > VPN shows
   Fortiva VPN chosen. Then the app searches and connects. No alert shows.
4. On the Mac: `python3 ios/device-kit/kit.py collect --label L11 --last 5`.
   The app's lines show, in this order: `other vpn: yes; scoped interfaces`
   with its counts, `on demand 0 after event 108`, `slot taken for a tap`,
   then `other vpn: no` or a smaller tun count, then the tunnel's `start`.
5. Tap Disconnect, make sure no other VPN is up, and tap Connect. The app
   connects as before, and `collect --label L11-none --last 3` shows no
   `slot taken for a tap`. Its `other vpn` lines say `no`.
6. Connect the other VPN app again while Fortiva is connected. Fortiva
   shows Disconnected and no error. Open Fortiva and wait 2 minutes without
   a tap: the other app's VPN stays up.

Pass: at step 3 the other app's VPN is off before the first server check,
and the app connects; step 5 takes nothing; step 6 leaves the other VPN up.

Record: the counts in each `other vpn` line of steps 4 and 5, the seconds
from the tap to `slot taken for a tap`, and whether the other app showed an
alert or turned its VPN on again.

## L12. The same network is not a network change

iOS posts a new path for small changes while the phone stays on the same
network. The tunnel then reads the network again and measures its servers
again only when the path names another network, or comes back after a loss
of the network. On 2026-12-06 an iPhone 16 Pro on an IPv6-only 5G network
wrote `network changed` 35 to 82 times in 10 minutes, once for every path
iOS posted (clients issue #608).

The tunnel writes `network changed N` for a path that did that work.
`collect` names what changed after the number: `first` (no path at the
start), `status`, `interfaces`, `addresses` (the phone's own addresses
changed; the addresses are never written anywhere), `ipv4`, `ipv6`, `dns`, `expensive`,
`constrained`, and `back` after a loss of the network. It writes
`network unchanged N times` for the paths it only counted, at most once a
minute, so the paths of the last minute may not be written yet. Both lines
are only in the phone's own log, which `collect` reads. The lines the
diagnostics send say only `network changed: <type>`.

Run it on a mobile network that has no IPv4: on such a network the
tunnel's lines show `ipv6-only network` after `start`.

1. Turn Wi-Fi off, so the phone is on mobile data.
2. Connect in the app and wait for Connected. Note the time.
3. For 10 minutes, keep the screen on and open a page in Safari every 2
   minutes or so. Do not touch Wi-Fi, Airplane Mode or the VPN.
4. On the Mac:
   `python3 ios/device-kit/kit.py collect --label L12 --last 11`.
   Its "Tunnel lines" show `ipv6-only network` after `start`. If they do
   not, the network has IPv4: write that down and run the test on another
   network. Its "Network lines" line gives how many paths changed the
   network, how often each word came, and how many paths were only
   counted.
5. Turn Wi-Fi on and wait for it to join, then turn it off again. After
   each, a page loads within seconds.
6. Turn Airplane Mode on for 10 seconds, then off. A page loads within
   seconds of the signal coming back.
7. On the Mac:
   `python3 ios/device-kit/kit.py collect --label L12-moves --last 5`.
   The tunnel's lines show a `network changed` line with `interfaces`
   for each Wi-Fi switch, and one with `back` after Airplane Mode.

Pass: pages load at every step, `collect` shows no `stop` line, every
`network changed` line of the new build has words after its number, and
steps 5 and 6 each give their `network changed` line.

Record: from step 4, the number of `network changed` lines with the count
of each word, and the number of paths only counted, with the number of
`network unchanged` lines. From steps 5 and 6, the words of each
`network changed` line and the seconds to a working page. If step 4 shows
more than 10 `network changed` lines, the word that came most often is the
part of the path iOS keeps changing on that network: tell the team.
