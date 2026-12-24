// What the popup shows, worked out from the background's snapshot, apart
// from any page, so it is tested in Node: the shield's face, the names of
// the locations, the code field's rules, Premium, and the Terms line.

import { outOfData } from './core.js';
import { cityName, formatDate, resetText, t } from './i18n.js';
import { COUNTRIES } from './countries.gen.js';
import { SITE } from './strings.gen.js';

// The website. Its address is written here and nowhere else in the
// extension.
export const SITE_BASE = 'https://fortivavpn.com';

// shownQuota is the allowance as the popup shows it. A used-up one whose
// reset time has passed since it was fetched (fetchedAt) reads as
// refilled: nothing used, nothing blocked, and no reset time, as the app
// reads an answer it kept (DedicatedState.quota in
// lib/core/state/dedicated_state.dart). Turned off, the extension asks the
// backend only from the popup, and that call can fail, so the kept answer
// can be from before the reset. One fetched after its reset time
// that still says used up is the backend's word and stays.
export function shownQuota(quota, fetchedAt, now = Date.now()) {
  if (!quota || !outOfData(quota)) return quota || null;
  const reset = Date.parse(quota.resets_at);
  if (!reset || reset > now || (fetchedAt || 0) >= reset) return quota;
  return { ...quota, used_bytes: 0, remaining_bytes: quota.limit_bytes, blocked: false, resets_at: null };
}

// spentOf says whether the allowance is used up, as the popup shows it:
// the background found it so (out_of_data), or the quota as shown says so
// (outOfData in core.js on shownQuota), whether or not the extension is
// on. The app's home says the same whenever its tunnel is down and the
// quota is spent.
export function spentOf(snap, now = Date.now()) {
  return !!snap && (snap.status === 'out_of_data' || outOfData(shownQuota(snap.quota, snap.fetchedAt, now)));
}

// The waits, in milliseconds, before a message to the background is sent
// again (answerOf).
export const AGAIN_MS = [250, 500, 1000];

// answerOf sends message with sendMessage and gives its answer, or {} when
// none came. Firefox stops an idle background and starts it again for the
// next message, and a message sent while it stops or starts can fail or
// come back empty. Such a message is sent again after each of waits.
// Until 2026-12-24 a message was sent once.
export async function answerOf(sendMessage, message, waits = AGAIN_MS, sleep = (ms) => new Promise((r) => setTimeout(r, ms))) {
  for (let i = 0; ; i++) {
    try {
      const answer = await sendMessage(message);
      if (answer) return answer;
    } catch {
      // Sent again below, or {} after the last wait.
    }
    if (i >= waits.length) return {};
    await sleep(waits[i]);
  }
}

// isSnapshot says whether an answer from the background is a state the
// popup can draw: the snapshot of core.js always has a status. A message
// that got no answer gives {} (send in popup.js), and an error has no
// status. Until 2026-12-24 the popup drew {} as off: it said "Not
// connected" while connected, and the next click connected again in place
// of turning off.
export function isSnapshot(answer) {
  return !!answer && typeof answer === 'object' && typeof answer.status === 'string' && answer.status !== '';
}

// The button's own face, from the status alone. What a click does follows
// it (clickConnects), never the allowance.
function buttonFace(snap) {
  if (!snap) return 'off';
  if (snap.status === 'on') return 'on';
  if (snap.status === 'connecting') return 'connecting';
  if (snap.status === 'other_controls') return 'failed';
  if (snap.wanted && snap.status === 'out_of_data') return 'spent';
  if (snap.wanted && snap.status === 'failed') return 'waiting';
  return 'off';
}

// The shield's face, as the app's power button draws it
// (lib/widgets/power_face.dart): dark eyes while off, a steel light that
// sweeps from eye to eye while connecting, green once a proxy carried the
// check, amber while it failed and tries again by itself, red when another
// extension holds the proxy setting, and the shield greyed while the
// allowance is used up. Greyed also while off with the allowance used up
// (spentOf), as the app's button is (PowerFace.spent): the popup then says
// so before the person clicks.
export function faceOf(snap, now = Date.now()) {
  const face = buttonFace(snap);
  return face === 'off' && spentOf(snap, now) ? 'spent' : face;
}

