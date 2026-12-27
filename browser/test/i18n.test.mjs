import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

import { COUNTRIES } from '../src/countries.gen.js';
import { DATES, INTL_VERSION } from '../src/dates.js';
import {
  browserDates, hasDateData, browserLanguage, cityName, formatBytes, formatDate, LANGUAGES, NAMES, pickLanguage,
  resetText, t, tn, toJalali,
} from '../src/i18n.js';
import { PLACES, PLURALS, SITE, STRINGS } from '../src/strings.gen.js';
import { SITE_BASE } from '../src/view.js';
import { dates, intlVersion, patternProblems, persianMonths } from '../tool/dates.mjs';
import { build, countries, FROM_APP, places, plurals, PLURALS_FROM_APP, site } from '../tool/strings.mjs';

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
  // The generated files are what the tool makes from today's sources.
  assert.deepEqual(build(), STRINGS);
  assert.deepEqual(plurals(), PLURALS);
  assert.deepEqual(countries(), COUNTRIES);
  for (const lang of LANGUAGES) assert.deepEqual(Object.keys(COUNTRIES[lang]), Object.keys(COUNTRIES.en), lang);
});

test('the app\'s own words are used where the app has them', () => {
  const fa = JSON.parse(readFileSync(new URL('../../lib/l10n/app_fa.arb', import.meta.url), 'utf8'));
  for (const key of FROM_APP) assert.equal(STRINGS.fa[key], fa[key], key);
});

