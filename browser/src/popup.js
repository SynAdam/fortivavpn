// The popup: the shield that connects, what the extension is doing, the
// location, an event's gift card, the allowance, a Premium code, the
// website that sells one, the language, and the Terms line under the
// shield until it is first pressed.
// Everything it shows comes from the background (core.js snapshot), and
// every number from the backend.

import { onThisComputer } from './api.js';
import { LANGUAGES, NAMES, formatBytes, isRtl, pickLanguage, resetText, t } from './i18n.js';
import { outOfData } from './core.js';
import {
  AGAIN_MS, SITE_BASE, answerOf, buysOnWebsite, cleanCode, clickConnects, codeAppliedLine, codeReady, codeRefusal,
  codeTermsLines, faceOf, flagOf, giftPart, giftPremiumEnd, giftView, giftWords, headlineKey, isSnapshot, labelParts, leftShare,
  looksLikeKey, placeName, shownQuota, sitePage, spentWords, termsLine, unlimitedLine, yourCodeLines,
} from './view.js';
import { giftArt } from './gift_art.js';

const ext = globalThis.browser ?? globalThis.chrome;
const firefox = typeof globalThis.browser !== 'undefined' && typeof browser.runtime.getBrowserInfo === 'function';
const $ = (id) => document.getElementById(id);
const SVG = 'http://www.w3.org/2000/svg';

let lang = 'en';
let last = null;
let polling = false;
// Clicks whose answer has not come yet. The background does one thing at a
// time, so a connect can wait behind the refresh the popup sent when it
// opened.
let pending = 0;
// The latest click. The answer to an earlier one is not drawn: a stop
// clicked during a connect is answered after the connect it stopped.
let clicks = 0;
// Whether the extension runs in private windows too. Without the person's
// leave it does not, in Chrome or in Firefox, and their requests go
// direct.
let privateWindows = true;
// True until the refresh sent on opening is answered. A new install has
// nothing to show before it, so the allowance and the location show
// placeholders meanwhile.
let loading = true;
// The face drawn last: the success moment plays for a connect the person
// watched land, never for a popup opened already connected.
let shownFace = null;
// Whether the Terms line shows under the shield: until the shield is first
// pressed, which storage keeps (shieldPressed; installed in core.js). False
// until storage was read, so the line never flashes for someone who
// pressed it.
let termsDue = false;
// The event whose gift is being taken, and the event whose last try
// failed (0 for none). The card says to try again until the next try.
let giftClaiming = 0;
let giftFailedFor = 0;
// The events whose card this popup told the background it showed.
const giftReported = new Set();

// The background's answer to a message, or {} when none came, also after
// sending it again (answerOf in view.js). A code is sent once, because a
// code that worked the first time would then read as used.
function send(type, extra = {}) {
  return answerOf((message) => ext.runtime.sendMessage(message), { type, ...extra }, type === 'redeem' ? [] : AGAIN_MS);
}

const reducedMotion = () => globalThis.matchMedia?.('(prefers-reduced-motion: reduce)').matches === true;

