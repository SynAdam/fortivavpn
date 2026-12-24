// Measures the popup's text in every language, with each place of the
// test's backend chosen, and fails when text is cut, runs out of its box,
// or is drawn over other text. Each line that does not fit must wrap
// (popup.css). It also fails when the popup is taller than the 600 pixels
// a browser shows. It also checks that the country and the day Premium ends
// read in the popup's language, also where the browser has no data for
// that language: Chrome has none for Uzbek.
//
//   node browser/build.mjs && node browser/test/e2e/layout.mjs
//   node browser/build.mjs && \
//   FIREFOX=... GECKODRIVER=... SELENIUM=... node browser/test/e2e/layout.mjs firefox
//
// The first runs the Chrome build in Chromium with Playwright, as
// chrome.mjs does (PLAYWRIGHT and CHROMIUM as there). The second runs the
// Firefox build in Firefox with selenium-webdriver and geckodriver, as
// firefox.mjs does; its header says where to get each. Both are headless.
// Firefox keeps a window at least 500 pixels wide, so there the popup is
// measured in a frame of 360 by 600 pixels, a popup's size.
// SCREENSHOTS=<dir> keeps a picture of each popup that failed.
//
// Nothing connects. The popup is shown on (the state the background keeps
// while a proxy carries the pages, written to storage by the test), off
// with the Terms line, while another extension holds the proxy setting,
// on a used-up day, and with each sheet open. For each language that is 8
// places on, 4 other popups and 2 sheets. The popup on, the popup off with
// the Terms line and the popup while another extension holds the proxy
// setting are also measured with each of the 59 cities of the app's place
// table written in as the place, 177 more for each language. A fake
// backend on this computer answers the popup, and the backend's real name
// is sent to this computer, so nothing reaches it.

import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import http from 'node:http';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import { LANGUAGES, formatDate, localizeDigits, t } from '../../src/i18n.js';
import { PLACES } from '../../src/strings.gen.js';
import { placeName } from '../../src/view.js';

const here = dirname(fileURLToPath(import.meta.url));
const browserName = process.argv[2] || 'chrome';
if (!['chrome', 'firefox'].includes(browserName)) {
  console.error(`FAIL: say chrome or firefox, not ${browserName}`);
  process.exit(1);
}
const extension = join(here, '..', '..', 'dist', browserName);
const work = mkdtempSync(join(tmpdir(), `fortiva-layout-${browserName}-`));
const shots = process.env.SCREENSHOTS;
if (shots) mkdirSync(shots, { recursive: true });
const DEVICE = '00000000-0000-4000-8000-000000000000';
const GB20 = 20 * 2 ** 30;
// A Firefox popup is 360 pixels wide, as a Chrome one is: body's width.
const WIDTH = 360;
const HEIGHT = 600;

