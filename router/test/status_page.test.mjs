// Runs the LuCI page (status.js) with a small stand-in for LuCI and the
// document, and checks the list of locations: what it offers, how it names
// them, and what it does when someone chooses one. Then the notice of a
// used-up allowance, the Premium part, the links to the website, the line
// under the status that going on agrees to the Terms, an event's gift card,
// and the terms of a creator's code.
//
//   node --test router/test/status_page.test.mjs

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import { giftArt } from '../../browser/src/gift_art.js';

const source = readFileSync(new URL('../files/www/luci-static/resources/view/fortiva/status.js', import.meta.url), 'utf8');
// The app's English words, which the page uses too.
const APP = JSON.parse(readFileSync(new URL('../../lib/l10n/app_en.arb', import.meta.url), 'utf8'));
// What the app says for a location that does not load.
const PLACE_UNAVAILABLE = APP.myServersPlaceUnavailable;

// LuCI's own String.prototype.format (cbi.js), for the %s and %d the page
// uses.
String.prototype.format ??= function (...args) {
  return this.replace(/%[sd]/g, (m) => (m === '%d' ? String(Math.trunc(args.shift())) : String(args.shift())));
};

// The page opens in a browser whose language is Persian, so a date the page
// writes in the browser's language shows up as Persian.
class BrowserDate extends Date {
  toLocaleString(lang = 'fa-IR', options) {
    return super.toLocaleString(lang, options);
  }
  toLocaleDateString(lang = 'fa-IR', options) {
    return super.toLocaleDateString(lang, options);
  }
}

class Node {
  constructor(tag, attrs = {}, children = []) {
    this.tag = tag;
    this.children = [];
    this.dataset = {};
    this.style = { display: '' };
    this.on = {};
    for (const [k, v] of Object.entries(attrs)) {
      if (typeof v === 'function') this.on[k] = v;
      else if (k === 'style') this.style.display = /display:\s*none/.test(v) ? 'none' : '';
      else this[k] = v;
    }
    children.forEach((c) => this.appendChild(c));
  }
  get firstChild() { return this.children[0]; }
  appendChild(c) { this.children.push(c); return c; }
  removeChild(c) { this.children.splice(this.children.indexOf(c), 1); }
  insertBefore(c) { this.children.unshift(c); }
  querySelector() { return this.children[0]; }
  get textContent() { return this.children.map((c) => (c instanceof Node ? c.textContent : String(c))).join(''); }
  set textContent(v) { this.children = [v]; }
  find(id) {
    if (this.id === id) return this;
    for (const c of this.children) {
      const got = c instanceof Node && c.find(id);
      if (got) return got;
    }
    return null;
  }
  // Every node of the tag under this one, this one included.
  all(tag) {
    const below = this.children.flatMap((c) => (c instanceof Node ? c.all(tag) : []));
    return this.tag === tag ? [this, ...below] : below;
  }
  // A list holds one of its options, as a browser's does.
  get value() {
    if (this.tag !== 'select') return this.own;
    const options = this.children.map((o) => o.value);
    return options.includes(this.own) ? this.own : this.own === undefined ? options[0] ?? '' : '';
  }
  set value(v) { this.own = v; }
}

// The browser's localStorage, kept for as long as the test wants.
class Storage {
  constructor() { this.items = new Map(); }
  getItem(k) { return this.items.has(k) ? this.items.get(k) : null; }
  setItem(k, v) { this.items.set(k, String(v)); }
}

// The page showing status, and what it asked the program to do.
async function page(status, answer = { ok: true }, storage = new Storage()) {
  const root = new Node('body');
  const p = { status, answer, asked: [], said: [], storage };
  const option = { value() {} };
  const section = { option: () => option };
  class FormMap {
    section() { return section; }
    async render() { return new Node('div', {}, [new Node('div')]); }
  }
  const fs = {
    async exec_direct(bin, args) {
      if (args[0] === 'status') return structuredClone(p.status);
      p.asked.push(args.join(' '));
      if (p.during) await p.during();
      if (p.answer instanceof Error) throw p.answer;
      return p.answer;
    },
  };
  const globals = {
    view: { extend: (o) => o },
    fs,
    ui: {
      createHandlerFn: (self, f) => (ev) => f.call(self, ev),
      addNotification: (_, node) => p.said.push(node.textContent),
      showModal: (title, children) => (p.modal = { title, box: new Node('div', {}, children) }),
      hideModal: () => (p.modal = null),
    },
    uci: { load: async () => {} },
    form: { Map: FormMap },
    poll: { add: (f) => (p.poll = f) },
    L: { bind: (f, self) => f.bind(self), resolveDefault: (v, d) => Promise.resolve(v).catch(() => d) },
    E: (tag, attrs, children) => new Node(tag, attrs, children),
    _: (s) => s,
    document: { getElementById: (id) => root.find(id) },
    Date: BrowserDate,
    localStorage: storage,
  };
  const view = new Function(...Object.keys(globals), source)(...Object.values(globals));
  root.appendChild(await view.render(await view.load()));
  await p.poll();
  p.box = root.find('fortiva-location-box');
  p.select = root.find('fortiva-location');
  p.waits = root.find('fortiva-location-waits');
  p.button = p.box.children[1].children[2];
  p.table = root.find('fortiva-status');
  p.buy = root.find('fortiva-buy');
  p.root = root;
  p.limit = root.find('fortiva-limit');
  p.notice = () => (p.limit.style.display === 'none' ? null : p.limit.children.map((c) => c.textContent));
  p.state = () => p.table.children[0].textContent;
  p.links = () => root.all('a').map((a) => ({ href: a.href, target: a.target, rel: a.rel, text: a.textContent }));
  p.data = () => p.table.children.map((r) => r.textContent).find((t) => t.startsWith('Data'));
  p.options = () => p.select.children.map((o) => `${o.value} ${o.textContent}`);
  p.terms = root.find('fortiva-terms');
  p.gift = root.find('fortiva-gift');
  // The nodes next to each other under the page's status part.
  p.statusPart = root.all('div').find((d) => d.children.includes(p.table));
  p.choose = (value) => {
    p.select.value = value;
    p.select.on.change({ currentTarget: p.select });
  };
  return p;
}