// What a click on the button does: connect while it is off, and otherwise
// turn it off. A click while connecting stops the connect, as a tap does in
// the app; so does a click while the extension waits to try again. The
// greyed shield of a browser that is off with its allowance used up
// connects, as before: the backend says whether the allowance came back.
export function clickConnects(snap) {
  const face = buttonFace(snap);
  return face === 'off' || face === 'failed';
}

// The headline under the shield, by the face: the app's status line, which
// says "Daily data used up" (quotaUsedUp) while the tunnel is down and the
// allowance is spent.
export function headlineKey(face) {
  if (face === 'on') return 'statusConnected';
  if (face === 'connecting') return 'statusConnecting';
  if (face === 'spent') return 'quotaUsedUp';
  return 'statusDisconnected';
}

// spentWords is what the allowance card and the line under the headline
// say while the allowance is used up, in the app's words. The card is the
// app's spent data card (QuotaCard in lib/widgets/quota_card.dart): "Daily
// limit reached" (quotaLimitReached), and when it resets ("Resets in 9h"),
// or that it resets by itself (myServersBlockedWait) when the backend named
// no time. The line under the headline is empty, as the app's home has
// only its status line there, unless there is no allowance to make a card
// of: then it says the allowance resets by itself.
export function spentWords(quota, lang, now = Date.now()) {
  const reset = quota ? resetText(quota.resets_at, lang, now) : '';
  const wait = t(lang, 'myServersBlockedWait');
  return {
    card: t(lang, 'quotaLimitReached'),
    reset: reset || wait,
    message: quota ? '' : wait,
  };
}

// The first code point of the regional indicator symbols, the letter A.
const REGIONAL_A = 0x1f1e6;
const isRegional = (cp) => cp >= REGIONAL_A && cp <= REGIONAL_A + 25;

// labelParts splits a proxy's label into its country and its place, as the
// app reads the label of its own links (VlessLink.parts in
// lib/utils/vless_link.dart). The backend writes "Fortiva {flag} {city}"
// (link_names.own_label), where the flag is a regional indicator pair or a
// bare upper-case code. A label with no country gives the rest as the
// place.
export function labelParts(label) {
  let rest = String(label || '').trim();
  if (rest.slice(0, 7).toLowerCase() === 'fortiva') rest = rest.slice(7).trimStart();
  const cps = [...rest].map((c) => c.codePointAt(0));
  if (cps.length >= 2 && isRegional(cps[0]) && isRegional(cps[1])) {
    const region = String.fromCharCode(cps[0] - REGIONAL_A + 65, cps[1] - REGIONAL_A + 65);
    return { region, place: [...rest].slice(2).join('').trimStart() };
  }
  // Upper case only, so a place that starts with a two-letter word ("Ho Chi
  // Minh City") is not read as a country.
  const bare = /^([A-Z]{2})(\s|$)/.exec(rest);
  if (bare) return { region: bare[1], place: rest.slice(2).trimStart() };
  return { region: '', place: rest };
}

// countryName is the country of a two-letter code in lang, from the app's
// own table (CountryNames in lib/utils/countries.dart, read into
// countries.gen.js at build time), so the popup names it as the app does
// in every browser. Until 2026-12-24 it asked the browser
// (Intl.DisplayNames), and Chrome, which has no Uzbek, gave the English
// name. English when lang has no table, and the code itself when the
// table has no name for it.
export function countryName(region, lang) {
  if (!region) return '';
  const code = String(region).toUpperCase();
  return (COUNTRIES[lang] || COUNTRIES.en)[code] || COUNTRIES.en[code] || String(region);
}

