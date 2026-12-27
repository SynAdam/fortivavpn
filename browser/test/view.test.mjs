import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import { cityName, LANGUAGES, formatDate, isRtl, t } from '../src/i18n.js';
import {
  AGAIN_MS, SITE_BASE, answerOf, buysOnWebsite, cleanCode, clickConnects, codeAppliedLine, codeReady, codeTermsLines,
  countryName, faceOf, flagOf, giftAmount, giftEnd, giftPart, giftPremiumEnd, giftView, giftWords, headlineKey, isSnapshot, labelParts,
  leftShare, looksLikeKey, placeName, shownQuota, sitePage, spentOf, spentWords, termsLine, unlimitedLine, yourCodeLines,
} from '../src/view.js';
import { giftArt } from '../src/gift_art.js';
import { GIFT_PICTURES, giftOf } from '../src/core.js';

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

test('only a state from the background is drawn, never a message that got no answer', () => {
  for (const status of ['off', 'connecting', 'on', 'failed', 'out_of_data', 'other_controls']) assert.equal(isSnapshot(snap({ status })), true);
  // The background's answer to a failed step keeps its status.
  assert.equal(isSnapshot(snap({ status: 'failed', error: 'network' })), true);
  // send in popup.js gives {} when no answer came, and the background
  // answers an error it caught with an error and no status.
  assert.equal(isSnapshot({}), false);
  assert.equal(isSnapshot({ error: 'Could not establish connection. Receiving end does not exist.' }), false);
  assert.equal(isSnapshot(null), false);
  assert.equal(isSnapshot(undefined), false);
  assert.equal(isSnapshot({ status: '' }), false);
  assert.equal(isSnapshot({ ok: true, kind: 'premium' }), false);
  // Drawn, {} would read as off, and a click would connect: the popup said
  // "Not connected" while the browser still went through the proxy.
  assert.equal(clickConnects({}), true);
});

// A background that answers after failing first times: each failure is
// thrown, as Firefox rejects a message no background took, or gives
// nothing, as for a listener that went away.
function flaky(failures) {
  const sent = [];
  const send = async (message) => {
    sent.push(message);
    const f = failures.shift();
    if (f === 'throw') throw new Error('Could not establish connection. Receiving end does not exist.');
    if (f === 'empty') return undefined;
    return { status: 'off', type: message.type };
  };
  return { sent, send };
}

test('a message that got no answer is sent again, and gives {} after the last wait', async () => {
  const slept = [];
  const sleep = async (ms) => { slept.push(ms); };
  let b = flaky(['throw', 'empty']);
  assert.deepEqual(await answerOf(b.send, { type: 'disconnect' }, AGAIN_MS, sleep), { status: 'off', type: 'disconnect' });
  assert.equal(b.sent.length, 3);
  assert.deepEqual(slept, [250, 500]);

  slept.length = 0;
  b = flaky(['throw', 'throw', 'empty', 'throw', 'throw']);
  assert.deepEqual(await answerOf(b.send, { type: 'state' }, AGAIN_MS, sleep), {});
  assert.equal(b.sent.length, 4);
  assert.deepEqual(slept, [250, 500, 1000]);

  // A code is sent once (send in popup.js gives it no waits).
  slept.length = 0;
  b = flaky(['throw']);
  assert.deepEqual(await answerOf(b.send, { type: 'redeem', code: 'X' }, [], sleep), {});
  assert.equal(b.sent.length, 1);
  assert.deepEqual(slept, []);

  // An answer that came is not sent again.
  b = flaky([]);
  assert.deepEqual(await answerOf(b.send, { type: 'state' }, AGAIN_MS, sleep), { status: 'off', type: 'state' });
  assert.equal(b.sent.length, 1);
});

// A day's allowance used up, as the backend sends it: blocked, nothing
// left, and the reset 9 hours and some minutes ahead of NOW.
const NOW = Date.parse('2026-12-22T15:00:00Z');
const SPENT = {
  unlimited: false, limit_bytes: 2 ** 30, used_bytes: 2 ** 30, remaining_bytes: 0, blocked: true,
  resets_at: new Date(NOW + 9 * 3600e3 + 20 * 60e3).toISOString(),
};
const LEFT = { unlimited: false, limit_bytes: 2 ** 30, used_bytes: 0, remaining_bytes: 2 ** 30, blocked: false, resets_at: SPENT.resets_at };

