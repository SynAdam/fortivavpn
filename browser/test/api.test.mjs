import assert from 'node:assert/strict';
import { test } from 'node:test';

import { Api, ApiError, localTimeZone, onThisComputer } from '../src/api.js';

// An Api whose calls are kept, and answered with data.
function api(data = { proxies: [], quota: {} }) {
  const sent = [];
  const a = new Api({
    version: '9.9.9',
    base: 'http://127.0.0.1:1',
    fetchImpl: async (url, init) => {
      sent.push({ path: new URL(url).pathname, body: JSON.parse(init.body) });
      return Response.json(data);
    },
  });
  return { a, sent };
}

test('the call for proxies says what this version reads, and names the chosen server and the language only when there is one', async () => {
  const { a, sent } = api();
  await a.browserConfigs('made-up-id');
  await a.browserConfigs('made-up-id', 0);
  await a.browserConfigs('made-up-id', 31);
  await a.browserConfigs('made-up-id', 0, 'fa');
  await a.browserConfigs('made-up-id', 31, '');
  await a.browserConfigs('made-up-id', 0, 7);
  assert.deepEqual(sent.map((s) => s.path), Array(6).fill('/api/v1/configs/browser'));
  assert.deepEqual(sent.map((s) => s.body), [
    { device_id: 'made-up-id', offers: true, event_gifts: true, event_gifts_premium: true },
    { device_id: 'made-up-id', offers: true, event_gifts: true, event_gifts_premium: true },
    { device_id: 'made-up-id', offers: true, event_gifts: true, event_gifts_premium: true, picked_server_id: 31 },
    { device_id: 'made-up-id', offers: true, event_gifts: true, event_gifts_premium: true, lang: 'fa' },
    { device_id: 'made-up-id', offers: true, event_gifts: true, event_gifts_premium: true, picked_server_id: 31 },
    { device_id: 'made-up-id', offers: true, event_gifts: true, event_gifts_premium: true },
  ]);
});

test('an event\'s gift is taken, and its card reported seen, at the device\'s own routes with the event\'s id', async () => {
  const { a, sent } = api({ claimed: true, quota: {} });
  assert.deepEqual(await a.claimGift('made-up id', 7), { claimed: true, quota: {} });
  await a.giftSeen('made-up id', 7);
  assert.deepEqual(sent, [
    { path: '/api/v1/devices/made-up%20id/event-gift/claim', body: { event_id: 7 } },
    { path: '/api/v1/devices/made-up%20id/event-gift/seen', body: { event_id: 7 } },
  ]);
  // Premium days are named; a gift of data is claimed as before them.
  sent.length = 0;
  await a.claimGift('made-up id', 7, true);
  await a.giftSeen('made-up id', 7, true);
  await a.claimGift('made-up id', 7, false);
  await a.giftSeen('made-up id', 7, false);
  assert.deepEqual(sent.map((s) => s.body), [
    { event_id: 7, gift: 'premium_days' },
    { event_id: 7, gift: 'premium_days' },
    { event_id: 7 },
    { event_id: 7 },
  ]);
  // A refusal carries the backend's reason.
  const refused = raw(() => Response.json({ detail: { reason: 'already_claimed', until: '2027-01-20T20:30:00Z' } }, { status: 409 }));
  await assert.rejects(refused.a.claimGift('made-up-id', 7), (e) => e instanceof ApiError && e.status === 409 && e.reason === 'already_claimed');
});

test('the registration carries the computer\'s time zone as its place, and no place when the zone is not known', async () => {
  const body = { device_id: 'made-up-id', share_diagnostics: false };
  const sent = [];
  for (const zone of ['Europe/Kyiv', '', undefined, null, 7]) {
    const a = new Api({
      version: '9.9.9',
      base: 'http://127.0.0.1:1',
      timeZone: () => zone,
      fetchImpl: async (url, init) => {
        sent.push({ path: new URL(url).pathname, body: JSON.parse(init.body) });
        return Response.json({});
      },
    });
    await a.register(body);
  }
  assert.deepEqual(sent.map((s) => s.path), Array(5).fill('/api/v1/devices/register'));
  const plain = { ...body, platform: 'browser', app_version: '9.9.9' };
  assert.deepEqual(sent[0].body, { ...plain, place: { time_zone: 'Europe/Kyiv' } });
  for (const s of sent.slice(1)) assert.deepEqual(s.body, plain);
});