const CONNECTED = {
  state: 'connected',
  location: 'Fortiva DE Nuremberg',
  door: { server_id: 1, label: 'a door' },
  locations: [
    { server_id: 1, label: 'Fortiva DE Nuremberg' },
    { server_id: 2, label: 'Fortiva 🇫🇮 Helsinki' },
    { server_id: 9, label: 'Fortiva SG Singapore' },
  ],
};

test('the page names the location in use and offers every place', async () => {
  const p = await page(CONNECTED);
  assert.deepEqual(p.options(), ['0 Automatic', '1 Nuremberg, Germany', '2 Helsinki, Finland', '9 Singapore']);
  assert.equal(p.select.value, '0');
  assert.equal(p.box.style.display, '');
  assert.equal(p.waits.style.display, 'none');
  assert.ok(p.table.children.some((r) => r.textContent === 'LocationNuremberg, Germany'), p.table.textContent);
});

test('with nothing to choose between, the page shows no list', async () => {
  for (const status of [null, { state: 'starting' }, { ...CONNECTED, locations: CONNECTED.locations.slice(0, 1) }]) {
    assert.equal((await page(status)).box.style.display, 'none');
  }
  // A choice made before is still shown, so it can be undone.
  const p = await page({ ...CONNECTED, locations: CONNECTED.locations.slice(0, 1), picked: 1 });
  assert.equal(p.box.style.display, '');
  assert.equal(p.select.value, '1');
});

test('choosing a location and going back to automatic', async () => {
  const p = await page(CONNECTED);
  p.choose('2');
  // The status is read every five seconds, and does not undo a choice that
  // is not sent yet, also when the list changes.
  await p.poll();
  p.status = { ...CONNECTED, locations: CONNECTED.locations.slice(0, 2) };
  await p.poll();
  assert.equal(p.select.value, '2');
  assert.equal(p.options().length, 3);
  p.during = () => { p.status = { ...p.status, picked: 2 }; };
  await p.button.on.click();
  assert.deepEqual(p.asked, ['location 2']);
  assert.deepEqual(p.said, []);
  assert.equal(p.select.value, '2');
  p.during = null;
  p.choose('0');
  p.status = { ...p.status, picked: undefined };
  await p.button.on.click();
  assert.deepEqual(p.asked, ['location 2', 'location auto']);
  assert.equal(p.select.value, '0');
});

test('a location whose doors did not come says so, and can be tried again', async () => {
  const p = await page(CONNECTED, { ok: false });
  p.choose('9');
  p.during = async () => {
    p.status = { ...CONNECTED, picked: 9, pick_asking: true };
    await p.poll();
    assert.equal(p.waits.style.display, 'none', 'it said so while the call was still under way');
    assert.equal(p.select.value, '9');
    p.status = { ...CONNECTED, picked: 9, pick_waits: true };
  };
  await p.button.on.click();
  assert.deepEqual(p.said, [PLACE_UNAVAILABLE]);
  assert.equal(p.select.value, '9');
  assert.equal(p.waits.style.display, '');
  assert.equal(p.waits.textContent, PLACE_UNAVAILABLE);
  // The same button asks again.
  p.answer = new Error('no answer');
  await p.button.on.click();
  assert.deepEqual(p.asked, ['location 9', 'location 9']);
  assert.equal(p.said.length, 2);
  // The backend refused it: the list is back on automatic.
  p.during = null;
  p.status = CONNECTED;
  await p.poll();
  assert.equal(p.select.value, '0');
  assert.equal(p.waits.style.display, 'none');
});

test('a page opened while the doors are asked for shows that, and then what came', async () => {
  const p = await page({ ...CONNECTED, picked: 9, pick_asking: true });
  assert.equal(p.waits.style.display, 'none');
  assert.equal(p.button.disabled, true);
  assert.match(p.button.className, / spinning$/);
  p.status = { ...CONNECTED, picked: 9, pick_waits: true };
  await p.poll();
  assert.equal(p.waits.style.display, '');
  assert.equal(p.button.disabled, false);
  assert.doesNotMatch(p.button.className, /spinning/);
});

