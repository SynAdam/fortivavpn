// Writes browser/src/strings.gen.js: every string the extension shows, in
// the app's 19 languages, the app's city names, and the website's
// language prefixes. It also writes browser/src/countries.gen.js, the
// app's country names in the same languages.
//
//   node browser/tool/strings.mjs
//
// Most strings are the app's own, read from lib/l10n/app_<lang>.arb, so the
// extension says what the app says in the same words. The few that only the
// extension needs are in browser/messages/<lang>.json. The build refuses a
// language that lacks a string, or a string whose placeholders differ from
// the English one, so no language falls behind the others.
//
// The city names are the app's table, read from lib/data/place_names.dart,
// and so are the country names, read from lib/data/country_names.dart
// into browser/src/countries.gen.js, so a place reads the same in the
// popup as on the app's home card, whatever the browser knows of the
// language.
//
// The website's prefix for each language, and the pages it has in every
// language, are the app's table in lib/utils/site_links.dart, so "Buy on
// the website" opens the page the Windows and Mac apps open.

import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const browser = join(here, '..');
const root = join(browser, '..');

export const LANGUAGES = [
  'en', 'ar', 'bn', 'de', 'es', 'fa', 'fr', 'hi', 'id', 'ja',
  'ko', 'pt', 'ru', 'tr', 'uk', 'ur', 'uz', 'vi', 'zh',
];

// The app's strings the extension uses, by their key in the .arb files.
export const FROM_APP = [
  'statusConnected', 'statusConnecting', 'statusDisconnected',
  'connectBtn', 'disconnectBtn', 'errorConnectionFailed',
  'quotaLeftOf', 'quotaUnlimited', 'quotaUsedUp',
  'quotaResetsShortly', 'quotaResetsInHours', 'quotaResetsInMinutes',
  'myServersBlockedWait', 'serverLocation', 'language', 'selectServer',
  'redeemTitle', 'redeemHint', 'redeemApply',
  'redeemInvalid', 'redeemUnknown', 'redeemExpired', 'redeemRevoked',
  'redeemExhausted', 'redeemRateLimited', 'redeemUnavailable',
  'redeemNetwork', 'redeemFailed', 'redeemPromoNoAmount', 'premiumNowOn',
  'redeemSubtitle', 'redeemCancel', 'myServersMoved', 'settings', 'close',
  'placeCityCountry', 'myServersPlaceUnavailable', 'myServersRetry',
  'premiumBuyOnWebsite', 'premiumBuyOnWebsiteHint', 'premiumActiveUntil',
  'firstRunDataTerms', 'firstRunDataTermsLink',
  'quotaLimitReached',
  'eventGiftTitle', 'eventGiftBody', 'eventGiftButton', 'eventGiftAdded',
  'eventGiftWaiting', 'eventGiftGetIt', 'eventGiftTryAgain', 'eventGiftClose',
  'eventGiftQuotaPart',
  'eventGiftPremiumBody', 'eventGiftPremiumAdded', 'eventGiftPremiumUntil',
  'codeTermsTitle', 'yourCodeGift', 'codeDiscountLine', 'codeBuyBy',
  'codeNewSubscribers', 'codeNothingHere', 'codeUntil', 'codeTermsChange',
  'codeEnded', 'codePaused', 'codeNotStarted', 'codeAlreadyUsed',
  'codeOneOnly', 'codeNotEligible', 'codeApplied', 'codeAppliedGift',
  'codeAppliedDiscount', 'yourCodeTitle', 'yourCodeDiscount', 'yourCodeSupports',
];

// The app's plural messages the extension uses. The popup has no ICU
// messages, so plurals() takes each one apart into its forms.
export const PLURALS_FROM_APP = ['eventGiftDays'];

