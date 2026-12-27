# Fortiva for routers (OpenWrt)

Fortiva on an OpenWrt router. Every device behind the router, phones,
laptops, TVs and game consoles included, connects through Fortiva without
an app of its own. A page under Services in LuCI turns it on and off, shows
the allowance, chooses the location, takes a Premium code, offers the
website's Premium page, and links support and the privacy policy.

## What a router needs

| | |
|---|---|
| Firmware | OpenWrt 23.05 or newer. Tested on 24.10 (`test/e2e.sh`) and on 25.12 in a virtual machine against Fortiva's servers. |
| Processor | 64-bit Arm (`aarch64_*`), 32-bit Arm v7 (`arm_cortex-a7`, `-a9`, `-a15`), MIPS little-endian (`mipsel_*`, such as MT7621), MIPS big-endian (`mips_*`, such as ath79), or x86-64 |
| Memory | 256 MB |
| Storage | 16 MB free. With more than about 35 MB free the program is kept on flash; with less it stays packed there and is unpacked into memory at every start. An upgrade counts the room of the program it replaces as free. |
| Packages | `kmod-tun` and `ca-bundle`; `install.sh` installs them |

## Installing

On the router, as root:

```sh
wget -O /tmp/install.sh https://raw.githubusercontent.com/SynAdam/fortivavpn/main/router/install.sh
sh /tmp/install.sh
```

It picks the build for the router's processor, checks memory and storage,
says "By continuing you agree to the Terms: https://fortivavpn.com/terms",
installs `kmod-tun` and `ca-bundle` when they are missing, downloads the
build from the newest release on https://github.com/SynAdam/fortivavpn/releases
that has router files, checks it against `fortiva-router-SHA256SUMS`, and
starts Fortiva. Running it again upgrades and keeps the settings.

A router that cannot reach GitHub can take the files from a computer:
download `fortiva-router-install.sh` and `fortiva-router-<target>.tar.gz`
from the release, copy both to the router, and run
`sh fortiva-router-install.sh fortiva-router-<target>.tar.gz`. The targets
are `arm64`, `armv7`, `mipsle`, `mips` and `amd64`; `install.sh` says which
one the router needs when it is given the wrong one.

`router/build.sh` also makes an `.ipk` for each OpenWrt architecture, for
`opkg install` after `opkg update`. The releases carry only the builds above.

The router is a device of its own with the backend, with its own allowance.
A Premium key works on it as on a phone: enter it on the LuCI page or run
`fortiva redeem <code>`.

## Using it

LuCI: Services, Fortiva VPN. Or on the command line:

```sh
fortiva status          # what it is doing, as JSON
fortiva disconnect      # off; the network uses its own connection
fortiva connect         # on again
fortiva location        # the locations, as JSON, and the one chosen
fortiva location ID     # choose one by its number in that list
fortiva location auto   # no choice: the first one that works
fortiva redeem CODE     # a Premium key or a gift code; a creator's code shows its terms
fortiva redeem CODE --yes   # apply a creator's code after reading its terms
fortiva gift            # take the gift of the event the backend offers
fortiva uninstall       # take Fortiva off the router
```

The LuCI page shows the location in use, and a list to choose another one
when there are at least two. The choice is the router's, for every device
behind it, and it survives a restart.

While the allowance is used up, a red notice above the status table says
so in the app's words: "Daily limit reached" and when it resets ("Resets
in 9h", or in minutes under an hour). When the backend named no reset
time, it says "Your allowance resets automatically. Check back soon." in
place of the time. It shows while the router is turned off too, from the
last saved answer, but not once that answer's reset time has passed:
turned off, the router asks the backend nothing, so the answer is then
yesterday's, and the page shows the plain turned-off state. The notice
offers no Premium, because the app's spent data card offers none: the app
offers Premium on its own Premium card, and on this page the Premium part
below does that. The "Data resets" row keeps the date and time. The
allowance counts as used up when the backend blocked it or nothing of a
limited allowance is left (`Quota.OutOfData`). When the backend sends no
door while data is left, `fortiva status` says `no_doors`, not
`out_of_data`, and the page says "Not connected. Trying again shortly."

