// Runs src/background.js as Firefox runs it, with a fake `browser`:
// storage whose calls take a turn, as they do in Firefox, and a fetch that
// asks proxy.onRequest which way each request goes, as Firefox does for the
// extension's own requests too.

import assert from 'node:assert/strict';
import { test } from 'node:test';

const PASSWORD = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee';
const OLD = { server_id: 1, host: 'old.example.com', port: 9443, username: 'fortiva', password: PASSWORD, label: 'Old' };
const NEW = { server_id: 2, host: 'new.example.com', port: 9443, username: 'fortiva', password: PASSWORD, label: 'New' };
const QUOTA = { unlimited: true, limit_bytes: 0, used_bytes: 0, remaining_bytes: 0, blocked: false };
const PROBE = 'https://www.gstatic.com/generate_204';
const PAGE = 'https://example.org/';

const turn = () => new Promise((r) => setTimeout(r, 1));

let loaded = 0;

// firefox starts a background with data in storage. Only the proxies in
// alive carry a request; the others fail as a dead server does.
// dataCollection is what the person allowed at install.
// billing is the backend's answer about Premium.
async function firefox(data, { alive = [NEW.host], answer = { proxies: [NEW], quota: QUOTA, refresh_after_s: 3600 }, dataCollection = [], billing = {} } = {}) {
  // webrtc is the WebRTC policy the extension set, or null. registered
  // holds the bodies of the register calls.
  // events holds the session events the backend took.
  const ff = { data, log: [], on: { changed: [] }, webrtc: null, registered: [], events: [] };
  globalThis.browser = {
    runtime: {
      id: 'fortiva',
      getBrowserInfo() {},
      getManifest: () => ({ version: '2.3.0' }),
      onInstalled: { addListener() {} },
      onStartup: { addListener: (f) => (ff.on.startup = f) },
      onMessage: { addListener: (f) => (ff.on.message = f) },
    },
    storage: {
      local: {
        async get(keys) {
          await turn();
          return Object.fromEntries(keys.filter((k) => k in data).map((k) => [k, structuredClone(data[k])]));
        },
        async set(values) {
          const changes = Object.fromEntries(Object.entries(values).map(([k, v]) => [k, { oldValue: data[k], newValue: v }]));
          Object.assign(data, structuredClone(values));
          await turn();
          setTimeout(() => ff.on.changed.forEach((f) => f(changes, 'local')), 0);
        },
      },
      onChanged: { addListener: (f) => ff.on.changed.push(f) },
    },
    proxy: { onRequest: { addListener: (f) => (ff.on.request = f) } },
    webRequest: {
      onAuthRequired: {
        addListener: (f, filter, extra) => {
          ff.on.auth = f;
          ff.authExtra = extra;
        },
      },
      onErrorOccurred: { addListener: (f) => (ff.on.error = f) },
    },
    alarms: { create() {}, onAlarm: { addListener: (f) => (ff.on.alarm = f) } },
    action: { async setIcon() {} },
    i18n: { getUILanguage: () => 'en' },
    permissions: { getAll: async () => ({ permissions: [], origins: [], data_collection: dataCollection }) },
    privacy: {
      network: {
        webRTCIPHandlingPolicy: {
          async set({ value }) { ff.webrtc = value; return true; },
          async clear() { ff.webrtc = null; return true; },
        },
      },
    },
  };
  // How a request to url would go now: "direct" or the proxies' hosts.
  ff.way = async (url) => {
    const answer = await ff.on.request({ url, tabId: -1 });
    return Array.isArray(answer) ? answer.map((p) => p.host).join(',') : answer.type;
  };
  globalThis.fetch = async (url, init) => {
    const way = await ff.way(url);
    if (url.endsWith('/devices/register')) ff.registered.push(JSON.parse(init.body));
    if (url.endsWith('/events')) ff.events.push(...JSON.parse(init.body).events);
    ff.log.push(`${new URL(url).pathname} via ${way}`);
    if (url === PROBE) ff.log.push(`a page meanwhile via ${await ff.way(PAGE)}`);
    if (way !== 'direct' && !alive.includes(way.split(',')[0])) throw new TypeError('NetworkError when attempting to fetch resource.');
    if (url === PROBE) return new Response(null, { status: 204 });
    if (url.endsWith('/configs/browser')) return Response.json(answer);
    if (url.endsWith('/billing')) {
      ff.billingAsks = (ff.billingAsks || []).concat({ method: init.method, headers: init.headers });
      return Response.json(billing);
    }
    return Response.json({});
  };
  // A new copy of the module for each test, as a background that starts.
  await import(`../src/background.js?firefox=${++loaded}`);
  ff.send = (msg) => new Promise((respond) => ff.on.message(msg, { id: 'fortiva' }, respond));
  ff.until = async (ok) => {
    for (let i = 0; i < 400 && !ok(); i++) await turn();
  };
  return ff;
}