// Whether this system draws flags. Windows draws the two letters of a
// regional indicator pair instead, so the popup shows the country's code
// there.
const flagsDrawn = (() => {
  try {
    const canvas = document.createElement('canvas');
    canvas.width = canvas.height = 24;
    const g = canvas.getContext('2d', { willReadFrequently: true });
    g.font = '20px sans-serif';
    g.textBaseline = 'top';
    g.fillText(flagOf('FI'), 0, 0);
    const d = g.getImageData(0, 0, 24, 24).data;
    for (let i = 0; i < d.length; i += 4) {
      if (d[i + 3] > 0 && (Math.abs(d[i] - d[i + 2]) > 30 || Math.abs(d[i + 1] - d[i + 2]) > 30)) return true;
    }
  } catch {
    // No canvas: the codes.
  }
  return false;
})();

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function icon(paths, className) {
  const svg = document.createElementNS(SVG, 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('aria-hidden', 'true');
  if (className) svg.setAttribute('class', className);
  for (const d of paths) {
    const path = document.createElementNS(SVG, 'path');
    path.setAttribute('d', d);
    svg.appendChild(path);
  }
  return svg;
}

const PIN = ['M12 21s-6.5-6.2-6.5-11.2a6.5 6.5 0 0 1 13 0C18.5 14.8 12 21 12 21z', 'M12 7.5a2.3 2.3 0 1 1 0 4.6 2.3 2.3 0 0 1 0-4.6z'];
const BOLT = ['M13 3 5.5 13.5h6L10.5 21 18.5 10.5h-6L13 3z'];
const CHECK = ['m5 12.5 4.5 4.5L19 7.5'];

// The round badge of a location: its flag, or its country's code where the
// system draws no flags, or a pin for a label with no country.
function badge(target, label) {
  target.textContent = '';
  const { region } = labelParts(label);
  if (region && flagsDrawn) target.append(el('span', 'flag', flagOf(region)));
  else if (region) target.append(el('span', 'code', region));
  else target.append(icon(PIN));
}

function skeleton(width) {
  const s = el('span', 'skeleton');
  s.style.width = `${width}px`;
  return s;
}

// An amount kept whole in a right to left line: without the isolate, the
// number and "GB" can land on either side of the words between them.
function amount(bytes) {
  const shown = formatBytes(bytes, lang);
  return isRtl(lang) ? `⁨${shown}⁩` : shown;
}

// What the extension says about a failure, in the person's language.
function errorText(error) {
  switch (error) {
    case 'network': return t(lang, 'redeemNetwork');
    case 'no_servers': return t(lang, 'extNoServers');
    case 'other_controls': return t(lang, 'extOtherControls');
    case '': return '';
    default: return t(lang, 'errorConnectionFailed');
  }
}

// The app's redeemFailureText, with "this browser" where the app says
// "this phone".
function redeemText(res) {
  if (res.ok && res.kind === 'creator') return codeAppliedLine(res, lang);
  if (res.ok) return res.kind === 'premium' ? t(lang, res.moved ? 'extRedeemMoved' : 'premiumNowOn') : t(lang, 'redeemPromoNoAmount');
  if (res.status === 429) return t(lang, 'redeemRateLimited');
  return t(lang, {
    invalid_code: 'redeemInvalid',
    unknown_code: 'redeemUnknown',
    expired: 'redeemExpired',
    revoked: 'redeemRevoked',
    moved_too_often: 'extRedeemMovedTooOften',
    exhausted: 'redeemExhausted',
    already_redeemed: 'extRedeemAlreadyUsed',
    unmetered: 'extRedeemUnmetered',
    not_available: 'extPremiumNotAvailable',
    rate_limited: 'redeemRateLimited',
    unavailable: 'redeemUnavailable',
    server: 'redeemUnavailable',
    network: 'redeemNetwork',
  }[res.reason] || 'redeemFailed');
}

// What the tests and the README call the button's state. "waiting" is a
// failure or a used-up allowance while the person still wants Fortiva on:
// the extension tries again by itself, and the button turns that off.
function stateOf(snap) {
  if (snap.status === 'on') return 'on';
  if (snap.status === 'connecting') return 'connecting';
  if (snap.wanted && (snap.status === 'failed' || snap.status === 'out_of_data')) return 'waiting';
  return 'off';
}

function celebrate(power) {
  power.classList.remove('celebrate');
  // Read the layout, so the animation starts again from its beginning.
  void power.offsetWidth;
  power.classList.add('celebrate');
  setTimeout(() => power.classList.remove('celebrate'), 800);
}

function render(snap) {
  if (!isSnapshot(snap)) return;
  last = snap;
  lang = pickLanguage(snap.language, ext.i18n.getUILanguage());
  document.documentElement.lang = lang;
  document.documentElement.dir = isRtl(lang) ? 'rtl' : 'ltr';

  const face = faceOf(snap);
  const power = $('power');
  power.dataset.state = stateOf(snap);
  power.dataset.face = face;
  power.setAttribute('aria-label', t(lang, clickConnects(snap) ? 'connectBtn' : 'disconnectBtn'));
  power.title = power.getAttribute('aria-label');
  if (shownFace === 'connecting' && face === 'on' && !reducedMotion()) celebrate(power);
  shownFace = face;

  const status = $('status');
  status.dataset.face = face;
  status.textContent = t(lang, headlineKey(face));

  const where = $('location');
  where.textContent = '';
  where.hidden = !snap.location;
  if (snap.location) {
    const { region } = labelParts(snap.location);
    // Read out as "Location: Helsinki, Finland"; seen as the flag and the place.
    where.append(el('span', 'sr', `${t(lang, 'serverLocation')}: `));
    if (region && flagsDrawn) {
      const flag = el('span', 'flag', flagOf(region));
      flag.setAttribute('aria-hidden', 'true');
      where.append(flag);
    }
    where.append(el('span', '', placeName(snap.location, lang)));
  }

  // The allowance as the popup shows it: a used-up one from before its
  // reset time reads as refilled once that time has passed (shownQuota).
  const quota = shownQuota(snap.quota, snap.fetchedAt);

  // While the shield is greyed, the headline says the allowance is used up,
  // and the card below says the rest. This line says it resets by itself
  // only when there is no card (spentWords).
  const message = $('message');
  const text = face === 'spent' ? spentWords(quota, lang).message : errorText(snap.error);
  message.textContent = text;
  message.hidden = !text;
  message.dataset.tone = face === 'waiting' ? 'warning' : face === 'failed' || face === 'spent' ? 'error' : '';

  renderTerms();
  renderPlaces(snap, face);
  renderQuota(quota, snap.billing);
  renderGift(snap.gift || null, quota, snap.billing);
  renderBuy(snap.billing);

  $('codeRowTitle').textContent = t(lang, 'redeemTitle');
  $('codeRowSub').textContent = t(lang, 'redeemSubtitle');
  const mine = yourCodeLines(snap.codes, lang);
  const yours = $('yourCode');
  yours.replaceChildren(...mine.map((line, i) => {
    const el = document.createElement(i === 0 ? 'b' : 'p');
    el.textContent = line;
    return el;
  }));
  yours.hidden = mine.length === 0;
  $('privateText').textContent = t(lang, 'extPrivateWindows');
  $('private').hidden = privateWindows;
  // Chrome opens its page for this extension; Firefox lets no extension
  // open about:addons, so there the note only says where to go.
  $('private').disabled = firefox;
  if (!firefox) $('private').title = t(lang, 'settings');
  $('note').textContent = t(lang, 'extOnlyBrowser');
  renderLanguages(snap.language);

  if (face === 'connecting' || snap.pickAsking) poll();
}

// poll asks the background for the state each second while a connect runs
// or the proxies of a chosen location are asked for, and while no state
// came at all. An ask that got no answer does not end it.
async function poll() {
  if (polling) return;
  polling = true;
  for (;;) {
    await new Promise((r) => setTimeout(r, 1000));
    const next = await send('state');
    show(next);
    if (!pending && isSnapshot(next) && next.status !== 'connecting' && !next.pickAsking) break;
  }
  polling = false;
}

// show renders a snapshot that was not the answer to a click: the poll's,
// or the answer to the refresh or a code. While a click waits for its
// answer, such a snapshot may be older than the click, so the state the
// click showed stays.
function show(snap) {
  if (!isSnapshot(snap)) return;
  if (pending && last) {
    snap = { ...snap, status: last.status, wanted: last.wanted, error: last.error, location: last.location, chosenLocation: last.chosenLocation, pickAsking: last.pickAsking, pickWaits: last.pickWaits };
  }
  render(snap);
}

function renderQuota(q, billing) {
  const box = $('quota');
  const line = $('quotaLine');
  const reset = $('quotaReset');
  const bar = $('bar');
  const left = $('quotaLeft');
  delete box.dataset.spent;
  left.hidden = true;
  if (!q) {
    // Placeholders while the first answer is on its way, and nothing once
    // the backend could not be reached.
    box.hidden = !loading;
    line.replaceChildren(...(loading ? [skeleton(150)] : []));
    reset.replaceChildren(...(loading ? [skeleton(70)] : []));
    bar.hidden = true;
    return;
  }
  box.hidden = false;
  if (q.unlimited) {
    line.textContent = unlimitedLine(billing, lang);
    reset.textContent = '';
    bar.hidden = true;
    return;
  }
  // Used up, by the rule the background reads (outOfData): the app's spent
  // data card, in red, with an empty bar and what is left under it ("0 B
  // of 1.0 GB left"). Like the app's, it offers no Premium of its own.
  const spent = outOfData(q);
  const leftOf = t(lang, 'quotaLeftOf', { left: amount(Math.max(0, q.remaining_bytes || 0)), limit: amount(q.limit_bytes) });
  if (spent) {
    const words = spentWords(q, lang);
    line.textContent = words.card;
    reset.textContent = words.reset;
    box.dataset.spent = '';
    left.textContent = leftOf;
    left.hidden = !(q.limit_bytes > 0);
  } else {
    line.textContent = leftOf;
    reset.textContent = resetText(q.resets_at, lang);
  }
  bar.hidden = !(q.limit_bytes > 0);
  $('barFill').style.width = `${spent ? 0 : leftShare(q)}%`;
}

// words is one part of a gift card's words (giftWords in view.js), laid
// out in the direction of its own language.
function words(node, part) {
  node.textContent = part.text;
  node.dir = part.dir;
}

// The picture of a gift card, drawn from its shapes (gift_art.js), once
// for each picture.
function drawPicture(svg, name) {
  if (svg.dataset.picture === name) return;
  svg.dataset.picture = name;
  svg.replaceChildren(...giftArt(name).map(([tag, attrs]) => {
    const shape = document.createElementNS(SVG, tag);
    for (const [key, value] of Object.entries(attrs)) shape.setAttribute(key, String(value));
    return shape;
  }));
}

// An event's gift, in the place giftView gives it: the card above the
// allowance, or the line under it that says the gift waits or was added.
// The allowance names the gift in it apart (giftPart). Once Premium days
// were added, a second row says when Premium ends now (giftPremiumEnd). The
// first time a card shows for an event, the background is told (giftShown),
// and it tells the backend only with the person's leave.
function renderGift(gift, quota, billing) {
  const part = giftPart(quota, lang);
  $('quotaGift').textContent = part;
  $('quotaGift').hidden = !part;
  const view = giftView(gift);
  $('gift').hidden = view !== 'card';
  $('giftLine').hidden = view !== 'waiting' && view !== 'added';
  if (view === 'none') return;
  const shown = giftWords(gift, lang);
  const claiming = giftClaiming === gift.id;
  const failed = !claiming && giftFailedFor === gift.id;
  if (view === 'card') {
    drawPicture($('giftPicture'), gift.picture);
    words($('giftTitle'), shown.title);
    words($('giftBody'), shown.body);
    words($('giftButtonText'), shown.button);
    const button = $('giftButton');
    button.classList.toggle('busy', claiming);
    button.setAttribute('aria-busy', String(claiming));
    $('giftFailed').textContent = failed ? t(lang, 'eventGiftTryAgain') : '';
    $('giftClose').setAttribute('aria-label', t(lang, 'eventGiftClose'));
    $('giftClose').title = t(lang, 'eventGiftClose');
    if (!giftReported.has(gift.id)) {
      giftReported.add(gift.id);
      send('giftShown', { eventId: gift.id });
    }
    return;
  }
  const line = $('giftLine');
  const getIt = $('giftGetIt');
  getIt.hidden = view !== 'waiting';
  if (view === 'waiting') {
    line.dataset.tone = failed ? 'error' : 'waiting';
    words($('giftLineText'), { text: t(lang, failed ? 'eventGiftTryAgain' : 'eventGiftWaiting'), dir: isRtl(lang) ? 'rtl' : 'ltr' });
    getIt.textContent = t(lang, 'eventGiftGetIt');
    getIt.classList.toggle('busy', claiming);
    getIt.setAttribute('aria-busy', String(claiming));
  } else {
    line.dataset.tone = 'added';
    const end = giftPremiumEnd(gift, billing, lang);
    words($('giftLineText'), { ...shown.added, text: end ? `${shown.added.text}\n${end}` : shown.added.text });
  }
}

// "By continuing you agree to the Terms" under the shield, with the linked
// words opening the website's Terms in the popup's language, as the app's
// first run says it.
function renderTerms() {
  $('terms').hidden = !termsDue;
  const { before, link, after } = termsLine(lang);
  $('termsBefore').textContent = before;
  $('termsLink').textContent = link;
  $('termsLink').href = sitePage('/terms', lang);
  $('termsAfter').textContent = after;
}

// What the website's Premium page opens with, after its address.
let pageToken = '';

// "Buy on the website" in the code sheet, with its hint, while the
// backend's last answer about Premium says the website sells keys
// (buysOnWebsite). Hidden with no answer.
function renderBuy(billing) {
  pageToken = billing && billing.token ? `#link=${billing.token}` : '';
  $('buy').hidden = !buysOnWebsite(billing);
  $('buyText').textContent = t(lang, 'premiumBuyOnWebsite');
  $('buyHint').textContent = t(lang, 'premiumBuyOnWebsiteHint');
}

// The location row: what the browser connects to, and the way to choose.
// With one location it only names it; with none known yet it shows a
// placeholder while the first answer is on its way.
function renderPlaces(snap, face) {
  const row = $('placeRow');
  const places = Array.isArray(snap.locations) ? snap.locations : [];
  const value = $('placeValue');
  $('placeLabel').textContent = t(lang, 'serverLocation');
  // The proxies of the chosen location are asked for, by this popup or by
  // one that was closed since.
  const asking = snap.pickAsking === true;
  // The chosen location could not be had: what works stays on, and the
  // person can ask again.
  $('placeWaits').hidden = !snap.pickWaits || asking;
  $('placeWaitsText').textContent = t(lang, 'myServersPlaceUnavailable');
  $('placeRetry').textContent = t(lang, 'myServersRetry');
  $('placeRetry').disabled = face === 'connecting';
  row.classList.toggle('asking', asking);
  row.setAttribute('aria-busy', String(asking));
  if (!places.length) {
    row.hidden = !loading;
    badge($('placeIcon'), '');
    value.replaceChildren(...(loading ? [skeleton(90)] : []));
    row.setAttribute('aria-disabled', 'true');
    row.querySelector('.chev').toggleAttribute('hidden', true);
    return;
  }
  row.hidden = false;
  const choosable = places.length > 1;
  const chosen = snap.chosenLocation || '';
  const shown = chosen || (choosable ? '' : places[0]);
  value.textContent = shown ? placeName(shown, lang) : t(lang, 'extAutomatic');
  if (shown) badge($('placeIcon'), shown);
  else $('placeIcon').replaceChildren(icon(BOLT));
  row.querySelector('.chev').toggleAttribute('hidden', !choosable);
  row.setAttribute('aria-disabled', String(!choosable));
  // No new choice while a connect runs; the choice connects again.
  row.disabled = choosable && (face === 'connecting' || asking);
}

function renderLanguages(choice) {
  const select = $('languageSelect');
  const want = [['', t(lang, 'extLanguageAuto')], ...LANGUAGES.map((code) => [code, NAMES[code]])];
  if (select.options.length !== want.length || select.options[0].textContent !== want[0][1]) {
    select.textContent = '';
    for (const [value, label] of want) {
      const o = document.createElement('option');
      o.value = value;
      o.textContent = label;
      if (value) o.lang = value;
      select.appendChild(o);
    }
  }
  select.value = choice || '';
  select.setAttribute('aria-label', t(lang, 'language'));
  $('languageName').textContent = NAMES[lang] || lang;
  $('languageName').lang = lang;
}

let toastTimer = null;
function toast(text, ms = 2500) {
  const box = $('toast');
  box.textContent = text;
  box.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => {
    box.hidden = true;
  }, ms);
}