During an event, the backend's answer can carry the event's gift, and
the page then shows the app's gift card above the status table: the
event's picture, "A gift for you", what the gift adds each day and until
when, "Get your gift", and a close button. The words are the app's English
ones (`eventGift*` in `lib/l10n/app_en.arb`), or the team's for the event
when they came in English, because the page is English only and the
router asks for them in English (`"lang": "en"`, with `"event_gifts":
true`, on every call for the doors). The amount is the backend's, written
as the app writes an allowance ("3 GB"), and the end is the day and the
time on the computer's clock. The six pictures (`gift`, `tree`, `snow`,
`fireworks`, `flowers`, `lantern`) are drawn as SVG from shapes in
`status.js`, the same as the browser extension's
(`browser/src/gift_art.js`); a name the page does not know is drawn as
the gift. The card has no link.

The button runs `fortiva gift`, which takes the gift of the event in the
router's last answer (`POST /devices/{id}/event-gift/claim`) and prints
`{"ok": true, "until": "..."}`, also with `"already": true` when the
router took it before, or `{"error": "<reason>"}`. Then the program
fetches the doors again, so the allowance holds the gift. While the router
is turned off, it asks the backend nothing, so the allowance shows the
gift after the next `fortiva connect`. While the call
runs, the button spins and does nothing more. Taken: the card turns into
the line "Gift added: 3 GB of extra data a day until <date>", and the
status table gets a Gift row, "Includes a 3 GB daily gift", from the
backend's `event_gift_bytes`. Once the event ends, the Gift row goes,
also before the next answer. Then the program asks for the doors again,
once, after a random wait of 0 to 5 minutes, as the app does, so the
limit and the data left drop the gift and the routers that took it do
not all call at once (`watchGiftEnd`). For `ended` and `no_gift` the card goes,
and the program leaves the gift out of `fortiva status` until it starts
again. For `not_eligible` and `off` the card goes until an answer to a
later call for the doors names the event again, for example once gifts
are back on. An answer to a later call that names a gift taken as not
taken has the backend's word, and the card comes back. Any other error,
such as no answer, keeps the card and says "The gift was not added. Try
again."
Close hides the card for that event in this browser (`localStorage`, the
newest 20 events), and leaves the line "Your gift is waiting" with "Get
it", which takes the gift. `fortiva status` has the gift in `gift_event`,
with the backend's keys, while its event lasts. The router sends no
report that the card was seen (see "Not done yet").

A router that has Premium gets Premium days in place of data. The router
says on every call for the doors that it shows that card too
(`"event_gifts_premium": true`), and the backend then sends the gift with
`premium_days` above 0 and `bytes_per_day` 0. A gift with neither is not
shown. The card says "Get 7 days of Premium, added after your current
Premium ends.", and the last moment to take it. In the team's words, the
number with its unit fills `{days}`. The claim names this gift
(`"gift": "premium_days"`), because the backend gives the gift the card
showed or refuses. `fortiva gift` then also prints `premium_days` and,
when the router did not have the gift before, `premium_until`, the day
Premium ends with the days in it. The status has that end at once, and the
program asks the backend about Premium again. Taken, the card turns into
"Gift added: 7 days of Premium." with "Your Premium now runs until <date>."
under it, from `premium_until` in the status. The gift adds nothing to the
allowance.

Its Premium part takes a key. While the backend sells Premium and takes
keys, it also shows "Buy on the website", a link to
https://fortivavpn.com/premium, which sells a key, with the app's line
"Pay on our website to get a Premium key, then enter it here.", as the
Windows and Mac apps do. A router with Premium that ends on a date shows
"Unlimited data until <date>" in its Data row, the app's words. A Help part
links https://fortivavpn.com/support and the privacy policy,
https://fortivavpn.com/privacy. `fortiva status` says the same in
`buy_on_website` and `premium_until`. Under the status rows, above the
button that turns it on, the page says "By continuing you agree to the
Terms", the apps' words on their first run, with "Terms" linking
https://fortivavpn.com/terms.