test('Firefox: a try after a failure asks the backend direct, never through the proxies it had', async () => {
  const ff = await firefox({
    deviceId: '11111111-2222-4333-8444-555555555555',
    registeredVersion: '2.3.0',
    wanted: true,
    status: 'failed',
    error: 'stopped',
    lastTryAt: 0,
    // A server that has gone away, still stored as the rules in use, as a
    // background stopped in the middle of a change leaves them.
    proxies: [OLD],
    route: { mode: 'full', proxies: [OLD] },
  });
  ff.on.alarm({ name: 'fortiva-tick' });
  await ff.until(() => ff.data.status === 'on');
  assert.equal(ff.data.status, 'on', ff.log.join('\n'));
  assert.deepEqual(ff.log, [
    '/api/v1/configs/browser via direct',
    '/generate_204 via new.example.com',
    'a page meanwhile via direct',
  ]);
  assert.equal(await ff.way(PAGE), 'new.example.com');
});

test('Firefox: a background that starts again takes up the stored rules', async () => {
  const ff = await firefox({ wanted: true, status: 'on', route: { mode: 'full', proxies: [NEW] } });
  assert.equal(await ff.way(PAGE), 'new.example.com');
  const probing = await firefox({ wanted: true, status: 'connecting', route: { mode: 'probe', proxies: [NEW] } });
  assert.equal(await probing.way(PAGE), 'direct');
  assert.equal(await probing.way(PROBE), 'new.example.com');
  // Proxies kept from an older version, with no rules stored, carry nothing.
  const older = await firefox({ wanted: true, status: 'connecting', proxies: [OLD] });
  assert.equal(await older.way(PAGE), 'direct');
});

test('Firefox: a connect checks each proxy on its own and puts a dead one last', async () => {
  const ff = await firefox(
    { deviceId: '00000000-0000-4000-8000-000000000000', registeredVersion: '2.3.0' },
    { answer: { proxies: [OLD, NEW], quota: QUOTA, refresh_after_s: 3600 } },
  );
  const snap = await ff.send({ type: 'connect' });
  assert.equal(snap.status, 'on', ff.log.join('\n'));
  assert.equal(snap.location, 'New');
  assert.deepEqual(ff.log, [
    '/api/v1/configs/browser via direct',
    '/generate_204 via old.example.com',
    'a page meanwhile via direct',
    '/generate_204 via new.example.com',
    'a page meanwhile via direct',
  ]);
  assert.equal(await ff.way(PAGE), 'new.example.com,old.example.com');
  // WebRTC may use UDP only through a proxy while connected.
  assert.equal(ff.webrtc, 'disable_non_proxied_udp');
  const off = await ff.send({ type: 'disconnect' });
  assert.equal(off.status, 'off');
  assert.equal(await ff.way(PAGE), 'direct');
  assert.equal(ff.webrtc, null);
});

test('Firefox: the registration carries the browser, system and language only with the person\'s leave, and the time zone with or without it', async () => {
  // The time zone is location data, which the manifest declares as
  // required (README.md, "What the extension sends").
  const place = { time_zone: new Intl.DateTimeFormat().resolvedOptions().timeZone };
  const no = await firefox({});
  await no.send({ type: 'connect' });
  assert.equal(no.registered.length, 1);
  assert.deepEqual(Object.keys(no.registered[0]).sort(), ['app_version', 'device_id', 'place', 'platform', 'share_diagnostics']);
  assert.equal(no.registered[0].share_diagnostics, false);
  assert.deepEqual(no.registered[0].place, place);
  const yes = await firefox({}, { dataCollection: ['technicalAndInteraction'] });
  await yes.send({ type: 'connect' });
  assert.equal('share_diagnostics' in yes.registered[0], false);
  assert.deepEqual(yes.registered[0].place, place);
  assert.equal(yes.registered[0].os_version !== undefined, true);
  assert.equal(yes.registered[0].language, 'en');
  assert.match(yes.registered[0].device_model, /^(Firefox|Browser)/);
});

