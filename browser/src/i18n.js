// The extension's languages: the app's 19, chosen as the app chooses. The
// person's own choice comes first, then the browser's language, then
// English.

import { DATES } from './dates.js';
import { PLACES, PLURALS, STRINGS } from './strings.gen.js';

export const LANGUAGES = Object.keys(STRINGS);

// Each language by its own name, as the app's language list writes it
// (lib/core/state/locale_state.dart).
export const NAMES = {
  en: 'English', ar: 'العربية', bn: 'বাংলা', de: 'Deutsch', es: 'Español',
  fa: 'فارسی', fr: 'Français', hi: 'हिन्दी', id: 'Bahasa Indonesia', ja: '日本語',
  ko: '한국어', pt: 'Português', ru: 'Русский', tr: 'Türkçe', uk: 'Українська',
  ur: 'اردو', uz: 'Oʻzbekcha', vi: 'Tiếng Việt', zh: '简体中文',
};

const RTL = new Set(['ar', 'fa', 'ur']);

export function isRtl(lang) {
  return RTL.has(lang);
}

// browserLanguage maps the browser's language ("pt-BR", "zh_CN", "fa") to
// one of ours, or English.
export function browserLanguage(ui) {
  const code = String(ui || '').toLowerCase().split(/[-_]/)[0];
  return code in STRINGS ? code : 'en';
}

export function pickLanguage(choice, ui) {
  return choice && choice in STRINGS ? choice : browserLanguage(ui);
}

// t is the string key in lang, with each {name} replaced from params.
// English stands in for nothing missing: the build refuses that.
export function t(lang, key, params = {}) {
  const table = STRINGS[lang] || STRINGS.en;
  const text = table[key] ?? STRINGS.en[key] ?? key;
  return text.replace(/\{(\w+)\}/g, (m, name) => (name in params ? String(params[name]) : m));
}

// tn is the plural string key in lang for the number n, which stands in
// for its one placeholder, in lang's digits. The form is the language's own
// (Intl.PluralRules), as in the app. A browser that knows nothing of lang
// may name a form it does not have, which reads as "other".
export function tn(lang, key, n) {
  const forms = (PLURALS[lang] || PLURALS.en)[key];
  const text = forms[new Intl.PluralRules(lang).select(n)] ?? forms.other;
  return localizeDigits(text.replace(/\{\w+\}/g, String(n)), lang);
}

// The app's city names by their English name, read without regard to case
// (PlaceNames in lib/utils/places.dart).
const CITIES = new Map(Object.entries(PLACES).map(([city, names]) => [city.toLowerCase(), names]));

// cityName is a city in lang, as the app names it. A city the app's table
// does not hold stays as it arrived.
export function cityName(city, lang) {
  const names = CITIES.get(String(city || '').trim().toLowerCase());
  if (!names) return String(city || '');
  return names[lang] || names.en || String(city);
}

// The digits of the languages that have their own, as the app writes them
// (NumberLocalizer in lib/utils/number_localizer.dart).
const DIGITS = {
  fa: '۰۱۲۳۴۵۶۷۸۹',
  ar: '٠١٢٣٤٥٦٧٨٩',
  ur: '۰۱۲۳۴۵۶۷۸۹',
  bn: '০১২৩৪৫৬৭৮৯',
};

// The languages whose amounts take the momayyez as the decimal mark.
// Bengali keeps the full stop between its digits.
const MOMAYYEZ = new Set(['fa', 'ar', 'ur']);

// localizeDigits writes the digits of text in lang's own digits. For an
// amount, the decimal point between two digits becomes the momayyez as
// well, which the app uses for Persian, Arabic and Urdu.
export function localizeDigits(text, lang, amount = false) {
  const digits = DIGITS[lang];
  if (!digits) return text;
  let out = amount && MOMAYYEZ.has(lang) ? text.replace(/(?<=\d)\.(?=\d)/g, '٫') : text;
  return out.replace(/\d/g, (d) => digits[+d]);
}

// formatBytes is the app's QuotaCard.formatBytes, in lang's digits.
export function formatBytes(bytes, lang) {
  const n = Number(bytes) || 0;
  let text;
  if (n >= 2 ** 30) text = `${(n / 2 ** 30).toFixed(1)} GB`;
  else if (n >= 2 ** 20) text = `${Math.round(n / 2 ** 20)} MB`;
  else if (n >= 2 ** 10) text = `${Math.round(n / 2 ** 10)} KB`;
  else text = `${n} B`;
  return localizeDigits(text, lang, true);
}

// formatDate is a day as the app writes it (appDate in
// lib/utils/app_date.dart): the language's short date with the month's
// name, on this computer's calendar, in the language's own digits. Persian
// is on the Iranian calendar, as in the app. '' for no date.
//
// The browser writes it when it has the language's date data. When it has
// none, the extension writes it from the app's own data (src/dates.js):
// Chrome, for one, has no Uzbek and wrote "2027 M01 21" for "21-yan, 2027".
// browserDates says which.
export function formatDate(when, lang, browser = browserDates(lang)) {
  const at = Date.parse(when);
  if (!Number.isFinite(at)) return '';
  const text = browser
    ? new Intl.DateTimeFormat(dateLocale(lang), { year: 'numeric', month: 'short', day: 'numeric' }).format(at)
    : ownDate(new Date(at), lang);
  return localizeDigits(text, lang);
}