test('turned off with the allowance used up, the popup says so before any click', () => {
  // Turned off, or never turned on, and the refresh brought a spent quota:
  // until now the shield was dark and the headline said Not connected.
  const off = snap({ quota: SPENT });
  assert.equal(spentOf(off, NOW), true);
  assert.equal(faceOf(off, NOW), 'spent');
  assert.equal(t('en', headlineKey(faceOf(off, NOW))), 'Daily data used up');
  // The card says when it resets, and the line under the headline says
  // nothing more, as the app's home has only its status line there.
  assert.deepEqual(spentWords(off.quota, 'en', NOW), {
    card: 'Daily limit reached',
    reset: 'Resets in 9h',
    message: '',
  });
  // Under an hour, in minutes, as the app's card writes it.
  assert.equal(spentWords({ ...SPENT, resets_at: new Date(NOW + 25 * 60e3).toISOString() }, 'en', NOW).reset, 'Resets in 25m');
  // A failed connect that is not tried again, and a status out_of_data
  // with no quota kept, look the same.
  assert.equal(faceOf(snap({ status: 'failed', error: 'network', quota: SPENT }), NOW), 'spent');
  assert.equal(faceOf(snap({ status: 'out_of_data' })), 'spent');
  // On while it waits for the reset: as before.
  assert.equal(faceOf(snap({ status: 'out_of_data', wanted: true, quota: SPENT }), NOW), 'spent');
  assert.equal(t('en', headlineKey('spent')), 'Daily data used up');
});

test('the used-up words come from the app in every language', () => {
  for (const lang of ['en', 'fa', 'ar', 'ru', 'zh']) {
    const words = spentWords(SPENT, lang, NOW);
    assert.equal(words.card, t(lang, 'quotaLimitReached'), lang);
    assert.equal(spentWords({ ...SPENT, resets_at: null }, lang, NOW).reset, t(lang, 'myServersBlockedWait'), lang);
    assert.notEqual(t(lang, 'quotaLeftOf', { left: '0 B', limit: '1.0 GB' }), 'quotaLeftOf', lang);
    assert.notEqual(t(lang, 'quotaUsedUp'), 'quotaUsedUp', lang);
  }
  // Persian digits in the reset, as the app writes them.
  assert.equal(spentWords(SPENT, 'fa', NOW).reset, t('fa', 'quotaResetsInHours', { hours: '۹' }));
});

test('with no reset time, the card says the allowance resets by itself, and the line under the headline does not say it again', () => {
  const words = spentWords({ ...SPENT, resets_at: null }, 'en', NOW);
  assert.equal(words.reset, 'Your allowance resets automatically. Check back soon.');
  assert.equal(words.message, '');
  // With no quota kept the card is not there, so the line says it.
  assert.equal(spentWords(null, 'en', NOW).message, 'Your allowance resets automatically. Check back soon.');
});

