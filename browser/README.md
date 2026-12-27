# Fortiva for browsers

A browser extension for Chrome, Edge, Brave, Opera and Firefox. One button,
the app's shield, connects the browser through Fortiva; the popup shows the
location and the allowance, takes a Premium code, offers the website that
sells one, and offers the app's 19 languages. Only the browser's own
traffic goes through Fortiva. The Windows app covers every app on a PC.

## How it connects

A browser can send its traffic only to a proxy (HTTP, HTTPS or SOCKS). It
cannot run Xray or speak VLESS. So:

1. The extension registers as platform `browser` and asks
   `POST /api/v1/configs/browser` for its proxies. The backend answers with
   one HTTPS proxy per server (`host`, `port`, `label`) and this browser's
   credentials, and the allowance in the same shape `/configs/dedicated`
   sends it.

   The popup asks for them each time it opens, a new install's first open
   included. That is when a new install makes its device id and registers,
   so the popup shows the allowance and the locations before any connect,
   as the app's first screen does (`refreshQuota` in `src/core.js`). Until
   2026-11-16 a new install asked nothing before its first connect, and its
   popup showed neither.
2. Each server runs a small HTTPS proxy (`edge/webproxy` in the backend
   repository). For each request it opens a VLESS connection to the
   server's own Xray, on an inbound that listens only on the server itself,
   as this browser's own client. The password is that client's id. So the
   allowance, Premium and the daily reset work for a browser exactly as for
   a phone, through the same counters.
3. Before a proxy carries a page, the extension checks it on its own: only
   the check (a page on `www.gstatic.com`) goes through that one proxy, and
   every other request goes direct. It checks each proxy this way, puts the
   ones that passed first and the others after them, and only then turns
   on the full rules and says Connected. It checks them in the backend's
   order: the answer says `ordered`, with the servers
   phones on this browser's carrier reach best first and browsers spread
   over the ones that do as well. An answer without `ordered` is started at
   this browser's own place, taken from its device id, so browsers do not
   all start on the same server (`arrange` in `src/core.js`). The calls to
   the backend while it connects go direct, never through proxies it used
   before.

   A proxy the answer marks `spare` is checked only after every other one
   failed, and that check stops at the first spare that passes. The spares
   not checked stay in the full rules, after the proxies that passed. The
   chosen server's own proxy is checked first also when it is spare. A spare
   one of another server in the same place waits with the other spares.

   The popup's location row opens "Choose a location": Automatic and each
   location the backend offers (the proxies' `label`), when there are at
   least two. With one, the row only names it. The list leaves out the
   spare proxies (`shownOf` in `src/core.js`), except the chosen one and the
   one in use, and ends with the places the answer only names (`locations`,
   which have no proxy in it). When every proxy is spare, all of them show.
   A label is read as the app
   reads its own links, `Fortiva {flag} {city}`, and shows as the city and
   the country in the person's language, "Helsinki, Finland" (`placeName`
   in `src/view.js`), with the flag where the system draws flags. Windows
   draws none, so there it shows the country's code. A
   chosen location's proxies go first and the others stay after them, so a
   chosen location that fails still leaves a way through. Choosing one
   while connected connects again with it first. The choice is kept in
   storage (`chosenLocation`, and the server's number in `pickedServerId`),
   and a location no longer offered counts as Automatic.

   Choosing a place that has no proxy yet asks the backend for it, with
   `picked_server_id`: through the proxies in use while connected, direct
   while off. The connection in use stays until that proxy is here. The
   popup shows a spinner during the call, also one opened again meanwhile
   (`pickAsking`). When the proxy does not come, the popup says "This
   location is not available right now. Try again later." with "Try
   again", the choice stays (`pickWaits`), and the browser moves once a
   later answer brings the proxy.

   An answer with `pick: "later"` lacks the chosen server because it cannot
   be had now. Its proxy from the answer before stays, in the list and in the
   rules, so a browser that is on it stays there, and the popup says nothing
   failed. When the chosen server is gone and the answer has another one in
   the same place, the choice moves to that one. Otherwise `pick: "no"` drops
   the choice. An answer with no `pick` at all is one of a backend that does
   not know the key: the proxy goes with it, as in the versions before.
4. While connected, it checks again every two minutes through the full
   rules. When a check fails, or at once when a proxy refuses the
   credentials it was given, it first asks the backend for the proxies,
   direct. After a refusal it does not check through that proxy first:
   in Chrome, a request whose proxy credentials the extension cancelled
   does not end, so the check would wait for its own timeout.
   The edge proxy refuses credentials with a 403, not a 407, since its
   version 3: for a page load, Chrome answers a 407 with its own box asking
   the person for a password, even when the extension cancels the request
   (Chrome 157, tested on 2026-11-12). A 403 fails the request with no auth
   event, so a tunnel through a proxy of ours that fails while connected
   checks the connection at once, at most once in 30 seconds
   (`webRequest.onErrorOccurred`: `net::ERR_TUNNEL_CONNECTION_FAILED` in
   Chrome, `NS_ERROR_PROXY_*` with that proxy in Firefox). The check goes
   through the full rules first, so a site that is down changes nothing. A used-up allowance makes every proxy refuse
   the browser with a 407, and only the backend can tell that apart from a
   broken server, so the popup says the data is used up at once. Then it
   checks each proxy on its own and switches to the ones that pass. The
   popup says Connecting meanwhile.
5. When no proxy passes, it turns the proxies off: at once when the
   backend answered, and after a second failed check when the backend was
   out of reach too. While the proxies are off, the browser uses its normal
   network. The popup says Not connected and why, and the shield's eyes
   turn amber. The extension tries again five minutes later, with each
   proxy on its own first, until the button stops the tries. When the
   backend answered with no proxy because no server takes browsers yet, it
   waits as long as the answer's `refresh_after_s` says (an hour), and never
   less than five minutes. Out of data, it waits for the reset. When a Premium code or a quota fetched since
   brings data back, it connects again at once.

When the backend cannot be reached on a connect (no answer, or a 5xx from
something in front of it) and an earlier answer's proxies are saved, the
extension checks those on its own, connects through the ones that pass,
and asks the backend again through them. They still take this browser's
credentials, because the password is the device's stable id. The proxies
kept for this are those of the last answer that had any (`lastProxies`),
because an answer to a browser out of data has none. Until 2026-12-15 that
empty answer replaced them, and after the reset a browser on a network that
filters the backend's name could not ask it anything: it stayed out of data
until the backend could be reached direct. A browser that has
never had an answer still needs the backend direct; the extension has no
relays.

The rules in effect are kept in storage as the "route" (`src/core.js`):
off, only the check through one proxy, or the full rules. Firefox answers
every request from it, so a background that the browser stopped and
started again takes up the same rules.

The extension calls `devices/register`, `configs/browser`,
`devices/{id}/billing` and `devices/{id}/billing/redeem`. It also makes
the app's code calls (clients #729), whether or not the backend has
creators' codes on: `GET devices/{id}/codes` with every billing call, and
`GET devices/{id}/codes/{code}/preview` from the code sheet for each code
not written as a key. Both answer 404 while the backend has codes off.
`POST devices/{id}/codes/redeem` goes only with a code whose preview
showed a creator's terms. During an event it calls
`devices/{id}/event-gift/claim` and `devices/{id}/event-gift/seen` for
the gift card (below). It calls `devices/{id}/events` only while the
backend turns the session events on (below). It sends no other event,
because the backend's alerts and dashboards read those rows as a phone's.

`GET devices/{id}/billing` is the call the app's Premium screen makes. The
popup makes it after its refresh, at most once a minute, and it never waits
in the queue a connect or a check waits in, nor they behind it (`billing` in
`src/core.js`). A browser with no device id yet makes none. Of the answer
the extension keeps three things in storage (`billing`, `billingOf`):
whether Premium is on sale (`enabled`), whether the backend takes keys
(`rails.codes`), and this browser's Premium (`premium.active` and
`premium.until`). It does not keep the key itself or the plans. A call that
fails leaves no answer, so the popup offers nothing it cannot stand behind.
A key applied in the popup updates the kept Premium from the redeem answer,
with no second call.

