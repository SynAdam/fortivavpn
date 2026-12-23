// What the popup shows, worked out from the background's snapshot, apart
// from any page, so it is tested in Node: the shield's face, the names of
// the locations, the code field's rules, Premium, and the Terms line.

import { cityName, formatDate, t } from './i18n.js';
import { SITE } from './strings.gen.js';

// The website. Its address is written here and nowhere else in the
// extension.
export const SITE_BASE = 'https://fortivavpn.com';

// The shield's face, as the app's power button draws it
// (lib/widgets/power_face.dart): dark eyes while off, a steel light that
// sweeps from eye to eye while connecting, green once a proxy carried the
// check, amber while it failed and tries again by itself, red when another
// extension holds the proxy setting, and the shield greyed while the
// allowance is used up.
export function faceOf(snap) {
  if (!snap) return 'off';
  if (snap.status === 'on') return 'on';
  if (snap.status === 'connecting') return 'connecting';
  if (snap.status === 'other_controls') return 'failed';
  if (snap.wanted && snap.status === 'out_of_data') return 'spent';
  if (snap.wanted && snap.status === 'failed') return 'waiting';
  return 'off';
}

// What a click on the button does: connect while it is off, and otherwise
// turn it off. A click while connecting stops the connect, as a tap does in
// the app; so does a click while the extension waits to try again.
export function clickConnects(snap) {
  const face = faceOf(snap);
  return face === 'off' || face === 'failed';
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

// countryName is the country of a two-letter code in lang, from the
// browser's own CLDR tables, as the app's are (lib/utils/countries.dart).
// The code itself when the browser has no name for it.
export function countryName(region, lang) {
  if (!region) return '';
  try {
    return new Intl.DisplayNames([lang, 'en'], { type: 'region', fallback: 'code' }).of(region) || region;
  } catch {
    return region;
  }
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