test('a used-up allowance whose reset has passed since it was fetched reads as refilled, as the app reads a kept answer', () => {
  // Turned off, and the popup's refresh could not reach the backend: the
  // quota kept is yesterday's, fetched 10 hours ago, and its reset was 3
  // hours ago.
  const passed = { ...SPENT, resets_at: new Date(NOW - 3 * 3600e3).toISOString() };
  const fetchedAt = NOW - 10 * 3600e3;
  const stale = snap({ quota: passed, fetchedAt });
  assert.equal(spentOf(stale, NOW), false);
  assert.equal(faceOf(stale, NOW), 'off');
  assert.equal(t('en', headlineKey(faceOf(stale, NOW))), 'Not connected');
  // The whole allowance is back, with no reset time, as the app shows it
  // (DedicatedState.quota).
  assert.deepEqual(shownQuota(passed, fetchedAt, NOW), {
    ...passed, used_bytes: 0, remaining_bytes: 2 ** 30, blocked: false, resets_at: null,
  });
  // A quota kept from before this version has no fetchedAt, and reads the
  // same.
  assert.equal(spentOf(snap({ quota: passed }), NOW), false);
  // Nothing left, and not blocked: the same.
  assert.equal(spentOf(snap({ quota: { ...passed, blocked: false }, fetchedAt }), NOW), false);
  // Fetched after its reset time and still used up: the backend's word,
  // whatever this computer's clock says.
  const fresh = snap({ quota: passed, fetchedAt: NOW - 60e3 });
  assert.equal(spentOf(fresh, NOW), true);
  assert.equal(faceOf(fresh, NOW), 'spent');
  assert.equal(shownQuota(passed, NOW - 60e3, NOW), passed);
  // The reset still ahead, or no reset time at all: used up.
  assert.equal(spentOf(snap({ quota: SPENT, fetchedAt }), NOW), true);
  assert.equal(spentOf(snap({ quota: { ...SPENT, resets_at: null }, fetchedAt }), NOW), true);
  // The background's own finding stays: on and out of data, it connects
  // again by itself once the reset has passed (resumeIfData in core.js).
  assert.equal(spentOf(snap({ status: 'out_of_data', wanted: true, quota: passed, fetchedAt }), NOW), true);
  // Data left, unlimited, or no quota: as it was.
  assert.equal(shownQuota(LEFT, fetchedAt, NOW), LEFT);
  assert.equal(shownQuota(null, fetchedAt, NOW), null);
  assert.equal(shownQuota(undefined, 0, NOW), null);
});

test('the allowance counts as used up by the background\'s rule, also with nothing left and not blocked', () => {
  // core.js outOfData: blocked, or nothing left of a limited allowance.
  // The app looks at blocked only; this rule is the extension's own.
  assert.equal(spentOf(snap({ quota: { ...LEFT, remaining_bytes: 0 } }), NOW), true);
  assert.equal(spentOf(snap({ quota: { ...LEFT, blocked: true } }), NOW), true);
  assert.equal(spentOf(snap({ quota: LEFT }), NOW), false);
  assert.equal(spentOf(snap({ quota: { unlimited: true, limit_bytes: 0, remaining_bytes: 0, blocked: false } }), NOW), false);
  assert.equal(spentOf(snap({}), NOW), false);
  assert.equal(spentOf(null, NOW), false);
  assert.equal(faceOf(snap({ quota: LEFT }), NOW), 'off');
});

test('the used-up look leaves every other face as it was', () => {
  // On, connecting, another extension in control, and amber while it
  // tries again by itself: the allowance does not change those.
  assert.equal(faceOf(snap({ status: 'on', wanted: true, quota: SPENT }), NOW), 'on');
  assert.equal(faceOf(snap({ status: 'connecting', wanted: true, quota: SPENT }), NOW), 'connecting');
  assert.equal(faceOf(snap({ status: 'other_controls', error: 'other_controls', quota: SPENT }), NOW), 'failed');
  assert.equal(faceOf(snap({ status: 'failed', wanted: true, error: 'unreachable', quota: SPENT }), NOW), 'waiting');
  assert.equal(headlineKey('on'), 'statusConnected');
  assert.equal(headlineKey('connecting'), 'statusConnecting');
  for (const face of ['off', 'waiting', 'failed']) assert.equal(headlineKey(face), 'statusDisconnected', face);
});