// --- the button ---------------------------------------------------------------

$('power').addEventListener('click', async (ev) => {
  if (!last) return;
  // A double click is one click, not a connect and its stop: the second
  // click of a double click (detail 2) is left out.
  if (ev.detail > 1) return;
  const connect = clickConnects(last);
  if (termsDue) {
    termsDue = false;
    ext.storage.local.set({ shieldPressed: true }).catch(() => {});
  }
  const mine = ++clicks;
  const before = last;
  render({ ...last, status: connect ? 'connecting' : 'off', wanted: connect, error: '', location: '' });
  pending++;
  let res = await send(connect ? 'connect' : 'disconnect');
  // No answer came: the popup shows what the background holds now, and
  // when that cannot be had either, what it showed before the click, so
  // the next click asks for the same thing again. Until 2026-12-24 it kept
  // "Not connected" after a stop that never arrived, and the next click
  // connected.
  if (!isSnapshot(res)) res = await send('state');
  pending--;
  if (mine === clicks) render(isSnapshot(res) ? res : before);
});

// --- the sheets -----------------------------------------------------------------

function openSheet(sheet) {
  for (const button of sheet.querySelectorAll('.x')) button.setAttribute('aria-label', t(lang, 'close'));
  sheet.showModal();
}

for (const sheet of document.querySelectorAll('dialog')) {
  // A click on the dim backdrop closes the sheet; the sheet's content
  // fills the dialog, so a click inside never lands on the dialog itself.
  sheet.addEventListener('click', (ev) => {
    if (ev.target === sheet) sheet.close();
  });
  for (const button of sheet.querySelectorAll('[data-close]')) button.addEventListener('click', () => sheet.close());
}