On or off survives a restart. Settings are in `/etc/config/fortiva`:
`enabled` (start with the router), `dns_through_tunnel` and `dns` (where
the network's lookups go while the tunnel is up), `block_adult` (off by
default: known adult sites do not open on the network while Fortiva is
connected; see "Blocking adult content" in the root README), and `wan` (the
internet device, when the default route's is not the right one). With
`block_adult` on and `dns` left at 1.1.1.1, lookups go to 1.1.1.3, which
answers no adult name. `direct_country` (empty, off, by default) is the
app's setting "a country's sites without the VPN" (see the root README):
a country's two-letter code, such as `tr` or `ae`, sends that country's
sites and addresses out through the WAN, not through the tunnel. It takes
every country the apps offer, and the LuCI page lists them all by their
English names; the program logs and ignores a code that is no country. A test points the
router at another backend by writing its URL to `/etc/fortiva/api`, a file
only root can write; the settings page and its ACL cannot reach it.

## Removing it

`fortiva uninstall`, or `sh install.sh --remove`, stops the service, gives
the network's lookups back to the WAN, removes the firewall zone and every
forwarding to or from it, and deletes every file the install put on the
router (listed in `/usr/share/fortiva/FILES`). `/etc/fortiva` stays: it
holds the router's id, so a later install is the same router with its
Premium. `fortiva uninstall --purge` deletes it too. `opkg remove fortiva`
does the same for an `.ipk` install, through the package's `prerm`.

## How it works

One program, `fortiva`, built from `windows/core` (`cmd/fortiva-router`).
It holds two parts.

- **The tunnel** is the Windows build's engine: the same patched Xray-core,
  the same configuration and the same door group with standby doors. Xray's
  TUN inbound makes the `fortiva0` interface and adds the two half routes
  (`0.0.0.0/1` and `128.0.0.0/1`) to the main table.
  Traffic the router forwards from its LAN uses the main table, so every
  device reaches the tunnel without a rule of its own. The program's own
  connections are bound to the WAN device (`SO_BINDTODEVICE`,
  `internal/engine/bind_linux.go`), so the doors do not go into the tunnel
  they carry. While a tunnel is up and the WAN has no default route, they
  are refused instead. The binder hears of route changes from the kernel
  (netlink), and reads the table every 5 seconds besides.

  The tunnel carries IPv4 alone. While it is starting or up, the
  binder adds a `prohibit` route for each half of the IPv6 space
  (`internal/engine/ipv6_linux.go`), and takes them away when it stops.
  The router's own programs then see IPv6 as unreachable and use IPv4, a
  device behind the router gets "administratively prohibited" at once and
  falls back to IPv4, and no IPv6 goes around the tunnel. Routing IPv6 into
  the tunnel, as on Windows, broke HTTPS for every device that had IPv6
  from its ISP: the core answered each IPv6 connection with an HTTP 403
  (found on OpenWrt 25.12 on 2026-11-13).
- **The agent** (`internal/agent`) does what the app does on a phone. It
  registers the router as platform `router`, fetches its own doors from
  `/configs/dedicated` around the tunnel, checks four at a time and connects
  through the first open one in the backend's order with up to four standby
  doors, sends the app's events and five-minute heartbeats with the bytes
  the doors carried (50 a call; when a call fails, the newest 200 wait for a
  later try, as on a phone, and only an event the backend refuses with a 422
  on its own is dropped; one send makes at most 8 calls, because the agent
  waits for it before it checks the tunnel again, and the rest wait for the
  next send), fetches the doors again every hour, and
  starts over when the tunnel drops or a page stops loading through it three
  minutes in a row. The last doors are saved, so a router that restarts
  while the backend is out of reach still connects. Calls to the backend go
  direct first, then through the API relays, as the app's calls do.

  When a tunnel's doors start and nothing answers through them, the agent
  sends `verify_failed`. While the backend's `failed_bytes` switch is on,
  its `diag` says the bytes that came back through the doors since they
  started (`verify_bytes`) and the door key of the one in use
  (`verify_door`), as the app's does (root README, "How many bytes a failed
  connection brought back"). The bytes are those of all the doors together,
  the door group's probes of the standby doors included, so they are not
  the count of `verify_door` alone. The engine reads both before it closes the
  doors (`verifyEnd` in `internal/engine/engine.go`), and the switch comes
  in the answer that brings the relays (`appConfig` in
  `internal/agent/agent.go`). While it is off, the event has no `diag`.

  The door that last carried a tunnel goes first at the next connect, as
  on a phone. The backend can mark a server `busy` or `drain` on its doors.
  When the door that last worked is on a marked server and the backend's
  order starts on another server it does not mark, the connect checks the
  doors in the backend's order, with that door in its place
  (`leavesBusy` in `internal/agent/doors.go`), as the app does on a tap.
  For `busy` this happens at most once a day, and for `drain` at every
  connect. A marked door is still used when no door before it opens.
  Nothing is left while a location is chosen. The marks are never saved, so
  the saved doors after a restart have none.

  The agent reads its billing state from the backend
  (`GET /devices/{id}/billing`, the call the app's Premium screen makes)
  after it registers, after each fetch of the doors at most once a minute,
  and at once after a Premium code. The call goes like the others, in the
  background, so a connect never waits for it, and one call runs at a time.
  The router keeps three things of the answer, in memory only and never on
  the flash: whether Premium is on sale (`enabled`), whether the backend
  takes keys (`rails.codes`), and when its own Premium ends
  (`premium.until`). The status says `buy_on_website` when the first two
  are true, as the Windows and Mac apps then show "Buy on the website", and
  `premium_until` (RFC 3339) while Premium is on and has an end. Until an
  answer comes, and after a call that fails, it says neither. After each of
  these calls the agent asks which creator's code the router uses
  (`GET /devices/{id}/codes`), and the status names it in `your_code`, with
  its gift while it runs and its discount while it can be bought. The
  backend answers 404 while it has creators' codes off, and the status then
  names none.

  A code goes to the backend as the app's code box sends it (`ApplyCode` in
  `internal/agent/codes.go`). A key, four groups of four, goes to
  `billing/redeem` at once. Any other code is first asked for its terms
  (`GET .../codes/{code}/preview`). When it is a creator's, nothing is
  applied: `fortiva redeem` prints the terms in `preview`, with `confirm`
  when this router can use the code, and the LuCI page shows them in the
  app's words with an Apply button. Only `fortiva redeem CODE --yes`, which
  that button runs, sends it to `POST .../codes/redeem`. A code the backend
  does not know as a creator's, or any code while creators' codes are off,
  goes on to `billing/redeem`.

  Choosing a location (`SetLocation` in `internal/agent/agent.go`) saves the
  server's number with the saved doors. When that server's doors are here,
  the router connects again at once with those doors first, and asks the
  backend for the list once the new tunnel is up, with `picked_server_id`.
  When they are not, it asks the backend first, through the tunnel while one
  is up, and the tunnel in use stays until the answer holds them. The status
  says `pick_asking` during that call. When the doors do not come, it says
  `pick_waits`, the page and the command say "This location is not
  available right now. Try again later." (the app's
  `myServersPlaceUnavailable`), and the choice stays. A choice made while
  the data is used up is no failure: the doors come after the reset.

  When a later answer brings the doors of a location that waited for them,
  the router checks them while the tunnel stays up, and moves only once one
  opens. When the chosen location's doors do not open, the router connects
  through the next ones, or stays where it is, and at its next connects the
  door that worked goes first, until a location is chosen again.

  Every later call names the chosen server, so the answers hold its doors.
  An answer without them, with `pick: "later"` or with no `pick`, does not
  take them away: the doors of the answer before stay in use and on the
  flash. When the server is gone and the answer has another one in the same
  place, the choice moves to that one. Otherwise `pick: "no"` drops the
  choice and its doors.

  The list holds the servers of the answer, without those marked `spare`,
  and then the places the answer only names (`locations`). The location in
  use and the chosen one are always on it. While the data is used up, the
  answer holds no server and the list keeps the places of the last one that
  did. A spare server's doors keep their place in the backend's order for
  connecting and as standby doors, so `spare` changes only what the list
  shows. An answer without these keys works as before.

  The core moves to a standby door by itself when the one in use fails or
  another one is much faster, and that door can be on another server. The
  page and `fortiva status` name the location of the door in use. While a
  location is chosen, every door outside it gets 30 seconds added to its
  score in the core's group (`config.OwnFirstPenalty`). So the core leaves
  the location only when its doors fail, not for a faster door elsewhere. It
  goes back by itself once they work again, at the earliest 10 minutes after
  it left. The person can choose the location again to go back at once.

