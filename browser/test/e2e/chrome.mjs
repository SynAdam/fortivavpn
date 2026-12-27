// Runs the built Chrome extension in Chromium and checks the whole path: the
// popup's button, the backend calls, each proxy checked on its own, an
// HTTPS proxy asking for credentials and getting them, a page loaded
// through the proxy that works while the first one answers 502, WebRTC kept
// to the proxies, the tries after a failure, a location fetched by name, a
// used-up allowance, turning it off, Buy on the website, and the Terms line
// under the shield.
//
//   node browser/build.mjs && node browser/test/e2e/chrome.mjs
//
// Needs Playwright with its Chromium (npx playwright install chromium) and
// openssl. Set PLAYWRIGHT to its index.mjs when it is installed elsewhere.
// E2E_DEBUG=1 prints each CONNECT the working proxy gets.
// Everything runs on this computer except the pages it loads
// (www.gstatic.com and example.com), which the test proxy fetches, or the
// browser fetches direct.

import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync } from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import net from 'node:net';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// PLAYWRIGHT names Playwright's entry file when it is not installed here,
// for example .../node_modules/playwright/index.mjs.
const { chromium } = await import(process.env.PLAYWRIGHT || 'playwright');

const here = dirname(fileURLToPath(import.meta.url));
const extension = join(here, '..', '..', 'dist', 'chrome');
const work = mkdtempSync(join(tmpdir(), 'fortiva-e2e-'));
const PASSWORD = '0b5c9c64-5b44-4e0f-9b1b-6f1d0f7d2a11';
// A device id whose place in a list of two is the start, so the proxy that
// answers 502 is checked first.
const DEVICE = '00000000-0000-4000-8000-000000000000';
const GB20 = 20 * 2 ** 30;

function fail(why) {
  console.error(`FAIL: ${why}`);
  process.exit(1);
}

// --- test HTTPS proxies ---------------------------------------------------------
execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1', '-subj', '/CN=localhost',
  '-keyout', join(work, 'key.pem'), '-out', join(work, 'cert.pem')], { stdio: 'ignore' });
const tls = { key: readFileSync(join(work, 'key.pem')), cert: readFileSync(join(work, 'cert.pem')) };
const ASK = 'HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm="Fortiva"\r\nContent-Length: 0\r\n\r\n';
const FORBIDDEN = 'HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n';

// A proxy that wants Basic credentials. It carries every request until
// refuseAll, which closes its tunnels and answers 407 to every request from
// then on, as when the panel switched this browser off. hold, when set, is
// called with a CONNECT to the check's host and returns a promise that lets
// it through.
function workingProxy() {
  const p = { challenged: 0, refused: 0, tunnels: [], mode: 'works', hold: null, open: new Set() };
  p.refuseAll = () => {
    p.mode = 'refuses';
    for (const s of p.open) s.destroy();
  };
  p.server = https.createServer(tls);
  p.server.on('connect', async (req, socket, head) => {
    socket.on('error', () => {});
    p.open.add(socket);
    socket.on('close', () => p.open.delete(socket));
    const auth = req.headers['proxy-authorization'] || '';
    if (process.env.E2E_DEBUG) console.log(`${Date.now() % 100000} CONNECT ${req.url} auth=${!!auth} mode=${p.mode}`);
    if (!auth) {
      p.challenged++;
      socket.end(ASK);
      return;
    }
    const [user, pass] = Buffer.from(auth.replace(/^Basic /, ''), 'base64').toString().split(':');
    if (pass !== PASSWORD || !user || p.mode === 'refuses') {
      // As the edge proxy does since version 3: credentials it refuses get
      // 403, not a second 407, so Chrome shows no password box.
      p.refused++;
      socket.end(FORBIDDEN);
      return;
    }
    if (p.hold && req.url === 'www.gstatic.com:443') {
      const release = p.hold;
      p.hold = null;
      await release();
    }
    p.tunnels.push(req.url);
    const [host, port] = req.url.split(':');
    const up = net.connect(Number(port), host, () => {
      socket.write('HTTP/1.1 200 Connection established\r\n\r\n');
      up.write(head);
      up.pipe(socket);
      socket.pipe(up);
    });
    up.on('error', () => socket.destroy());
    socket.on('error', () => up.destroy());
  });
  return p;
}

// A proxy whose server lost its Xray: it answers every CONNECT with 502.
function brokenProxy() {
  const p = { tunnels: [] };
  p.server = https.createServer(tls);
  p.server.on('connect', (req, socket) => {
    socket.on('error', () => {});
    p.tunnels.push(req.url);
    socket.end('HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n');
  });
  return p;
}

const good = workingProxy();
const bad = brokenProxy();
// The proxy of a location the backend first sends by name only.
const far = workingProxy();
for (const p of [good, bad, far]) {
  await new Promise((r) => p.server.listen(0, '127.0.0.1', r));
  p.port = p.server.address().port;
}