test('the website is offered only when the status says Premium is sold there', async () => {
  const buy = { href: 'https://fortivavpn.com/premium', target: '_blank', rel: 'noopener', text: APP.premiumBuyOnWebsite };
  for (const status of [null, CONNECTED, { ...CONNECTED, buy_on_website: false }]) {
    const p = await page(status);
    assert.equal(p.buy.style.display, 'none', JSON.stringify(status));
  }
  const p = await page({ ...CONNECTED, buy_on_website: true });
  assert.equal(p.buy.style.display, '');
  assert.deepEqual(p.buy.all('a').map((a) => ({ href: a.href, target: a.target, rel: a.rel, text: a.textContent })), [buy]);
  assert.equal(p.buy.children[1].textContent, APP.premiumBuyOnWebsiteHint);
  // It goes when a later status says sales stopped.
  p.status = CONNECTED;
  await p.poll();
  assert.equal(p.buy.style.display, 'none');
});

test('the data line names the day Premium ends', async () => {
  const until = '2027-03-01T08:30:00Z';
  // In English like the rest of the page, though the browser is Persian.
  const shown = new Date(until).toLocaleDateString('en', { year: 'numeric', month: 'short', day: 'numeric' });
  const unlimited = { ...CONNECTED, quota: { unlimited: true } };
  let p = await page({ ...unlimited, premium_until: until });
  assert.equal(p.data(), 'Data' + APP.premiumActiveUntil.replace('{date}', shown));
  p = await page(unlimited);
  assert.equal(p.data(), 'DataUnlimited (Premium)');
  p = await page({ ...unlimited, premium_until: 'not a date' });
  assert.equal(p.data(), 'DataUnlimited (Premium)');
  // A router without Premium sees its allowance, with or without an end.
  p = await page({ ...CONNECTED, quota: { unlimited: false, remaining_bytes: 1 << 30, limit_bytes: 1 << 30 }, premium_until: until });
  assert.equal(p.data(), 'Data left today1.0 GB / 1.0 GB');
});

test('the time the data resets is in English too', async () => {
  const at = '2027-03-01T20:30:00Z';
  const p = await page({ ...CONNECTED, quota: { unlimited: false, remaining_bytes: 1 << 30, limit_bytes: 1 << 30, resets_at: at } });
  const resets = p.table.children.map((r) => r.textContent).find((t) => t.startsWith('Data resets'));
  assert.equal(resets, 'Data resets' + new Date(at).toLocaleString('en'));
});

// A used-up allowance as the program saves it, with its reset 9 hours and
// some minutes from now.
const HOUR = 3600e3;
const spentQuota = (o = {}) => ({
  unlimited: false, limit_bytes: 1 << 30, used_bytes: 1 << 30, remaining_bytes: 0, blocked: true,
  resets_at: new Date(Date.now() + 9 * HOUR + 30 * 60e3).toISOString(), ...o,
});
const NO_DATA = { state: 'out_of_data', locations: CONNECTED.locations, quota: spentQuota() };
const IN_9H = APP.quotaResetsInHours.replace('{hours}', '9');

test('a used-up allowance shows a notice above the status, in the app\'s words', async () => {
  const p = await page(NO_DATA);
  // When it resets, and not also that it resets by itself, as the app's
  // spent data card says it.
  assert.deepEqual(p.notice(), [APP.quotaLimitReached, IN_9H]);
  assert.equal(p.limit.class, 'alert-message error');
  // Right above the table, in the same part of the page.
  const part = p.root.all('div').find((d) => d.children.includes(p.table));
  assert.equal(part.children.indexOf(p.limit), part.children.indexOf(p.table) - 1);
  // The table keeps its rows, the time of the reset included.
  assert.equal(p.state(), "StatusToday's data is used up");
  assert.ok(p.table.children.some((r) => r.textContent === 'Data resets' + new Date(NO_DATA.quota.resets_at).toLocaleString('en')));
  // Under an hour, in minutes.
  const soon = await page({ ...NO_DATA, quota: spentQuota({ resets_at: new Date(Date.now() + 25 * 60e3 + 30e3).toISOString() }) });
  assert.deepEqual(soon.notice(), [APP.quotaLimitReached, APP.quotaResetsInMinutes.replace('{minutes}', '25')]);
  // With no time from the backend, that it resets by itself.
  const untimed = await page({ ...NO_DATA, quota: spentQuota({ resets_at: undefined }) });
  assert.deepEqual(untimed.notice(), [APP.quotaLimitReached, APP.myServersBlockedWait]);
  // Nothing left counts as used up also when the backend did not block it,
  // as the program reads it (Quota.OutOfData).
  const empty = await page({ ...NO_DATA, quota: spentQuota({ blocked: false }) });
  assert.deepEqual(empty.notice(), [APP.quotaLimitReached, IN_9H]);
});

test('the notice shows while the router is turned off, from the last saved answer', async () => {
  const p = await page({ ...NO_DATA, state: 'paused' });
  assert.equal(p.state(), 'StatusTurned off');
  assert.deepEqual(p.notice(), [APP.quotaLimitReached, IN_9H]);
  // The page follows each status: data back after a Premium code.
  p.status = { ...NO_DATA, state: 'paused', quota: { unlimited: true } };
  await p.poll();
  assert.equal(p.notice(), null);
});

