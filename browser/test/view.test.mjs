import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import {
  SITE_BASE, buysOnWebsite, cleanCode, clickConnects, codeReady, countryName, faceOf, flagOf, labelParts, leftShare,
  placeName, sitePage, termsLine, unlimitedLine,
} from '../src/view.js';
import { LANGUAGES } from '../src/i18n.js';

const snap = (o) => ({ status: 'off', wanted: false, error: '', ...o });

test('the shield shows the faces of the app\'s button', () => {
  assert.equal(faceOf(snap({})), 'off');
  assert.equal(faceOf(snap({ status: 'connecting', wanted: true })), 'connecting');
  assert.equal(faceOf(snap({ status: 'on', wanted: true })), 'on');
  // Failed, and trying again by itself: amber.
  assert.equal(faceOf(snap({ status: 'failed', wanted: true, error: 'unreachable' })), 'waiting');
  // Out of data: the shield greyed.
  assert.equal(faceOf(snap({ status: 'out_of_data', wanted: true })), 'spent');
  // Another extension holds the proxy setting: red, and a click tries again.
  assert.equal(faceOf(snap({ status: 'other_controls', error: 'other_controls' })), 'failed');
  assert.equal(faceOf(null), 'off');
});

test('a click connects while off, and stops everything else, a connect included', () => {
  assert.equal(clickConnects(snap({})), true);
  assert.equal(clickConnects(snap({ status: 'other_controls' })), true);
  assert.equal(clickConnects(snap({ status: 'connecting', wanted: true })), false);
  assert.equal(clickConnects(snap({ status: 'on', wanted: true })), false);
  assert.equal(clickConnects(snap({ status: 'failed', wanted: true })), false);
  assert.equal(clickConnects(snap({ status: 'out_of_data', wanted: true })), false);
});

test('a label reads as the app reads it: the country, then the place', () => {
  assert.deepEqual(labelParts('Fortiva FI Helsinki'), { region: 'FI', place: 'Helsinki' });
  assert.deepEqual(labelParts('Fortiva 🇩🇪 Nuremberg'), { region: 'DE', place: 'Nuremberg' });
  assert.deepEqual(labelParts('fortiva DE Server'), { region: 'DE', place: 'Server' });
  // A two-letter word that is not in capitals is part of the place.
  assert.deepEqual(labelParts('Fortiva Ho Chi Minh City'), { region: '', place: 'Ho Chi Minh City' });
  assert.deepEqual(labelParts('Test server'), { region: '', place: 'Test server' });
  assert.deepEqual(labelParts(''), { region: '', place: '' });
});

test('a location is its city and its country in the person\'s language', () => {
  assert.equal(placeName('Fortiva FI Helsinki', 'en'), 'Helsinki, Finland');
  // The city from the app's table, as on the app's home card.
  assert.equal(placeName('Fortiva DE Nuremberg', 'de'), 'Nürnberg, Deutschland');
  const finland = countryName('FI', 'fa');
  assert.equal(placeName('Fortiva 🇫🇮 Helsinki', 'fa'), `هلسینکی، ${finland}`);
  // A city the table does not hold stays as it arrived.
  assert.equal(placeName('Fortiva FI Atlantis', 'fa'), `Atlantis، ${finland}`);
  // A city that only repeats its country is said once.
  assert.equal(placeName('Fortiva SG Singapore', 'de'), countryName('SG', 'de'));
  assert.equal(placeName('Test server', 'en'), 'Test server');
  assert.equal(placeName('Fortiva FI', 'en'), 'Finland');
  // Node has the browser's CLDR names; a code it does not know stays a code.
  assert.equal(countryName('FI', 'fa'), new Intl.DisplayNames(['fa'], { type: 'region' }).of('FI'));
  assert.equal(countryName('', 'en'), '');
});

test('a flag is the regional indicator pair of its code', () => {
  assert.equal(flagOf('FI'), '\u{1F1EB}\u{1F1EE}');
  assert.equal(flagOf('fi'), '');
  assert.equal(flagOf(''), '');
});