test('the time zone is the one the browser reports, and empty when it reports none', () => {
  const real = Intl.DateTimeFormat;
  const reporting = (timeZone) => {
    Intl.DateTimeFormat = function () {
      return { resolvedOptions: () => ({ timeZone }) };
    };
  };
  try {
    reporting('Asia/Tehran');
    assert.equal(localTimeZone(), 'Asia/Tehran');
    reporting(' Europe/Kyiv ');
    assert.equal(localTimeZone(), 'Europe/Kyiv');
    reporting(undefined);
    assert.equal(localTimeZone(), '');
    Intl.DateTimeFormat = function () {
      throw new RangeError('no time zone');
    };
    assert.equal(localTimeZone(), '');
  } finally {
    Intl.DateTimeFormat = real;
  }
  assert.equal(localTimeZone(), new Intl.DateTimeFormat().resolvedOptions().timeZone);
});

test('new keys of the wrong type do not cost the browser its proxies', async () => {
  const { a } = api({ proxies: [], quota: {}, locations: 7, pick: [] });
  assert.deepEqual((await a.browserConfigs('made-up-id')).proxies, []);
});

test('session events go to the device\'s events, as sent through the proxies, with the time they left', async () => {
  const { a, sent } = api({ accepted: 1 });
  await a.events('made-up-id', [{ type: 'connected' }], Date.UTC(2026, 11, 21, 8, 0, 0));
  assert.deepEqual(sent, [
    {
      path: '/api/v1/devices/made-up-id/events',
      body: { events: [{ type: 'connected' }], via_tunnel: true, sent_at: '2026-12-21T08:00:00.000Z' },
    },
  ]);
});

// An Api whose calls are kept whole, url and init, and answered by answer.
function raw(answer = () => Response.json({}), timeoutMs = 10000) {
  const sent = [];
  const a = new Api({
    version: '9.9.9',
    base: 'http://127.0.0.1:1',
    timeoutMs,
    fetchImpl: async (url, init) => {
      sent.push({ url, init });
      return answer(init);
    },
  });
  return { a, sent };
}

test('the Premium call is a GET with the headers every call carries, and no body', async () => {
  const { a, sent } = raw(() => Response.json({ enabled: true, rails: { codes: true } }));
  assert.deepEqual(await a.billing('made-up-id'), { enabled: true, rails: { codes: true } });
  assert.equal(sent.length, 1);
  const { url, init } = sent[0];
  assert.equal(url, 'http://127.0.0.1:1/api/v1/devices/made-up-id/billing');
  assert.equal(init.method, 'GET');
  assert.deepEqual(init.headers, { Accept: 'application/json', 'X-App-Version': '9.9.9', 'X-App-Platform': 'browser' });
  assert.equal('body' in init, false);
  assert.equal(init.cache, 'no-store');
  assert.equal(init.credentials, 'omit');
  assert.ok(init.signal instanceof AbortSignal);
  // A POST still says what its body is.
  await a.redeem('made-up-id', 'K7QD');
  assert.equal(sent[1].init.method, 'POST');
  assert.equal(sent[1].init.headers['Content-Type'], 'application/json');
  assert.equal(sent[1].init.headers['X-App-Platform'], 'browser');
  assert.equal(sent[1].init.body, '{"code":"K7QD"}');
});

test('a GET that is refused, gets no answer or takes too long fails as a POST does', async () => {
  const refused = raw(() => Response.json({ detail: { reason: 'rate_limited' } }, { status: 429 }));
  await assert.rejects(refused.a.billing('made-up-id'), (e) => e instanceof ApiError && e.status === 429 && e.reason === 'rate_limited');
  const missing = raw(() => new Response('not json', { status: 404 }));
  await assert.rejects(missing.a.billing('made-up-id'), (e) => e instanceof ApiError && e.status === 404 && e.reason === '');
  const none = raw(() => {
    throw new TypeError('Failed to fetch');
  });
  await assert.rejects(none.a.billing('made-up-id'), (e) => e instanceof ApiError && e.status === 0 && e.reason === 'network');
  // The call is given up after the timeout, as the app's is.
  const slow = raw((init) => new Promise((_, no) => init.signal.addEventListener('abort', () => no(new DOMException('aborted', 'AbortError')))), 20);
  await assert.rejects(slow.a.billing('made-up-id'), (e) => e instanceof ApiError && e.status === 0);
});

test('only an address on this computer can stand in for the backend or the website', () => {
  assert.equal(onThisComputer('http://127.0.0.1:8080'), true);
  assert.equal(onThisComputer('http://localhost:5'), true);
  for (const v of ['https://127.0.0.1:8080', 'http://127.0.0.1', 'http://192.0.2.1:80', 'http://localhost.example.com:80', 'http://127.0.0.1:80/x', '', null, 8080]) {
    assert.equal(onThisComputer(v), false, String(v));
  }
});