$('placeRow').addEventListener('click', () => {
  if (!last) return;
  const places = Array.isArray(last.locations) ? last.locations : [];
  if (places.length < 2) return;
  const chosen = last.chosenLocation || '';
  const list = $('placeList');
  list.textContent = '';
  for (const value of ['', ...places]) {
    const option = el('button', 'place');
    option.type = 'button';
    option.dataset.value = value;
    option.setAttribute('aria-current', String(value === chosen));
    const disc = el('span', 'icon');
    disc.setAttribute('aria-hidden', 'true');
    if (value) badge(disc, value);
    else disc.append(icon(BOLT));
    option.append(disc, el('span', 'name', value ? placeName(value, lang) : t(lang, 'extAutomatic')), icon(CHECK, 'tick'));
    list.append(option);
  }
  $('placeTitle').textContent = t(lang, 'selectServer');
  openSheet($('placeSheet'));
  list.querySelector('[aria-current="true"]')?.focus();
});

$('placeList').addEventListener('click', (ev) => {
  const option = ev.target.closest('.place');
  if (!option || !last) return;
  $('placeSheet').close();
  const label = option.dataset.value;
  if (label === (last.chosenLocation || '') && !last.pickWaits) return;
  choosePlace(label);
});

$('placeRetry').addEventListener('click', () => {
  if (last && last.chosenLocation && !last.pickAsking) choosePlace(last.chosenLocation);
});