## Session events

Every other platform tells the backend when a session starts, that it goes
on, and when it ends. The backend counts time online and Activation from
these rows, so without them a browser's time online is always 0. The
extension sends them too, but only while the backend's answer to
`configs/browser` says `session_events: true`. No backend says so yet, so
they are off (`sessionEvents` in storage, `sessions` in `src/core.js`).

While they are on:

- `connected` when the browser is on, once a proxy carried the check.
- `heartbeat`, with the seconds since then (`duration_seconds`), with the
  first check at least 5 minutes after the beat before. The checks run
  every two minutes, so the beats come 5 to 7 minutes apart, never sooner,
  because the backend counts each beat as the 5 minutes before it online.
- `disconnected`, with the session's length, and why in `diag.reason`.
  When the person turned it off there is no reason, as the app sends none.
  Otherwise the reason is one of the list below, and the extension sends
  no other. `test/core.test.mjs` reads every reason `src/core.js` can send
  and fails until this list has it.
  - `stopped`: no proxy carried the check while on, and none passed its
    own check after that.
  - `out_of_data`: the allowance ran out.
  - `no_servers`: the backend sent no proxy, and the allowance is not
    used up.
  - `other_controls`: another extension took the proxy setting.
  - `unreachable`: a connect made while on got proxies from the backend,
    and none passed its check.
  - `network`: a connect made while on got no answer from the backend and
    had no saved proxy, or got no answer, a 5xx or an answer it could not
    read, and no saved proxy passed its check.
  - `server`: a connect made while on got a 4xx from the backend, or a 5xx
    or an answer it could not read with no saved proxy to ask through.
  - `closed`: the browser was closed. It is sent when the browser starts
    again.
  - `asleep`: not seen for 10 minutes, as when the computer slept.

  A connect runs while on when the person picks another location, and when
  a check starts again a connect or a recovery the browser stopped in the
  middle. `closed` and `asleep` end the session when it was last seen. A
  browser that is on again after them is in a new session.

A check, or a move to another proxy, while on is part of the session.

The rows name no server, door, network or carrier. A beat carries no bytes,
because an extension cannot count what its proxies carry. A session whose
proxies stopped carrying ends as `disconnected` with its reason, not as
`dropped`, because the backend reads a drop as a failure of the server it
names, and these rows name none. Each call says `via_tunnel: true`, also
when it goes direct, so the backend files no carrier and no country from
the address it came from.

The events wait in storage (`eventQueue`, at most 200, the oldest dropped
first) and go 50 to a call after each change and each check. A failed call
keeps them for the next try, whatever the answer, as the app does: none, a
403 from something in front of the backend, a 404 (the browser registers
again at its next fetch of `configs/browser`), a 5xx. The one exception is
422, the backend refusing something in the call. Sending the same call
again could never work, so the rest of that sending goes one event at a
time and only an event refused on its own is dropped. A sending makes at
most 8 calls, as on the router; the events it did not get to wait for the
next one, in their order. When the backend turns the events off, or Firefox
has no leave for technical data, the session and the waiting events are
dropped.

Before the backend turns them on, three things have to change:

- The backend has to read a browser's beat as one without a byte count,
  not as a session that moves nothing.