// placeName is how a location reads in the popup: the city and the country
// in the person's language ("Helsinki, Finland"), as the app's home card
// writes it. The city comes from the app's table (cityName), and a city
// that only repeats its country ("Singapore") is said once.
export function placeName(label, lang) {
  const { region, place } = labelParts(label);
  const country = countryName(region, lang);
  const city = cityName(place, lang);
  const repeats = city === country || place === countryName(region, 'en');
  if (city && country && !repeats) return t(lang, 'placeCityCountry', { city, country });
  return country || city || String(label || '');
}

// flagOf is the flag emoji of a two-letter country code, or ''.
export function flagOf(region) {
  if (!/^[A-Z]{2}$/.test(region || '')) return '';
  return String.fromCodePoint(...[...region].map((c) => REGIONAL_A + c.charCodeAt(0) - 65));
}

// The code field takes what the app's does (lib/widgets/redeem_code_dialog.dart):
// letters, digits, dashes and spaces, up to 32 of them, in capitals, with
// Persian and Arabic digits made Latin. A key may be typed in groups or
// pasted as shown; the backend reads the rest.
export const LONGEST_CODE = 32;
const SHORTEST_CODE = 4;

export function cleanCode(text) {
  return String(text || '')
    .replace(/[۰-۹]/g, (d) => String(d.charCodeAt(0) - 0x6f0))
    .replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x660))
    .toUpperCase()
    .replace(/[^A-Z0-9\- ]/g, '')
    .slice(0, LONGEST_CODE);
}

// codeReady says whether a code has enough letters and digits to send.
export function codeReady(code) {
  return String(code || '').replace(/[^0-9A-Z]/gi, '').length >= SHORTEST_CODE;
}

// sitePage is the website's address of one of its pages in lang, as the
// app's sitePage writes it (lib/utils/site_links.dart, read at build time
// by tool/strings.mjs): a page the site has in every language opens under
// the language's prefix, and English, a language the site lacks and any
// other page open at the root. path starts with a slash. base is a website
// on this computer, for tests.
export function sitePage(path, lang, base = SITE_BASE) {
  const prefix = SITE.pages.includes(path) && Object.hasOwn(SITE.prefixes, lang) ? SITE.prefixes[lang] : '';
  return `${base}${prefix ? `/${prefix}` : ''}${path}`;
}

// termsLine is the line under the shield until it is first pressed: going
// on agrees to the Terms. The words are the ones the app's first run shows
// (firstRunDataTerms, firstRunDataTermsLink): the words before the link,
// the linked words, and the words after them. Each language puts the
// linked words where its word order needs them.
export function termsLine(lang) {
  const [before, after = ''] = t(lang, 'firstRunDataTerms').split('{terms}');
  return { before, link: t(lang, 'firstRunDataTermsLink'), after };
}

// buysOnWebsite says whether the code sheet offers "Buy on the website", as
// the Windows and Mac apps do (BillingState.buysOnWebsite): the backend's
// last answer about Premium says sales are on and it takes keys, because
// the website sells a key that goes in this sheet. Never without an answer.
export function buysOnWebsite(billing) {
  return !!billing && billing.enabled === true && billing.codes === true;
}

// unlimitedLine is the allowance line of a browser with no limit. With
// Premium on and its end in the last answer, it is the line of the app's
// Premium card ("Unlimited data until {date}"); otherwise "Unlimited".
export function unlimitedLine(billing, lang) {
  const premium = billing && billing.premium;
  const date = premium && premium.active === true ? formatDate(premium.until, lang) : '';
  return date ? t(lang, 'premiumActiveUntil', { date }) : t(lang, 'quotaUnlimited');
}

// The share of the allowance left, from 0 to 100, for the bar.
export function leftShare(quota) {
  if (!quota || quota.unlimited || !(quota.limit_bytes > 0)) return 0;
  const left = Math.max(0, quota.remaining_bytes || 0);
  return Math.min(100, (left / quota.limit_bytes) * 100);
}