// The places the test's backend offers, each popup loaded with one of them
// chosen. Their country names are among the longest in the 19 languages,
// such as "Vereinigte Staaten" and "Amerika Birleşik Devletleri".
const CITIES = [
  ['DE', 'Nuremberg'], ['DE', 'Falkenstein'], ['DE', 'Frankfurt'], ['FI', 'Helsinki'],
  ['US', 'Ashburn'], ['US', 'Hillsboro'], ['SG', 'Singapore'], ['NL', 'Amsterdam'],
];
// Every city of the app's place table (lib/data/place_names.dart), with its
// country. The popup is also measured with each of them as the chosen
// place, because some are longer in some languages than the places above:
// "Dubai, Vereinigte Arabische Emirate" in German. The test fails when the
// table has a city that is not here.
const COUNTRY_OF = {
  Almaty: 'KZ', Amsterdam: 'NL', Ashburn: 'US', Athens: 'GR', Baku: 'AZ', Bangkok: 'TH', Belgrade: 'RS',
  Berlin: 'DE', Bratislava: 'SK', Brussels: 'BE', Bucharest: 'RO', Budapest: 'HU', Chicago: 'US',
  Copenhagen: 'DK', Dubai: 'AE', Dublin: 'IE', Falkenstein: 'DE', Frankfurt: 'DE', Helsinki: 'FI',
  Hillsboro: 'US', 'Ho Chi Minh City': 'VN', 'Hong Kong': 'HK', Istanbul: 'TR', Jakarta: 'ID',
  Johannesburg: 'ZA', 'Kuala Lumpur': 'MY', Kyiv: 'UA', Lisbon: 'PT', London: 'GB', 'Los Angeles': 'US',
  Luxembourg: 'LU', Madrid: 'ES', Manila: 'PH', Moscow: 'RU', 'New York': 'US', Nuremberg: 'DE', Oslo: 'NO',
  Paris: 'FR', Prague: 'CZ', Riga: 'LV', Rome: 'IT', 'São Paulo': 'BR', Seoul: 'KR', Singapore: 'SG',
  Sofia: 'BG', Stockholm: 'SE', Sydney: 'AU', Taipei: 'TW', Tallinn: 'EE', Tashkent: 'UZ', Tbilisi: 'GE',
  Tokyo: 'JP', Toronto: 'CA', Vancouver: 'CA', Vienna: 'AT', Vilnius: 'LT', Warsaw: 'PL', Yerevan: 'AM',
  Zurich: 'CH',
};
const flag = (cc) => String.fromCodePoint(...[...cc].map((c) => 0x1f1e6 + c.charCodeAt(0) - 65));
const labelOf = ([cc, city]) => `Fortiva ${flag(cc)} ${city}`;
const EVERY_CITY = Object.keys(PLACES).map((city) => [COUNTRY_OF[city], city]);
// Each on a port of its own, as the extension tells proxies apart by
// address. Nothing listens there, and nothing is sent there.
const proxyOf = (c, i) => ({ server_id: 10 + i, host: 'localhost', port: 9 + i, label: labelOf(c), username: 'fortiva', password: 'x' });
const PROXIES = CITIES.map(proxyOf);
// Premium ends at noon, so the day is the same on every computer's clock.
const UNTIL = '2027-01-21T12:00:00.000Z';

// --- a fake backend -----------------------------------------------------------
// mode is what the allowance is: premium (no limit), limited, or spent.
const backend = { mode: 'premium' };
const api = http.createServer((req, res) => {
  req.resume();
  req.on('end', () => {
    const send = (obj) => {
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(obj));
    };
    if (req.url === '/api/v1/devices/register') return send({});
    if (/^\/api\/v1\/devices\/[0-9a-f-]{36}\/billing$/.test(req.url)) {
      return send({ enabled: true, premium: { active: backend.mode === 'premium', until: UNTIL }, rails: { codes: true } });
    }
    if (req.url === '/api/v1/configs/browser') {
      const resets = new Date(Date.now() + 5 * 3600e3 + 60e3).toISOString();
      if (backend.mode === 'spent') {
        return send({ proxies: [], quota: { unlimited: false, limit_bytes: GB20, used_bytes: GB20, remaining_bytes: 0, blocked: true, resets_at: resets }, refresh_after_s: 3600 });
      }
      return send({
        proxies: PROXIES,
        quota: backend.mode === 'premium'
          ? { unlimited: true, limit_bytes: 0, used_bytes: 0, remaining_bytes: 0, blocked: false }
          : { unlimited: false, limit_bytes: GB20, used_bytes: 3 * 2 ** 30, remaining_bytes: 17 * 2 ** 30, blocked: false, resets_at: resets },
        refresh_after_s: 3600,
      });
    }
    res.writeHead(404);
    res.end();
  });
});
await new Promise((r) => api.listen(0, '127.0.0.1', r));
const apiBase = `http://127.0.0.1:${api.address().port}`;

// --- what runs in the popup ----------------------------------------------------