// --- a fake backend -----------------------------------------------------------
const calls = [];
const registers = [];
const backend = {
  // The proxies it hands out, in server id order: the broken one first.
  proxies: () => [
    { server_id: 1, host: 'localhost', port: bad.port, label: 'Broken server', username: 'fortiva', password: PASSWORD },
    { server_id: 2, host: 'localhost', port: good.port, label: 'Test server', username: 'fortiva', password: PASSWORD },
  ],
  // Keys it adds to the answer, from the request: the other locations.
  more: () => ({}),
  outOfData: false,
  // Milliseconds the next configs/browser answer waits.
  delay: 0,
  // Whether its answers turn the session events on.
  sessionEvents: false,
  // Its answer about Premium (GET devices/{id}/billing): sales on, and no
  // keys taken until the test says so.
  billing: { enabled: true, premium: { active: false, until: null }, rails: { google_play: true, codes: false } },
  // Whether the browser has Premium: no limit on its allowance.
  premium: false,
  // An event's gift it offers (gift_event), or null, and the part of the
  // allowance the gift adds once taken (event_gift_bytes).
  gift: null,
  giftBytes: 0,
};
// When Premium ends once an event's Premium days were taken.
const PREMIUM_LATER = '2027-01-28T12:00:00Z';
// The bodies of the gift claims and seen reports it took, with their route.
const giftCalls = [];
// The session events it took.
const events = [];
const api = http.createServer((req, res) => {
  let body = '';
  req.on('data', (c) => (body += c));
  req.on('end', async () => {
    const data = body ? JSON.parse(body) : {};
    const send = (obj) => {
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(obj));
    };
    if (req.headers['x-app-platform'] !== 'browser') return fail(`${req.url} came without X-App-Platform: browser`);
    calls.push(req.url);
    if (req.url === '/api/v1/devices/register') {
      registers.push(data);
      return send({});
    }
    if (req.method === 'GET' && /^\/api\/v1\/devices\/[0-9a-f-]{36}\/billing$/.test(req.url)) {
      return send(backend.billing);
    }
    const giftRoute = /^\/api\/v1\/devices\/[0-9a-f-]{36}\/event-gift\/(claim|seen)$/.exec(req.url);
    if (giftRoute) {
      giftCalls.push({ route: giftRoute[1], ...data });
      if (giftRoute[1] === 'seen') return send({ accepted: true });
      backend.gift = { ...backend.gift, claimed: true };
      if (data.gift === 'premium_days') {
        backend.billing = { ...backend.billing, premium: { active: true, until: PREMIUM_LATER, source: 'event_gift' } };
        return send({
          claimed: true, event_id: data.event_id, bytes_per_day: 0, until: backend.gift.ends_at, premium_days: backend.gift.premium_days,
          premium_until: PREMIUM_LATER, quota: { unlimited: true, limit_bytes: 0, used_bytes: 0, remaining_bytes: 0, blocked: false },
        });
      }
      backend.giftBytes = backend.gift.bytes_per_day;
      return send({ claimed: true, event_id: data.event_id, until: backend.gift.ends_at, quota: { unlimited: false, limit_bytes: GB20, used_bytes: 0, remaining_bytes: GB20, blocked: false, event_gift_bytes: backend.giftBytes } });
    }
    if (req.url === `/api/v1/devices/${DEVICE}/events`) {
      events.push(...data.events);
      return send({ accepted: data.events.length });
    }
    if (req.url === '/api/v1/configs/browser') {
      const wait = backend.delay;
      backend.delay = 0;
      if (wait) await new Promise((r) => setTimeout(r, wait));
      const gift = backend.gift ? { gift_event: backend.gift } : {};
      const giftBytes = backend.giftBytes ? { event_gift_bytes: backend.giftBytes } : {};
      if (backend.outOfData) {
        return send({
          proxies: [],
          quota: { unlimited: false, limit_bytes: GB20, used_bytes: GB20, remaining_bytes: 0, blocked: true, resets_at: new Date(Date.now() + 5 * 3600e3).toISOString(), ...giftBytes },
          refresh_after_s: 3600,
          ...gift,
        });
      }
      return send({
        proxies: backend.proxies(),
        quota: backend.premium
          ? { unlimited: true, limit_bytes: 0, used_bytes: 0, remaining_bytes: 0, blocked: false }
          : { unlimited: false, limit_bytes: GB20, used_bytes: 0, remaining_bytes: GB20, blocked: false, ...giftBytes },
        refresh_after_s: 3600,
        ...gift,
        ...(backend.sessionEvents && { session_events: true }),
        ...backend.more(data),
      });
    }
    res.writeHead(404);
    res.end();
  });
});
await new Promise((r) => api.listen(0, '127.0.0.1', r));
const apiBase = `http://127.0.0.1:${api.address().port}`;

// --- a fake website: the pages Buy on the website and the Terms line open ----------
const sitePaths = [];
const site = http.createServer((req, res) => {
  sitePaths.push(req.url);
  res.writeHead(200, { 'Content-Type': 'text/html' });
  res.end('<!doctype html><title>Premium</title>');
});
await new Promise((r) => site.listen(0, '127.0.0.1', r));
const siteBase = `http://127.0.0.1:${site.address().port}`;

// --- the browser --------------------------------------------------------------
const context = await chromium.launchPersistentContext(join(work, 'profile'), {
  channel: 'chromium',
  // CHROMIUM names a Chromium to use instead of the one Playwright expects.
  executablePath: process.env.CHROMIUM || undefined,
  headless: true,
  ignoreHTTPSErrors: true,
  args: [
    `--disable-extensions-except=${extension}`,
    `--load-extension=${extension}`,
    // The test proxies' certificate is their own.
    '--ignore-certificate-errors',
  ],
});
let worker = context.serviceWorkers()[0];
if (!worker) worker = await context.waitForEvent('serviceworker');
const id = new URL(worker.url()).host;
await worker.evaluate((values) => chrome.storage.local.set(values), { apiBase, deviceId: DEVICE });

const stored = () => worker.evaluate(() => chrome.storage.local.get(null));
const webrtc = () => worker.evaluate(() => chrome.privacy.network.webRTCIPHandlingPolicy.get({}));
const text = (sel) => popup.evaluate((s) => document.querySelector(s).textContent.trim(), sel);
// The used-up day as the popup shows it: the greyed shield, the app's
// status line with nothing under it, and its spent data card with what is
// left under the bar and no offer of its own, as the app's card has none.
async function usedUpShown(when, page = popup) {
  const read = (sel) => page.evaluate((s) => document.querySelector(s).textContent.trim(), sel);
  try {
    await page.waitForFunction(() => document.querySelector('#status').textContent.trim() === 'Daily data used up', null, { timeout: 10000 });
  } catch {
    fail(`${when}, out of data, the headline says ${await read('#status')}`);
  }
  if ((await page.getAttribute('#power', 'data-face')) !== 'spent') fail(`${when}, out of data, the shield shows ${await page.getAttribute('#power', 'data-face')}`);
  if (!(await page.isHidden('#message'))) fail(`${when}, out of data, a line under the headline says ${await read('#message')}`);
  if ((await read('#quotaLine')) !== 'Daily limit reached') fail(`${when}, out of data, the allowance says ${await read('#quotaLine')}`);
  if (!/^Resets in [45]h$/.test(await read('#quotaReset'))) fail(`${when}, out of data, the reset says ${await read('#quotaReset')}`);
  if ((await read('#quotaLeft')) !== '0 B of 20.0 GB left') fail(`${when}, out of data, under the bar it says ${await read('#quotaLeft')}`);
  const offers = await page.evaluate(() => [...document.querySelectorAll('#quota button, #quota a')].map((e) => e.textContent.trim()));
  if (offers.length) fail(`${when}, out of data, the allowance card offers ${offers.join(', ')}`);
}
async function statusIs(want, timeout) {
  try {
    await popup.waitForFunction((w) => document.querySelector('#status').textContent.trim() === w, want, { timeout });
  } catch {
    const s = await stored();
    fail(`the popup never said ${want}, it says ${await text('#status')}: ${JSON.stringify({ status: s.status, error: s.error, route: s.route && s.route.mode })}`);
  }
}