async function choosePlace(label) {
  // While on or trying, the choice connects again with that location first.
  const again = last.wanted && last.status !== 'out_of_data' && last.status !== 'other_controls';
  // The proxies of a place known by name only are asked for first. What
  // works stays on meanwhile, and "Now using" waits for the answer.
  const ask = !!label && (last.names || []).includes(label);
  const mine = ++clicks;
  const restart = again && !(ask && last.status === 'on');
  render({ ...last, chosenLocation: label, pickAsking: ask, pickWaits: false, ...(restart && { status: 'connecting', error: '', location: '' }) });
  if (label && !ask) moved(label);
  pending++;
  const res = await send('location', { label });
  pending--;
  if (mine !== clicks) return;
  render(res.status ? res : { ...last, pickAsking: false });
  if (!ask || !res.status || res.pickWaits) return;
  const chosen = res.chosenLocation;
  if (!chosen) toast(t(lang, 'myServersPlaceUnavailable'));
  else if (res.status !== 'on' || res.location === chosen) moved(chosen);
}

function moved(label) {
  toast(t(lang, 'myServersMoved', { place: placeName(label, lang) }));
}

const code = $('code');
const apply = $('codeApply');
let redeeming = false;
// The terms of the creator's code typed in, once the backend sent them.
// The sheet then shows them in place of the field, and Apply sends the
// code as a creator's.
let creatorPreview = null;