The program's own lines and the core's warnings and errors go to the
system log (`logread`). The core's line for each connection names the
device's address and the site, so those lines stay out of the system log
unless the program runs with `-debug`. `fortiva call logs` still shows the
last of them, from memory.

The package around it:

- `/etc/init.d/fortiva` runs it under procd with a memory limit of a
  quarter of the router's memory (48 to 160 MB). It gives the program 15
  seconds to stop, so it can take the lookups back and send its last
  events first. procd starts the program again when it crashes.
- `/tmp/fortiva/core-crash-router.txt` holds the trace of a crash of the
  program, in memory, because a trace can take megabytes and the flash is
  small. It stays empty while nothing crashes. When the next start finds
  it not empty, it renames it to `core-crash-router-last.txt`, and the
  first `connected` event of that run says `core_crash: true` in its
  `diag` (`CrashOutput` in `windows/core/internal/engine/crash.go`). The
  connects after a drop do not, so one
  crash is reported once, as the app reports it with the first tunnel
  start after a crash. A restart of the router empties `/tmp`.
- `/usr/share/fortiva/firewall.sh` puts `fortiva0` in a firewall zone of
  its own, and gives every zone that forwards to `wan` a forwarding to it,
  since the tunnel's routes carry every zone's traffic. The install
  (`/etc/uci-defaults/90-fortiva`) and every start of the service run it,
  so a zone added later gets its forwarding at the next start. No
  masquerading: the tunnel ends in the program, which answers for every
  address.