- The privacy policy (<https://fortivavpn.com/privacy>, the backend's
  `src/locales/`, in every language of the site) has to say that the
  extension sends these events. Its section 1.6 says that the extension
  does not send the connection reports of section 1.2, and the first of
  those is when a person connects and disconnects and how long each
  connection lasts.
- The Chrome Web Store privacy form and the Firefox Add-ons listing have
  to say it too.

Iranian sites, every name under `.ir`, and local and private addresses go
direct. The list is `src/direct-domains.js`, made from the same routing
data the app ships. The app did the same until it got the setting "a
country's sites without the VPN" (see the root README): it now sends local
addresses direct and a country's sites only when the person picks one. The
extension does not get that setting and keeps sending Iranian sites direct.
This was decided, not forced by the browser, so it is not listed under
"Not done yet".

## The popup

The button is the app's shield (`lib/widgets/power_button.dart`), drawn
from the app's own pictures in `assets/hero` (`tool/hero_art.py`), which
`build.mjs` copies into the build. The helmet's eyes show the connection
as in the app: dark while off, a steel light that sweeps from eye to eye
while connecting, green with a halo once a proxy carried the check, amber
while it failed and tries again by itself, red while another extension
holds the proxy setting, and the shield greyed while the allowance is used
up (`faceOf` in `src/view.js`). A connect the person watched land flashes
the eyes and sends a wave of green from the shield. With reduced motion
there is no sweep and no wave.

A click while connecting stops the connect, as a tap does in the app. The
connect sees the stop between its steps, and the check under way ends at
once (`stop` in `src/core.js`), so nothing is turned on after it. Until
2026-11-16 the button was disabled while connecting, and a connect over
several dead proxies could only be waited out. The second click of a
double click is left out.

The popup draws only a state that came from the background (`isSnapshot`
in `src/view.js`). Firefox stops an idle background and starts it again
for the next message, and a message sent while it stops or starts can
fail. Such a message is sent again after 0.25, 0.5 and 1 second
(`answerOf`), except a code, which is sent once. When a click still gets
no answer, the popup asks for the state, and if that gets none either, it
shows what it showed before the click. Until 2026-12-24 a message was
sent once, and the popup drew a failed one as off: it said "Not
connected" while the browser still went through the proxy, and the next
click connected in place of turning off.

While the allowance is used up and nothing is connecting or on, the popup
says so before any click, as the app's home does, also when the extension
is off or was never turned on (`spentOf` in `src/view.js`). Before
2026-12-22, only the allowance card said so until a click had tried to
connect. The shield is
greyed, the headline is the app's status line, "Daily data used up"
(`quotaUsedUp`), in red, with no line under it. The allowance is the app's
spent data card in red: "Daily limit reached" (`quotaLimitReached`), when
it resets ("Resets in 9h", or in minutes under an hour), an empty bar, and
what is left under the bar ("0 B of 1.0 GB left", `quotaLeftOf`). When the
backend named no reset time, the card says "Your allowance resets
automatically. Check back soon." (`myServersBlockedWait`) in place of the
time. The allowance counts as used up by the background's rule
(`outOfData` in `src/core.js`): the backend blocked it, or nothing is left
of a limited allowance. The app looks at the block only. The look does not
change what a click does (`clickConnects`): off and used up, a click
connects, and the backend says whether the allowance came back.

A used-up allowance whose reset time has passed since it was fetched reads
as refilled: the whole allowance left and no reset time, as the app reads
an answer it kept (`shownQuota` in `src/view.js`). Turned off, the
extension asks the backend only from the popup, and when that call fails
the answer kept is from before the reset. One fetched after its reset time
that still says used up is the backend's word, and the popup shows it.

The spent card offers no Premium, because the app's spent data card offers
none. The app offers Premium on its own Premium card, which the popup does
not have yet (see "Not done yet"). Until then the popup offers Premium only
through "Buy on the website" in the code sheet, below.

Under the button are the location row, the allowance, and "Enter a code",
which opens a sheet with the app's code field: letters, digits, dashes and
spaces, up to 32, in capitals, with the digits of other scripts and
full-width letters made plain (`cleanCode`). The language is in the header, as in the app. While the
first answer is on its way, the location and the allowance show
placeholders; when the backend cannot be reached, they are left out.

