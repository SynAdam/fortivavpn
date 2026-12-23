// Runs the LuCI page (status.js) with a small stand-in for LuCI and the
// document, and checks the list of locations: what it offers, how it names
// them, and what it does when someone chooses one. Then the Premium part,
// the links to the website, and the line under the status that going on
// agrees to the Terms.
//
//   node --test router/test/status_page.test.mjs

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

const source = readFileSync(new URL('../files/www/luci-static/resources/view/fortiva/status.js', import.meta.url), 'utf8');
// The app's English words, which the page uses too.
const APP = JSON.parse(readFileSync(new URL('../../lib/l10n/app_en.arb', import.meta.url), 'utf8'));
// What the app says for a location that does not load.
const PLACE_UNAVAILABLE = APP.myServersPlaceUnavailable;

// LuCI's own String.prototype.format (cbi.js), for the %s the page uses.
String.prototype.format ??= function (...args) {
  return this.replace(/%s/g, () => String(args.shift()));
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

// The page showing status, and what it asked the program to do.
async function page(status, answer = { ok: true }) {
  const root = new Node('body');
  const p = { status, answer, asked: [], said: [] };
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
    ui: { createHandlerFn: (self, f) => (ev) => f.call(self, ev), addNotification: (_, node) => p.said.push(node.textContent) },
    uci: { load: async () => {} },
    form: { Map: FormMap },
    poll: { add: (f) => (p.poll = f) },
    L: { bind: (f, self) => f.bind(self), resolveDefault: (v, d) => Promise.resolve(v).catch(() => d) },
    E: (tag, attrs, children) => new Node(tag, attrs, children),
    _: (s) => s,
    document: { getElementById: (id) => root.find(id) },
    Date: BrowserDate,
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
  p.links = () => root.all('a').map((a) => ({ href: a.href, target: a.target, rel: a.rel, text: a.textContent }));
  p.data = () => p.table.children.map((r) => r.textContent).find((t) => t.startsWith('Data'));
  p.options = () => p.select.children.map((o) => `${o.value} ${o.textContent}`);
  p.terms = root.find('fortiva-terms');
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