// measure runs in the popup's page and returns what is wrong with the text
// under scope (a selector; the page without its sheets when empty), and
// the page's height. Text is wrong when an element cuts it with "...",
// when it runs out of a box it is in (beyond what a tall script's letters
// may reach above and below their line), or when it is drawn over other
// text. A list that scrolls (the places) may hold more than it shows: what
// it scrolled out of sight counts only for running out sideways. It is
// passed to the browser as source, so it uses nothing from this file. It
// waits two frames first, so the popup has drawn the shield smaller where
// it would be taller than 600 pixels (the ResizeObserver in popup.js).
async function measure(scopeSelector) {
  for (let i = 0; i < 2; i++) await new Promise((r) => requestAnimationFrame(r));
  const scope = scopeSelector ? document.querySelector(scopeSelector) : document.body;
  const problems = [];
  const nameOf = (e) => (e.id ? `#${e.id}` : e.tagName.toLowerCase() + (typeof e.className === 'string' && e.className.trim() ? `.${e.className.trim().split(/\s+/).join('.')}` : ''));
  const where = (e) => {
    const parts = [];
    for (let p = e; p && p !== document.body && parts.length < 3; p = p.parentElement) parts.unshift(nameOf(p));
    return parts.join(' > ');
  };
  const texts = [];
  const scrolls = (v) => v === 'auto' || v === 'scroll';
  const walker = document.createTreeWalker(scope, NodeFilter.SHOW_TEXT);
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    if (!node.nodeValue.trim()) continue;
    const el = node.parentElement;
    // The language list is the browser's own, and .sr is for screen
    // readers only.
    if (el.closest('select, option, .sr, script, style, [hidden]')) continue;
    if (!scopeSelector && el.closest('dialog')) continue;
    const range = document.createRange();
    range.selectNodeContents(node);
    const rects = [...range.getClientRects()].filter((r) => r.width > 0.5 && r.height > 0.5);
    if (!rects.length) continue;
    // What is in sight: each line cut to the lists that scroll around it.
    let seen = rects.map((r) => ({ left: r.left, right: r.right, top: r.top, bottom: r.bottom, height: r.height }));
    for (let box = el.parentElement; box && box !== scope.parentElement; box = box.parentElement) {
      if (!scrolls(getComputedStyle(box).overflowY)) continue;
      const b = box.getBoundingClientRect();
      seen = seen
        .map((r) => ({ ...r, top: Math.max(r.top, b.top), bottom: Math.min(r.bottom, b.bottom) }))
        .filter((r) => r.bottom - r.top > 0.5);
    }
    texts.push({ el, rects, seen, text: node.nodeValue.trim().slice(0, 60) });
  }
  for (const { el, rects, text } of texts) {
    // Every box the text is in, up to the scope: an open sheet is drawn
    // over the page, outside the page's own boxes. Above a list that
    // scrolls, only sideways.
    let scrolled = false;
    for (let box = el, last = false; box && !last; box = box.parentElement) {
      last = box === scope;
      const cs = getComputedStyle(box);
      if (cs.textOverflow === 'ellipsis' && cs.overflowX !== 'visible' && box.scrollWidth > box.clientWidth + 1) {
        problems.push(`${where(box)} cuts "${text}" with "..."`);
      }
      if (cs.display === 'inline' || cs.display === 'contents') continue;
      const b = box.getBoundingClientRect();
      for (const r of rects) {
        if (r.left < b.left - 1 || r.right > b.right + 1) {
          problems.push(`"${text}" runs out of ${where(box)} by ${Math.round(Math.max(b.left - r.left, r.right - b.right))} px sideways`);
        }
        // The letters of some scripts reach above and below their line.
        const slack = 0.3 * r.height + 1;
        if (!scrolled && !scrolls(cs.overflowY) && (r.top < b.top - slack || r.bottom > b.bottom + slack)) {
          problems.push(`"${text}" runs out of ${where(box)} by ${Math.round(Math.max(b.top - r.top, r.bottom - b.bottom))} px up or down`);
        }
      }
      if (scrolls(cs.overflowY)) scrolled = true;
    }
    for (const r of rects) {
      if (r.left < -1 || r.right > window.innerWidth + 1) problems.push(`"${text}" runs out of the popup`);
    }
  }
  for (let i = 0; i < texts.length; i++) {
    for (let j = i + 1; j < texts.length; j++) {
      const over = texts[i].seen.some((a) => texts[j].seen.some((b) => {
        const w = Math.min(a.right, b.right) - Math.max(a.left, b.left);
        const h = Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top);
        return w > 2 && h > 0.5 * Math.min(a.height, b.height);
      }));
      if (over) problems.push(`"${texts[i].text}" (${where(texts[i].el)}) and "${texts[j].text}" (${where(texts[j].el)}) are drawn over each other`);
    }
  }
  const read = (sel) => {
    const e = document.querySelector(sel);
    return e && !e.closest('[hidden]') ? e.textContent.trim() : null;
  };
  // Whether the browser has date data for the popup's language, as
  // hasDateData in i18n.js reads it.
  const lang = document.documentElement.lang;
  let browserDates = false;
  try {
    const f = new Intl.DateTimeFormat(lang === 'fa' ? 'fa-u-ca-persian' : lang, { month: 'short', timeZone: 'UTC' });
    const o = f.resolvedOptions();
    const month = f.formatToParts(Date.UTC(2027, 0, 15, 12)).find((p) => p.type === 'month');
    browserDates = o.locale.split('-')[0] === lang && (lang !== 'fa' || o.calendar === 'persian') && !!month && !/^M\d+$/.test(month.value.trim());
  } catch {
    // No data.
  }
  return {
    problems: [...new Set(problems)],
    // The popup's own height: a browser makes the popup as tall as its
    // content, up to 600 pixels.
    height: Math.ceil(document.body.getBoundingClientRect().height),
    // The shield's side, 120 pixels unless the popup drew it smaller.
    side: document.querySelector('#power').offsetHeight,
    width: window.innerWidth,
    texts: texts.length,
    place: read('#placeValue'),
    location: read('#location'),
    quota: read('#quotaLine'),
    browserDates,
  };
}