function showTerms(preview) {
  creatorPreview = preview;
  const terms = $('codeTerms');
  terms.replaceChildren();
  if (preview) {
    $('codeTitle').textContent = t(lang, 'codeTermsTitle', { code: preview.code });
    for (const line of codeTermsLines(preview, lang)) {
      const p = document.createElement('p');
      p.textContent = line;
      terms.append(p);
    }
  } else {
    $('codeTitle').textContent = t(lang, 'redeemTitle');
  }
  terms.hidden = !preview;
  $('codeSubtitle').hidden = !!preview;
  code.hidden = !!preview;
  apply.hidden = !!preview && preview.can_use !== true;
  apply.disabled = redeeming || (!preview && !codeReady(code.value));
}

function codeResult(text) {
  const result = $('codeResult');
  result.textContent = text;
  result.hidden = !text;
  result.dataset.tone = text ? 'error' : '';
  code.setAttribute('aria-invalid', String(!!text));
}

$('codeRow').addEventListener('click', () => {
  $('codeTitle').textContent = t(lang, 'redeemTitle');
  $('codeSubtitle').textContent = t(lang, 'redeemSubtitle');
  code.placeholder = t(lang, 'redeemHint');
  code.setAttribute('aria-label', t(lang, 'redeemHint'));
  $('codeCancel').textContent = t(lang, 'redeemCancel');
  apply.textContent = t(lang, 'redeemApply');
  if (!redeeming) {
    code.value = '';
    codeResult('');
    showTerms(null);
  }
  openSheet($('codeSheet'));
  code.focus();
});