const popup = await context.newPage();
await popup.setViewportSize({ width: 360, height: 600 });
// The refresh the popup sends when it opens is slow, as from Iran, so the
// click below waits behind it.
backend.delay = 2500;
await popup.goto(`chrome-extension://${id}/popup.html`);
await statusIs('Not connected', 10000);

// The extension is not allowed in incognito windows, so the popup says
// they do not go through Fortiva.
if (await popup.isHidden('#private')) fail('the popup does not say that private windows go direct');
if (!/^Private windows do not go through Fortiva/.test(await text('#private'))) fail(`private note: ${await text('#private')}`);

// A new install says under the shield that going on agrees to the Terms,
// until the shield is first pressed.
async function termsShown(where, want) {
  if (await where.isHidden('#terms')) fail(`${want.lang}: the popup has no Terms line under the shield`);
  const line = await where.evaluate(() => [document.querySelector('#terms').textContent, document.querySelector('#termsLink').textContent, document.querySelector('#termsLink').href]);
  if (line[0] !== want.line || line[1] !== want.link || line[2] !== `https://fortivavpn.com${want.path}`) fail(`${want.lang}: the Terms line is ${JSON.stringify(line)}`);
}
await termsShown(popup, { lang: 'en', line: 'By continuing you agree to the Terms', link: 'Terms', path: '/terms' });
if ((await stored()).shieldPressed !== false) fail(`a new install keeps shieldPressed ${(await stored()).shieldPressed}`);

// The good proxy holds the check that goes through it until a page has been
// loaded meanwhile.
let checkHeld;
const held = new Promise((r) => (checkHeld = r));
let letCheckThrough;
const released = new Promise((r) => (letCheckThrough = r));
good.hold = () => {
  checkHeld();
  return released;
};

await popup.click('#power');
if (!(await popup.isHidden('#terms'))) fail('the Terms line stayed after the shield was pressed');
// The connect waits behind the refresh; the popup keeps showing it.
await new Promise((r) => setTimeout(r, 1500));
if ((await stored()).shieldPressed !== true) fail('the press of the shield was not kept');
if ((await text('#status')) !== 'Connecting') fail(`while a connect waited its turn, the popup said ${await text('#status')}`);
// As in the app, a click while connecting stops the connect.
if ((await popup.getAttribute('#power', 'aria-label')) !== 'Disconnect') fail('while connecting, the button does not stop the connect');
if ((await popup.getAttribute('#power', 'data-face')) !== 'connecting') fail(`while connecting, the shield shows ${await popup.getAttribute('#power', 'data-face')}`);

try {
  await Promise.race([held, new Promise((_, no) => setTimeout(no, 30000))]);
} catch {
  fail(`the good proxy was never checked: good ${JSON.stringify(good.tunnels)}, bad ${JSON.stringify(bad.tunnels)}`);
}
// Only the check goes through the proxy being checked: a page goes direct.
const page = await context.newPage();
const direct = await page.goto('https://example.com/?direct', { timeout: 30000 });
if (!direct || !direct.ok()) fail(`example.com answered ${direct && direct.status()} while a proxy was checked`);
if (good.tunnels.includes('example.com:443') || bad.tunnels.includes('example.com:443')) fail('a page went through a proxy while only the check should have');
letCheckThrough();

await statusIs('Connected', 30000);
if ((await popup.getAttribute('#power', 'data-face')) !== 'on') fail(`connected, the shield shows ${await popup.getAttribute('#power', 'data-face')}`);
if (bad.tunnels.join() !== 'www.gstatic.com:443') fail(`the 502 proxy saw ${JSON.stringify(bad.tunnels)}`);
if (!good.tunnels.includes('www.gstatic.com:443')) fail(`the check did not go through the good proxy: ${good.tunnels}`);
if ((await text('#location')) !== 'Location: Test server') fail(`location: ${await text('#location')}`);
// SCREENSHOTS names a folder to keep pictures of the popup in.
const shots = process.env.SCREENSHOTS;
if (shots) await popup.screenshot({ path: join(shots, 'popup-connected-en.png'), fullPage: true });
const quota = await text('#quotaLine');
if (!/20\.0 GB of 20\.0 GB left/.test(quota)) fail(`quota line: ${quota}`);
if (good.challenged < 1) fail('the proxy never asked for credentials, so onAuthRequired was not tested');

// The 502 proxy does not keep the browser offline: the good one carries the page.
const res = await page.goto('https://example.com/?proxied', { timeout: 30000 });
if (!res || !res.ok()) fail(`example.com answered ${res && res.status()}`);
if (!good.tunnels.includes('example.com:443')) fail(`the page did not go through the good proxy: ${good.tunnels}`);
if (bad.tunnels.includes('example.com:443')) fail('the page went to the 502 proxy');
if (good.refused) fail(`the proxy refused credentials ${good.refused} times`);

let rtc = await webrtc();
if (rtc.value !== 'disable_non_proxied_udp' || rtc.levelOfControl !== 'controlled_by_this_extension') fail(`WebRTC while on: ${JSON.stringify(rtc)}`);