// ready says whether the popup in lang shows the backend's answer of the
// kind wanted: no placeholder is left, and the allowance is premium (the
// line is more than "Unlimited data"), limited (the bar) or spent (the
// spent data card). Premium and limited have the location row too.
function ready([lang, kind, unlimited]) {
  const q = (s) => document.querySelector(s);
  if (document.documentElement.lang !== lang || document.fonts.status !== 'loaded' || q('.skeleton') || q('#quota').hidden) return false;
  if (kind === 'spent') return q('#quota').hasAttribute('data-spent');
  if (q('#placeRow').hidden || !q('#placeValue').textContent.trim()) return false;
  if (kind === 'premium') return q('#quotaLine').textContent.trim() !== unlimited;
  return !q('#bar').hidden && !q('#quota').hasAttribute('data-spent');
}

// measurePlaced writes place where the popup shows the chosen place, in
// the location row and, while on, under the shield (renderPlaces and
// render in popup.js write placeName there), then measures the page as
// measure does. Both are one call, so no answer that comes meanwhile can
// draw the popup again in between.
const measurePlaced = new Function('place', `
  document.querySelector('#placeValue').textContent = place;
  const where = document.querySelector('#location');
  if (!where.hidden) where.lastElementChild.textContent = place;
  return (${measure})('');
`);

// --- the browsers ----------------------------------------------------------------
// Each gives: set(values) and remove(keys) for the extension's storage,
// open() to load the popup again, wait(fn, ...args) until fn is true in
// the popup, run(fn, ...args) for what fn returns there, and shot(file).

async function chrome() {
  const { chromium } = await import(process.env.PLAYWRIGHT || 'playwright');
  const context = await chromium.launchPersistentContext(join(work, 'profile'), {
    channel: 'chromium',
    executablePath: process.env.CHROMIUM || undefined,
    headless: true,
    args: [
      `--disable-extensions-except=${extension}`,
      `--load-extension=${extension}`,
      '--host-resolver-rules=MAP api.fortivavpn.com 127.0.0.1',
    ],
  });
  let worker = context.serviceWorkers()[0];
  if (!worker) worker = await context.waitForEvent('serviceworker');
  const id = new URL(worker.url()).host;
  const page = await context.newPage();
  await page.setViewportSize({ width: WIDTH, height: HEIGHT });
  const popup = `chrome-extension://${id}/popup.html`;
  const agent = await worker.evaluate(() => navigator.userAgent);
  return {
    version: `Chromium ${(/Chrome\/([\d.]+)/.exec(agent) || [])[1] || ''}`.trim(),
    set: (values) => worker.evaluate((v) => chrome.storage.local.set(v), values),
    remove: (keys) => worker.evaluate((k) => chrome.storage.local.remove(k), keys),
    open: async () => {
      await page.goto(popup);
    },
    wait: async (fn, arg) => {
      await page.waitForFunction(fn, arg, { timeout: 60000, polling: 200 });
    },
    run: (fn, arg) => page.evaluate(fn, arg),
    shot: (file) => page.screenshot({ path: file, fullPage: true }),
    close: () => context.close(),
  };
}