test('Firefox: a request whose proxy refused the credentials is cancelled, and the connection checked at once', async () => {
  const usedUp = { unlimited: false, limit_bytes: 100, used_bytes: 100, remaining_bytes: 0, blocked: true, resets_at: new Date(Date.now() + 3600e3).toISOString() };
  const ff = await firefox(
    {
      deviceId: '11111111-2222-4333-8444-555555555555',
      registeredVersion: '2.3.0',
      wanted: true,
      status: 'on',
      proxies: [NEW],
      route: { mode: 'full', proxies: [NEW] },
      fetchedAt: Date.now(),
      refreshAfterS: 3600,
    },
    // The allowance ran out: the proxy refuses this browser, and the
    // backend sends no proxies.
    { alive: [], answer: { proxies: [], quota: usedUp, refresh_after_s: 3600 } },
  );
  // Firefox lets a blocking listener answer with a promise.
  assert.deepEqual(ff.authExtra, ['blocking']);
  // A site's own request for a password, and a proxy that is not ours, are
  // left to Firefox.
  assert.deepEqual(await ff.on.auth({ isProxy: false, challenger: { host: 'example.org', port: 443 } }), {});
  assert.deepEqual(await ff.on.auth({ isProxy: true, challenger: { host: 'proxy.example.net', port: 3128 } }), {});
  assert.equal(ff.data.status, 'on');
  // Firefox sent the credentials with the request, so a proxy of ours that
  // asks has refused them.
  assert.deepEqual(await ff.on.auth({ isProxy: true, challenger: { host: NEW.host, port: NEW.port } }), { cancel: true });
  await ff.until(() => ff.data.status === 'out_of_data');
  assert.equal(ff.data.status, 'out_of_data', ff.log.join('\n'));
  assert.equal(await ff.way(PAGE), 'direct');
  // The proxies are off and the backend sent none, but a page's request
  // sent through the proxy before that can still be refused by it. It is
  // cancelled too, so Firefox does not ask the person for a password.
  assert.deepEqual(ff.data.proxies, []);
  assert.deepEqual(await ff.on.auth({ isProxy: true, challenger: { host: NEW.host, port: NEW.port } }), { cancel: true });
  assert.deepEqual(await ff.on.auth({ isProxy: true, challenger: { host: 'proxy.example.net', port: 3128 } }), {});
});

test('Firefox: a request a proxy of ours refused with 403 checks the connection at once', async () => {
  const usedUp = { unlimited: false, limit_bytes: 100, used_bytes: 100, remaining_bytes: 0, blocked: true, resets_at: new Date(Date.now() + 3600e3).toISOString() };
  const state = () => ({
    deviceId: '11111111-2222-4333-8444-555555555555',
    registeredVersion: '2.3.0',
    wanted: true,
    status: 'on',
    proxies: [NEW],
    route: { mode: 'full', proxies: [NEW] },
    fetchedAt: Date.now(),
    refreshAfterS: 3600,
  });
  // The allowance ran out: the proxy refuses this browser with 403, which
  // Firefox reports as NS_ERROR_PROXY_FORBIDDEN, and no auth event comes.
  const ff = await firefox(state(), { alive: [], answer: { proxies: [], quota: usedUp, refresh_after_s: 3600 } });
  // A request that failed for another reason, or through a proxy that is
  // not ours, changes nothing.
  ff.on.error({ url: PAGE, error: 'NS_BINDING_ABORTED', proxyInfo: { host: NEW.host, port: NEW.port } });
  ff.on.error({ url: PAGE, error: 'NS_ERROR_PROXY_FORBIDDEN', proxyInfo: { host: 'proxy.example.net', port: 3128 } });
  ff.on.error({ url: PAGE, error: 'NS_ERROR_PROXY_FORBIDDEN' });
  for (let i = 0; i < 50; i++) await turn();
  assert.equal(ff.data.status, 'on');
  assert.deepEqual(ff.log, []);
  ff.on.error({ url: PAGE, error: 'NS_ERROR_PROXY_FORBIDDEN', proxyInfo: { host: NEW.host, port: NEW.port } });
  await ff.until(() => ff.data.status === 'out_of_data');
  assert.equal(ff.data.status, 'out_of_data', ff.log.join('\n'));
  // The check went through the proxy first, then the backend direct.
  const calls = ff.log.filter((l) => !l.startsWith('a page meanwhile'));
  assert.deepEqual(calls.slice(0, 2), ['/generate_204 via new.example.com', '/api/v1/configs/browser via direct']);
  assert.equal(await ff.way(PAGE), 'direct');

  // A site that is down fails its tunnel too, but the check passes, so
  // nothing changes.
  const up = await firefox(state(), { alive: [NEW.host] });
  up.on.error({ url: PAGE, error: 'NS_ERROR_PROXY_BAD_GATEWAY', proxyInfo: { host: NEW.host, port: NEW.port } });
  await up.until(() => up.log.length > 0);
  for (let i = 0; i < 50; i++) await turn();
  assert.equal(up.data.status, 'on');
  assert.deepEqual(up.log, ['/generate_204 via new.example.com', 'a page meanwhile via new.example.com']);
});