const dateLocale = (lang) => (lang === 'fa' ? 'fa-u-ca-persian' : lang);

// browserDates says whether the browser has the date data of lang. A
// browser that knows nothing of lang resolves it to another language, and
// one without the Iranian calendar to another calendar. Chrome is subtler:
// it says it supports Uzbek (supportedLocalesOf, resolvedOptions), but
// has only the data every language falls back to (CLDR's root), whose
// short months are "M01" to "M12". So the month itself is read too.
const known = new Map();
export function browserDates(lang) {
  if (!known.has(lang)) known.set(lang, hasDateData(lang));
  return known.get(lang);
}

const ROOT_MONTH = /^M\d+$/;

// hasDateData is browserDates without the memory.
export function hasDateData(lang) {
  try {
    const format = new Intl.DateTimeFormat(dateLocale(lang), { month: 'short', timeZone: 'UTC' });
    const { locale, calendar } = format.resolvedOptions();
    if (locale.split('-')[0] !== lang) return false;
    if (lang === 'fa' && calendar !== 'persian') return false;
    const month = format.formatToParts(Date.UTC(2027, 0, 15, 12)).find((p) => p.type === 'month');
    return !!month && !ROOT_MONTH.test(month.value.trim());
  } catch {
    return false;
  }
}

// ownDate writes date as the app does, from src/dates.js: the language's
// pattern (d the day, M the month's number, MMM its short name, y the
// year, and quoted words as they are), on the Iranian calendar for
// Persian.
export function ownDate(date, lang) {
  const data = DATES[lang] || DATES.en;
  let year = date.getFullYear();
  let month = date.getMonth() + 1;
  let day = date.getDate();
  if (data.calendar === 'persian') ({ year, month, day } = toJalali(year, month, day));
  return data.pattern.replace(/'([^']*)'|d+|M+|y+/g, (token, quoted) => {
    if (quoted !== undefined) return quoted;
    if (token[0] === 'd') return String(day);
    if (token[0] === 'y') return String(year);
    return token.length >= 3 ? data.months[month - 1] : String(month);
  });
}

// toJalali is the Iranian calendar date of the Gregorian date gy-gm-gd,
// as the app works it out (toJalali in lib/utils/app_date.dart). The year
// starts on Nowruz, 1 Farvardin, which the break table places on 20, 21
// or 22 March. The first six months have 31 days, the next five 30, and
// the last 29, or 30 in a leap year.
export function toJalali(gy, gm, gd) {
  const date = Date.UTC(gy, gm - 1, gd);
  let year = gy - 621;
  let start = nowruz(year);
  if (date < start) {
    year -= 1;
    start = nowruz(year);
  }
  let left = Math.round((date - start) / 86400000);
  let month = 1;
  for (const length of MONTH_LENGTHS) {
    if (left < length) break;
    left -= length;
    month++;
  }
  return { year, month, day: left + 1 };
}

const MONTH_LENGTHS = [31, 31, 31, 31, 31, 31, 30, 30, 30, 30, 30, 30];
// The Iranian years that start a new run of the leap-year rule.
const BREAKS = [-61, 9, 38, 199, 426, 686, 756, 818, 1111, 1181, 1210, 1635, 2060, 2097, 2192, 2262, 2324, 2394, 2456, 3178];
// Integer division and remainder that round toward zero, as in the app.
const div = (a, b) => Math.trunc(a / b);
const mod = (a, b) => a - div(a, b) * b;

// nowruz is the time (UTC midnight) of 1 Farvardin of the Iranian year jy.
function nowruz(jy) {
  const gy = jy + 621;
  let leapJ = -14;
  let jp = BREAKS[0];
  let jump = 0;
  for (let i = 1; i < BREAKS.length; i++) {
    const jm = BREAKS[i];
    jump = jm - jp;
    if (jy < jm) break;
    leapJ += div(jump, 33) * 8 + div(mod(jump, 33), 4);
    jp = jm;
  }
  const n = jy - jp;
  leapJ += div(n, 33) * 8 + div(mod(n, 33) + 3, 4);
  if (mod(jump, 33) === 4 && jump - n === 4) leapJ += 1;
  const leapG = div(gy, 4) - div((div(gy, 100) + 1) * 3, 4) - 150;
  return Date.UTC(gy, 2, 20 + leapJ - leapG);
}

// resetText is when the allowance resets, in the app's words; empty when
// the backend did not say.
export function resetText(resetsAt, lang, now = Date.now()) {
  const at = Date.parse(resetsAt);
  if (!at) return '';
  const minutes = Math.ceil((at - now) / 60000);
  if (minutes <= 1) return t(lang, 'quotaResetsShortly');
  if (minutes < 60) return localizeDigits(t(lang, 'quotaResetsInMinutes', { minutes }), lang);
  return localizeDigits(t(lang, 'quotaResetsInHours', { hours: Math.floor(minutes / 60) }), lang);
}