async function firefox() {
  for (const name of ['FIREFOX', 'GECKODRIVER']) {
    if (!process.env[name]) throw new Error(`${name} is not set; firefox.mjs's header says where to get it`);
  }
  const require = createRequire(process.env.SELENIUM || import.meta.url);
  const entry = process.env.SELENIUM || require.resolve('selenium-webdriver');
  const { Builder, By } = require(entry);
  const ff = require(join(dirname(entry), 'firefox.js'));
  const ADDON_ID = 'browser@fortivavpn.com';
  const UUID = '5d0c4a2e-8b7f-4c1d-9e3a-6f2b1c0d9e8f';
  const options = new ff.Options()
    .setBinary(process.env.FIREFOX)
    .setPreference('extensions.webextensions.uuids', JSON.stringify({ [ADDON_ID]: UUID }))
    .setPreference('network.dns.localDomains', 'api.fortivavpn.com')
    .addArguments('-headless', `--width=${WIDTH}`, `--height=${HEIGHT}`);
  const service = new ff.ServiceBuilder(process.env.GECKODRIVER).addArguments('--allow-system-access');
  const driver = await new Builder().forBrowser('firefox').setFirefoxOptions(options).setFirefoxService(service).build();
  try {
    await driver.manage().setTimeouts({ pageLoad: 120000, script: 120000 });
    await driver.installWebExtension(extension, { permanent: false, allowPrivateBrowsing: false });
    // Firefox keeps a window at least 500 pixels wide, and a popup is 360.
    // So the popup is measured in a frame of a popup's size, 360 by 600, in
    // a page of the extension's own. open loads the frame again.
    await driver.manage().window().setRect({ width: 600, height: 900 });
    await driver.get(`moz-extension://${UUID}/popup.html`);
    const open = async () => {
      await driver.switchTo().defaultContent();
      await driver.executeAsyncScript(
        `const done = arguments[arguments.length - 1];
         let f = document.getElementById('popup');
         if (!f) {
           document.body.replaceChildren();
           f = document.createElement('iframe');
           f.id = 'popup';
           f.style.cssText = 'display: block; border: 0; width: ' + arguments[0] + 'px; height: ' + arguments[1] + 'px';
           document.body.append(f);
         }
         f.addEventListener('load', () => done(true), { once: true });
         f.src = 'popup.html?' + Date.now();`,
        WIDTH, HEIGHT,
      );
      await driver.switchTo().frame(await driver.findElement(By.id('popup')));
    };
    await open();
    const [width, height] = await driver.executeScript('return [window.innerWidth, window.innerHeight]');
    if (width !== WIDTH || height !== HEIGHT) throw new Error(`the popup's frame is ${width} by ${height} pixels, not ${WIDTH} by ${HEIGHT}`);
    const call = (fn, arg) => driver.executeScript(`return (${fn})(arguments[0])`, arg === undefined ? null : arg);
    const storage = (method, value) => driver.executeAsyncScript(
      `const done = arguments[arguments.length - 1];
       browser.storage.local[arguments[0]](arguments[1]).then(() => done(true), (e) => done(String(e)));`,
      method, value,
    );
    const caps = await driver.getCapabilities();
    return {
      version: `Firefox ${caps.get('browserVersion')} (a page of ${width} by ${height} pixels)`,
      set: (values) => storage('set', values),
      remove: (keys) => storage('remove', keys),
      open,
      wait: async (fn, arg) => {
        const end = Date.now() + 60000;
        while (!(await call(fn, arg))) {
          if (Date.now() > end) throw new Error(`the popup was never ready: ${fn.name || 'wait'}(${JSON.stringify(arg)})`);
          await new Promise((r) => setTimeout(r, 200));
        }
      },
      run: (fn, arg) => call(fn, arg),
      shot: async (file) => writeFileSync(file, Buffer.from(await driver.takeScreenshot(), 'base64')),
      close: () => driver.quit(),
    };
  } catch (e) {
    await driver.quit().catch(() => {});
    throw e;
  }
}