await popup.click('#power');
await statusIs('Not connected', 10000);
const settings = await worker.evaluate(() => chrome.proxy.settings.get({}));
if (settings.value.mode === 'pac_script') fail('the proxy stayed set after turning off');
rtc = await webrtc();
if (rtc.levelOfControl === 'controlled_by_this_extension') fail(`WebRTC stayed set after turning off: ${JSON.stringify(rtc)}`);
// The backend did not turn the session events on, so none were sent.
if (calls.some((u) => u.endsWith('/events'))) fail(`the extension sent events: ${calls}`);
if (registers[0]?.platform !== 'browser' || !/^Chrome \d+/.test(registers[0]?.device_model || '')) fail(`registered as ${JSON.stringify(registers[0])}`);
// The registration carries the computer's time zone, as the browser names it.
const zone = await worker.evaluate(() => new Intl.DateTimeFormat().resolvedOptions().timeZone);
if (!zone || JSON.stringify(registers[0]?.place) !== JSON.stringify({ time_zone: zone })) fail(`registered the place ${JSON.stringify(registers[0]?.place)} in the zone ${zone}`);

// Every proxy fails its check: not connected, and the button stops the tries.
backend.proxies = () => [{ server_id: 1, host: 'localhost', port: bad.port, label: 'Broken server', username: 'fortiva', password: PASSWORD }];
await popup.click('#power');
await popup.waitForSelector('#power[data-state="waiting"]', { timeout: 30000 });
if ((await text('#status')) !== 'Not connected') fail(`after a failure the popup says ${await text('#status')}`);
if ((await text('#message')) !== 'Could not connect') fail(`after a failure the message is ${await text('#message')}`);
if ((await popup.getAttribute('#power', 'aria-label')) !== 'Disconnect') fail('after a failure the button does not turn the tries off');
if ((await worker.evaluate(() => chrome.proxy.settings.get({}))).value.mode === 'pac_script') fail('a failed connect left a PAC script set');
if (shots) await popup.screenshot({ path: join(shots, 'popup-waiting-en.png'), fullPage: true });
await popup.click('#power');
await popup.waitForSelector('#power[data-state="off"]', { timeout: 10000 });
// The popup shows "off" at once; the background turns it off right after.
for (let i = 0; i < 50 && (await stored()).wanted !== false; i++) await new Promise((r) => setTimeout(r, 200));
if ((await stored()).wanted !== false) fail('the button did not stop the tries');

// A spare server is not on the list of locations and is not checked while
// another one works. A place known by name only is on the list: choosing it
// fetches its proxy while the working one stays on, and a place whose proxy
// does not come says so and can be asked for again.
const FAR = 'Fortiva NL Amsterdam';
let farReady = false;
const asked = [];
backend.proxies = () => [
  { server_id: 2, host: 'localhost', port: good.port, label: 'Test server', username: 'fortiva', password: PASSWORD },
  { server_id: 1, host: 'localhost', port: bad.port, label: 'Broken server', username: 'fortiva', password: PASSWORD, spare: true },
];
backend.more = (data) => {
  asked.push([data.offers, data.picked_server_id]);
  if (data.picked_server_id !== 3) return { ordered: true, locations: [{ server_id: 3, country_code: 'NL', city: 'Amsterdam', label: FAR }] };
  if (!farReady) return { ordered: true, pick: 'later' };
  return { ordered: true, proxies: [...backend.proxies(), { server_id: 3, host: 'localhost', port: far.port, label: FAR, username: 'fortiva', password: PASSWORD }] };
};
const badSaw = bad.tunnels.length;
await popup.click('#power');
await statusIs('Connected', 30000);
if (bad.tunnels.length !== badSaw) fail('a spare proxy was checked while another one works');
await popup.click('#placeRow');
const offered = await popup.$$eval('#placeList .name', (all) => all.map((n) => n.textContent));
if (offered.join(' | ') !== 'Automatic | Test server | Amsterdam, Netherlands') fail(`the list of locations: ${offered.join(' | ')}`);
if (shots) await popup.screenshot({ path: join(shots, 'popup-locations-en.png') });
backend.delay = 3000;
await popup.click('#placeList .place:last-child');
// A click outside the popup closes it. One opened again while the backend is
// still asked says so, and not that it failed.
const reopened = await context.newPage();
await reopened.goto(`chrome-extension://${id}/popup.html`);
try {
  await reopened.waitForSelector('#placeRow.asking', { timeout: 2000 });
} catch {
  fail('a popup opened again does not show that the location is asked for');
}
if (!(await reopened.isHidden('#placeWaits'))) fail('a popup opened again says that a call under way failed');
if (!(await reopened.isHidden('#terms'))) fail('a popup opened after the shield was pressed shows the Terms line again');
await reopened.waitForSelector('#placeWaits:not([hidden])', { timeout: 15000 });
if (await reopened.$('#placeRow.asking')) fail('the popup opened again still waits after the answer');
await reopened.close();
await popup.waitForSelector('#placeWaits:not([hidden])', { timeout: 15000 });
if ((await text('#placeWaitsText')) !== 'This location is not available right now. Try again later.' || (await text('#placeRetry')) !== 'Try again') fail(`a location that did not come says ${await text('#placeWaits')}`);
if ((await text('#status')) !== 'Connected' || (await text('#location')) !== 'Location: Test server') fail('asking for a location touched the connection');
if (shots) await popup.screenshot({ path: join(shots, 'popup-location-waits-en.png'), fullPage: true });
farReady = true;
await popup.click('#placeRetry');
try {
  await popup.waitForFunction(() => document.querySelector('#location').textContent.endsWith('Amsterdam, Netherlands'), null, { timeout: 15000 });
} catch {
  fail(`the fetched location is not in use: ${await text('#location')}, ${await text('#status')}`);
}
if (!(await popup.isHidden('#placeWaits'))) fail('the note stayed after the location came');
if (!far.challenged) fail('the fetched proxy never asked for credentials');
await page.goto('https://example.com/?far', { timeout: 30000 });
if (!far.tunnels.includes('example.com:443')) fail(`the page did not go through the fetched proxy: ${far.tunnels}`);
if (asked.some(([offers]) => offers !== true) || asked.at(-1)[1] !== 3) fail(`the calls said ${JSON.stringify(asked)}`);
await popup.click('#power');
await statusIs('Not connected', 10000);
await popup.click('#placeRow');
await popup.click('#placeList .place:first-child');
await popup.waitForFunction(() => document.querySelector('#placeValue').textContent === 'Automatic', null, { timeout: 10000 });
backend.more = () => ({});