A code that is not written as a key (four groups of four) is first asked
for its terms (`previewCode` in `src/core.js`), as the app's code box does.
A creator's code shows them in the sheet: the extra data a day and until
when, the discount, the last day to buy with it, the last day to enter the
code, the next change of its terms, and why it cannot be used when it
cannot (`codeTermsLines` in `src/view.js`, in the app's words). Apply then
sends it to `codes/redeem`. A code the backend does not know as a
creator's, or any code while codes are off, goes on to `billing/redeem` as
before. The sheet has no plural messages, so the gift's length is said as
its last day. Under "Enter a code", "Your code" shows the creator's code in
use, as the app's Settings card does (`yourCodeLines`).

Under the code field, the sheet offers "Buy on the website" with the app's
hint under it ("Pay on our website to get a Premium key, then enter it
here."), as the Premium screen of the Windows and Mac apps does since
2026-12-17 (`StoreRules.buysOnWebsite` and `BillingState.buysOnWebsite` in
the app). The website sells a key, which goes in the field above. The
button shows only while the backend's last answer says Premium is on sale
and it takes keys (`buysOnWebsite` in `src/view.js`). It is hidden while
there is no answer, after a call that failed, and when either is false. The
button opens the website's Premium page in a new tab
(`tabs.create`, which needs no permission), in the popup's language. The
site's prefix for each language is the app's table in
`lib/utils/site_links.dart` (ar is `ar-ae`, fr is `fr-fr`, pt is `pt-br`,
zh is `zh-hans`, English at the root), which `tool/strings.mjs` reads at
build time, as it reads the city names. The website's address is written
once in the extension: `SITE_BASE` in `src/view.js`.

With Premium on, the allowance says what the app's Premium card says,
"Unlimited data until {date}", with the date in the popup's language
(`formatDate` in `src/i18n.js`, Persian on the Iranian calendar as in the
app). When the answer names no end, or there is no answer, it says
"Unlimited data".

In Chrome, the note on private windows opens the browser's page for this
extension (`chrome://extensions/?id=...`), where they are allowed. Firefox
lets no extension open `about:addons`, so there the note only says where to
go.

Until the shield is first pressed, a line under it says "By continuing you
agree to the Terms", in the words of the app's first run
(`firstRunDataTerms` and `firstRunDataTermsLink`, read from the app's
`.arb` files). The linked words open the website's Terms in a new tab, in
the popup's language (`/terms` is in the app's `_pagesInEveryLanguage`).
The press is kept in storage (`shieldPressed`), so the line does not come
back, and it is not sent anywhere. As in the app, only new installs see
the line: an update from a version without it counts as pressed
(`installed` in `src/core.js`).

During an event, the backend's answer can carry the event's gift
(`gift_event`), and the popup then shows the app's gift card above the
allowance, as the app's home does under its power button: the event's
picture, its title, what the gift adds each day and until when, one button
that takes the gift, and a close button. The extension asks for the card
with every call for its proxies (`event_gifts`), with the popup's
language (`lang`), so the team's words for the event come in that
language. Firefox names the language only with the person's leave for
technical data, as it names it at registration. The card shows the team's
words only when they are in the popup's language. Without them, or for a
part the team left empty, the card has the app's own words (`eventGift*`,
read from the app's `.arb` files), in the popup's language, so a Firefox
without the leave never shows the event's English words in another
language. Persian, Arabic and Urdu run right to left (`giftWords` in
`src/view.js`). The amount is the backend's
(`bytes_per_day`), written as the app writes an allowance ("3 GB"), and
the end is the date and the time on this computer's clock
(`giftAmount` and `giftEnd`). The six pictures (`gift`, `tree`, `snow`,
`fireworks`, `flowers`, `lantern`) are the app's, drawn as SVG shapes from
`src/gift_art.js`; a name this version does not know is drawn as the gift.
The card has no link. It never moves and never takes the focus by itself;
the keyboard reaches its button and its close button from the shield.

The button takes the gift (`POST /devices/{id}/event-gift/claim`,
`claimGift` in `src/core.js`). While the call runs, the button shows a
spinner and a second click does nothing. Taken, or taken before: the card
turns into a line under the allowance that says the gift was added and
until when, and the allowance is fetched again. Until it comes, the
allowance is the one in the claim's answer. A browser out of data that the
gift brings back connects again, as after a code. The allowance then
names the gift in it apart from the daily allowance ("Includes a 3 GB
daily gift", `giftPart`), from the backend's `event_gift_bytes`, until
the event ends (`quotaShown`). Then the browser asks for the allowance
again, once, after a random wait of 0 to 5 minutes, as the app does, so
the browsers that took the gift do not all call at once (`giftEndAt`): a
tick comes at that time (`wakeAt`, an alarm), and the regular ticks make
the call when the browser dropped that alarm. The call goes through the
proxies while on, and direct otherwise. When the event has ended, the card goes and
stays gone. When this browser cannot have the gift, or gifts are off, the
card goes until an answer names the event again, for example once gifts
are back on. An answer that names a gift taken as not taken has the
backend's word, and the card comes back. Any other failure, such as no
answer, keeps the card and says "The gift was not added. Try again." The
close button hides
the card for that event, and a line under the allowance says "Your gift is
waiting", with "Get it", which takes the gift. When the focused button
goes with its card, the focus goes to the shield, as the remote's does on
the app's TV home. Storage keeps the events taken, closed, ended and
refused, the newest 20 of each. A card whose event has ended is not
shown, also from an answer kept while the backend cannot be reached.

A browser that has Premium gets Premium days in place of data. The
extension says with every call for its proxies that it shows that card too
(`event_gifts_premium`), and the backend then sends the gift with
`premium_days` above 0 and `bytes_per_day` 0. A gift with neither is not
shown. The card says how many days the gift adds, that they start after
the current Premium ends, and the last moment to take it. The number with
its unit ("7 days") is the app's plural message `eventGiftDays`:
`tool/strings.mjs` takes it apart into its forms, and `tn` in
`src/i18n.js` picks the language's own. In the team's words it fills
`{days}`. The claim and the seen report name this gift
(`"gift": "premium_days"`), because the backend gives the gift the card
showed or refuses. Taken, the line under the allowance says how many days
were added, and a second row says when Premium ends now
(`giftPremiumEnd`). The end is the one in the claim's answer
(`premium_until`), and the extension then asks about Premium again, also
within a minute of the last ask (`premiumExtended` in `src/core.js`). The
gift adds nothing to the allowance.

A browser makes a popup as tall as what it holds, up to 600 pixels, and
the rest has to be scrolled to. When the popup would be taller, it draws
the shield smaller by what is over, down to 72 pixels from 120, so the
note at the bottom still shows (the `ResizeObserver` in `src/popup.js`).
In the layout test on a Mac in Chromium (see "Chrome and Firefox"), this
happens in 130 of 3629 popups, in German, Russian, Ukrainian and Uzbek.
All but one are while another extension holds the proxy setting, which
adds a line under the headline, with the note on private windows. The
most is in German with "Dubai, Vereinigte Arabische Emirate" as the place
and in Russian with Johannesburg or Los Angeles: those popups would be
633 pixels, and the shield is drawn at 87. Off with the Terms line, only
German with Dubai needs it (612 pixels, the shield at 108). At full size
the tallest are Uzbek at 596 pixels and Russian at 595, off with the
Terms line. The layout test fails on a popup taller than 600 pixels.
Until 2026-12-24 the shield kept its size, and in Russian, while another
extension held the proxy setting and private windows were not allowed,
the popup was 10 pixels too tall and scrolled.

The heights above are without the gift card, which adds about 106 pixels
while it shows. With the card, the popup scrolls in some states: in
English while off with the location row it is 609 pixels, and on a
used-up day it fits in English, Persian is 603 pixels and Russian 636.
The shield, the card and the allowance are always in the first 600
pixels, which `test/e2e/chrome.mjs` checks. Once the gift is taken or the
card closed, a line of one or two rows takes its place.

## Chrome and Firefox

The code is the same. Only the manifest and the proxy calls differ
(`build.mjs`, `src/background.js`):

| | Chrome, Edge, Brave, Opera | Firefox |
|---|---|---|
| Background | service worker | background script |
| Proxies | a PAC script (`pacScript` in `src/pac.js`, `probePacScript` while one proxy is checked) | `proxy.onRequest`, answered per request from the route (`firefoxAnswer`) |
| Credentials | given when the proxy asks (`webRequest.onAuthRequired`, needs `webRequestAuthProvider`) | sent with each request; when a proxy asks anyway, it has refused them, and the request is cancelled (`webRequest.onAuthRequired`) so that Firefox does not ask the person for a password |

In both browsers, a proxy the extension used before (`usedProxies`, the
last 64) that asks for credentials after the rules no longer hold it gets
a cancel too (`ownsProxy` in `src/core.js`). That happens when the
allowance runs out while pages are loading: requests sent through the
proxy before it was turned off are refused after. Left alone, the browser
would ask the person for the proxy's password.
| Least version | Chrome 116 | Firefox 140, Firefox for Android 142 (the first to ask about data collection; "What the extension sends" says why) |

Both decide "direct or Fortiva" with the same function, `goesDirect`. The
PAC script has no direct fallback: when every proxy fails, a page fails
rather than leaving without Fortiva, until the next check turns the proxies
off and says so. Neither browser moves on to the next proxy when one
answers with an error (a 502 when its server's Xray is down, or a 407);
they move on only when a proxy cannot be reached. That is why each proxy
is checked on its own.

Only one extension can set Chrome's proxy. When another one has, the popup
says so instead of connecting. When another one takes it while Fortiva is
connected, the extension finds out at once (`proxy.settings.onChange`) or
at the next check, clears its own setting, turns itself off and says so.

A proxy carries no UDP, and WebRTC can use UDP to ask a STUN server for
the person's own address. So while the full rules are on, the extension
sets WebRTC's IP handling policy to `disable_non_proxied_udp` (the
`privacy` permission), and it clears the setting whenever it clears the
proxies.

Neither browser runs an extension in private windows until the person
allows it in the browser's extension settings. Until then, private windows
go direct. The popup says so whenever `extension.isAllowedIncognitoAccess()`
answers false.

## What the extension sends

To Fortiva's backend:

- A device id that the extension makes at random the first time the popup
  opens or the browser connects. It is
  this browser's account with Fortiva and its password on the proxies. It
  says nothing about the person or the computer.
- The extension's own version, with every call.
- When it registers: the browser and its major version (for example
  `Chrome 131`), the system (`Windows`, `macOS` and so on) and the
  language. Firefox sends these only with the person's leave (below).
- When it registers: the computer's time zone as the browser names it,
  such as `Asia/Tehran` (`place.time_zone`, `localTimeZone` in
  `src/api.js`), and no place when the browser names none. The app sends
  its place for the same reason (`lib/services/device_place.dart`): the
  backend tells the country from it before the address the call came
  from, which is another VPN's while one is on. A browser can read no cell
  network or SIM, so the time zone is all it sends. Firefox sends it with
  or without the leave below, because it is location data. The extension
  registers once for each of its versions, and again when the backend no
  longer knows it (`register` in `src/core.js`), so a time zone that
  changes reaches the backend with the next version.
- A Premium key or gift code, when the person types one.
- With every call for the proxies: that this version shows an event's gift
  card (`event_gifts`), also the one with Premium days
  (`event_gifts_premium`), and the popup's language (`lang`), so the card's
  words come in it. When the person takes a gift: the event's id
  (`event-gift/claim`). The first time a card is in the popup: the
  event's id (`event-gift/seen`), for the team's count of who saw it. Both
  name the gift when it is Premium days.
  Firefox sends the language and the seen report only with the person's
  leave (below).
- Nothing new when the popup asks about Premium (`devices/{id}/billing`):
  the call carries only the device id and the headers every call carries.
  "Buy on the website" sends nothing either: it opens the website's page in
  a new tab, and the address names only the language.
- The server of the location the person chose, with every call for the
  proxies while one is chosen (`picked_server_id`), so the backend keeps
  that location in the list. It is sent with or without the leave below.
- Only while the backend turns them on, which no backend does yet: when a
  session starts and ends, how long it lasted, and a beat about every 5
  minutes while it lasts ("Session events" above). Firefox sends them only
  with the person's leave (below).

Through Fortiva's proxies: every request of the browser that does not go
direct. The proxies carry the requests and do not store them.

Firefox shows a list of what an extension collects at install
(`browser_specific_settings.gecko.data_collection_permissions` in
`build.mjs`). This one declares `browsingActivity`, `websiteContent` and
`locationInfo` as required, and `technicalAndInteraction` as optional: the
browser, its version, the system and the language at registration, the
language with each call for the proxies, the session events, and the
report that a gift card was seen, which Firefox sends only with the
person's leave (`shareTechnical` in `src/background.js`).

The time zone is under `locationInfo`. Mozilla's examples for it start
with "region", and the time zone is sent to tell the backend the country,
which is also why `locationInfo` was declared: the backend keeps the
country it reads from the address at registration. Mozilla's examples for
`technicalAndInteraction` are "device and browser info, extension usage
and settings data, crash and error reports". The categories were read on
<https://extensionworkshop.com/documentation/develop/firefox-builtin-data-consent/>
on 2026-12-22.

The extension needs Firefox 140 or later, or Firefox for Android 142 or
later. Mozilla's add-on policies make an extension that installs on an
older Firefox, which has no such list, show a consent page of its own,
and this extension has none.

## Languages

The popup speaks the app's 19 languages. It follows the person's choice in
the popup, then the browser's language, then English. Most strings are the
app's own, read from `lib/l10n/app_<lang>.arb` at build time
(`tool/strings.mjs`, the `FROM_APP` list), so the extension says what the app
says. The few that only the extension needs are in `messages/<lang>.json`,
one file per language. The build refuses a language that lacks a string or
whose placeholders differ from English. As in the app, no string holds a
number the backend owns; amounts arrive through placeholders.

A location reads as it does on the app's home card: the city and the
country in the popup's language ("Helsinki, Finland"). The city names are
the app's table (`lib/data/place_names.dart`), read by `tool/strings.mjs`
at build time. A city the table does not hold is shown in English. The
country names are the app's table too (`lib/data/country_names.dart`,
from CLDR), which `tool/strings.mjs` writes into `src/countries.gen.js`
for the popup only (`countryName` in `src/view.js`). Until 2026-12-24 the
popup asked the browser for them (`Intl.DisplayNames`), and Chrome, which
has no Uzbek, wrote "Xelsinki, Finland".

A date, such as the day Premium ends, is written by the browser
(`Intl.DateTimeFormat`) when it has the language's date data, and
otherwise from the extension's own copy of the app's data (`formatDate`
and `browserDates` in `src/i18n.js`). That copy is `src/dates.js`: the
short month names and the `yMMMd` pattern of each language from the intl
package the app writes its dates with (CLDR data, the version in
`pubspec.lock`), and the app's Iranian months for Persian, on the Iranian
calendar as in the app. `node browser/tool/dates.mjs` writes it again
from the pub cache after the intl version changes. Chrome says it
supports Uzbek but has only CLDR's root data, which writes the month as
"M01", so the check reads a month and not only the language Chrome
names. Until 2026-12-24 Chrome wrote "2027 M01 21" in Uzbek; it now writes
"21-yan, 2027", as the app and Firefox do.

The store listing (the manifest's name and description) is English only.

## Files

```
browser/
  build.mjs              dist/chrome, dist/firefox and a zip of each
  src/manifest.json      what both manifests share
  src/background.js      the browser's side: storage, proxies, credentials, alarms, popup messages
  src/core.js            what the extension does, apart from any browser (tested in Node)
  src/api.js             the backend calls
  src/pac.js             which requests go where
  src/direct-domains.js  the Iranian sites that go direct
  src/i18n.js            languages, digits, amounts and dates
  src/dates.js           the app's month names and date patterns, from
                         tool/dates.mjs (kept in the repository)
  src/popup.*            the popup
  src/view.js            what the popup shows, apart from any page (tested in Node)
  src/gift_art.js        the pictures of an event's gift card, as SVG shapes
  messages/<lang>.json   the extension's own strings
  icons/                 toolbar icons, drawn by tool/icons.py from the app icon
                         (the popup's shield is ../assets/hero, copied at build)
  tool/                  strings.mjs, dates.mjs, icons.py, direct-domains.mjs
  test/                  unit tests (node --test; firefox.test.mjs runs background.js
                         with a fake Firefox), test/e2e/chrome.mjs,
                         test/e2e/firefox.mjs and test/e2e/layout.mjs
```

## Building and trying it

```bash
node browser/build.mjs          # browser/dist/
```

Chrome: open `chrome://extensions`, turn on Developer mode, Load unpacked,
pick `browser/dist/chrome`. Firefox: open `about:debugging`, This Firefox,
Load Temporary Add-on, pick `browser/dist/firefox/manifest.json`.

To try it against a backend on this computer, run this in the extension's
service worker console (Chrome) or background console (Firefox):

```js
chrome.storage.local.set({ apiBase: 'http://127.0.0.1:8080' })
```

Only `http://127.0.0.1:<port>` and `http://localhost:<port>` are accepted.
`siteBase` does the same for the website that "Buy on the website" opens.

## Tests

```bash
cd browser && npm test          # unit tests, no dependencies
node browser/build.mjs && node browser/test/e2e/chrome.mjs
FIREFOX=... GECKODRIVER=... SELENIUM=... node browser/test/e2e/firefox.mjs
node browser/test/e2e/layout.mjs          # the popup's text, Chrome build
FIREFOX=... GECKODRIVER=... SELENIUM=... node browser/test/e2e/layout.mjs firefox
npx addons-linter browser/dist/firefox   # Mozilla's checks for the Firefox build
```

The second one runs the built extension in Chromium with Playwright,
against three test HTTPS proxies and a fake backend. The backend sends first
a proxy that answers 502 to everything, then one that asks for credentials
and works. The test presses the popup's button while the backend is slow,
and checks that the popup keeps saying Connecting. It checks that a page
loaded while one proxy is checked goes direct, that the working proxy
carries the pages and got its credentials, and that WebRTC is kept to the
proxies while on and let go when off. It checks that a spare proxy is not
on the list of locations and not checked while another one works, and that
choosing a place known by name fetches its proxy and moves the browser to
it, with the old connection up until then. A popup opened again during that
call must show that it runs, and not that it failed. Then it checks the
amber button after every proxy failed, a used-up allowance found as soon as
the proxy refuses, with the app's words on it, the same words after the
button turned it off, and a click that then connects, the note on private
windows, that no events are sent
while the backend has not turned them on, that with them on a connect and a
stop send the session's start and end, and the popup in Persian. While connecting, the button must offer to stop. Last,
it clears the storage as for a new install and checks that the popup's
first open shows the allowance and the location, with a placeholder while
the answer is on its way, and turns nothing on. Before that, it checks "Buy
on the website": the code sheet has none while the backend's answer about
Premium takes no keys, and has one once it does, and a click opens a tab at
a fake website's Premium page, in English and in Persian (`/fa/premium`).
Then a popup opened on a used-up day while the backend's answer about
Premium has an offer block: the allowance card must offer nothing, the code
sheet must keep "Buy on the website", and the popup must stay within 600
pixels. Then an event's gift: the card must be above the allowance with
the app's words and a picture, the keyboard must reach its button from the
shield, and the card must be reported seen once. A key press must take the
gift with one claim, turn the card into the "gift added" line, name the
gift in the allowance and put the focus back on the shield. A second
event's card, closed, must leave "Your gift is waiting" with "Get it",
stay closed when the popup opens again, and "Get it" must take the gift.
On a used-up day in English, Russian and Persian, the allowance must end
within the first 600 pixels with the card above it, and the Persian card's
words must run right to left. The test prints the popup's heights with the
card.
With Premium, the allowance must say "Unlimited data until" the day it
ends. An event's card must then offer Premium days and no data. A click
must claim them by name, turn the card into the "gift added" line with the
new end of Premium under it, and move the end in the allowance. The two
rows must also show in Persian, right to left. The Terms line must show under the shield of a new install and go
for good with the first press; on the new install at the end, its link
must open the fake website's Terms, in English and in Persian
(`/fa/terms`), with the popup within 600 pixels. It needs Playwright and
its Chromium (`npx playwright install chromium`); `PLAYWRIGHT` and
`CHROMIUM` point it at copies installed elsewhere, and
`SCREENSHOTS=<dir>` keeps pictures of the popup.

The third one runs the built Firefox extension in a real Firefox, driven
by selenium-webdriver and geckodriver, and checks the same path against
the same proxies and backend. The page it loads while a proxy is checked
is on this computer, under a name Firefox sends here
(`direct.e2e.test`), so the test sees that the page came direct. The
check is held until that page arrives, and 6 seconds at most, well inside
the extension's own 12 seconds for a check (`health` in
`src/background.js`). Every wait of the test ends as soon as what it waits
for happens, and gives up after 120 seconds. Until 2026-12-24 the waits
were 10 to 30 seconds, the background got 10 tries of 2 seconds to stop,
and the check was held until example.com had loaded direct. On a busy
computer (load average 30 to 67 on 10 cores) each of those ran out once,
although the extension did what it should. Firefox sends the credentials with each
request, so there the test checks that the proxy never had to ask. The
backend also sends a proxy that cannot be reached, which must fail its
check: Firefox does not go direct for the check when its proxy is out of
reach. The test also checks that a background Firefox stopped takes up
the stored rules, and that a proxy refusing the credentials brings up no
password dialog, also for a page in another tab whose request the proxy
refuses only after the proxies were turned off. Without `ownsProxy`,
Firefox shows the dialog there. The same case in Chrome is checked only
by `test/chrome.test.mjs`: Chrome gives up on a proxy connection held that
long by itself. The popup's first open asks the backend, and the test can
point the extension at its fake backend only from the popup, so the test
profile sends `api.fortivavpn.com` to this computer
(`network.dns.localDomains`), and the test fails if that first open
registered anywhere.
`FIREFOX`, `GECKODRIVER` and `SELENIUM` name the Firefox program,
geckodriver and selenium-webdriver's `index.js`. The file's header says
where to get each, and none of them has to be installed for the whole
system. On 2026-12-24 it passed on Firefox 140.17.0esr, 160.0 and
162.0.2. On Firefox 140.0, the least version, 2 of 10 runs stopped at the
click that turns the extension off, right after the test had stopped the
background and a page had started it again: the popup still said
Connected after 120 seconds. In one of them a check through the working
proxy had started, as a connect starts one. The likely cause was in the popup: a message
to the background that failed was drawn as "Not connected", so the click
connected in place of turning off. Since then the popup sends such a
message again and never draws a failed one (see "The popup").

The layout test (`test/e2e/layout.mjs`) opens the built popup in each of
the 19 languages and measures its text. It fails when an element cuts
text with "...", when text runs out of the box it is in, or when two
texts are drawn over each other: a line that does not fit must wrap. It
also fails when the popup is taller than 600 pixels, the most a browser
shows. It shows the popup on in each of 8 places (Nuremberg, Falkenstein,
Frankfurt, Helsinki, Ashburn, Hillsboro, Singapore and Amsterdam, whose
country names are among the longest), off with the Terms line, off with
a place chosen, while another extension holds the proxy setting, on a
used-up day, and with each sheet open. The popup on, the popup off with
the Terms line and the popup while another extension holds the proxy
setting are also measured with each of the 59 cities of the app's place table written in as the place, because some
are longer, such as "Dubai, Vereinigte Arabische Emirate" in German. That
is 3629 popups in each browser. It also checks that the location row and the line under the
shield name the place as the app's tables do, and that the day Premium
ends names its month in the popup's language, from the extension's own
data where the browser has none. Without an argument it runs the Chrome
build in Chromium (`PLAYWRIGHT` and `CHROMIUM` as for `chrome.mjs`); with
`firefox` it runs the Firefox build in Firefox (`FIREFOX`, `GECKODRIVER`
and `SELENIUM` as for `firefox.mjs`). Firefox keeps a window at least 500
pixels wide, so there the popup is measured in a frame of 360 by 600
pixels, the popup's size. Nothing connects: the test writes
the state the background keeps while on, and a fake backend answers the
popup. `SCREENSHOTS=<dir>` keeps a picture of each popup that failed. It
grew out of the check of 2.9.0, which found the label "Serverstandort"
drawn over "Frankfurt, Deutschland" in 17 of 152 language and city pairs.

## What a browser cannot do

These are the differences a browser itself forces. They are not on the list
below, because nothing can be built for them.

- It cannot run Xray or speak VLESS (see "How it connects").
- It cannot buy through Google Play. Google Play hands a purchase only to
  the copy of the app it installed on an Android device, so a Google Play
  purchase does not reach the extension. The extension takes a key, and
  "Buy on the website" leads to one, as on Windows and Mac.
- Google Play's in-app rating card does not exist in a browser, so the
  extension never asks for it and sends no rating asks.

## Not done yet

What the app has and the extension does not, besides what a browser cannot
do (above):

- Invite codes: entering a friend's code, and the invite screen with the
  data a person's invites earn. The code sheet takes Premium keys, gift
  codes and creators' codes, not invite codes.
- A creator's price on the website. "Buy on the website" opens the
  website's Premium page as before, with nothing that names this browser,
  because the backend has no call yet that gives the extension its link
  token, and the website does not sell the creator's price yet (backend
  #1015, "Not done yet"). The same holds for the Windows and Mac apps.
- Blocking adult content, the app's switch in Settings. The proxy rules see
  the name of every site, so they can refuse one by answering with a proxy
  that leads nowhere (`pacScript`, `firefoxProxies`). It needs the list in
  the package (geotrim writes it with `-domains FILE -domains-code
  CATEGORY-PORN`, about 6,400 names and 110 KB, without the list's 136
  regular expressions), a place for the switch in the popup, and both
  browser tests.
- Support: the app's support chat, with its notice about the assistant
  before the first question (Agree, or Not now for our team only), the line
  at its top that changes that answer later, and its contact button.
- The team's messages (the app's bell).
- A way in while the backend is out of reach on a new install. The app has
  relays and fallback hosts built in (`lib/api/built_in.dart`) and reads
  the signed fallback file from them (`lib/api/bootstrap.dart`): version 2
  (`index2.txt`, Ed25519 and ML-DSA-65, both needed) first, version 1 only
  where no version 2 is published. The extension needs the backend direct
  until its first answer.