const placeholders = (s) => [...s.matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort().join(',');

export function build() {
  const ownEnglish = JSON.parse(readFileSync(join(browser, 'messages', 'en.json'), 'utf8'));
  const keys = [...FROM_APP, ...Object.keys(ownEnglish)];
  const out = {};
  const problems = [];
  let english;
  for (const lang of LANGUAGES) {
    const arb = JSON.parse(readFileSync(join(root, 'lib', 'l10n', `app_${lang}.arb`), 'utf8'));
    const own = JSON.parse(readFileSync(join(browser, 'messages', `${lang}.json`), 'utf8'));
    const table = {};
    for (const key of FROM_APP) table[key] = arb[key];
    Object.assign(table, own);
    for (const key of keys) {
      const value = table[key];
      if (typeof value !== 'string' || value.trim() === '') {
        problems.push(`${lang}: no string for ${key}`);
        continue;
      }
      // Plural and select messages need ICU, which the popup does not have.
      if (/\{\w+,\s*(plural|select)/.test(value)) problems.push(`${lang}: ${key} is a plural or select message`);
      if (english && placeholders(value) !== placeholders(english[key])) {
        problems.push(`${lang}: ${key} has placeholders {${placeholders(value)}}, English has {${placeholders(english[key])}}`);
      }
    }
    for (const key of Object.keys(own)) {
      if (!(key in ownEnglish)) problems.push(`${lang}: ${key} is not in messages/en.json`);
    }
    if (lang === 'en') english = table;
    out[lang] = Object.fromEntries(keys.map((k) => [k, table[k]]));
  }
  if (problems.length) throw new Error('strings:\n  ' + problems.join('\n  '));
  return out;
}

// plurals reads PLURALS_FROM_APP: each message's forms by language and
// CLDR category ({one: '{days} day', other: '{days} days'}), which tn in
// src/i18n.js picks from. A message is one plural of one number and nothing
// more. This refuses any other shape, an exact form such as =1, which tn
// does not read, and a language without the form "other".
export function plurals() {
  const out = {};
  const problems = [];
  for (const lang of LANGUAGES) {
    const arb = JSON.parse(readFileSync(join(root, 'lib', 'l10n', `app_${lang}.arb`), 'utf8'));
    out[lang] = {};
    for (const key of PLURALS_FROM_APP) {
      const message = /^\{(\w+), plural,((?: (?:zero|one|two|few|many|other)\{(?:[^{}]|\{\w+\})+\})+)\}$/.exec(arb[key] || '');
      if (!message) {
        problems.push(`${lang}: ${key} is not a plural this can read`);
        continue;
      }
      const forms = {};
      for (const [, category, text] of message[2].matchAll(/ (\w+)\{((?:[^{}]|\{\w+\})+)\}/g)) {
        forms[category] = text;
        for (const name of placeholders(text).split(',')) {
          if (name && name !== message[1]) problems.push(`${lang}: ${key} has the placeholder {${name}}`);
        }
      }
      if (!forms.other) problems.push(`${lang}: ${key} has no form "other"`);
      out[lang][key] = forms;
    }
  }
  if (problems.length) throw new Error('plurals:\n  ' + problems.join('\n  '));
  return out;
}

// places reads the app's city table (cityNameTables in
// lib/data/place_names.dart): each city by its English name, then by
// language. The file is in dart format's shape, one city a block and one
// language a line, and this refuses a file it cannot read whole: a city
// without all 19 languages, or a block it did not take.
export function places() {
  const dart = readFileSync(join(root, 'lib', 'data', 'place_names.dart'), 'utf8');
  const out = {};
  const problems = [];
  const blocks = [...dart.matchAll(/^  '([^'\\]+)': \{\n([\s\S]*?)^  \},$/gm)];
  const opened = dart.match(/^  '[^']+': \{$/gm) || [];
  if (!blocks.length || blocks.length !== opened.length) {
    problems.push(`read ${blocks.length} of ${opened.length} cities`);
  }
  for (const [, city, body] of blocks) {
    const row = {};
    for (const [, lang, name] of body.matchAll(/^    '([a-z]{2})': '([^'\\]+)',$/gm)) row[lang] = name;
    const langs = Object.keys(row).sort().join(',');
    if (langs !== [...LANGUAGES].sort().join(',')) problems.push(`${city}: languages ${langs}`);
    out[city] = row;
  }
  if (problems.length) throw new Error('places:\n  ' + problems.join('\n  '));
  return out;
}

// countries reads the app's country names (countryNameTables in
// lib/data/country_names.dart, from CLDR): each language, then each
// two-letter code. The file is in dart format's shape, one language a
// block and one country a line, and this refuses a file it cannot read
// whole: a line it did not take, a language that is not one of ours, or a
// language whose codes differ from English's.
export function countries() {
  const dart = readFileSync(join(root, 'lib', 'data', 'country_names.dart'), 'utf8');
  const out = {};
  const problems = [];
  const blocks = [...dart.matchAll(/^  '([a-z]{2})': \{\n([\s\S]*?)^  \},$/gm)];
  const opened = dart.match(/^  '[^']+': \{$/gm) || [];
  if (!blocks.length || blocks.length !== opened.length) {
    problems.push(`read ${blocks.length} of ${opened.length} languages`);
  }
  for (const [, lang, body] of blocks) {
    const row = {};
    for (const line of body.split('\n').filter((l) => l.trim())) {
      // A name holds no backslash but the one before an apostrophe.
      const m = /^    '([A-Z]{2})': '((?:[^'\\]|\\')+)',$/.exec(line);
      if (!m) problems.push(`${lang}: a line not read: ${line.trim()}`);
      else row[m[1]] = m[2].replace(/\\'/g, "'");
    }
    out[lang] = row;
  }
  const langs = Object.keys(out).sort().join(',');
  if (langs !== [...LANGUAGES].sort().join(',')) problems.push(`languages ${langs}`);
  const codes = Object.keys(out.en || {}).sort().join(',');
  if (!codes) problems.push('no English names');
  for (const [lang, row] of Object.entries(out)) {
    if (Object.keys(row).sort().join(',') !== codes) problems.push(`${lang}: its codes differ from English's`);
  }
  if (problems.length) throw new Error('countries:\n  ' + problems.join('\n  '));
  return out;
}

// site reads the app's website table (lib/utils/site_links.dart): the
// address, the prefix of each language (_sitePrefixes) and the pages the
// site has in every language (_pagesInEveryLanguage). The file is in dart
// format's shape, one language a line, and this refuses a file it cannot
// read whole: a line of the table it did not take, a language the app does
// not have, or no address.
export function site() {
  const dart = readFileSync(join(root, 'lib', 'utils', 'site_links.dart'), 'utf8');
  const problems = [];
  const table = dart.match(/^const _sitePrefixes = \{\n([\s\S]*?)^\};$/m);
  const lines = table ? table[1].split('\n').filter((l) => l.trim()) : [];
  const prefixes = {};
  for (const line of lines) {
    const m = /^  '([a-z]{2})': '([a-z]{2}(?:-[a-z]+)?)',$/.exec(line);
    if (!m) problems.push(`a line of _sitePrefixes not read: ${line.trim()}`);
    else if (!LANGUAGES.includes(m[1])) problems.push(`${m[1]} is not a language of the app`);
    else prefixes[m[1]] = m[2];
  }
  if (!Object.keys(prefixes).length) problems.push('no _sitePrefixes table');
  const set = dart.match(/^const _pagesInEveryLanguage = \{([^}]*)\};$/m);
  const pages = set ? [...set[1].matchAll(/'(\/[^']*)'/g)].map((m) => m[1]) : [];
  if (!pages.length) problems.push('no _pagesInEveryLanguage');
  const base = dart.match(/Uri\.parse\(\s*'(https:\/\/[a-z0-9.-]+)\$\{prefix/);
  if (!base) problems.push('no address in sitePage');
  if (problems.length) throw new Error('site:\n  ' + problems.join('\n  '));
  return { base: base[1], prefixes, pages };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const strings = build();
  const forms = plurals();
  const cities = places();
  const { prefixes, pages } = site();
  const body =
    '// Written by browser/tool/strings.mjs from lib/l10n, browser/messages,\n' +
    '// lib/data/place_names.dart and lib/utils/site_links.dart. Do not edit;\n' +
    '// run the tool.\n' +
    `export const STRINGS = ${JSON.stringify(strings, null, 1)};\n` +
    `export const PLURALS = ${JSON.stringify(forms, null, 1)};\n` +
    `export const PLACES = ${JSON.stringify(cities, null, 1)};\n` +
    `export const SITE = ${JSON.stringify({ prefixes, pages }, null, 1)};\n`;
  writeFileSync(join(browser, 'src', 'strings.gen.js'), body);
  // Only the popup names countries, so their tables are a file of their
  // own, which the background never loads.
  const names = countries();
  writeFileSync(
    join(browser, 'src', 'countries.gen.js'),
    '// Written by browser/tool/strings.mjs from lib/data/country_names.dart,\n' +
      '// which holds CLDR data used under the Unicode License V3 (its notice is\n' +
      '// in THIRD-PARTY-NOTICES.md). Do not edit; run the tool.\n' +
      // One language a line, which keeps the file small.
      `export const COUNTRIES = {\n${Object.entries(names).map(([k, v]) => ` ${k}: ${JSON.stringify(v)},`).join('\n')}\n};\n`,
  );
  console.log(
    `strings: ${Object.keys(strings.en).length} strings in ${LANGUAGES.length} languages, ` +
      `${Object.keys(cities).length} cities, ${Object.keys(names.en).length} countries, ` +
      `${Object.keys(prefixes).length} site languages`,
  );
}