test('the code field keeps what the app\'s field keeps', () => {
  assert.equal(cleanCode('k7qd-3mwx 9tzb'), 'K7QD-3MWX 9TZB');
  // Persian and Arabic digits become Latin ones.
  assert.equal(cleanCode('abc-۱۲۳-٤٥٦'), 'ABC-123-456');
  assert.equal(cleanCode('a_b.c/d!'), 'ABCD');
  assert.equal(cleanCode('x'.repeat(40)).length, 32);
  assert.equal(codeReady('K7Q'), false);
  assert.equal(codeReady('K7-QD'), true);
  assert.equal(codeReady('- - -'), false);
});

test('the bar shows the share left', () => {
  assert.equal(leftShare({ unlimited: false, limit_bytes: 100, remaining_bytes: 25 }), 25);
  assert.equal(leftShare({ unlimited: false, limit_bytes: 100, remaining_bytes: -5 }), 0);
  assert.equal(leftShare({ unlimited: true }), 0);
  assert.equal(leftShare(null), 0);
});

test('the popup has no hidden element that a display rule shows anyway', () => {
  // Before 2026-11-16 the location row was display: flex, which outranks
  // the hidden attribute, so a new install showed an empty list.
  const css = readFileSync(new URL('../src/popup.css', import.meta.url), 'utf8');
  assert.match(css, /\[hidden\]\s*\{\s*display:\s*none\s*!important;\s*\}/);
});

test('the shield is drawn from the app\'s own pictures', () => {
  const html = readFileSync(new URL('../src/popup.html', import.meta.url), 'utf8');
  const css = readFileSync(new URL('../src/popup.css', import.meta.url), 'utf8');
  const build = readFileSync(new URL('../build.mjs', import.meta.url), 'utf8');
  for (const file of ['shield.webp', 'eyes.png', 'glow.png', 'halo.png']) {
    assert.ok(html.includes(`hero/${file}`) || css.includes(`hero/${file}`), file);
    assert.ok(build.includes(`'${file}'`), `build.mjs copies ${file}`);
  }
});

// What core.js keeps of the backend's answer about Premium (billingOf).
const billing = (o = {}) => ({ enabled: true, codes: true, premium: { active: false, until: '' }, ...o });

test('Buy on the website shows only while sales are on and keys are taken, as on the Windows and Mac apps', () => {
  assert.equal(buysOnWebsite(billing()), true);
  assert.equal(buysOnWebsite(billing({ codes: false })), false);
  assert.equal(buysOnWebsite(billing({ enabled: false })), false);
  assert.equal(buysOnWebsite(billing({ enabled: false, codes: false })), false);
  // No answer, as when the call failed or was never made.
  assert.equal(buysOnWebsite(null), false);
  assert.equal(buysOnWebsite(undefined), false);
  // Premium on does not hide it: a key bought on the site adds days.
  assert.equal(buysOnWebsite(billing({ premium: { active: true, until: '2027-01-21T12:00:00Z' } })), true);
});

test('the website\'s Premium page opens in the popup\'s language, as the app opens it', () => {
  assert.equal(SITE_BASE, 'https://fortivavpn.com');
  assert.equal(sitePage('/premium', 'en'), 'https://fortivavpn.com/premium');
  assert.equal(sitePage('/premium', 'fa'), 'https://fortivavpn.com/fa/premium');
  // The site names these by region.
  assert.equal(sitePage('/premium', 'ar'), 'https://fortivavpn.com/ar-ae/premium');
  assert.equal(sitePage('/premium', 'pt'), 'https://fortivavpn.com/pt-br/premium');
  assert.equal(sitePage('/premium', 'zh'), 'https://fortivavpn.com/zh-hans/premium');
  assert.equal(sitePage('/premium', 'fr'), 'https://fortivavpn.com/fr-fr/premium');
  // A language the site lacks gets the English page at the root.
  assert.equal(sitePage('/premium', 'it'), 'https://fortivavpn.com/premium');
  assert.equal(sitePage('/premium', 'constructor'), 'https://fortivavpn.com/premium');
  // A page the site does not have in every language opens in English.
  assert.equal(sitePage('/download', 'fa'), 'https://fortivavpn.com/download');
  // A test's website on this computer.
  assert.equal(sitePage('/premium', 'fa', 'http://127.0.0.1:4000'), 'http://127.0.0.1:4000/fa/premium');
});

