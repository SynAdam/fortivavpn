// What the popup shows, worked out from the background's snapshot, apart
// from any page, so it is tested in Node: the shield's face, the names of
// the locations, the code field's rules, Premium, the Terms line, and an
// event's gift card.

import { codesGive, outOfData } from './core.js';
import { cityName, formatBytes, formatDate, isRtl, localizeDigits, resetText, t, tn } from './i18n.js';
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
// digits of other scripts and full-width letters made plain. A key may be typed in groups or
// pasted as shown; the backend reads the rest.
export const LONGEST_CODE = 32;
const SHORTEST_CODE = 4;
// The digits of Arabic, Persian, Hindi and Bengali, and each script's zero,
// in the order of their code points.
const LOCAL_DIGITS = /[٠-٩۰-۹०-९০-৯]/g;
const ZEROS = [0x660, 0x6f0, 0x966, 0x9e6];

export function cleanCode(text) {
  return String(text || '')
    .replace(/[\uff01-\uff5e]/g, (c) => String.fromCharCode(c.charCodeAt(0) - 0xfee0))
    .replace(/\u3000/g, ' ')
    .replace(LOCAL_DIGITS, (d) => String(d.charCodeAt(0) - ZEROS.find((z) => d.charCodeAt(0) - z < 10)))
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

// --- an event's gift ---------------------------------------------------------

// giftView is which place the gift of the snapshot (gift, giftFor in
// core.js) takes, as on the app's home: the card until it is taken or
// closed ("card"), the line under the allowance with a button that takes
// it once the card was closed ("waiting"), the "gift added" line once it is
// taken ("added"), until the event ends, and none without a gift.
export function giftView(gift) {
  if (!gift) return 'none';
  if (gift.claimed) return 'added';
  return gift.closed ? 'waiting' : 'card';
}

// isolated keeps a value whole in a right to left line: without the
// isolate, the number and "GB" can land on either side of the words.
const isolated = (text, rtl) => (rtl ? `\u2068${text}\u2069` : text);

// giftAmount is the gift for one day as an allowance is written ("3 GB",
// not "3.0 GB"), in lang's digits, as the app writes it
// (QuotaCard.giftAmountOf).
export function giftAmount(bytes, lang) {
  const n = Number(bytes) || 0;
  if (n >= 2 ** 30 && n % 2 ** 30 === 0) return localizeDigits(`${n / 2 ** 30} GB`, lang, true);
  return formatBytes(n, lang);
}

// giftEnd is when an event ends, on this computer's clock: the date as the
// popup writes dates (formatDate, the Iranian calendar in Persian), then
// the time on the 24 hour clock, in lang's digits, as the app writes it
// (giftEndText in lib/widgets/event_gift_card.dart). '' for no time.
export function giftEnd(endsAt, lang) {
  const at = Date.parse(endsAt);
  if (!Number.isFinite(at)) return '';
  const d = new Date(at);
  const time = `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
  return `${formatDate(endsAt, lang)} ${localizeDigits(time, lang)}`;
}

// giftWords are a card's words, each with the direction it is laid out in
// ('rtl' or 'ltr'), as the app's (GiftWords). The team's words come first,
// when the backend sent them in the popup's language. A part the team left
// empty, or an event with no words in that language, uses the app's own
// words, so nobody gets English in place of their language. Firefox
// without the leave for technical data names no language (fetchConfigs in
// core.js), and the backend then sends the event's English words, which a
// popup in another language leaves out. {amount} and {date} are filled
// from the backend's numbers, each kept whole in a right to left line. A
// gift of Premium days has {days} in place of {amount}: the number with its
// unit ("7 days").
export function giftWords(gift, lang) {
  const text = gift.text && gift.text.language === lang ? gift.text : null;
  const rtl = isRtl(lang);
  const dir = rtl ? 'rtl' : 'ltr';
  const premium = gift.premiumDays > 0;
  const date = isolated(giftEnd(gift.endsAt, lang), rtl);
  const params = premium
    ? { days: isolated(tn(lang, 'eventGiftDays', gift.premiumDays), rtl), date }
    : { amount: isolated(giftAmount(gift.bytesPerDay, lang), rtl), date };
  const fill = (words) => Object.entries(params).reduce((s, [name, value]) => s.replaceAll(`{${name}}`, value), words);
  const pick = (words, own) => ({ text: words ? fill(words) : own, dir });
  return {
    title: pick(text && text.title, t(lang, 'eventGiftTitle')),
    body: pick(text && text.body, t(lang, premium ? 'eventGiftPremiumBody' : 'eventGiftBody', params)),
    button: pick(text && text.button, t(lang, 'eventGiftButton')),
    added: pick(text && text.added, t(lang, premium ? 'eventGiftPremiumAdded' : 'eventGiftAdded', params)),
  };
}

// giftPremiumEnd is the row under the "gift added" line of a gift of
// Premium days: when this browser's Premium ends now, from the backend's
// last answer about Premium. '' for a gift of data, and with no such answer.
export function giftPremiumEnd(gift, billing, lang) {
  const premium = billing && billing.premium;
  if (!gift || !(gift.premiumDays > 0) || !premium || premium.active !== true) return '';
  const date = formatDate(premium.until, lang);
  return date && t(lang, 'eventGiftPremiumUntil', { date: isolated(date, isRtl(lang)) });
}

// giftPart is the line in the allowance that names the event's gift in it
// apart from the daily allowance ("Includes a 3 GB daily gift"), as the
// app's data card has it, or '' when the allowance holds no gift
// (event_gift_bytes) or has no limit.
export function giftPart(quota, lang) {
  const bytes = quota && quota.event_gift_bytes;
  if (!quota || quota.unlimited || !Number.isFinite(bytes) || bytes <= 0) return '';
  return t(lang, 'eventGiftQuotaPart', { amount: isolated(giftAmount(bytes, lang), isRtl(lang)) });
}

// The backend's reasons a creator's code cannot be used, and the app's
// words for each (codeRefusalText in lib/features/codes/code_terms.dart).
const CODE_REFUSALS = {
  ended: 'codeEnded',
  paused: 'codePaused',
  not_started: 'codeNotStarted',
  already_used: 'codeAlreadyUsed',
  one_code_only: 'codeOneOnly',
  not_eligible: 'codeNotEligible',
  too_many: 'redeemRateLimited',
  rate_limited: 'redeemRateLimited',
  invalid_code: 'redeemInvalid',
  unknown_code: 'redeemUnknown',
  network: 'redeemNetwork',
};

// codeRefusal is the line for a creator's code the backend refused.
export function codeRefusal(reason, lang) {
  return t(lang, CODE_REFUSALS[reason] || 'redeemFailed');
}

const DAY_MS = 24 * 60 * 60 * 1000;

// codeAmount is a size as the app's QuotaCard.formatAllowance writes it:
// whole gigabytes with no decimal, anything else as formatBytes.
function codeAmount(bytes, lang) {
  if (bytes >= 2 ** 30 && bytes % 2 ** 30 === 0) return localizeDigits(`${bytes / 2 ** 30} GB`, lang, true);
  return formatBytes(bytes, lang);
}

// codeTermsLines are the terms of a creator's code (the backend's
// preview), one sentence a line, as the app's code box writes them: the
// extra data a day and until when, the discount, the last day to buy with
// it, the last day to enter the code, the next change, and why the code
// cannot be used. The popup has no plural messages, so the gift's length
// is said as its last day. While the backend gives nothing (shadow), no
// gift, no discount and no "adds nothing" line.
export function codeTermsLines(preview, lang, now = Date.now()) {
  const lines = [];
  const terms = (preview && preview.terms) || {};
  const live = !!preview && codesGive(preview.mode);
  const benefits = live && Array.isArray(terms.benefits) ? terms.benefits : [];
  const gift = benefits.find((b) => b && b.kind === 'data_gift' && Number.isInteger(b.mb_per_day) && b.mb_per_day > 0);
  const discount = benefits.find((b) => b && b.kind === 'discount' && Number.isInteger(b.pct) && b.pct > 0 && b.pct < 100);
  const day = (ms) => formatDate(new Date(ms).toISOString(), lang);
  if (gift) {
    const amount = codeAmount(gift.mb_per_day * 1024 * 1024, lang);
    const days = Number.isInteger(gift.days) && gift.days > 0 ? gift.days : 0;
    if (days) lines.push(t(lang, 'yourCodeGift', { amount, date: day(now + days * DAY_MS) }));
  }
  if (discount) {
    lines.push(localizeDigits(t(lang, 'codeDiscountLine', { percent: discount.pct }), lang));
    if (Number.isInteger(discount.claim_days) && discount.claim_days > 0) {
      lines.push(t(lang, 'codeBuyBy', { date: day(now + discount.claim_days * DAY_MS) }));
    }
    if (discount.new_subscribers_only === true) lines.push(t(lang, 'codeNewSubscribers'));
  }
  const canUse = !!preview && preview.can_use === true;
  if (!gift && !discount && canUse && live) lines.push(t(lang, 'codeNothingHere'));
  const ended = preview && preview.state === 'ended';
  const until = formatDate((preview && preview.ends_at) || terms.until, lang);
  if (until && !ended) lines.push(t(lang, 'codeUntil', { date: until }));
  const next = formatDate(preview && preview.next && preview.next.from, lang);
  if (next && !ended) lines.push(t(lang, 'codeTermsChange', { date: next }));
  if (!canUse) lines.push(codeRefusal((preview && (preview.reason || preview.state)) || '', lang));
  return lines;
}

// codeAppliedLine is what the popup says once a creator's code was
// applied: the gift and until when, or the discount and until when, or
// only that it was applied.
export function codeAppliedLine(res, lang) {
  const gift = res && res.gift;
  const giftUntil = gift && formatDate(gift.until, lang);
  if (gift && Number.isInteger(gift.bytes_per_day) && giftUntil) {
    return t(lang, 'codeAppliedGift', { amount: codeAmount(gift.bytes_per_day, lang), date: giftUntil });
  }
  const discount = res && res.discount;
  const discountUntil = discount && formatDate(discount.open_until, lang);
  if (discount && Number.isInteger(discount.pct) && discountUntil) {
    return localizeDigits(t(lang, 'codeAppliedDiscount', { percent: discount.pct, date: discountUntil }), lang);
  }
  return t(lang, 'codeApplied');
}

// looksLikeKey: a Premium key as the backend writes it, four groups of
// four, which is never a creator's code, so the sheet sends it straight on.
export function looksLikeKey(code) {
  return /^[A-Z0-9]{4}(-[A-Z0-9]{4}){3}$/.test(String(code).replace(/ /g, '').toUpperCase());
}

// yourCodeLines are the popup's "Your code" line, as the app's Settings
// card shows it (CreatorCodeCard): the code, the gift until when while it
// runs, and the discount until when while it can be bought. Empty for no
// code.
export function yourCodeLines(codes, lang, now = Date.now()) {
  if (!codes || typeof codes.code !== 'string') return [];
  const lines = [t(lang, 'yourCodeTitle', { code: codes.code })];
  const gift = codes.gift;
  const giftEnd = gift && Date.parse(gift.until);
  if (gift && giftEnd > now) {
    lines.push(t(lang, 'yourCodeGift', { amount: codeAmount(gift.bytes_per_day, lang), date: formatDate(gift.until, lang) }));
  }
  const d = codes.discount;
  const dEnd = d && Date.parse(d.open_until);
  if (d && d.open && !d.used && dEnd > now) {
    lines.push(localizeDigits(t(lang, 'yourCodeDiscount', { percent: d.pct, date: formatDate(d.open_until, lang) }), lang));
  }
  if (lines.length === 1) lines.push(t(lang, 'yourCodeSupports'));
  return lines;
}