// The field keeps what a code can hold, in capitals, as it is typed or
// pasted, and the cursor stays where it was.
code.addEventListener('input', () => {
  const at = code.selectionStart ?? code.value.length;
  const cleaned = cleanCode(code.value);
  if (cleaned !== code.value) {
    const before = cleanCode(code.value.slice(0, at)).length;
    code.value = cleaned;
    code.setSelectionRange(before, before);
  }
  apply.disabled = redeeming || !codeReady(cleaned);
  codeResult('');
});

$('codeForm').addEventListener('submit', async (ev) => {
  ev.preventDefault();
  const value = cleanCode(code.value).trim();
  if (redeeming) return;
  const creator = creatorPreview;
  if (!creator && !codeReady(value)) {
    codeResult(t(lang, 'redeemInvalid'));
    return;
  }
  redeeming = true;
  apply.disabled = true;
  apply.classList.add('busy');
  code.readOnly = true;
  // A code that is not written as a key is first asked for its terms, as
  // the app's code box does. A creator's code shows them, and is sent only
  // on the next Apply.
  if (!creator && !looksLikeKey(value)) {
    const seen = await send('preview', { code: value });
    if (seen.ok || !seen.notCreator) {
      redeeming = false;
      apply.classList.remove('busy');
      code.readOnly = false;
      if (seen.ok) {
        codeResult('');
        showTerms(seen.preview);
      } else {
        apply.disabled = !codeReady(code.value);
        codeResult(codeRefusal(seen.reason, lang));
      }
      return;
    }
  }
  const res = creator
    ? await send('redeem', { code: creator.code, creator: true })
    : await send('redeem', { code: value });
  redeeming = false;
  apply.classList.remove('busy');
  code.readOnly = false;
  if (res.ok && creator) {
    $('codeSheet').close();
    code.value = '';
    showTerms(null);
    toast(redeemText(res), 5000);
  } else if (creator) {
    apply.disabled = false;
    codeResult(codeRefusal(res.reason, lang));
  } else if (res.ok) {
    $('codeSheet').close();
    code.value = '';
    toast(redeemText(res), 5000);
  } else {
    apply.disabled = !codeReady(code.value);
    codeResult(redeemText(res));
    code.focus();
  }
  show(await send('state'));
});

// One of the website's pages in the popup's language, in a new tab. A test
// sets siteBase in storage to a website on this computer; nothing else is
// taken (onThisComputer).
async function openSite(path, after = '') {
  let base = SITE_BASE;
  try {
    const { siteBase } = await ext.storage.local.get(['siteBase']);
    if (onThisComputer(siteBase)) base = siteBase;
  } catch {
    // The website itself.
  }
  try {
    await ext.tabs.create({ url: sitePage(path, lang, base) + after });
    window.close();
  } catch {
    // Nothing opened, and the popup stays.
  }
}

// The website's Premium page, as the Windows and Mac apps open it. It
// sells a key for the field above. With a creator's code whose discount is
// open, the page opens with the token that gives it (billingOf).
$('buyButton').addEventListener('click', () => openSite('/premium', pageToken));

// The Terms, as the app's first run opens them.
$('termsLink').addEventListener('click', (ev) => {
  ev.preventDefault();
  openSite('/terms');
});

// --- an event's gift -----------------------------------------------------------------