test('a click does what it did before, whatever the allowance', () => {
  // clickConnects reads this computer's clock, so the reset is ahead of it:
  // with SPENT's fixed time, the allowance would read as refilled once that
  // time has passed, and the test would check nothing.
  const spent = { ...SPENT, resets_at: new Date(Date.now() + 9 * 3600e3).toISOString() };
  assert.equal(faceOf(snap({ quota: spent })), 'spent');
  // Every status, wanted or not: the click with the allowance used up is
  // the click with data left. Off and used up still connects, and the
  // backend says whether the allowance came back.
  for (const status of ['off', 'connecting', 'on', 'failed', 'out_of_data', 'other_controls']) {
    for (const wanted of [false, true]) {
      const before = clickConnects(snap({ status, wanted, quota: LEFT }));
      assert.equal(clickConnects(snap({ status, wanted, quota: spent })), before, `${status} wanted ${wanted}`);
      assert.equal(clickConnects(snap({ status, wanted, quota: null })), before, `${status} wanted ${wanted}, no quota`);
    }
  }
  assert.equal(clickConnects(snap({ quota: spent })), true);
  assert.equal(clickConnects(snap({ status: 'out_of_data', wanted: true, quota: spent })), false);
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
  // The country is the app's name for it, not the browser's.
  assert.equal(countryName('FI', 'fa'), 'فنلاند');
  assert.equal(countryName('fi', 'fa'), 'فنلاند');
  assert.equal(countryName('HK', 'en'), 'Hong Kong');
  // A code the table does not hold stays a code.
  assert.equal(countryName('ZZ', 'en'), 'ZZ');
  assert.equal(countryName('', 'en'), '');
});