// --- the test -------------------------------------------------------------------
const failures = [];
const heights = [];
const ownDates = new Set();
let b = null;
let pages = 0;

// check reads one popup and keeps what is wrong with it. With place, the
// popup is read with that place written in it (measurePlaced).
async function check(lang, what, scope = '', place = null) {
  const m = place === null ? await b.run(measure, scope) : await b.run(measurePlaced, place);
  if (!m) throw new Error(`${lang}, ${what}: the popup could not be read`);
  pages++;
  if (m.width !== WIDTH) failures.push(`${lang}, ${what}: the popup is ${m.width} pixels wide, not ${WIDTH}`);
  if (!m.texts) failures.push(`${lang}, ${what}: no text found`);
  for (const p of m.problems) failures.push(`${lang}, ${what}: ${p}`);
  if (!scope) heights.push({ lang, what, height: m.height, side: m.side });
  if (m.problems.length && shots) await b.shot(join(shots, `layout-${browserName}-${lang}-${what.replace(/[^a-z0-9]+/gi, '-')}.png`)).catch(() => {});
  return m;
}

// everyCity reads the popup shown with each city of the app's table as
// the chosen place.
async function everyCity(lang, what) {
  for (const city of EVERY_CITY) await check(lang, `${what}, with ${city[1]} written in`, '', placeName(labelOf(city), lang));
}

// show writes the state to storage, loads the popup again, and waits for
// the backend's answer of the kind wanted (ready). The last answer is
// removed first, so the popup waits for a fresh one.
async function show(lang, state, kind) {
  backend.mode = kind;
  await b.remove(['quota', 'proxies', 'fetchedAt', 'billingAt', 'pickWaits', 'pickAsking']);
  await b.set({ language: lang, ...state });
  await b.open();
  await b.wait(ready, [lang, kind, t(lang, 'quotaUnlimited')]);
}