// Takes the gift of the event the popup shows, from the card's button or
// the line's "Get it". A press while a claim runs does nothing. When the
// card goes, the keyboard's focus goes to the shield, as the remote's does
// in the app.
async function claimGift() {
  const gift = last && last.gift;
  if (!gift || giftClaiming) return;
  giftClaiming = gift.id;
  giftFailedFor = 0;
  // Read now: a change in storage can hide the button before the answer.
  const pressed = document.activeElement;
  render(last);
  const res = await send('claimGift', { eventId: gift.id });
  giftClaiming = 0;
  if (!res.status || res.giftOutcome === 'failed') giftFailedFor = gift.id;
  if (res.status) show(res);
  else render(last);
  const lost = document.activeElement === pressed ? !!pressed.closest('[hidden]') : document.activeElement === document.body;
  if ((pressed === $('giftButton') || pressed === $('giftGetIt')) && lost) $('power').focus();
}

$('giftButton').addEventListener('click', claimGift);
$('giftGetIt').addEventListener('click', claimGift);

// Close hides the card for this event; the line under the allowance keeps
// a way to take the gift.
$('giftClose').addEventListener('click', async () => {
  const gift = last && last.gift;
  if (!gift) return;
  render({ ...last, gift: { ...gift, closed: true } });
  $('power').focus();
  const res = await send('closeGift', { eventId: gift.id });
  if (res.status) show(res);
});

// --- the rest -----------------------------------------------------------------------

$('private').addEventListener('click', async () => {
  try {
    await ext.tabs.create({ url: `chrome://extensions/?id=${ext.runtime.id}` });
    window.close();
  } catch {
    // The note still says where to go.
  }
});

$('languageSelect').addEventListener('change', async (ev) => {
  show(await send('language', { code: ev.target.value }));
});

// The background can change the state while the popup is open, after a
// check or when the allowance runs out.
ext.storage.onChanged.addListener((changes, area) => {
  const watched = ['status', 'quota', 'proxies', 'billing', 'giftEvent', 'giftClaimed', 'giftClosed', 'giftGone', 'giftRefused'];
  if (area === 'local' && watched.some((key) => key in changes)) send('state').then(show);
});

// A browser makes a popup as tall as what it holds, up to 600 pixels, and
// the rest has to be scrolled to. A long place that goes under its label
// can need more, with the Terms line or a line under the headline: in
// German, while another extension held the proxy setting, "Dubai,
// Vereinigte Arabische Emirate" needed 633 pixels on a Mac. The shield is
// then drawn smaller by what is over, down to SMALLEST_SIDE, so the note
// at the bottom still shows. The observer follows every change of the popup's height: a
// render, another language, a font that came late. It watches everything
// but the shield, so the shield's own change of size does not call it
// again.
const POPUP_HEIGHT = 600;
// The shield's side in popup.css (--side).
const SIDE = 120;
const SMALLEST_SIDE = 72;
const fit = new ResizeObserver(() => {
  const power = $('power');
  const side = power.offsetHeight;
  const needs = document.body.getBoundingClientRect().height - side + SIDE;
  const fits = Math.max(SMALLEST_SIDE, Math.min(SIDE, Math.floor(SIDE - (needs - POPUP_HEIGHT))));
  if (fits === side) return;
  if (fits === SIDE) power.style.removeProperty('--side');
  else power.style.setProperty('--side', `${fits}px`);
});
for (const part of document.querySelectorAll('main > :not(.hero), .hero > :not(#power)')) fit.observe(part);

try {
  privateWindows = (await ext.extension.isAllowedIncognitoAccess()) === true;
} catch {
  // A browser that cannot say gets no note.
}
try {
  const { shieldPressed } = await ext.storage.local.get(['shieldPressed']);
  termsDue = shieldPressed !== true;
} catch {
  // Storage that cannot be read shows the line.
  termsDue = true;
}
show(await send('state'));
const fresh = await send('refresh');
loading = false;
if (isSnapshot(fresh)) show(fresh);
else if (last) render(last);
// Nothing came from the background: it is asked again each second.
else poll();
// Premium and the ways to get it, after the refresh, which makes the
// device id on a new install. The background asks at most once a minute.
const priced = await send('billing');
if (priced.status) show(priced);