test('a saved answer whose reset has passed is yesterday\'s, and shows the plain turned-off state', async () => {
  // Turned off, the program asks the backend nothing, so the allowance it
  // saved yesterday still says used up.
  const p = await page({ ...NO_DATA, state: 'paused', quota: spentQuota({ resets_at: new Date(Date.now() - 2 * HOUR).toISOString() }) });
  assert.equal(p.notice(), null);
  assert.equal(p.state(), 'StatusTurned off');
});

test('no door from the backend while data is left is not called a used-up day', async () => {
  // The program says no_doors then (StateNoDoors). Until 2026-12-22 it said
  // out_of_data, and the page said today's data was used up.
  const p = await page({ state: 'no_doors', quota: { unlimited: false, limit_bytes: 1 << 30, remaining_bytes: 1 << 29, blocked: false } });
  assert.equal(p.state(), 'StatusNot connected. Trying again shortly.');
  assert.equal(p.notice(), null);
});

test('no notice while data is left, with Premium, or with no status', async () => {
  for (const status of [
    null,
    CONNECTED,
    { ...CONNECTED, quota: { unlimited: false, limit_bytes: 1 << 30, remaining_bytes: 1, blocked: false } },
    { ...CONNECTED, quota: { unlimited: true, limit_bytes: 0, remaining_bytes: 0, blocked: false } },
    { ...CONNECTED, state: 'paused', quota: { unlimited: false, limit_bytes: 1 << 30, remaining_bytes: 1 << 29, blocked: false } },
  ]) {
    assert.equal((await page(status)).notice(), null, JSON.stringify(status));
  }
});

test('the notice offers no Premium, and the Premium part keeps Buy on the website', async () => {
  // As the app's spent data card offers nothing: the app offers Premium
  // only on its own Premium card, which on this page is the Premium part.
  const buy = { href: 'https://fortivavpn.com/premium', target: '_blank', rel: 'noopener', text: APP.premiumBuyOnWebsite };
  for (const status of [NO_DATA, { ...NO_DATA, buy_on_website: false }]) {
    const p = await page(status);
    assert.deepEqual(p.limit.all('a'), [], JSON.stringify(status));
    assert.equal(p.buy.style.display, 'none');
  }
  for (const state of ['out_of_data', 'paused']) {
    // The website sells a key here: the Premium part shows its button, and
    // the notice still offers nothing.
    const p = await page({ ...NO_DATA, state, buy_on_website: true });
    assert.deepEqual(p.limit.all('a'), [], state);
    assert.deepEqual(p.limit.all('button'), [], state);
    assert.deepEqual(p.notice(), [APP.quotaLimitReached, IN_9H], state);
    assert.equal(p.buy.style.display, '', state);
    assert.deepEqual(p.buy.all('a').map((a) => ({ href: a.href, target: a.target, rel: a.rel, text: a.textContent })), [buy], state);
  }
});

test('the page links the Terms, support and the privacy policy', async () => {
  for (const status of [null, CONNECTED]) {
    const links = (await page(status)).links();
    assert.deepEqual(links.filter((a) => a.href !== 'https://fortivavpn.com/premium'), [
      { href: 'https://fortivavpn.com/terms', target: '_blank', rel: 'noopener', text: APP.firstRunDataTermsLink },
      { href: 'https://fortivavpn.com/support', target: '_blank', rel: 'noopener', text: APP.supportTitle },
      { href: 'https://fortivavpn.com/privacy', target: '_blank', rel: 'noopener', text: APP.privacyPolicy },
    ]);
  }
});

test('under the status, the page says that going on agrees to the Terms, in the apps\' words', async () => {
  for (const status of [null, { state: 'paused' }, CONNECTED]) {
    const p = await page(status);
    assert.ok(p.terms, JSON.stringify(status));
    assert.equal(p.terms.tag, 'p');
    // The line of the apps' first run, with the same linked word.
    assert.equal(p.terms.textContent, APP.firstRunDataTerms.replace('{terms}', APP.firstRunDataTermsLink));
    assert.equal(p.terms.textContent, 'By continuing you agree to the Terms');
    assert.deepEqual(p.terms.all('a').map((a) => ({ href: a.href, target: a.target, rel: a.rel, text: a.textContent })), [
      { href: 'https://fortivavpn.com/terms', target: '_blank', rel: 'noopener', text: APP.firstRunDataTermsLink },
    ]);
    // Right under the status rows, above the button that turns it on.
    const at = p.statusPart.children.indexOf(p.table);
    assert.equal(p.statusPart.children[at + 1], p.terms);
    assert.ok(p.statusPart.children[at + 2].find('fortiva-toggle'));
    assert.equal(p.terms.style.display, '');
  }
});

// --- an event's gift ------------------------------------------------------------