// The allowance runs out while connected: the proxy refuses every request,
// and the extension finds out from the backend at once.
backend.proxies = () => [{ server_id: 2, host: 'localhost', port: good.port, label: 'Test server', username: 'fortiva', password: PASSWORD }];
await popup.click('#power');
await statusIs('Connected', 30000);
backend.outOfData = true;
good.refuseAll();
await page.goto('https://example.com/?refused', { timeout: 30000 }).catch(() => {});
try {
  await popup.waitForSelector('#power[data-state="waiting"]', { timeout: 30000 });
} catch {
  fail(`a used-up allowance was not found: status ${(await stored()).status}, the proxy refused ${good.refused} times`);
}
if ((await stored()).status !== 'out_of_data') fail(`after the allowance ran out the status is ${(await stored()).status}`);
await usedUpShown('while on');
if (shots) await popup.screenshot({ path: join(shots, 'popup-used-up-on-en.png'), fullPage: true });
// Turned off with the allowance used up: the popup still says so, and the
// next click connects, as a click on a shield that is off always did.
await popup.click('#power');
await popup.waitForSelector('#power[data-state="off"]', { timeout: 10000 });
await usedUpShown('turned off');
if ((await popup.getAttribute('#power', 'aria-label')) !== 'Connect') fail('turned off with the allowance used up, the button does not connect');
if (shots) await popup.screenshot({ path: join(shots, 'popup-used-up-off-en.png'), fullPage: true });

// The backend turns the session events on: a connect sends the session's
// start and turning it off its end, with its length, and no event names a
// server.
backend.outOfData = false;
backend.sessionEvents = true;
const proxiesBefore = backend.proxies;
backend.proxies = () => [{ server_id: 3, host: 'localhost', port: far.port, label: FAR, username: 'fortiva', password: PASSWORD }];
const eventsCame = async (n) => {
  for (let i = 0; i < 100 && events.length < n; i++) await new Promise((r) => setTimeout(r, 100));
  if (events.length < n) fail(`the backend got ${events.length} session events, not ${n}: ${JSON.stringify(events)}`);
};
await popup.click('#power');
await statusIs('Connected', 30000);
await eventsCame(1);
await new Promise((r) => setTimeout(r, 2000));
await popup.click('#power');
await statusIs('Not connected', 10000);
await eventsCame(2);
if (events.map((e) => e.type).join() !== 'connected,disconnected') fail(`session events: ${JSON.stringify(events)}`);
if (events.some((e) => e.platform !== 'browser' || 'server_host' in e || 'door' in e)) fail(`session events: ${JSON.stringify(events)}`);
if (!(events[1].duration_seconds >= 2) || 'diag' in events[1]) fail(`the session's end: ${JSON.stringify(events[1])}`);
backend.sessionEvents = false;
backend.proxies = proxiesBefore;

// Buy on the website, in the code sheet, as the Windows and Mac apps show
// it. The popup asked about Premium when it opened, and the backend took no
// keys, so the sheet has no button.
const billingCalls = () => calls.filter((u) => u.endsWith('/billing')).length;
if (!billingCalls()) fail(`the popup never asked about Premium: ${calls}`);
await popup.click('#codeRow');
await popup.waitForSelector('#codeSheet[open]');
if (!(await popup.isHidden('#buy'))) fail('the code sheet offers Buy on the website while the backend takes no keys');
await popup.click('#codeCancel');
// Now the backend takes keys. The popup asks at most once a minute, so the
// test forgets when it last asked, and opens the popup again.
backend.billing = { ...backend.billing, rails: { google_play: true, codes: true } };
await worker.evaluate((base) => chrome.storage.local.remove('billingAt').then(() => chrome.storage.local.set({ siteBase: base })), siteBase);
const asksBefore = billingCalls();
async function buyFrom(want) {
  const shop = await context.newPage();
  await shop.setViewportSize({ width: 360, height: 600 });
  await shop.goto(`chrome-extension://${id}/popup.html`);
  await shop.click('#codeRow');
  try {
    await shop.waitForSelector('#buy:not([hidden])', { timeout: 15000 });
  } catch {
    fail(`the code sheet never offered Buy on the website: billing ${JSON.stringify((await stored()).billing)}`);
  }
  const words = await shop.evaluate(() => [document.querySelector('#buyText').textContent, document.querySelector('#buyHint').textContent]);
  if (shots) {
    // After the sheet's rise.
    await new Promise((r) => setTimeout(r, 400));
    await shop.screenshot({ path: join(shots, `popup-buy-${want.lang}.png`), fullPage: true });
  }
  const [tab] = await Promise.all([context.waitForEvent('page', { timeout: 10000 }), shop.click('#buyButton')]);
  await tab.waitForLoadState().catch(() => {});
  if (tab.url() !== `${siteBase}${want.path}`) fail(`Buy on the website opened ${tab.url()}, not ${siteBase}${want.path}`);
  if (!sitePaths.includes(want.path)) fail(`the website was asked for ${JSON.stringify(sitePaths)}, not ${want.path}`);
  await tab.close();
  if (!shop.isClosed()) await shop.close();
  return words;
}
const [buyText, buyHint] = await buyFrom({ lang: 'en', path: '/premium' });
if (buyText !== 'Buy on the website') fail(`the button says ${buyText}`);
if (buyHint !== 'Pay on our website to get a Premium key, then enter it here.') fail(`the hint says ${buyHint}`);
if (billingCalls() !== asksBefore + 1) fail(`the popup asked about Premium ${billingCalls() - asksBefore} times, not once`);