- Session events in use. They are built and stay off until the backend
  sends `session_events` ("Session events"). That waits for a decision,
  for the backend to read a browser's beat as one without a byte count,
  and for the privacy policy and both store listings to say that the
  extension sends them.
- A switch for the person to stop the reports, as the app's Settings has.
  Firefox asks at install (technical data); Chrome does not ask. The app's
  switch also stops its place, so this one would stop the time zone too.
- Reporting connects that fail, and how the checks of its proxies went. The
  backend reads `/devices/{id}/events` as a phone's, and a failure there is
  one of the server it names (see "Session events").
  Until then the backend orders a browser's servers by what phones on the
  same network report. The extension can report only on its own proxies,
  because a browser cannot dial a server's other doors.
- A data test 30 seconds after a connect, and its result. The app
  downloads up to 1 MB through the tunnel and tells the backend whether
  data came back (`sample` in the `diag` of a heartbeat and of the event
  that ends a session, `_sampleThroughput` in
  `lib/services/vpn_service.dart`). The extension has no such test, so it
  sends no `sample`.
- The same first server as the apps. The backend does not yet pick the
  extension's first server by all the rules it uses for the apps. The
  extension keeps the order it is given.
- Sending the trace of each connect (`/devices/{id}/connect-traces`), as
  the app does: the proxies it tried, in order, and how the connect ended.
  The app also keeps a copy while a connect runs and, when it was closed
  before the connect ended, sends it at its next start as `abandoned`
  (`ConnectTraces` in `lib/services/connect_trace.dart`). Before its
  first config, the app holds the trace of a connect and sends it only
  if that config turns the trace on.