test('a plural from the app has the language\'s own form and digits', () => {
  assert.equal(tn('en', 'eventGiftDays', 1), '1 day');
  assert.equal(tn('en', 'eventGiftDays', 7), '7 days');
  assert.equal(tn('fa', 'eventGiftDays', 1), '۱ روز');
  assert.equal(tn('fa', 'eventGiftDays', 7), '۷ روز');
  assert.deepEqual([1, 3, 7, 11, 21].map((n) => tn('ru', 'eventGiftDays', n)), ['1 день', '3 дня', '7 дней', '11 дней', '21 день']);
  assert.equal(tn('ar', 'eventGiftDays', 7), '٧ أيام');
  for (const lang of LANGUAGES) {
    for (const key of PLURALS_FROM_APP) {
      // Every form the language can ask for is there.
      const names = new Intl.PluralRules(lang).resolvedOptions().pluralCategories;
      for (let n = 1; n <= 100; n++) {
        const text = tn(lang, key, n);
        assert.doesNotMatch(text, /[{}]|undefined/, `${lang} ${key} ${n}`);
      }
      assert.ok(PLURALS[lang][key].other, lang);
      for (const form of Object.keys(PLURALS[lang][key])) assert.ok(names.includes(form), `${lang} ${key} ${form}`);
    }
  }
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

// The date in each language as the app writes it (DateFormat.yMMMd of
// intl 0.20.3, and the Iranian calendar for Persian), for 21 January 2027.
const APP_DATES = {
  en: 'Jan 21, 2027', ar: '٢١ يناير ٢٠٢٧', bn: '২১ জানু, ২০২৭', de: '21. Jan. 2027', es: '21 ene 2027',
  fa: '۱ بهمن ۱۴۰۵', fr: '21 janv. 2027', hi: '21 जन॰ 2027', id: '21 Jan 2027', ja: '2027年1月21日',
  ko: '2027년 1월 21일', pt: '21 de jan. de 2027', ru: '21 янв. 2027\u202fг.', tr: '21 Oca 2027',
  uk: '21 січ. 2027\u202fр.', ur: '۲۱ جنوری، ۲۰۲۷', uz: '21-yan, 2027', vi: '21 thg 1, 2027', zh: '2027年1月21日',
};

test('a browser without a language\'s dates writes them from the app\'s data, in every language', () => {
  assert.deepEqual(Object.keys(DATES).sort(), [...LANGUAGES].sort());
  assert.deepEqual(Object.keys(APP_DATES).sort(), [...LANGUAGES].sort());
  for (const lang of LANGUAGES) {
    assert.equal(DATES[lang].months.length, 12, lang);
    // Noon, so the day is the same on every computer's clock.
    assert.equal(formatDate('2027-01-21T12:00:00Z', lang, false), APP_DATES[lang], lang);
    // Node has full locale data, so the browser's own date is the app's,
    // but for the kind of space before "г." and "р.".
    assert.equal(browserDates(lang), true, lang);
    const spaces = (text) => text.replace(/\s/g, ' ');
    assert.equal(spaces(formatDate('2027-01-21T12:00:00Z', lang)), spaces(APP_DATES[lang]), lang);
  }
  // Chrome's Uzbek, as Chrome wrote it before: no month name.
  assert.equal(formatDate('2027-12-05T12:00:00Z', 'uz', false), '5-dek, 2027');
  assert.equal(formatDate('2026-11-08T12:00:00Z', 'bn', false), '৮ নভে, ২০২৬');
  assert.equal(formatDate('soon', 'uz', false), '');
});

test('a browser that has no date data for a language is found out', () => {
  const real = Intl.DateTimeFormat;
  // As Chrome has Uzbek: it says it supports it, and writes the months of
  // CLDR's root.
  const root = function (locale, options) {
    const f = new real('en', options);
    return {
      resolvedOptions: () => ({ ...f.resolvedOptions(), locale: String(locale).split('-u-')[0] }),
      formatToParts: (d) => f.formatToParts(d).map((p) => (p.type === 'month' ? { ...p, value: 'M01' } : p)),
      format: (d) => f.format(d),
    };
  };
  try {
    for (const lang of LANGUAGES) {
      Intl.DateTimeFormat = root;
      assert.equal(hasDateData(lang), false, lang);
      // A browser that knows nothing of the language names another one.
      Intl.DateTimeFormat = function (locale, options) {
        return new real('en-US', options);
      };
      assert.equal(hasDateData(lang), lang === 'en', lang);
    }
    // A browser without the Iranian calendar.
    Intl.DateTimeFormat = function (locale, options) {
      return new real(`${String(locale).split('-u-')[0]}-u-ca-gregory`, options);
    };
    assert.equal(hasDateData('fa'), false);
    assert.equal(hasDateData('uz'), true);
  } finally {
    Intl.DateTimeFormat = real;
  }
});

test('the Iranian calendar is the app\'s and the browser\'s', () => {
  // Every day from 1990 to 2060, against Node's own Persian calendar.
  const persian = new Intl.DateTimeFormat('en-u-ca-persian-nu-latn', { timeZone: 'UTC', year: 'numeric', month: 'numeric', day: 'numeric' });
  for (let at = Date.UTC(1990, 0, 1); at < Date.UTC(2060, 0, 1); at += 86400000) {
    const d = new Date(at);
    const want = Object.fromEntries(persian.formatToParts(at).filter((p) => p.type !== 'literal').map((p) => [p.type, Number.parseInt(p.value, 10)]));
    const got = toJalali(d.getUTCFullYear(), d.getUTCMonth() + 1, d.getUTCDate());
    assert.deepEqual(got, { year: want.year, month: want.month, day: want.day }, d.toISOString());
  }
  // As test/app_date_test.dart has it for the app.
  assert.deepEqual(toJalali(2026, 11, 8), { year: 1405, month: 8, day: 17 });
});

test('the dates of src/dates.js are the app\'s', () => {
  // Persian's months are the app's own (lib/utils/app_date.dart).
  assert.deepEqual(DATES.fa.months, persianMonths());
  // Each pattern holds only what ownDate writes.
  for (const lang of LANGUAGES) assert.deepEqual(patternProblems(DATES[lang].pattern), [], lang);
  // The data is the intl version the app uses. With that intl in the pub
  // cache, the file is what the tool makes from it.
  assert.equal(INTL_VERSION, intlVersion());
  const intl = join(process.env.PUB_CACHE || join(homedir(), '.pub-cache'), 'hosted', 'pub.dev', `intl-${INTL_VERSION}`);
  if (existsSync(intl)) assert.deepEqual(dates(intl), DATES);
});