// A popup opened on a used-up day while the backend's answer about Premium
// has an offer block: the allowance card still offers nothing, as the
// app's spent data card, and the popup stays within a popup's 600 pixels.
// The code sheet keeps Buy on the website.
backend.outOfData = true;
backend.billing = { ...backend.billing, upsell: { surfaces: ['server_card'] } };
await worker.evaluate(() => chrome.storage.local.remove('billingAt'));
{
  const spent = await context.newPage();
  await spent.setViewportSize({ width: 360, height: 600 });
  const billingAsked = billingCalls();
  await spent.goto(`chrome-extension://${id}/popup.html`);
  // The answer with the block has come, and the popup has drawn it.
  for (const end = Date.now() + 10000; billingCalls() === billingAsked && Date.now() < end;) await new Promise((r) => setTimeout(r, 100));
  if (billingCalls() === billingAsked) fail('the used-up popup did not ask about Premium, so the offer block was never read');
  await new Promise((r) => setTimeout(r, 500));
  await usedUpShown('opened with an offer block', spent);
  // Inside the closed code sheet, so read the attribute, not whether it is seen.
  if (await spent.evaluate(() => document.querySelector('#buy').hidden)) fail(`opened with an offer block, the code sheet lost Buy on the website: billing ${JSON.stringify((await stored()).billing)}`);
  const tall = await spent.evaluate(() => document.documentElement.scrollHeight);
  if (tall > 600) fail(`the used-up popup is ${tall} pixels tall, more than a popup's 600`);
  if (shots) await spent.screenshot({ path: join(shots, 'popup-used-up-new-en.png'), fullPage: true });
  await spent.close();
}
backend.outOfData = false;
delete backend.billing.upsell;

// An event's gift: the card above the allowance, with the app's words, its
// picture, and a button the keyboard reaches from the shield. The card
// shown is reported once, because Chrome asks no leave. One key press takes
// the gift: the card turns into the added line, the allowance names the
// gift in it, and the focus goes back to the shield.
const GB3 = 3 * 2 ** 30;
const giftEnds = new Date(Date.now() + 2 * 86400e3).toISOString();
backend.gift = { id: 7, picture: 'tree', ends_at: giftEnds, bytes_per_day: GB3, claimed: false };
async function giftPopup(when) {
  const page = await context.newPage();
  await page.setViewportSize({ width: 360, height: 600 });
  await page.goto(`chrome-extension://${id}/popup.html`);
  try {
    await page.waitForSelector('#gift:not([hidden])', { timeout: 15000 });
  } catch {
    fail(`${when}: the popup never showed the gift card: ${JSON.stringify((await stored()).giftEvent)}`);
  }
  return page;
}
const giftText = (page, sel) => page.evaluate((s) => document.querySelector(s).textContent.trim(), sel);
const popupHeights = {};
{
  const gp = await giftPopup('a new event');
  const words = [await giftText(gp, '#giftTitle'), await giftText(gp, '#giftBody'), await giftText(gp, '#giftButtonText')];
  if (words[0] !== 'A gift for you') fail(`the card's title is ${words[0]}`);
  if (!/^Get 3 GB of extra data every day until [A-Z][a-z]{2} \d{1,2}, \d{4} \d\d:\d\d\.$/.test(words[1])) fail(`the card's body is ${words[1]}`);
  if (words[2] !== 'Get your gift') fail(`the card's button is ${words[2]}`);
  if ((await gp.evaluate(() => document.querySelector('#giftPicture').children.length)) < 4) fail('the card has no picture');
  if ((await gp.getAttribute('#giftClose', 'aria-label')) !== 'Close') fail('the close button has no name for screen readers');
  if (!(await gp.evaluate(() => document.querySelector('#gift').compareDocumentPosition(document.querySelector('#quota')) & Node.DOCUMENT_POSITION_FOLLOWING))) fail('the card is not above the allowance');
  popupHeights.offEn = await gp.evaluate(() => document.documentElement.scrollHeight);
  await gp.focus('#power');
  let reached = false;
  for (let i = 0; i < 10 && !reached; i++) {
    await gp.keyboard.press('Tab');
    reached = await gp.evaluate(() => document.activeElement && document.activeElement.id === 'giftButton');
  }
  if (!reached) fail('the keyboard never reached the gift button from the shield');
  if (shots) await gp.screenshot({ path: join(shots, 'popup-gift-en.png'), fullPage: true });
  await gp.keyboard.press('Enter');
  try {
    await gp.waitForSelector('#giftLine:not([hidden])', { timeout: 15000 });
  } catch {
    fail(`the gift was taken, and the popup did not say so: claims ${JSON.stringify(giftCalls)}`);
  }
  if (!(await gp.isHidden('#gift'))) fail('the card stayed after the gift was taken');
  const added = await giftText(gp, '#giftLineText');
  if (!/^Gift added: 3 GB of extra data a day until .+\.$/.test(added)) fail(`the added line says ${added}`);
  try {
    await gp.waitForFunction(() => document.querySelector('#quotaGift').textContent === 'Includes a 3 GB daily gift', null, { timeout: 10000 });
  } catch {
    fail(`the allowance does not name the gift in it: ${await giftText(gp, '#quotaGift')}`);
  }
  if (!(await gp.evaluate(() => document.activeElement && document.activeElement.id === 'power'))) fail('after the card went, the focus did not go back to the shield');
  const claims = giftCalls.filter((c) => c.route === 'claim');
  if (claims.length !== 1 || claims[0].event_id !== 7) fail(`the claims were ${JSON.stringify(claims)}`);
  const seen = giftCalls.filter((c) => c.route === 'seen');
  if (seen.length !== 1 || seen[0].event_id !== 7) fail(`the card was reported seen ${JSON.stringify(seen)}`);
  if (shots) await gp.screenshot({ path: join(shots, 'popup-gift-added-en.png'), fullPage: true });
  await gp.close();
}
// Closed, the card leaves a line that says the gift waits, with a button
// that takes it, and it stays closed when the popup opens again.
backend.gift = { id: 8, picture: 'lantern', ends_at: giftEnds, bytes_per_day: GB3, claimed: false };
backend.giftBytes = 0;
{
  const gp = await giftPopup('a second event');
  await gp.click('#giftClose');
  await gp.waitForSelector('#giftLine:not([hidden])', { timeout: 5000 });
  if (!(await gp.isHidden('#gift'))) fail('the card stayed after it was closed');
  if ((await giftText(gp, '#giftLineText')) !== 'Your gift is waiting') fail(`closed, the line says ${await giftText(gp, '#giftLineText')}`);
  if ((await giftText(gp, '#giftGetIt')) !== 'Get it') fail(`closed, the line's button says ${await giftText(gp, '#giftGetIt')}`);
  await gp.reload();
  await gp.waitForFunction(() => !document.querySelector('#giftLine').hidden, null, { timeout: 10000 });
  await new Promise((r) => setTimeout(r, 1000));
  if (!(await gp.isHidden('#gift'))) fail('a closed card came back when the popup opened again');
  await gp.click('#giftGetIt');
  try {
    await gp.waitForFunction(() => /^Gift added/.test(document.querySelector('#giftLineText').textContent), null, { timeout: 15000 });
  } catch {
    fail(`Get it did not take the gift: ${await giftText(gp, '#giftLineText')}`);
  }
  const claims = giftCalls.filter((c) => c.route === 'claim');
  if (claims.length !== 2 || claims[1].event_id !== 8) fail(`the claims were ${JSON.stringify(claims)}`);
  await gp.close();
}
// The card on a used-up day, when it helps most, in English, in Russian,
// the tallest language, and in Persian, right to left. The popup may then
// scroll, but the card and the allowance are within its first 600 pixels.
backend.outOfData = true;
backend.giftBytes = 0;
for (const [n, lang] of ['en', 'ru', 'fa'].entries()) {
  backend.gift = { id: 9 + n, picture: 'gift', ends_at: giftEnds, bytes_per_day: GB3, claimed: false };
  await worker.evaluate((l) => chrome.storage.local.set({ language: l }), lang);
  const gp = await giftPopup(`a used-up day in ${lang}`);
  await new Promise((r) => setTimeout(r, 500));
  popupHeights[`usedUp-${lang}`] = await gp.evaluate(() => document.documentElement.scrollHeight);
  const bottom = await gp.evaluate(() => document.querySelector('#quota').getBoundingClientRect().bottom);
  if (bottom > 600) fail(`${lang}: on a used-up day with the gift card, the allowance ends ${bottom} pixels down`);
  if (lang === 'fa') {
    const dirs = await gp.evaluate(() => ['#giftTitle', '#giftBody', '#giftButtonText'].map((s) => document.querySelector(s).dir));
    if (dirs.join() !== 'rtl,rtl,rtl') fail(`the Persian card's words run ${dirs}`);
  }
  if (shots) await gp.screenshot({ path: join(shots, `popup-gift-used-up-${lang}.png`), fullPage: true });
  await gp.close();
}
console.log(`popup heights with the gift card: ${JSON.stringify(popupHeights)}`);
await worker.evaluate(() => chrome.storage.local.remove('language'));
backend.outOfData = false;
backend.gift = null;
backend.giftBytes = 0;