- `/usr/share/fortiva/hook.sh` points dnsmasq at the resolvers the program
  names (`FORTIVA_DNS`: the ones in `dns`, or the one `block_adult` uses)
  while the tunnel is up, so the network's lookups go through it, and back
  to the WAN's when it stops. The program also runs it with `down` when it
  starts, and so does the service before it starts the program, so a crash
  or a kill cannot leave the lookups on a tunnel that is gone.
- `/usr/share/fortiva/geoip.dat` and `geosite.dat` hold only the lists the
  routing rules use (`cmd/geotrim`): 280 KB instead of 27 MB. 129 KB of it
  is the list `block_adult` uses (43 KB in the packed download), and the
  program holds about 1.3 MB more memory while that is on. The rest is
  private addresses and names, and Iran's and Russia's addresses (IPv4
  only, as the router keeps IPv6 out of the tunnel) and site lists, for
  `direct_country`.
- `/usr/share/fortiva/countries.dat.gz` holds every country's IPv4
  addresses, packed: 1.9 MB instead of 5.6 MB. When `direct_country` names
  a country `geoip.dat` lacks, the program unpacks that country's list
  alone into memory, with `geoip.dat`'s lists and a copy of `geosite.dat`,
  in `/tmp/fortiva/geo`, and the core reads the data from there
  (`internal/geopack`). It does this at every start and takes nothing else
  from the file; a country `geoip.dat` holds, or none, removes the folder.
  On a Mac the unpacking takes under 50 ms. The country's list is the only
  memory it costs: about 2,000 to 3,000 ranges for most countries, which
  cost what Iran's do, and 177,000 for the United States, the largest.
  With the United States the program holds about 3 MB more once the core
  has started, but for a moment while the core builds its matcher it takes
  about 50 MB more than with Iran (80 MB in all, on a 64-bit Mac). A router
  has at least 256 MB, so this fits.
- LuCI: `www/luci-static/resources/view/fortiva/status.js`, its menu entry
  and its rpcd ACL. The page reads `fortiva status`, so the page and the
  command line always agree.