test('with Premium, the allowance names the day it ends, as the app\'s Premium card does', () => {
  const until = '2027-01-21T12:00:00Z';
  const on = billing({ premium: { active: true, until } });
  assert.equal(unlimitedLine(on, 'en'), 'Unlimited data until Jan 21, 2027');
  // Persian on the Iranian calendar, with Persian digits: 1 Bahman 1405.
  assert.equal(unlimitedLine(on, 'fa'), 'حجم نامحدود تا ۱ بهمن ۱۴۰۵');
  assert.match(unlimitedLine(on, 'ar'), /^بيانات غير محدودة حتى ٢١ .+ ٢٠٢٧$/);
  assert.equal(unlimitedLine(on, 'de'), 'Unbegrenztes Datenvolumen bis 21. Jan. 2027');
  // Without an end, with Premium off, or with no answer: Unlimited.
  assert.equal(unlimitedLine(billing({ premium: { active: true, until: '' } }), 'en'), 'Unlimited data');
  assert.equal(unlimitedLine(billing({ premium: { active: false, until } }), 'en'), 'Unlimited data');
  assert.equal(unlimitedLine(null, 'en'), 'Unlimited data');
});

test('the Terms line says what the app\'s first run says, in every language', () => {
  assert.deepEqual(termsLine('en'), { before: 'By continuing you agree to the ', link: 'Terms', after: '' });
  for (const lang of LANGUAGES) {
    const arb = JSON.parse(readFileSync(new URL(`../../lib/l10n/app_${lang}.arb`, import.meta.url), 'utf8'));
    const { before, link, after } = termsLine(lang);
    assert.equal(link, arb.firstRunDataTermsLink, lang);
    assert.equal(before + link + after, arb.firstRunDataTerms.replace('{terms}', arb.firstRunDataTermsLink), lang);
    assert.doesNotMatch(before + after, /\{terms\}/, lang);
  }
  // Where the word order puts the linked words: in the middle, and inside
  // the title marks.
  assert.equal(termsLine('tr').after, "'nı kabul etmiş olursunuz");
  assert.equal(termsLine('zh').before.at(-1), '《');
  assert.equal(termsLine('zh').after, '》');
  // A language the popup lacks says it in English.
  assert.deepEqual(termsLine('it'), termsLine('en'));
});

test('the Terms open in the popup\'s language, as the app opens them', () => {
  assert.equal(sitePage('/terms', 'en'), 'https://fortivavpn.com/terms');
  assert.equal(sitePage('/terms', 'fa'), 'https://fortivavpn.com/fa/terms');
  assert.equal(sitePage('/terms', 'de'), 'https://fortivavpn.com/de/terms');
  // The site names these by region.
  assert.equal(sitePage('/terms', 'ar'), 'https://fortivavpn.com/ar-ae/terms');
  assert.equal(sitePage('/terms', 'fr'), 'https://fortivavpn.com/fr-fr/terms');
  assert.equal(sitePage('/terms', 'pt'), 'https://fortivavpn.com/pt-br/terms');
  assert.equal(sitePage('/terms', 'zh'), 'https://fortivavpn.com/zh-hans/terms');
  assert.equal(sitePage('/terms', 'it'), 'https://fortivavpn.com/terms');
  // Before the popup has drawn, the line is hidden and links the English page.
  const html = readFileSync(new URL('../src/popup.html', import.meta.url), 'utf8');
  assert.match(html, /<p id="terms" class="terms" hidden>/);
  assert.match(html, /<a id="termsLink" href="https:\/\/fortivavpn\.com\/terms" target="_blank" rel="noopener">/);
});