- A link to rate the extension on its own store page, as the app's
  Settings item opens its Google Play listing.
- A Premium card on the popup, as the app's home has. The app's card
  offers Premium while the backend's answer about Premium has an offer
  block (`BillingState.cardOffers`), and the app reports each offer shown
  and tapped (`/billing/upsell-events`).
- A first-run screen, as the apps have, that says in plain words what the
  extension sends, links the privacy policy and has one Continue button.
  The Terms line is under the shield until it is first pressed (see "The
  popup").

## Publishing

The extension is published on the Chrome Web Store, which also serves
Brave and Opera:
<https://chromewebstore.google.com/detail/opmbgchifnghmfdacglecdagbflbcdha>
(item ID `opmbgchifnghmfdacglecdagbflbcdha`).

It is also published on Firefox Add-ons:
<https://addons.mozilla.org/firefox/addon/fortiva-vpn/> (add-on ID
`3126941`). Mozilla's automated review approved the first version,
2.3.0, on 2026-11-15. A person at Mozilla may still review it later and
ask for changes.

Both stores have version 2.6.0, updated on 2026-12-15, as their public
pages showed on 2026-12-24.

The extension is not on Microsoft Edge Add-ons.

Each store needs its own account and its own review: the Chrome Web
Store, Microsoft Edge Add-ons and Firefox Add-ons. Upload
`fortiva-browser-<version>-chrome.zip` to the first two and
`-firefox.zip` to the third. The Firefox data
collection list above must be confirmed first. Firefox signs the
extension during review; until then it loads only as a temporary add-on.

The servers must run the proxy and have `web_proxy_host` and
`web_proxy_port` set before the backend offers any to a browser.