- `/etc/fortiva` (the router's id and saved doors) and `/etc/config/fortiva`
  are kept through a firmware upgrade (`lib/upgrade/keep.d/fortiva`), so an
  upgraded router stays the same device, with its Premium.

What the router does not do that the app does: community and shared links,
the backup network, the door tests that run in the background, and the
fallback file (see "Not done yet"). Its doors come from the backend or
from its last saved answer.

## Building

```bash
router/build.sh                 # every target, into router/dist/
router/build.sh arm64 mipsle    # only these
```

It cross-compiles from any computer with Go. For each target it makes
`fortiva-router-<target>.tar.gz` for `install.sh` and an `.ipk` for each
OpenWrt architecture name of that processor family, with
`fortiva-router-SHA256SUMS` (not `SHA256SUMS`, which is the APKs' name on a
release). It
refuses a program not built from the patched core, or without what the
doors need. The API relays are read from `lib/api/built_in.dart` and passed
to the compiler; they are never written to a file. The public copy's
`built_in.dart` holds none, so a router built there reaches the backend
directly and through the relays the backend sends.

## Tests

```bash
(cd windows/core && ./stage.sh && go test -race -timeout 30m ./...)
node --test router/test/status_page.test.mjs
router/build.sh arm64 && router/test/e2e.sh <xray> router/dist/fortiva-router-arm64.tar.gz
router/test/upgrade.sh
```

`-timeout 30m` gives each package 30 minutes instead of go test's default
10. Under `-race` on a busy computer `cmd/geobuild` has taken more than 7
minutes, and `cmd/geotrim` more than 10 before its test unpacked the
countries in parallel.

The Go tests run the agent against real doors in the process and a fake
backend: the door order, the search, the standby doors, the relays' pins,
saved doors when the backend is out of reach, a used-up allowance, no
doors while data is left, pausing, a Premium code, choosing a location,
and the billing state: what the status says for each answer and for a
call that fails, the ask after a Premium code, and a call that hangs while
the router connects. They check that a creator's code is applied only with
`--yes`, that every other code still goes to `billing/redeem`, and what the
status says of the code in use. They also check an event's gift: the call for the
doors asks for it in English, a gift that cannot be one costs no doors,
`fortiva status` shows it while its event lasts, and `fortiva gift` takes
it, fetches the doors again, and says why when it was not added. For
Premium days they check that the claim names them, that the status has the
new end of Premium at once, that the backend is asked about Premium again,
and that the allowance stays as it was.

`node --test router/test/status_page.test.mjs` runs the LuCI page's script
with a stand-in for LuCI, and checks the list of locations: what it shows,
what a choice calls, the text when the location's doors did not come, and a
page opened while they are asked for. It checks the notice of a used-up
allowance: its words, the time to the reset, the notice while turned off,
none once the saved reset time has passed, none for `no_doors`, and that
it offers no Premium. It also checks that "Buy on the website" shows only
with `buy_on_website`, the line with the day Premium ends, the Terms line
under the status rows, and the Terms, support and privacy links, against
the app's English words. For an event's gift it checks the card above the
status with the app's English words and the browser extension's
pictures, the team's words only in English, one claim per press, the
added line, try again after a failure, the card gone after a refusal,
close with the waiting line kept in the browser, the Gift row, and the
ACL entry for `fortiva gift`. For Premium days it checks the card's words,
and the added line with the new end of Premium under it. For a creator's
code it checks each line of the terms against the app's words, that only
the Apply button sends the code with `--yes`, what the page says after it,
and "Your code".
It needs Node and nothing else.

`test/e2e.sh` runs the package on OpenWrt 24.10 in Docker: a fake backend
(`test/fake_api.py`), a door (an Xray binary for the Docker host's
processor, built from `android/core/.src/xray-core` with
`go build ./main`), the router, and a device behind it whose default route
is the router. It installs with `install.sh`, waits for the router to
connect, and checks that the device's page went through the door, that
the lookups went to the tunnel, that a guest zone may forward to it, that
`fortiva status` offers the website when the backend sells keys, that
choosing a location the backend only named fetches its doors and moves the
router there, that a refused one leaves the connection alone, that
turning it off takes the routes and the lookups back, that it reconnects
after a restart, that it sees the WAN's default route go and come back
within a second, that an IPv6 connection from the device is refused at
once while the router's own HTTPS works, that it connects with IPv6
turned off, that the events
reached the backend, and that a kill while connected leaves no lookups on
the tunnel once the door is gone. `/etc/fortiva/api` points the router at
the fake backend before the first start, so it never reaches Fortiva's.
`install.sh` downloads the build from a fake list of releases whose newest
release has no router files, after refusing a download whose checksum does
not match, and says that going on agrees to the Terms before the download.
At the end the test runs `fortiva uninstall` and checks that
nothing of Fortiva is left but `/etc/fortiva`, installs again from the file
and checks that it is the same router, runs `--purge`, and installs and
removes the `.ipk` next to the build, when there is one for the router.
Use the `arm64` build on an Arm Mac and `amd64` on a PC.

`test/upgrade.sh` runs `setup.sh` on OpenWrt in Docker with a small file
system for the program, and checks that an upgrade keeps on flash a
program that only fits because it replaces the old one.

## Publishing

The router files go on a release of the public copy by hand, like the
Windows installer: start the Router workflow there
(`tool/public/overlay/.github/workflows/router.yml`) with the release tag,
once that release is published. It builds every target at the tag and runs
`tool/public_sync.py --router`, which checks each build (its version, its
program, no one's home folder in it) and attaches the five builds,
`fortiva-router-install.sh` and `fortiva-router-SHA256SUMS`. With publish
off it only builds and checks them, and keeps them as the run's artifact
for three days, to try on a router first. A release without router files
changes nothing for routers: `install.sh` takes the newest release that has
them.

## Not done yet

- Dropping a core crash of another version, or one older than 7 days, as
  Android does (root README, "A crash of the tunnel core"). The agent
  reports a crash with the first `connected` event of the next run
  (`crashUntold` in `internal/agent/agent.go`), whatever version crashed
  and however long ago. A restart of the router empties `/tmp`, so the
  age matters only while the router stays up.
- Trying `block_adult` on a router. The Go tests load its rules on the
  trimmed data with the real core, and refuse a listed site through a real
  door. `test/e2e.sh` does not turn it on yet, and nobody has tried it on
  OpenWrt.
- The LuCI page is in English only. It can take all 19 languages through
  LuCI's own translation files. Until then its links open the website's
  English pages, where the apps open the page in their own language.
- Trying `direct_country` on a router. The Go tests start the core with
  every country's lists on the data the router reads for it, unpacked as
  the router unpacks them; `test/e2e.sh` does not set it. The memory the
  United States costs while the core starts (see "How it works") is
  measured on a Mac only.
- Choosing which devices on the network use Fortiva. Today every device
  does.
- A new connection for each call to the backend on a network where a kept
  connection stops answering after a few calls, as the app does. On such a
  network a call from the router can wait 10 seconds before it goes another
  way.
- Sending where the router is, as the app sends its place and the browser
  extension its time zone. The router's registration (`register` in
  `internal/agent/agent.go`) sends none, so the backend has only the
  address the call came from to tell the router's country. The router
  cannot take the time zone from Go, as the desktop core does outside
  Windows and macOS (`cmd/fortiva-core/place_other.go`): `time.Local` has
  an IANA name only when `TZ` names one, and the start script sets no
  `TZ`, so Go reads `/etc/localtime` and calls the zone `Local`, or finds
  none and uses `UTC`. OpenWrt keeps the zone as a POSIX rule in
  `/etc/TZ`, such as `<+0330>-3:30`, which names no country. The IANA name
  is in `system.@system[0].zonename`, which LuCI sets when the person
  picks a zone and which is `UTC` until then. The start script could read
  it, as it reads LuCI's language, and pass it to the program. It is new
  data from the router, so it needs a line in the privacy policy first.
- Sending the checks of its doors, as the app on a phone does. The router
  checks the doors while it searches and keeps the results to itself, so the
  backend orders its servers by what phones on the same network report.
- Sending the trace of each connect (`/devices/{id}/connect-traces`), as
  the app does: the doors it tried, in order, and how the connect ended.
  The app also keeps a copy while a connect runs and, when it was closed
  before the connect ended, sends it at its next start as `abandoned`
  (`ConnectTraces` in `lib/services/connect_trace.dart`). The router would
  send one after a restart in the middle of a connect. Before its first
  config, the app holds the trace of a connect and sends it only if that
  config turns the trace on.
- Reporting that an event's gift card was seen (`event-gift/seen`), for
  the team's count of who saw it, as the apps and the browser extension
  do. They send it only while the person allows their reports, and the
  LuCI page has no such setting.
- Updating itself. A router keeps its version until `install.sh` runs again.
- The program is about 30 MB, because the core's configuration loader
  links in every protocol. Building the configuration without it would
  make it much smaller.
- OpenWrt 25's apk packages. `install.sh` installs there without one.
- The app's support chat, with its notice about the assistant before the
  first question and its contact button. Until then the LuCI page links
  the website's support page.
- Invite codes: entering a friend's code, and the invite rewards, as the
  apps' invite card has them.
- A switch that stops the reports, as the apps' "Share connection
  diagnostics" does. Until then the router always sends its events and
  heartbeats (see "How it works").
- A first-run notice on the LuCI page, as the apps have, that says in
  plain words what the router sends, links the privacy policy and has one
  Continue button. The Terms line is already on the page, under the status
  rows, and `install.sh` prints it (see "Using it" and "Installing").
- The fallback file: the signed list of relays, links and hosts the app
  reads from public hosts when the backend is out of reach
  (`lib/api/bootstrap.dart`). The router needs both versions, as the app
  reads them: version 2 (`index2.txt`, Ed25519 and ML-DSA-65, both needed)
  first and version 1 only where no version 2 is published, and never
  version 1 again after its first version 2 file. Go's standard library
  has both signatures (`crypto/ed25519`, and `crypto/mldsa` from Go 1.27,
  which the cores build with since the move to Xray-core v26.11.9).
- Telling a door that failed from an interface that could not be made. The
  Android app marks no door failed when the VPN interface could not be
  made, and stops dialling at the second such dial. The agent notes the
  door as failed when the engine reports `adapter`, and goes on to the
  next door (`connect` in `internal/agent/agent.go`).
- Holding the Cloudflare doors last among the standby doors on a network
  where one of them carried nothing, as the app does (`cdnLast` in
  `StandbyDoors.pick`, `lib/utils/standby_doors.dart`). The app learns it
  from its throughput sample 30 seconds after a connect: when the sample
  through a Cloudflare door gets no rate, that network's Cloudflare doors
  go last for 24 hours, or until one passes (`PathMemory.cdnWeak`). The
  router takes no throughput sample, and its standby doors are the doors
  after the one it connects through, in the backend's order (`Held` in
  `internal/agent/doors.go`).