try {
  const missing = EVERY_CITY.filter(([cc]) => !cc).map(([, city]) => city);
  if (missing.length) failures.push(`the app's place table has cities this test gives no country: ${missing.join(', ')}`);
  b = browserName === 'chrome' ? await chrome() : await firefox();
  await b.set({ apiBase, deviceId: DEVICE });
  const premium = { enabled: true, codes: true, premium: { active: true, until: UNTIL } };
  for (const lang of LANGUAGES) {
    // The day Premium ends as the extension writes it from its own data,
    // for a browser that has no dates for lang, and its year.
    const own = t(lang, 'premiumActiveUntil', { date: formatDate(UNTIL, lang, false) });
    const year = localizeDigits(lang === 'fa' ? '1405' : '2027', lang);
    for (const [i, city] of CITIES.entries()) {
      const label = labelOf(city);
      const what = `on in ${city[1]}`;
      // On, as the background keeps it while a proxy carries the pages, but
      // not wanted, so no check of the background's turns it off.
      await show(lang, {
        status: 'on', wanted: false, error: '', shieldPressed: true, billing: premium,
        route: { mode: 'full', proxies: [PROXIES[i]] }, chosenLocation: label, pickedServerId: 10 + i,
      }, 'premium');
      const m = await check(lang, what);
      // The place is the app's city and country in lang, in the row and
      // under the shield.
      const place = placeName(label, lang);
      if (m.place !== place) failures.push(`${lang}, ${what}: the location row says ${JSON.stringify(m.place)}, not ${JSON.stringify(place)}`);
      if (!m.location || !m.location.endsWith(place)) failures.push(`${lang}, ${what}: under the shield it says ${JSON.stringify(m.location)}, not ${JSON.stringify(place)}`);
      // The day Premium ends has its month's name in lang, never CLDR's
      // root "M01". A browser without the language's dates gets the
      // extension's own words.
      if (!m.browserDates) ownDates.add(lang);
      if (!m.browserDates && m.quota !== own) failures.push(`${lang}, ${what}: the browser has no ${lang} dates, and the Premium line says ${JSON.stringify(m.quota)}, not ${JSON.stringify(own)}`);
      if (/\bM\d{1,2}\b/.test(m.quota || '') || !(m.quota || '').includes(year)) failures.push(`${lang}, ${what}: the Premium line says ${JSON.stringify(m.quota)}`);
    }

    // The last popup on, with every city of the app's table written in.
    await everyCity(lang, 'on');

    // Both sheets, from the last popup: every place, and the code sheet
    // with Buy on the website.
    await b.run(() => document.querySelector('#placeRow').click());
    await b.wait((n) => document.querySelector('#placeSheet').open && document.querySelectorAll('#placeList .place').length > n, CITIES.length);
    await check(lang, 'the sheet of places', '#placeSheet');
    await b.run(() => document.querySelector('#placeSheet').close());
    await b.run(() => document.querySelector('#codeRow').click());
    await b.wait(() => document.querySelector('#codeSheet').open && !document.querySelector('#buy').hidden);
    await check(lang, 'the code sheet', '#codeSheet');
    await b.run(() => document.querySelector('#codeSheet').close());

    // Off and automatic, with an allowance that has a limit, and the Terms
    // line of a new install; then the same with a place chosen; then a
    // used-up day, which has no location row.
    const off = {
      status: 'off', wanted: false, error: '', shieldPressed: false, billing: { ...premium, premium: { active: false, until: null } },
      route: { mode: 'off' }, chosenLocation: '', pickedServerId: 0,
    };
    await show(lang, off, 'limited');
    await check(lang, 'off with the Terms line');
    await show(lang, { ...off, chosenLocation: labelOf(CITIES[4]), pickedServerId: 14 }, 'limited');
    await check(lang, 'off in Ashburn with the Terms line');
    await everyCity(lang, 'off with the Terms line');
    // Another extension holds the proxy setting, which a click found, so
    // the Terms line is gone and a line under the headline says so. Until
    // 2026-12-24 this popup was 610 pixels in Russian.
    await show(lang, { ...off, status: 'other_controls', error: 'other_controls', shieldPressed: true, chosenLocation: labelOf(CITIES[4]), pickedServerId: 14 }, 'limited');
    await check(lang, 'another extension holds the proxy setting, in Ashburn');
    await everyCity(lang, 'another extension holds the proxy setting');
    await show(lang, { ...off, shieldPressed: true }, 'spent');
    await check(lang, 'used up');
  }
} catch (e) {
  failures.push(`the test stopped: ${(e && e.stack) || e}`);
} finally {
  if (b) await b.close().catch(() => {});
  api.close();
  rmSync(work, { recursive: true, force: true });
}

const tallest = heights.reduce((a, h) => (h.height > a.height ? h : a), { height: 0 });
const over = heights.filter((h) => h.height > HEIGHT);
console.log(`${b ? b.version : browserName}: ${pages} popups in ${LANGUAGES.length} languages; tallest ${tallest.height} px (${tallest.lang}, ${tallest.what})`);
const smaller = heights.filter((h) => h.side < 120);
if (smaller.length) console.log(`the shield drawn smaller to fit 600 px: ${smaller.map((h) => `${h.lang} ${h.what} (${h.side} px)`).join('; ')}`);
// A browser makes a popup as tall as its content up to 600 pixels, and
// the rest has to be scrolled to: the note at the bottom would be cut.
for (const h of over) failures.push(`${h.lang}, ${h.what}: the popup is ${h.height} pixels tall, more than the ${HEIGHT} a browser shows`);
console.log(`dates from the extension's own data: ${[...ownDates].join(', ') || 'none'}`);
if (failures.length) {
  for (const f of failures) console.error(`FAIL: ${f}`);
  console.error(`${failures.length} problems`);
  process.exit(1);
}
console.log('passed: no text cut, run out of its box or drawn over other text');