test('Firefox: session events go only with the person\'s leave, through the proxies in use', async () => {
  const answer = { proxies: [NEW], quota: QUOTA, refresh_after_s: 3600, session_events: true };
  const state = () => ({ deviceId: '11111111-2222-4333-8444-555555555555', registeredVersion: '2.3.0' });
  const no = await firefox(state(), { answer });
  await no.send({ type: 'connect' });
  await no.send({ type: 'disconnect' });
  for (let i = 0; i < 50; i++) await turn();
  assert.deepEqual(no.events, [], no.log.join('\n'));

  const yes = await firefox(state(), { answer, dataCollection: ['technicalAndInteraction'] });
  const snap = await yes.send({ type: 'connect' });
  assert.equal(snap.status, 'on');
  await yes.until(() => yes.events.length > 0);
  assert.deepEqual(yes.events.map((e) => [e.type, e.platform]), [['connected', 'browser']]);
  assert.ok(yes.log.includes('/api/v1/devices/11111111-2222-4333-8444-555555555555/events via new.example.com'), yes.log.join('\n'));
  await yes.send({ type: 'disconnect' });
  await yes.until(() => yes.events.length > 1);
  assert.deepEqual(yes.events.map((e) => e.type), ['connected', 'disconnected']);
});

test('Firefox: a session open when the browser closed ends as closed when it starts again', async () => {
  // The browser was on and closed 3 minutes ago. The stored rules are the
  // full ones, so it is on again as it starts.
  const alive = Date.now() - 3 * 60e3;
  const ff = await firefox(
    {
      deviceId: '11111111-2222-4333-8444-555555555555',
      registeredVersion: '2.3.0',
      wanted: true,
      status: 'on',
      proxies: [NEW],
      route: { mode: 'full', proxies: [NEW] },
      fetchedAt: Date.now(),
      refreshAfterS: 3600,
      sessionEvents: true,
      session: { startedAt: alive - 20 * 60e3, beatAt: alive, aliveAt: alive },
    },
    { dataCollection: ['technicalAndInteraction'] },
  );
  ff.on.startup();
  await ff.until(() => ff.events.length > 1);
  assert.deepEqual(ff.events.map((e) => [e.type, e.client_ts, e.duration_seconds, e.diag]), [
    ['disconnected', new Date(alive).toISOString(), 1200, { reason: 'closed' }],
    ['connected', ff.events[1] && ff.events[1].client_ts, undefined, undefined],
  ], ff.log.join('\n'));
  assert.ok(Date.parse(ff.events[1].client_ts) > alive);
});

test('Firefox: the popup asks about Premium through the background, once a minute at most', async () => {
  const id = '11111111-2222-4333-8444-555555555555';
  const ff = await firefox(
    { deviceId: id, registeredVersion: '2.3.0' },
    { billing: { enabled: true, premium: { active: true, until: '2027-01-21T12:00:00Z', code: 'AAAA-BBBB-CCCC-DDDD' }, rails: { codes: true } } },
  );
  const snap = await ff.send({ type: 'billing' });
  assert.deepEqual(snap.billing, { enabled: true, codes: true, premium: { active: true, until: '2027-01-21T12:00:00Z' } });
  // With it, the creators' codes in use for "Your code". This backend has
  // none, so the popup shows no code.
  assert.deepEqual(ff.log, [`/api/v1/devices/${id}/billing via direct`, `/api/v1/devices/${id}/codes via direct`]);
  assert.equal(snap.codes, null);
  assert.equal(ff.billingAsks[0].method, 'GET');
  assert.equal(ff.billingAsks[0].headers['X-App-Platform'], 'browser');
  assert.equal((await ff.send({ type: 'billing' })).billing.codes, true);
  assert.equal(ff.billingAsks.length, 1);
});