- Saying whether the tunnel carried data 30 seconds after a connect. The
  app sends the result of its data test: a heartbeat with `sample` in its
  `diag` when the test brought nothing back, and `sample` on the event that
  ends a session (`_reportSample` and `_sampleFact` in
  `lib/services/vpn_service.dart`). The router has no data test, so it
  sends no `sample`, and no `sample_bytes` (root README, "How many bytes a
  failed connection brought back").
- Hearing of the `failed_bytes` switch while the program runs. The agent
  asks `/api/v1/app/config` once, when it starts, so a switch turned on
  later reaches a router at its program's next start, which can be weeks
  away. The apps ask at each launch, and again when their last answer is
  old. A switch turned off holds at once, because the backend then drops
  the counts.
- Trying IPv6 and Cloudflare doors first after an IPv4 REALITY door's
  tunnel came up and carried nothing, as the app does (`_anotherOwnDoor`
  and `_reality4Last` in `lib/core/state/connect_flow.dart`). The app does
  it in the same tap, and for 4 hours on that network its door checks
  put IPv4 REALITY doors after the other kinds, unless an IPv4 REALITY
  dial verifies there first (`PathMemory.reality4Weak`). After a
  `verify_failed` the agent dials the next door its search found open, in
  the backend's order (`nextOpen` in `internal/agent/agent.go`), and keeps
  no such mark.
- Saying `core_crash` with a failed connect or a drop, as the app does
  with its diagnosis. The router sends failures without a diagnosis, and
  the backend reads any `diag` of a failure into a verdict, so only the
  first `connected` event after a crash says it.
- The core crash's short summary (`core_crash_line` and
  `core_crash_func`), which the apps on Android, iOS, Windows and macOS send beside
  `core_crash` while the backend's `crash_summary` switch is on (root
  README, "A crash of the tunnel core"). From the `connection_data` block
  of `/api/v1/app/config` that holds the switch, the agent reads only
  `failed_bytes` (`appConfig` in `internal/agent/agent.go`), and it sends
  nothing the backend cannot turn off. Its first `connected` event after a
  crash says `core_crash` alone.

## What the router cannot do that phones do

- It cannot ask for Google Play's rating card. The card is part of Google
  Play on Android, and the router program is installed with `install.sh`,
  not from Google Play. So it never asks and sends no rating asks.
- It cannot read a Google Play purchase. Google Play hands a purchase only
  to the copy of the app it installed on an Android device, so Premium
  bought there is on the buyer's Android devices and does not show on a
  router. A Premium key works on it (`fortiva redeem`).