test('a country reads in every language as the app names it, whatever the browser knows', () => {
  // The app's table (lib/data/country_names.dart), read as the app reads
  // it: one line a country.
  const dart = readFileSync(new URL('../../lib/data/country_names.dart', import.meta.url), 'utf8');
  const app = (lang, code) => {
    const block = dart.match(new RegExp(`^  '${lang}': \\{\n([\\s\\S]*?)^  \\},$`, 'm'))[1];
    return block.match(new RegExp(`^    '${code}': '(.*)',$`, 'm'))[1].replace(/\\'/g, "'");
  };
  // The countries of the layout test's places, and one with an
  // apostrophe, in every language.
  for (const lang of LANGUAGES) {
    for (const code of ['DE', 'FI', 'NL', 'SG', 'US', 'CI']) assert.equal(countryName(code, lang), app(lang, code), `${lang} ${code}`);
  }
  // Uzbek: Chrome has no Uzbek, and wrote "Xelsinki, Finland".
  assert.equal(placeName('Fortiva FI Helsinki', 'uz'), 'Xelsinki, Finlandiya');
  assert.equal(placeName('Fortiva DE Frankfurt', 'uz'), `${cityName('Frankfurt', 'uz')}, Germaniya`);
  assert.equal(placeName('Fortiva US Ashburn', 'uz'), `${cityName('Ashburn', 'uz')}, Amerika Qo\u02bbshma Shtatlari`);
  // An Intl.DisplayNames that knows no language changes nothing.
  const real = Intl.DisplayNames;
  try {
    Intl.DisplayNames = function () {
      throw new RangeError('no data');
    };
    assert.equal(placeName('Fortiva NL Amsterdam', 'uz'), `${cityName('Amsterdam', 'uz')}, Niderlandiya`);
  } finally {
    Intl.DisplayNames = real;
  }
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
  assert.equal(cleanCode('०९-০৯-０９'), '09-09-09');
  assert.equal(cleanCode('ＡＢ３－ｄ７ｋ　Ｚ'), 'AB3-D7K Z');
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

test('the popup names a Bengali font of Windows and of the Mac', () => {
  const css = readFileSync(new URL('../src/popup.css', import.meta.url), 'utf8');
  const body = css.match(/^body \{[\s\S]*?\n\}/m)[0];
  for (const font of ['"Nirmala UI"', 'Vrinda', '"Kohinoor Bangla"', '"Bangla MN"']) assert.ok(body.includes(font), font);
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

test('the allowance card offers no Premium of its own, as the app\'s spent data card does', () => {
  // The app offers Premium only on its Premium card, apart from the data
  // card. The popup has no such card yet (README, "Not done yet"), and the
  // code sheet keeps "Buy on the website".
  const html = readFileSync(new URL('../src/popup.html', import.meta.url), 'utf8');
  const card = html.match(/<section class="card quota" id="quota" hidden>([\s\S]*?)<\/section>/);
  assert.ok(card, 'the allowance card');
  assert.doesNotMatch(card[1], /<button|<a\b|unlimited/i);
  assert.match(html, /<button id="buyButton"/);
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

// --- an event's gift ---------------------------------------------------------------

// A gift as the snapshot has it (giftFor in core.js): 3 GB a day until the
// evening of 20 January 2027.
const GIFT = { ...giftOf({ id: 7, picture: 'tree', ends_at: '2027-01-20T20:30:00Z', bytes_per_day: 3 * 2 ** 30 }), closed: false };
const LRI = '\u2068';
const PDI = '\u2069';
// The end as this computer's clock reads it, as giftEnd must write it.
const localTime = (when) => {
  const d = new Date(when);
  return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
};

test('the gift takes one place: the card, the waiting line once closed, or the added line once taken', () => {
  assert.equal(giftView(null), 'none');
  assert.equal(giftView(GIFT), 'card');
  assert.equal(giftView({ ...GIFT, closed: true }), 'waiting');
  assert.equal(giftView({ ...GIFT, claimed: true }), 'added');
  assert.equal(giftView({ ...GIFT, claimed: true, closed: true }), 'added');
});

test('the gift reads as an allowance is written, in the language\'s digits', () => {
  assert.equal(giftAmount(3 * 2 ** 30, 'en'), '3 GB');
  assert.equal(giftAmount(3 * 2 ** 30, 'fa'), '۳ GB');
  assert.equal(giftAmount(1.5 * 2 ** 30, 'en'), '1.5 GB');
  assert.equal(giftAmount(1.5 * 2 ** 30, 'fa'), '۱٫۵ GB');
  assert.equal(giftAmount(500 * 2 ** 20, 'en'), '500 MB');
  assert.equal(giftAmount(500 * 2 ** 20, 'bn'), '৫০০ MB');
});

test('the event\'s end reads as a date and a time on this computer\'s clock', () => {
  const ends = '2027-01-20T20:30:00Z';
  assert.equal(giftEnd(ends, 'en'), `${formatDate(ends, 'en')} ${localTime(ends)}`);
  const fa = giftEnd(ends, 'fa');
  assert.doesNotMatch(fa, /[0-9]/);
  assert.ok(fa.startsWith(formatDate(ends, 'fa')));
  assert.equal(giftEnd('soon', 'en'), '');
});

test('without the team\'s words, the card has the app\'s words in the popup\'s language and direction', () => {
  const en = giftWords(GIFT, 'en');
  const date = giftEnd(GIFT.endsAt, 'en');
  assert.deepEqual(en.title, { text: 'A gift for you', dir: 'ltr' });
  assert.deepEqual(en.body, { text: `Get 3 GB of extra data every day until ${date}.`, dir: 'ltr' });
  assert.deepEqual(en.button, { text: 'Get your gift', dir: 'ltr' });
  assert.deepEqual(en.added, { text: `Gift added: 3 GB of extra data a day until ${date}.`, dir: 'ltr' });
  // Right to left, each value kept whole.
  for (const lang of ['fa', 'ar', 'ur']) {
    const words = giftWords(GIFT, lang);
    for (const part of Object.values(words)) assert.equal(part.dir, 'rtl', lang);
    assert.ok(words.body.text.includes(`${LRI}${giftAmount(GIFT.bytesPerDay, lang)}${PDI}`), lang);
    assert.ok(words.body.text.includes(`${LRI}${giftEnd(GIFT.endsAt, lang)}${PDI}`), lang);
    assert.equal(words.title.text, t(lang, 'eventGiftTitle'));
  }
});

test('the team\'s words come first when they are in the popup\'s language, and an empty part is the app\'s', () => {
  const text = { language: 'fa', title: 'هدیه یلدا', body: '{amount} هر روز تا {date}', button: '', added: '' };
  const words = giftWords({ ...GIFT, text }, 'fa');
  assert.deepEqual(words.title, { text: 'هدیه یلدا', dir: 'rtl' });
  const amount = `${LRI}${giftAmount(GIFT.bytesPerDay, 'fa')}${PDI}`;
  assert.deepEqual(words.body, { text: `${amount} هر روز تا ${LRI}${giftEnd(GIFT.endsAt, 'fa')}${PDI}`, dir: 'rtl' });
  // The parts the team left empty are the popup's own.
  assert.deepEqual(words.button, { text: t('fa', 'eventGiftButton'), dir: 'rtl' });
  assert.equal(words.added.text, giftWords(GIFT, 'fa').added.text);
  // English words, sent to a Firefox that named no language, are left out
  // of a Persian popup, and the app's Persian words take their place.
  const en = { language: 'en', title: 'Happy New Year', body: 'Take {amount}', button: 'Take it', added: 'Taken' };
  assert.deepEqual(giftWords({ ...GIFT, text: en }, 'fa'), giftWords(GIFT, 'fa'));
  assert.deepEqual(giftWords({ ...GIFT, text: en }, 'en').title, { text: 'Happy New Year', dir: 'ltr' });
  assert.deepEqual(giftWords({ ...GIFT, text: en }, 'en').body, { text: 'Take 3 GB', dir: 'ltr' });
});

test('every language has the card\'s words, filled, with no word for "refill"', () => {
  for (const lang of LANGUAGES) {
    const words = giftWords(GIFT, lang);
    for (const [part, { text, dir }] of Object.entries(words)) {
      assert.ok(text.trim(), `${lang} ${part}`);
      assert.doesNotMatch(text, /\{\w+\}/, `${lang} ${part}`);
      assert.equal(dir, isRtl(lang) ? 'rtl' : 'ltr');
    }
    for (const key of ['eventGiftWaiting', 'eventGiftGetIt', 'eventGiftTryAgain', 'eventGiftClose']) assert.ok(t(lang, key).trim(), `${lang} ${key}`);
    assert.ok(giftPart({ unlimited: false, event_gift_bytes: 2 ** 30 }, lang).trim(), lang);
  }
  for (const key of ['eventGiftBody', 'eventGiftAdded', 'eventGiftQuotaPart', 'eventGiftWaiting']) assert.doesNotMatch(t('en', key), /refill/i);
});

// The gift of a browser with Premium: 7 more days of it, and no data.
const PREMIUM_GIFT = { ...giftOf({ id: 7, picture: 'tree', ends_at: '2027-01-20T20:30:00Z', bytes_per_day: 0, premium_days: 7 }), closed: false };
const premiumUntil = (until) => ({ enabled: true, codes: false, premium: { active: true, until } });

test('a gift of Premium days says how many, and that they start after the current Premium', () => {
  assert.equal(giftView(PREMIUM_GIFT), 'card');
  assert.equal(giftView({ ...PREMIUM_GIFT, claimed: true }), 'added');
  const date = giftEnd(PREMIUM_GIFT.endsAt, 'en');
  const en = giftWords(PREMIUM_GIFT, 'en');
  assert.deepEqual(en, {
    title: { text: 'A gift for you', dir: 'ltr' },
    body: { text: `Get 7 days of Premium, added after your current Premium ends. Take the gift by ${date}.`, dir: 'ltr' },
    button: { text: 'Get your gift', dir: 'ltr' },
    added: { text: 'Gift added: 7 days of Premium.', dir: 'ltr' },
  });
  assert.equal(giftWords({ ...PREMIUM_GIFT, premiumDays: 1 }, 'en').added.text, 'Gift added: 1 day of Premium.');
  const fa = giftWords(PREMIUM_GIFT, 'fa');
  assert.equal(fa.added.text, `هدیه اضافه شد: ${LRI}۷ روز${PDI} پریمیوم.`);
  assert.equal(fa.added.dir, 'rtl');
  // The team's words, with the days and the date filled in.
  const text = { language: 'fa', title: 'هدیه یلدا', body: '{days} پریمیوم تا {date}', button: '', added: '' };
  assert.equal(giftWords({ ...PREMIUM_GIFT, text }, 'fa').body.text, `${LRI}۷ روز${PDI} پریمیوم تا ${LRI}${giftEnd(PREMIUM_GIFT.endsAt, 'fa')}${PDI}`);
});

test('every language has the words of Premium days, filled, for each plural form', () => {
  for (const lang of LANGUAGES) {
    for (const premiumDays of [1, 2, 3, 7, 11, 21, 30]) {
      const words = giftWords({ ...PREMIUM_GIFT, premiumDays }, lang);
      for (const [part, { text, dir }] of Object.entries(words)) {
        assert.ok(text.trim(), `${lang} ${part}`);
        assert.doesNotMatch(text, /[{}]|undefined/, `${lang} ${part}`);
        assert.equal(dir, isRtl(lang) ? 'rtl' : 'ltr');
      }
    }
    const end = giftPremiumEnd({ ...PREMIUM_GIFT, claimed: true }, premiumUntil('2027-02-14T09:00:00Z'), lang);
    assert.ok(end.includes(formatDate('2027-02-14T09:00:00Z', lang)), lang);
    assert.doesNotMatch(end, /[{}]/, lang);
  }
});

test('the row under the added line has the new end of Premium, and only for Premium days', () => {
  const until = '2027-02-14T09:00:00Z';
  assert.equal(giftPremiumEnd(PREMIUM_GIFT, premiumUntil(until), 'en'), 'Your Premium now runs until Feb 14, 2027.');
  assert.equal(giftPremiumEnd(PREMIUM_GIFT, premiumUntil(until), 'fa'), `پریمیوم شما حالا تا ${LRI}۲۵ بهمن ۱۴۰۵${PDI} فعال است.`);
  assert.equal(giftPremiumEnd(GIFT, premiumUntil(until), 'en'), '');
  assert.equal(giftPremiumEnd(null, premiumUntil(until), 'en'), '');
  // No answer about Premium, no Premium in it, or no day.
  for (const billing of [null, undefined, {}, { premium: { active: false, until } }, premiumUntil('')]) {
    assert.equal(giftPremiumEnd(PREMIUM_GIFT, billing, 'en'), '', JSON.stringify(billing));
  }
});

test('the allowance names the gift in it apart, only while it holds one', () => {
  assert.equal(giftPart({ unlimited: false, limit_bytes: 4 * 2 ** 30, event_gift_bytes: 3 * 2 ** 30 }, 'en'), 'Includes a 3 GB daily gift');
  assert.ok(giftPart({ unlimited: false, event_gift_bytes: 3 * 2 ** 30 }, 'fa').includes(`${LRI}۳ GB${PDI}`));
  for (const quota of [null, { unlimited: false }, { unlimited: false, event_gift_bytes: 0 }, { unlimited: false, event_gift_bytes: '3' },
    { unlimited: true, event_gift_bytes: 3 * 2 ** 30 }]) {
    assert.equal(giftPart(quota, 'en'), '', JSON.stringify(quota));
  }
});

test('each picture is drawn in the app\'s colours on its grid, and an unknown one as the gift', () => {
  const palette = new Set(['#f0be67', '#f26b4a', '#ff9478', '#6cd5b3', '#9ae6cc', '#2e9c7c', '#95c4e7', '#edf0f3', '#cdd1d6', '#8a9197', '#232930', 'none']);
  const drawn = new Set();
  for (const name of GIFT_PICTURES) {
    const shapes = giftArt(name);
    // The disc behind it first, as in the app.
    assert.deepEqual(shapes[0], ['circle', { cx: 50, cy: 50, r: 48, fill: '#232930' }]);
    assert.ok(shapes.length > 3, name);
    for (const [tag, attrs] of shapes) {
      assert.ok(['circle', 'ellipse', 'rect', 'line', 'path'].includes(tag), `${name} ${tag}`);
      for (const key of ['fill', 'stroke']) if (key in attrs) assert.ok(palette.has(attrs[key]), `${name} ${attrs[key]}`);
      for (const key of ['cx', 'cy', 'x', 'y', 'x1', 'y1', 'x2', 'y2']) {
        if (key in attrs) assert.ok(attrs[key] >= 0 && attrs[key] <= 100, `${name} ${key} ${attrs[key]}`);
      }
      if (tag === 'path') assert.match(attrs.d, /^M[\d. LQZ-]+$/);
    }
    drawn.add(JSON.stringify(shapes));
  }
  assert.equal(drawn.size, GIFT_PICTURES.length, 'six pictures, each its own');
  for (const name of ['comet', '', undefined, 'constructor', '__proto__']) assert.deepEqual(giftArt(name), giftArt('gift'), String(name));
});

// A creator's code, as the backend's preview sends it (backend #1015).
const preview = (o = {}) => ({
  code: 'ALIHADI',
  state: 'active',
  mode: 'on',
  terms: {
    until: '2027-01-31T12:00:00Z',
    benefits: [
      { kind: 'data_gift', mb_per_day: 1024, days: 30 },
      { kind: 'discount', pct: 30, periods: { monthly: 3 }, claim_days: 30, new_subscribers_only: true },
    ],
    not_here: [],
  },
  next: null,
  ends_at: '2027-01-31T12:00:00Z',
  can_use: true,
  reason: null,
  ...o,
});

test('a creator\'s code shows its terms and end date before it is applied', () => {
  const now = Date.parse('2026-12-24T12:00:00Z');
  assert.deepEqual(codeTermsLines(preview(), 'en', now), [
    '1 GB more data a day until Jan 23, 2027',
    '30% off Premium',
    'Buy Premium by Jan 23, 2027 to get the discount.',
    'Only if you never had Premium.',
    'You can enter this code until Jan 31, 2027.',
  ]);
  assert.deepEqual(codeTermsLines(preview({ state: 'paused', can_use: false, reason: 'paused' }), 'en', now).slice(-2), [
    'You can enter this code until Jan 31, 2027.',
    'This code is paused. Try again later.',
  ]);
  const ended = codeTermsLines(preview({ state: 'ended', can_use: false, reason: 'ended' }), 'en', now);
  assert.equal(ended.at(-1), 'This code has ended.');
  assert.equal(ended.some((l) => l.startsWith('You can enter')), false);
  assert.deepEqual(
    codeTermsLines(preview({ terms: { benefits: [] }, next: { from: '2027-02-01T12:00:00Z' } }), 'en', now),
    [
      'This code adds nothing on this device. Entering it supports its creator.',
      'You can enter this code until Jan 31, 2027.',
      'Its terms change on Feb 1, 2027.',
    ],
  );
  // Every language has every line.
  for (const lang of LANGUAGES) {
    for (const line of codeTermsLines(preview(), lang, now)) assert.doesNotMatch(line, /\{/);
  }
});

test('while the backend gives nothing (shadow), a code\'s terms promise nothing', () => {
  const now = Date.parse('2026-12-24T12:00:00Z');
  for (const mode of ['shadow', 'off', undefined]) {
    assert.deepEqual(codeTermsLines(preview({ mode }), 'en', now), ['You can enter this code until Jan 31, 2027.'], String(mode));
    assert.deepEqual(
      codeTermsLines(preview({ mode, terms: { benefits: [] } }), 'en', now),
      ['You can enter this code until Jan 31, 2027.'],
      String(mode),
    );
  }
});

test('an applied creator\'s code says what it gave', () => {
  assert.equal(
    codeAppliedLine({ gift: { bytes_per_day: 2 ** 30, until: '2027-01-22T12:00:00Z' } }, 'en'),
    'Code applied. 1 GB more data a day until Jan 22, 2027.',
  );
  assert.equal(codeAppliedLine({ gift: null, discount: null }, 'en'), 'Code applied.');
  assert.equal(looksLikeKey('K7QD-3MWX-9TZB-H2CF'), true);
  assert.equal(looksLikeKey('ALIHADI'), false);
});

test('"Your code" shows the gift and the discount while they last', () => {
  const now = Date.parse('2026-12-24T12:00:00Z');
  const codes = {
    code: 'ALIHADI',
    gift: { bytes_per_day: 2 ** 30, until: '2027-01-22T12:00:00Z' },
    discount: { pct: 30, open_until: '2027-01-22T12:00:00Z', open: true, used: false },
  };
  assert.deepEqual(yourCodeLines(codes, 'en', now), [
    'Your code: ALIHADI',
    '1 GB more data a day until Jan 22, 2027',
    '30% off Premium until Jan 22, 2027',
  ]);
  assert.deepEqual(yourCodeLines(codes, 'en', Date.parse('2027-02-01T00:00:00Z')), [
    'Your code: ALIHADI',
    'You support this code\'s creator.',
  ]);
  assert.deepEqual(yourCodeLines(null, 'en', now), []);
});