const GB3 = 3 * 2 ** 30;
const ENDS = '2027-01-20T20:30:00Z';
const giftEvent = (o = {}) => ({ id: 7, picture: 'tree', ends_at: ENDS, bytes_per_day: GB3, claimed: false, ...o });
// The event's end as the page writes it: the day in English, then the
// time on this computer's 24 hour clock.
const END = (() => {
  const d = new Date(ENDS);
  const pad = (n) => String(n).padStart(2, '0');
  return `${d.toLocaleDateString('en', { year: 'numeric', month: 'short', day: 'numeric' })} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
})();
const fill = (key) => APP[key].replace('{amount}', '3 GB').replace('{date}', END);
// The shapes of an SVG picture's markup, each [tag, attributes], with the
// attributes as strings.
const shapesOf = (markup) => [...markup.matchAll(/<(\w+)((?: [\w-]+="[^"]*")*)\/>/g)].map(([, tag, attrs]) => [tag, Object.fromEntries([...attrs.matchAll(/([\w-]+)="([^"]*)"/g)].map((m) => [m[1], m[2]]))]);
const asStrings = (shapes) => shapes.map(([tag, attrs]) => [tag, Object.fromEntries(Object.entries(attrs).map(([k, v]) => [k, String(v)]))]);

test('without a gift the page shows no card', async () => {
  for (const status of [null, CONNECTED, { ...CONNECTED, gift_event: { picture: 'tree' } }, { ...CONNECTED, gift_event: giftEvent({ id: 0 }) }]) {
    const p = await page(status);
    assert.equal(p.gift.style.display, 'none', JSON.stringify(status));
  }
});

test('the card is above the status, with the picture and the app\'s English words', async () => {
  const p = await page({ ...NO_DATA, gift_event: giftEvent() });
  assert.equal(p.gift.style.display, '');
  // Above the notice of a used-up allowance, which stays right above the table.
  const at = p.statusPart.children.indexOf(p.gift);
  assert.equal(p.statusPart.children[at + 1], p.limit);
  assert.equal(p.statusPart.children[at + 2], p.table);
  const card = p.gift.children[0];
  const [picture, words, close] = card.children;
  assert.match(picture.tag, /^<svg /);
  assert.deepEqual(shapesOf(picture.tag), asStrings(giftArt('tree')));
  assert.deepEqual(words.children.map((c) => (c instanceof Node ? c.textContent : c)), [APP.eventGiftTitle, fill('eventGiftBody'), '', APP.eventGiftButton]);
  assert.equal(close['aria-label'], APP.eventGiftClose);
  // The card never links anywhere.
  assert.deepEqual(p.gift.all('a'), []);
  // Every picture is the browser extension's, and an unknown name the gift.
  for (const name of ['gift', 'tree', 'snow', 'fireworks', 'flowers', 'lantern', 'comet', undefined]) {
    const q = await page({ ...CONNECTED, gift_event: giftEvent({ picture: name }) });
    assert.deepEqual(shapesOf(q.gift.children[0].children[0].tag), asStrings(giftArt(name)), String(name));
  }
});

test('the team\'s words show when they are in English, and the app\'s fill what they leave empty', async () => {
  const text = { language: 'en', title: 'A New Year gift', body: '{amount} a day until {date}', button: '', added: '' };
  let p = await page({ ...CONNECTED, gift_event: giftEvent({ text }) });
  assert.deepEqual(p.gift.children[0].children[1].children.map((c) => (c instanceof Node ? c.textContent : c)), ['A New Year gift', `3 GB a day until ${END}`, '', APP.eventGiftButton]);
  // The page is English only: words in another language are left out.
  p = await page({ ...CONNECTED, gift_event: giftEvent({ text: { ...text, language: 'fa', title: 'هدیه' } }) });
  assert.equal(p.gift.children[0].children[1].children[0].textContent, APP.eventGiftTitle);
});

test('the button takes the gift once, and the card turns into the added line', async () => {
  const p = await page({ ...CONNECTED, gift_event: giftEvent() }, { ok: true, until: ENDS });
  const button = p.gift.find('fortiva-gift-take');
  let checked = false;
  p.during = async () => {
    // While the call runs, the button shows that and a press does nothing.
    const busy = p.gift.find('fortiva-gift-take');
    assert.equal(busy.disabled, 'disabled');
    assert.match(busy.class, / spinning$/);
    await busy.on.click();
    checked = true;
  };
  await button.on.click();
  assert.ok(checked, 'the button was not checked while the call ran');
  assert.deepEqual(p.asked, ['gift']);
  assert.equal(p.gift.find('fortiva-gift-take'), null);
  assert.equal(p.gift.textContent, fill('eventGiftAdded'));
  // The status says so next, and the line stays.
  p.status = { ...CONNECTED, gift_event: giftEvent({ claimed: true }) };
  await p.poll();
  assert.equal(p.gift.textContent, fill('eventGiftAdded'));
});

// The gift of an event for a router with Premium: 7 more days of it, and no
// data. The router's Premium in the same status ends on PREMIUM_ENDS.
const premiumGift = (o = {}) => giftEvent({ bytes_per_day: 0, premium_days: 7, ...o });
const PREMIUM_ENDS = '2027-03-01T08:30:00Z';
const PREMIUM_LATER = '2027-03-08T08:30:00Z';
const dayOf = (iso) => new Date(iso).toLocaleDateString('en', { year: 'numeric', month: 'short', day: 'numeric' });
const premium = (gift, until) => ({ ...CONNECTED, quota: { unlimited: true }, premium_until: until, gift_event: gift });
const days = (key, n = '7 days') => APP[key].replace('{days}', n).replace('{date}', END);
const wordsOf = (p) => p.gift.children[0].children[1].children.map((c) => (c instanceof Node ? c.textContent : c));

test('the card with Premium days has the app\'s English words, and the days in place of the data', async () => {
  let p = await page(premium(premiumGift(), PREMIUM_ENDS));
  assert.deepEqual(wordsOf(p), [APP.eventGiftTitle, days('eventGiftPremiumBody'), '', APP.eventGiftButton]);
  assert.match(wordsOf(p)[1], /^Get 7 days of Premium, added after your current Premium ends\. Take the gift by /);
  assert.ok(p.gift.find('fortiva-gift-close'));
  // The end is not named before the gift is taken.
  assert.equal(p.gift.textContent.includes(dayOf(PREMIUM_ENDS)), false);
  // The app's plural, as the page writes it.
  assert.equal(APP.eventGiftDays, '{days, plural, one{{days} day} other{{days} days}}');
  p = await page(premium(premiumGift({ premium_days: 1 }), PREMIUM_ENDS));
  assert.equal(wordsOf(p)[1], days('eventGiftPremiumBody', '1 day'));
  // The team's words, with the days and the date filled in.
  const text = { language: 'en', title: 'A New Year gift', body: '{days} of Premium, by {date}', button: '', added: '' };
  p = await page(premium(premiumGift({ text }), PREMIUM_ENDS));
  assert.deepEqual(wordsOf(p), ['A New Year gift', `7 days of Premium, by ${END}`, '', APP.eventGiftButton]);
});

test('Premium days taken: the added line, and under it the new end of Premium', async () => {
  const p = await page(premium(premiumGift(), PREMIUM_ENDS), { ok: true, until: ENDS, premium_days: 7, premium_until: PREMIUM_LATER });
  p.during = async () => {
    // The program's status has the new end once the claim is answered.
    p.status = premium(premiumGift({ claimed: true }), PREMIUM_LATER);
  };
  await p.gift.find('fortiva-gift-take').on.click();
  assert.deepEqual(p.asked, ['gift']);
  const lines = () => p.gift.children.map((c) => c.textContent);
  const until = (iso) => APP.eventGiftPremiumUntil.replace('{date}', dayOf(iso));
  assert.deepEqual(lines(), ['Gift added: 7 days of Premium.', until(PREMIUM_LATER)]);
  assert.equal(p.data(), 'Data' + APP.premiumActiveUntil.replace('{date}', dayOf(PREMIUM_LATER)));
  // A later end in the status shows, and with no end only the line stays.
  p.status = premium(premiumGift({ claimed: true }), '2027-04-01T08:30:00Z');
  await p.poll();
  assert.deepEqual(lines(), ['Gift added: 7 days of Premium.', until('2027-04-01T08:30:00Z')]);
  p.status = premium(premiumGift({ claimed: true }), undefined);
  await p.poll();
  assert.deepEqual(lines(), ['Gift added: 7 days of Premium.']);
  // A gift of data says nothing about the end of Premium.
  const data = await page({ ...CONNECTED, premium_until: PREMIUM_ENDS, gift_event: giftEvent({ claimed: true }) });
  assert.deepEqual(data.gift.children.map((c) => c.textContent), [fill('eventGiftAdded')]);
});

test('a gift that failed keeps the button and says to try again, one that ended goes, and one refused for a reason that can pass follows the status', async () => {
  for (const answer of [{ error: 'failed' }, new Error('no answer'), {}]) {
    const p = await page({ ...CONNECTED, gift_event: giftEvent() }, answer);
    await p.gift.find('fortiva-gift-take').on.click();
    assert.ok(p.gift.find('fortiva-gift-take'), JSON.stringify(answer));
    assert.ok(p.gift.textContent.includes(APP.eventGiftTryAgain));
    // The next try takes it.
    p.answer = { ok: true };
    await p.gift.find('fortiva-gift-take').on.click();
    assert.equal(p.gift.textContent, fill('eventGiftAdded'));
  }
  // Ended, or no gift: gone while the page is open, also when a status
  // still names it.
  for (const error of ['ended', 'no_gift']) {
    const p = await page({ ...CONNECTED, gift_event: giftEvent() }, { error });
    await p.gift.find('fortiva-gift-take').on.click();
    assert.equal(p.gift.style.display, 'none', error);
    await p.poll();
    assert.equal(p.gift.style.display, 'none', error);
  }
  // Refused for a reason that can pass: the agent leaves the gift out of
  // its status until a later answer offers it again, and the page follows.
  for (const error of ['not_eligible', 'off']) {
    const p = await page({ ...CONNECTED, gift_event: giftEvent() }, { error });
    p.during = async () => {
      p.status = { ...CONNECTED };
    };
    await p.gift.find('fortiva-gift-take').on.click();
    assert.equal(p.gift.style.display, 'none', error);
    assert.equal(p.gift.textContent.includes(APP.eventGiftTryAgain), false, error);
    p.status = { ...CONNECTED, gift_event: giftEvent() };
    await p.poll();
    assert.equal(p.gift.style.display, '', error);
    assert.ok(p.gift.find('fortiva-gift-take'), error);
    assert.equal(p.gift.textContent.includes(APP.eventGiftTryAgain), false, error);
  }
});

test('closed, the card leaves a line with a way to take the gift, and stays closed in this browser', async () => {
  const storage = new Storage();
  const status = { ...CONNECTED, gift_event: giftEvent() };
  let p = await page(status, { ok: true }, storage);
  await p.gift.find('fortiva-gift-close').on.click();
  assert.equal(p.gift.find('fortiva-gift-take'), null);
  assert.equal(p.gift.find('fortiva-gift-get-it').textContent, APP.eventGiftGetIt);
  assert.ok(p.gift.textContent.startsWith(APP.eventGiftWaiting));
  assert.deepEqual(p.asked, []);
  assert.equal(storage.getItem('fortiva-gift-closed'), '[7]');
  // Opened again in this browser: still closed. Another event's card shows.
  p = await page(status, { ok: true }, storage);
  assert.ok(p.gift.find('fortiva-gift-get-it'));
  assert.ok((await page({ ...CONNECTED, gift_event: giftEvent({ id: 8 }) }, { ok: true }, storage)).gift.find('fortiva-gift-take'));
  await p.gift.find('fortiva-gift-get-it').on.click();
  assert.deepEqual(p.asked, ['gift']);
  assert.equal(p.gift.textContent, fill('eventGiftAdded'));
  // A browser that keeps nothing still closes it for the page.
  const none = await page(status, { ok: true }, { getItem() { throw new Error('no storage'); }, setItem() { throw new Error('no storage'); } });
  await none.gift.find('fortiva-gift-close').on.click();
  assert.ok(none.gift.find('fortiva-gift-take'), 'without storage the card cannot stay closed');
});

test('the allowance names the gift in it apart, and the program may run the gift command', async () => {
  const p = await page({ ...CONNECTED, quota: { unlimited: false, remaining_bytes: 4 * 2 ** 30, limit_bytes: 4 * 2 ** 30, event_gift_bytes: GB3 } });
  assert.ok(p.table.children.some((r) => r.textContent === 'Gift' + APP.eventGiftQuotaPart.replace('{amount}', '3 GB')), p.table.textContent);
  const none = await page({ ...CONNECTED, quota: { unlimited: false, remaining_bytes: 1 << 30, limit_bytes: 1 << 30 } });
  assert.ok(!none.table.children.some((r) => r.textContent.startsWith('Gift')));
  const acl = JSON.parse(readFileSync(new URL('../files/usr/share/rpcd/acl.d/luci-app-fortiva.json', import.meta.url), 'utf8'));
  assert.deepEqual(acl['luci-app-fortiva'].write.file['/usr/bin/fortiva gift'], ['exec']);
  assert.equal(acl['luci-app-fortiva'].read.file['/usr/bin/fortiva gift'], undefined);
});

// The day n days from now, as the page writes days.
const dayIn = (n) => new Date(Date.now() + n * 864e5).toLocaleDateString('en', { year: 'numeric', month: 'short', day: 'numeric' });
const LATER = new Date(Date.now() + 20 * 864e5).toISOString();
const NEXT = new Date(Date.now() + 9 * 864e5).toISOString();
const words = (key, values = {}) => Object.entries(values).reduce((t, [k, v]) => t.replace(`{${k}}`, v), APP[key]);
// The backend's preview of a creator's code (service.preview there).
const preview = (o = {}) => ({
  code: 'SARA', state: 'active', mode: 'on', already_used: false,
  terms: {
    version: 1, until: LATER, not_here: [],
    benefits: [
      { kind: 'data_gift', mb_per_day: 2048, days: 30 },
      { kind: 'discount', pct: 30, periods: { monthly: 3 }, claim_days: 14, new_subscribers_only: true },
    ],
  },
  next: null, ends_at: LATER, can_use: true, reason: null, ...o,
});
// Types a code and presses Apply code.
async function type(p, code) {
  const input = p.root.all('input')[0];
  input.value = code;
  const row = p.root.all('div').find((d) => d.children.includes(input));
  await row.children[2].on.click();
  return input;
}
const modalLines = (p) => p.modal.box.all('p').map((n) => n.textContent);

test('a creator\'s code shows its terms in the app\'s words, and only the button under them applies it', async () => {
  const p = await page(CONNECTED, { ok: false, preview: preview(), confirm: 'run it with --yes' });
  const input = await type(p, ' sara ');
  assert.deepEqual(p.asked, ['redeem sara']);
  assert.equal(p.modal.title, words('codeTermsTitle', { code: 'SARA' }));
  assert.deepEqual(modalLines(p), [
    '2 GB more data a day, for 30 days',
    words('codeDiscountLine', { percent: '30' }),
    words('codeBuyBy', { date: dayIn(14) }),
    APP.codeNewSubscribers,
    words('codeUntil', { date: dayIn(20) }),
  ]);
  assert.deepEqual(p.said, []);
  const [close, apply] = p.modal.box.all('button');
  assert.deepEqual([close.textContent, apply.textContent], ['Close', APP.redeemApply]);
  p.answer = { ok: true, creator: true, result: { code: 'SARA', mode: 'on', gift: { bytes_per_day: 2 ** 31, until: LATER }, discount: null } };
  await apply.on.click();
  assert.deepEqual(p.asked, ['redeem sara', 'redeem sara --yes']);
  assert.equal(p.modal, null);
  assert.deepEqual(p.said, [words('codeAppliedGift', { amount: '2 GB', date: dayIn(20) })]);
  assert.equal(input.value, '');
});

test('closing the terms applies nothing', async () => {
  const p = await page(CONNECTED, { ok: false, preview: preview() });
  await type(p, 'SARA');
  p.modal.box.all('button')[0].on.click();
  assert.equal(p.modal, null);
  assert.deepEqual(p.asked, ['redeem SARA']);
  assert.deepEqual(p.said, []);
});

test('the terms say what a code gives here, what changes next, and why it cannot be used', async () => {
  const one = (kind, o) => ({ terms: { until: LATER, benefits: [{ kind, ...o }] } });
  const until = words('codeUntil', { date: dayIn(20) });
  for (const [given, lines] of [
    [one('data_gift', { mb_per_day: 500, days: 1 }), ['500.0 MB more data a day, for 1 day', until]],
    [one('data_gift', { mb_per_day: 1024, days: null }), [words('codeGiftDaily', { amount: '1 GB' }), until]],
    [one('discount', { pct: 20 }), [words('codeDiscountLine', { percent: '20' }), until]],
    [{ terms: { until: LATER, benefits: [] } }, [APP.codeNothingHere, until]],
    // In shadow the backend records a use and gives nothing, so the page
    // promises nothing.
    [{ mode: 'shadow' }, [until]],
    [{ terms: null, ends_at: null, next: { from: NEXT } }, [APP.codeNothingHere, words('codeTermsChange', { date: dayIn(9) })]],
    [{ terms: null, state: 'ended', can_use: false, reason: 'ended', next: { from: NEXT } }, [APP.codeEnded]],
    [{ terms: null, state: 'paused', can_use: false, reason: 'paused' }, [until, APP.codePaused]],
    [{ terms: null, state: 'not_started', can_use: false, reason: null }, [until, APP.codeNotStarted]],
    [{ ...one('discount', { pct: 20 }), can_use: false, reason: 'already_used' }, [words('codeDiscountLine', { percent: '20' }), until, APP.codeAlreadyUsed]],
    [{ terms: null, can_use: false, reason: 'one_code_only' }, [until, APP.codeOneOnly]],
    [{ terms: null, can_use: false, reason: 'not_eligible' }, [until, APP.codeNotEligible]],
    [{ terms: null, can_use: false, reason: 'new_reason' }, [until, 'The code was not accepted. Check it and try again.']],
  ]) {
    const p = await page(CONNECTED, { ok: false, preview: preview(given) });
    await type(p, 'SARA');
    assert.deepEqual(modalLines(p), lines, JSON.stringify(given));
    assert.equal(p.modal.box.all('button').length, given.can_use === false ? 1 : 2, JSON.stringify(given));
  }
});

test('a Premium key is applied at once, and a refusal says why', async () => {
  let p = await page(CONNECTED, { ok: true, result: { premium: true } });
  await type(p, 'ABCD-1234-ABCD-1234');
  assert.deepEqual([p.asked, p.said, p.modal], [['redeem ABCD-1234-ABCD-1234'], ['The code was applied to this router.'], undefined]);
  for (const [answer, said] of [
    [{ ok: false, status: 429, reason: 'too_many' }, APP.redeemRateLimited],
    [{ ok: false, status: 409, reason: 'one_code_only' }, APP.codeOneOnly],
    [{ ok: false, status: 422, detail: '{}' }, 'The code was not accepted. Check it and try again.'],
    [new Error('no program'), 'The code could not be sent. Try again in a minute.'],
  ]) {
    p = await page(CONNECTED, answer);
    const input = await type(p, 'SARA');
    assert.deepEqual(p.said, [said]);
    assert.equal(input.value, 'SARA');
  }
  for (const [result, said] of [
    [{ mode: 'on', gift: null, discount: { pct: 30, open_until: LATER } }, words('codeAppliedDiscount', { percent: '30', date: dayIn(20) })],
    [{ mode: 'on', gift: null, discount: null }, APP.codeApplied],
    [{ mode: 'shadow', gift: { bytes_per_day: 5, until: LATER } }, APP.codeApplied],
  ]) {
    p = await page(CONNECTED, { ok: true, creator: true, result });
    await type(p, 'SARA');
    assert.deepEqual(p.said, [said]);
  }
});

test('under the code field, the page names the creator\'s code in use', async () => {
  const lines = async (your_code) => (await page({ ...CONNECTED, your_code })).root.find('fortiva-code').children.map((c) => c.textContent);
  assert.deepEqual(await lines(undefined), []);
  assert.deepEqual(await lines({ code: 'SARA', gift: { bytes_per_day: 2 ** 31, until: LATER }, discount: { pct: 30, open_until: LATER } }), [
    words('yourCodeTitle', { code: 'SARA' }),
    words('yourCodeGift', { amount: '2 GB', date: dayIn(20) }),
    words('yourCodeDiscount', { percent: '30', date: dayIn(20) }),
  ]);
  assert.deepEqual(await lines({ code: 'SARA' }), [words('yourCodeTitle', { code: 'SARA' }), APP.yourCodeSupports]);
  // It is drawn once, however often the status is read.
  const p = await page({ ...CONNECTED, your_code: { code: 'SARA' } });
  await p.poll();
  assert.equal(p.root.find('fortiva-code').children.length, 2);
  p.status = null;
  await p.poll();
  assert.equal(p.root.find('fortiva-code').children.length, 0);
});