// A browser with Premium: the allowance names the day it ends, as the app's
// Premium card does.
backend.premium = true;
backend.billing = { ...backend.billing, premium: { active: true, until: '2027-01-21T12:00:00Z' } };
await worker.evaluate(() => chrome.storage.local.remove('billingAt'));
await popup.reload();
try {
  await popup.waitForFunction(() => document.querySelector('#quotaLine').textContent === 'Unlimited data until Jan 21, 2027', null, { timeout: 15000 });
} catch {
  fail(`with Premium, the allowance says ${await text('#quotaLine')}`);
}
if (shots) await popup.screenshot({ path: join(shots, 'popup-premium-en.png'), fullPage: true });

// An event on a browser with Premium: the card offers Premium days and no
// data. Taken, the line under the allowance has a second row with the new
// end, and the allowance names that end too.
backend.gift = { id: 21, picture: 'tree', ends_at: giftEnds, bytes_per_day: 0, premium_days: 7, claimed: false };
{
  const gp = await giftPopup('an event with Premium');
  const body = await giftText(gp, '#giftBody');
  if (!/^Get 7 days of Premium, added after your current Premium ends\. Take the gift by [A-Z][a-z]{2} \d{1,2}, \d{4} \d\d:\d\d\.$/.test(body)) fail(`the card with Premium days says ${body}`);
  if (shots) await gp.screenshot({ path: join(shots, 'popup-gift-premium-en.png'), fullPage: true });
  await gp.click('#giftButton');
  const added = 'Gift added: 7 days of Premium.\nYour Premium now runs until Jan 28, 2027.';
  try {
    await gp.waitForFunction((want) => document.querySelector('#giftLineText').innerText === want, added, { timeout: 15000 });
  } catch {
    fail(`Premium days taken, the line says ${JSON.stringify(await gp.evaluate(() => document.querySelector('#giftLineText').innerText))}`);
  }
  try {
    await gp.waitForFunction(() => document.querySelector('#quotaLine').textContent === 'Unlimited data until Jan 28, 2027', null, { timeout: 15000 });
  } catch {
    fail(`Premium days taken, the allowance says ${await giftText(gp, '#quotaLine')}`);
  }
  if (!(await gp.isHidden('#quotaGift'))) fail(`Premium days taken, the allowance names a gift of data: ${await giftText(gp, '#quotaGift')}`);
  const mine = giftCalls.filter((c) => c.event_id === 21).map((c) => `${c.route} ${c.gift}`).sort();
  if (mine.join() !== 'claim premium_days,seen premium_days') fail(`the calls for Premium days were ${JSON.stringify(mine)}`);
  if (shots) await gp.screenshot({ path: join(shots, 'popup-gift-premium-added-en.png'), fullPage: true });
  // The two rows keep apart in every language, and run right to left in
  // Persian.
  await worker.evaluate(() => chrome.storage.local.set({ language: 'fa' }));
  await gp.reload();
  await gp.waitForFunction(() => /[؀-ۿ]/.test(document.querySelector('#giftLineText').textContent), null, { timeout: 15000 });
  const rows = await gp.evaluate(() => document.querySelector('#giftLineText').innerText.split('\n').length);
  if (rows !== 2) fail(`in Persian the line about Premium days has ${rows} rows`);
  if ((await gp.getAttribute('#giftLineText', 'dir')) !== 'rtl') fail('in Persian the line about Premium days does not run right to left');
  if (shots) await gp.screenshot({ path: join(shots, 'popup-gift-premium-added-fa.png'), fullPage: true });
  await worker.evaluate(() => chrome.storage.local.remove('language'));
  await gp.close();
}
backend.gift = null;
backend.premium = false;
backend.billing = { ...backend.billing, premium: { active: false, until: null } };

