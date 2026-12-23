import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import { browserLanguage, cityName, formatBytes, formatDate, LANGUAGES, NAMES, pickLanguage, resetText, t } from '../src/i18n.js';
import { PLACES, SITE, STRINGS } from '../src/strings.gen.js';
import { SITE_BASE } from '../src/view.js';
import { build, FROM_APP, places, site } from '../tool/strings.mjs';

test('the extension has the app\'s 19 languages, each with every string', () => {
  assert.equal(LANGUAGES.length, 19);
  assert.deepEqual(Object.keys(NAMES).sort(), [...LANGUAGES].sort());
  // The same languages as the app's language list, by the same names. A
  // language added to the app must be added here too.
  const dart = readFileSync(new URL('../../lib/core/state/locale_state.dart', import.meta.url), 'utf8');
  const picker = dart.match(/supportedLanguages = \{\n([\s\S]*?)\n  \};/)[1];
  const app = Object.fromEntries([...picker.matchAll(/^    '([a-z]{2})': '([^']+)',$/gm)].map((m) => [m[1], m[2]]));
  assert.deepEqual(Object.keys(app).sort(), [...LANGUAGES].sort());
  for (const lang of LANGUAGES) assert.equal(NAMES[lang], app[lang], lang);
  const keys = Object.keys(STRINGS.en);
  for (const lang of LANGUAGES) assert.deepEqual(Object.keys(STRINGS[lang]), keys, lang);
  // The generated file is what the tool makes from today's sources.
  assert.deepEqual(build(), STRINGS);
});

test('the app\'s own words are used where the app has them', () => {
  const fa = JSON.parse(readFileSync(new URL('../../lib/l10n/app_fa.arb', import.meta.url), 'utf8'));
  for (const key of FROM_APP) assert.equal(STRINGS.fa[key], fa[key], key);
});

// Japanese writes "per day" with a digit (1 日の, 1日最大). That names the
// window the allowance refills in, not an amount, and the app's test lets
// it through the same way (_jaPerDay in test/no_policy_numbers_test.dart).
// Any other digit still fails.
const JA_PER_DAY = /(?<!\p{Nd})[1１一]\s?日(?=\s*(?:の|最大|\{))/gu;

test('no string names a number the backend owns', () => {
  // As test/no_policy_numbers_test.dart holds for the app: amounts, hours
  // and days come from the backend and reach a string through a
  // placeholder.
  for (const lang of LANGUAGES) {
    for (const [key, value] of Object.entries(STRINGS[lang])) {
      const text = lang === 'ja' ? value.replace(JA_PER_DAY, '') : value;
      assert.doesNotMatch(text.replace(/\{\w+\}/g, ''), /[0-9۰-۹٠-٩০-৯]/, `${lang} ${key}`);
    }
  }
  // The exception takes only "per day": a count of days stays a failure.
  assert.match('2 日の上限'.replace(JA_PER_DAY, ''), /[0-9]/);
  assert.match('1日以内'.replace(JA_PER_DAY, ''), /[0-9]/);
  assert.doesNotMatch(STRINGS.ja.quotaLimitReached.replace(JA_PER_DAY, ''), /[0-9]/);
});

test('the language follows the person, then the browser, then English', () => {
  assert.equal(browserLanguage('pt-BR'), 'pt');
  assert.equal(browserLanguage('zh_CN'), 'zh');
  assert.equal(browserLanguage('fa'), 'fa');
  assert.equal(browserLanguage('it'), 'en');
  assert.equal(pickLanguage('', 'de'), 'de');
  assert.equal(pickLanguage('ur', 'de'), 'ur');
  assert.equal(pickLanguage('xx', 'de'), 'de');
});

test('amounts are written as the app writes them', () => {
  assert.equal(formatBytes(20 * 2 ** 30, 'en'), '20.0 GB');
  assert.equal(formatBytes(1.5 * 2 ** 30, 'fa'), '۱٫۵ GB');
  assert.equal(formatBytes(300 * 2 ** 20, 'ar'), '٣٠٠ MB');
  // Bengali has its own digits and keeps the full stop, as in the app.
  assert.equal(formatBytes(20 * 2 ** 30, 'bn'), '২০.০ GB');
  assert.equal(formatBytes(300 * 2 ** 20, 'bn'), '৩০০ MB');
  assert.equal(t('en', 'quotaLeftOf', { left: '1.0 GB', limit: '20 GB' }), '1.0 GB of 20 GB left');
});

test('the reset reads in hours, minutes or shortly', () => {
  const now = Date.parse('2026-11-11T12:00:00Z');
  assert.equal(resetText('2026-11-11T17:30:00Z', 'en', now), 'Resets in 5h');
  assert.equal(resetText('2026-11-11T12:20:00Z', 'en', now), 'Resets in 20m');
  assert.equal(resetText('2026-11-11T12:00:30Z', 'en', now), 'Resets shortly');
  assert.equal(resetText(null, 'en', now), '');
  assert.match(resetText('2026-11-11T17:30:00Z', 'fa', now), /۵/);
  assert.match(resetText('2026-11-11T17:30:00Z', 'bn', now), /৫/);
  assert.doesNotMatch(resetText('2026-11-11T17:30:00Z', 'bn', now), /[0-9]/);
});

test('the app\'s city names, every city in every language', () => {
  // The generated file is what the tool reads from the app's table today.
  assert.deepEqual(places(), PLACES);
  const cities = Object.keys(PLACES);
  assert.ok(cities.length > 0);
  const dart = readFileSync(new URL('../../lib/data/place_names.dart', import.meta.url), 'utf8');
  assert.equal(cities.length, (dart.match(/^  '[^']+': \{$/gm) || []).length);
  for (const city of cities) {
    assert.deepEqual(Object.keys(PLACES[city]).sort(), [...LANGUAGES].sort(), city);
    assert.equal(PLACES[city].en, city);
  }
});

test('a city reads as the app names it, and an unknown one as it arrived', () => {
  assert.equal(cityName('Helsinki', 'fa'), 'هلسینکی');
  assert.equal(cityName('nuremberg', 'de'), 'Nürnberg');
  assert.equal(cityName('Helsinki', 'bn'), 'হেলসিঙ্কি');
  assert.equal(cityName('Atlantis', 'fa'), 'Atlantis');
  assert.equal(cityName('', 'fa'), '');
  assert.equal(t('fa', 'placeCityCountry', { city: 'A', country: 'B' }), 'A، B');
});

test('the website\'s languages are the app\'s table, read from site_links.dart', () => {
  // The generated file is what the tool reads from the app's table today.
  const read = site();
  assert.deepEqual({ prefixes: read.prefixes, pages: read.pages }, SITE);
  // The extension's one copy of the address is the app's.
  assert.equal(read.base, SITE_BASE);
  const dart = readFileSync(new URL('../../lib/utils/site_links.dart', import.meta.url), 'utf8');
  const table = dart.match(/^const _sitePrefixes = \{\n([\s\S]*?)^\};$/m)[1];
  assert.equal(Object.keys(SITE.prefixes).length, table.split('\n').filter((l) => l.trim()).length);
  for (const [lang, prefix] of Object.entries(SITE.prefixes)) assert.ok(table.includes(`  '${lang}': '${prefix}',`), lang);
  assert.equal(SITE.prefixes.ar, 'ar-ae');
  assert.equal(SITE.prefixes.zh, 'zh-hans');
  assert.equal('en' in SITE.prefixes, false);
  assert.ok(SITE.pages.includes('/premium'));
});

test('a date reads as the app writes it', () => {
  assert.equal(formatDate('2027-01-21T12:00:00Z', 'en'), 'Jan 21, 2027');
  assert.equal(formatDate('2027-01-21T12:00:00Z', 'fa'), '۱ بهمن ۱۴۰۵');
  assert.doesNotMatch(formatDate('2027-01-21T12:00:00Z', 'ar'), /[0-9]/);
  assert.match(formatDate('2027-01-21T12:00:00Z', 'ur'), /۲۱/);
  // As test/app_date_test.dart has it for the app.
  assert.equal(formatDate('2026-11-08T12:00:00Z', 'bn'), '৮ নভে, ২০২৬');
  assert.equal(formatDate('', 'en'), '');
  assert.equal(formatDate(null, 'en'), '');
  assert.equal(formatDate('soon', 'en'), '');
});