// The popup in Persian: right to left, the app's words.
await worker.evaluate(() => chrome.storage.local.set({ language: 'fa' }));
await popup.reload();
await popup.waitForSelector('html[dir="rtl"]');
const fa = await text('#status');
if (shots) await popup.screenshot({ path: join(shots, 'popup-off-fa.png'), fullPage: true });
if (fa !== 'وصل نیست' && !/[؀-ۿ]/.test(fa)) fail(`the Persian popup says ${fa}`);
// The website's Persian page, from the app's table of the site's languages.
const [buyFa] = await buyFrom({ lang: 'fa', path: '/fa/premium' });
if (buyFa !== 'خرید از سایت') fail(`the Persian button says ${buyFa}`);

// A new install: the popup's first open shows the allowance and the
// location before any connect, and turns nothing on. Until 2026-11-16 it
// showed neither, and an empty location list.
const registered = registers.length;
backend.outOfData = false;
await worker.evaluate((base) => chrome.storage.local.clear().then(() => chrome.storage.local.set({ apiBase: base })), apiBase);
backend.delay = 1500;
await popup.reload();
await statusIs('Not connected', 10000);
if (await popup.isHidden('#placeRow')) fail('while the first answer was on its way, the location row was not there');
if (!(await popup.$('#placeValue .skeleton'))) fail('while the first answer was on its way, the location row had no placeholder');
try {
  await popup.waitForFunction(() => /20\.0 GB of 20\.0 GB left/.test(document.querySelector('#quotaLine').textContent), null, { timeout: 15000 });
} catch {
  fail(`a new install shows no allowance: ${await text('#quotaLine')}`);
}
if ((await text('#placeValue')) !== 'Test server') fail(`a new install's location row says ${await text('#placeValue')}`);
const fresh = await stored();
if (!/^[0-9a-f-]{36}$/.test(fresh.deviceId || '')) fail(`a new install made no device id: ${fresh.deviceId}`);
if (registers.length !== registered + 1 || registers.at(-1).device_id !== fresh.deviceId) fail('a new install did not register on its first open');
if (fresh.wanted || fresh.status === 'on' || (fresh.route && fresh.route.mode !== 'off')) fail(`the first open turned something on: ${JSON.stringify({ wanted: fresh.wanted, status: fresh.status, route: fresh.route })}`);
if (shots) await popup.screenshot({ path: join(shots, 'popup-new-install-en.png'), fullPage: true });

// The Terms line of a new install: its linked words open the website's
// Terms in a new tab, in the popup's language.
await worker.evaluate((base) => chrome.storage.local.set({ siteBase: base }), siteBase);
async function termsFrom(want) {
  const first = await context.newPage();
  await first.setViewportSize({ width: 360, height: 600 });
  await first.goto(`chrome-extension://${id}/popup.html`);
  await first.waitForFunction(() => document.querySelector('#status').textContent.trim() !== '');
  await termsShown(first, want);
  // The popup fits a browser's 600 pixels with the line, as without it.
  const tall = await first.evaluate(() => document.documentElement.scrollHeight);
  if (tall > 600) fail(`${want.lang}: with the Terms line the popup is ${tall} pixels tall`);
  if (shots) await first.screenshot({ path: join(shots, `popup-terms-${want.lang}.png`), fullPage: true });
  const [tab] = await Promise.all([context.waitForEvent('page', { timeout: 10000 }), first.click('#termsLink')]);
  await tab.waitForLoadState().catch(() => {});
  if (tab.url() !== `${siteBase}${want.path}`) fail(`the Terms link opened ${tab.url()}, not ${siteBase}${want.path}`);
  if (!sitePaths.includes(want.path)) fail(`the website was asked for ${JSON.stringify(sitePaths)}, not ${want.path}`);
  await tab.close();
  if (!first.isClosed()) await first.close();
}
await termsFrom({ lang: 'en', line: 'By continuing you agree to the Terms', link: 'Terms', path: '/terms' });
await worker.evaluate(() => chrome.storage.local.set({ language: 'fa' }));
await termsFrom({ lang: 'fa', line: 'با ادامه دادن، شرایط استفاده از خدمات را می‌پذیرید', link: 'شرایط استفاده از خدمات', path: '/fa/terms' });
// Opening the Terms is no press of the shield: the line stays.
if ((await stored()).shieldPressed === true) fail('opening the Terms counted as a press of the shield');

await context.close();
good.server.close();
bad.server.close();
far.server.close();
api.close();
site.close();
console.log(`passed: good proxy challenged ${good.challenged}, tunnels ${[...new Set(good.tunnels)].join(', ')}; 502 proxy saw ${bad.tunnels.join(', ')}; calls ${[...new Set(calls)].join(', ')}; session events ${events.map((e) => `${e.type}${e.duration_seconds === undefined ? '' : ` ${e.duration_seconds} s`}`).join(', ')}; website pages ${sitePaths.join(', ')}`);
process.exit(0);
