import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import { ApiError } from '../src/api.js';
import { Controller, Status, arrange, billingOf, locationsOf, namesOf, rotate, spread } from '../src/core.js';

const PASSWORD = '11111111-2222-3333-4444-555555555555';
const PROXY = { server_id: 7, host: 'p.example.com', port: 8443, label: 'Germany', username: 'fortiva', password: PASSWORD };
const A = { server_id: 1, host: 'a.example.com', port: 443, label: 'One', username: 'fortiva', password: PASSWORD };
const B = { server_id: 2, host: 'b.example.com', port: 443, label: 'Two', username: 'fortiva', password: PASSWORD };
const QUOTA = { unlimited: false, limit_bytes: 20 * 2 ** 30, used_bytes: 2 ** 30, remaining_bytes: 19 * 2 ** 30, blocked: false };
// A device id whose place in a list of two is the start (spread is even).
const EVEN_ID = '00000000-0000-4000-8000-000000000000';

// A browser and a backend that do what the test says, and remember what
// they were asked.
function world({ proxies = [PROXY], quota = QUOTA, healthy = true, other = false, sessionEvents = false } = {}) {
  const data = {};
  const w = {
    clock: 1_800_000_000_000,
    // The proxies of the full rules while they are on, else null.
    applied: null,
    // The rules in effect in the browser, as core.js set them.
    route: { mode: 'off' },
    cleared: 0,
    // How many times the full rules were turned on.
    fulls: 0,
    calls: [],
    // The rules in effect at each backend call.
    via: [],
    // What each check went through: a proxy's host, "full" or "direct".
    checks: [],
    // The hosts of proxies that answer every request with an error, as a
    // proxy does whose server lost its Xray (502) or this browser (407).
    broken: new Set(),
    registered: [],
    configCalls: 0,
    // The chosen server each configs call named, 0 for none.
    picks: [],
    healthy,
    other,
    answer: () => ({ proxies, quota, refresh_after_s: 3600, ...(sessionEvents && { session_events: true }) }),
    // The session events the backend took, each call's batch, and the
    // answer the next calls get: an error to throw, null to take them, or
    // a function of the batch that gives either.
    batches: [],
    eventsAnswer: null,
    // The answer to the Premium call: data, an error to throw, or a
    // function that gives either.
    billingAnswer: null,
  };
  w.env = {
    now: () => w.clock,
    store: {
      async get(keys) {
        return Object.fromEntries(keys.filter((k) => k in data).map((k) => [k, structuredClone(data[k])]));
      },
      async set(values) {
        Object.assign(data, structuredClone(values));
      },
    },
    proxy: {
      async full(p) { w.applied = p; w.fulls++; w.route = { mode: 'full', proxies: p }; },
      async probe(p) { w.route = { mode: 'probe', proxies: [p] }; },
      async clear() { w.applied = null; w.cleared++; w.route = { mode: 'off' }; },
      async controlledByOther() { return w.other; },
    },
    // A browser does not move on to the next proxy after an error answer,
    // so the full rules carry the check only when their first proxy works.
    health: async () => {
      const r = w.route;
      if (r.mode === 'off') {
        w.checks.push('direct');
        return true;
      }
      w.checks.push(r.mode === 'probe' ? r.proxies[0].host : 'full');
      return w.healthy && !w.broken.has(r.proxies[0].host);
    },
    info: { version: '2.3.0', model: 'Chrome 131', os: 'Windows', language: () => 'fa' },
    api: {
      async register(body) { w.calls.push('register'); w.via.push(w.route.mode); w.registered.push(body); },
      async browserConfigs(id, picked = 0) {
        w.calls.push('configs');
        w.picks.push(picked);
        w.via.push(w.route.mode);
        w.configCalls++;
        const a = w.answer();
        if (a instanceof Error) throw a;
        return a;
      },
      async events(id, events, sentAt) {
        w.calls.push('events');
        const a = typeof w.eventsAnswer === 'function' ? w.eventsAnswer(events) : w.eventsAnswer;
        if (a) throw a;
        w.batches.push({ id, events: structuredClone(events), sentAt });
      },
      async billing(id) {
        w.calls.push('billing');
        const a = typeof w.billingAnswer === 'function' ? await w.billingAnswer() : w.billingAnswer;
        if (a instanceof Error) throw a;
        return a;
      },
      async redeem(id, code) {
        w.calls.push('redeem');
        if (code === 'GOOD') return { kind: 'premium', moved: true };
        throw new ApiError(400, 'expired');
      },
    },
  };
  w.data = data;
  w.controller = new Controller(w.env);
  return w;
}

test('connecting turns the proxies on once they carry a check', async () => {
  const w = world();
  const snap = await w.controller.connect();
  assert.equal(snap.status, Status.ON);
  assert.equal(snap.location, 'Germany');
  assert.equal(snap.quota.remaining_bytes, QUOTA.remaining_bytes);
  assert.deepEqual(w.applied, [PROXY]);
  // Only these calls: the backend reads events as a phone's.
  assert.deepEqual(w.calls, ['register', 'configs']);
  assert.equal(w.registered.length, 1);
  assert.equal(w.registered[0].device_model, 'Chrome 131');
  assert.equal(w.registered[0].language, 'fa');
  assert.match(w.data.deviceId, /^[0-9a-f-]{36}$/);
  assert.deepEqual(await w.controller.credentialsFor('p.example.com', 8443), { username: 'fortiva', password: PROXY.password });
  assert.equal(await w.controller.credentialsFor('other.example.com', 8443), null);
});

test('proxies that carry nothing are turned off again', async () => {
  const w = world({ healthy: false });
  const snap = await w.controller.connect();
  assert.equal(snap.status, Status.FAILED);
  assert.equal(snap.error, 'unreachable');
  assert.equal(w.applied, null);
});

test('a browser whose data is used up gets no proxies and says so', async () => {
  const w = world({ proxies: [], quota: { ...QUOTA, remaining_bytes: 0, blocked: true, resets_at: '2027-01-15T20:30:00Z' } });
  const snap = await w.controller.connect();
  assert.equal(snap.status, Status.NO_DATA);
  assert.equal(w.applied, null);
  // It waits for the reset rather than asking again on every check.
  w.clock += 10 * 60 * 1000;
  const calls = w.configCalls;
  await w.controller.tick();
  assert.equal(w.configCalls, calls);
});

test('no server for browsers is a failure, not a used-up allowance', async () => {
  const w = world({ proxies: [] });
  const snap = await w.controller.connect();
  assert.equal(snap.status, Status.FAILED);
  assert.equal(snap.error, 'no_servers');
});

test('with no server for browsers, the next try waits as long as the backend said', async () => {
  // No server takes browsers: the backend says an hour.
  const w = world({ proxies: [] });
  w.answer = () => ({ proxies: [], quota: QUOTA, refresh_after_s: 3600 });
  await w.controller.connect();
  const calls = w.configCalls;
  w.clock += 5 * 60 * 1000 + 1;
  await w.controller.tick();
  assert.equal(w.configCalls, calls, 'it asked again after 5 minutes, before the hour the backend gave');
  w.clock += 55 * 60 * 1000;
  w.answer = () => ({ proxies: [PROXY], quota: QUOTA, refresh_after_s: 3600 });
  await w.controller.tick();
  assert.equal(w.configCalls, calls + 1);
  assert.equal((await w.controller.snapshot()).status, Status.ON);

  // A server's panel did not answer: the backend says 5 minutes. A shorter
  // answer still waits RETRY_MS.
  const v = world({ proxies: [] });
  v.answer = () => ({ proxies: [], quota: QUOTA, refresh_after_s: 60 });
  await v.controller.connect();
  const before = v.configCalls;
  v.clock += 60 * 1000 + 1;
  await v.controller.tick();
  assert.equal(v.configCalls, before, 'it asked again before RETRY_MS');
  v.clock += 4 * 60 * 1000;
  await v.controller.tick();
  assert.equal(v.configCalls, before + 1);
});

test('a refused credential asks the backend at once, not through the proxy that refused', async () => {
  const usedUp = { unlimited: false, limit_bytes: 100, used_bytes: 100, remaining_bytes: 0, blocked: true, resets_at: new Date(1_800_000_000_000 + 3600e3).toISOString() };
  const w = world();
  await w.controller.connect();
  const checks = w.checks.length;
  const calls = w.configCalls;
  w.answer = () => ({ proxies: [], quota: usedUp, refresh_after_s: 3600 });
  await w.controller.verify({ refused: true });
  assert.equal(w.configCalls, calls + 1);
  assert.deepEqual(w.checks.slice(checks), [], 'it checked through a proxy before asking the backend');
  assert.equal((await w.controller.snapshot()).status, Status.NO_DATA);
  assert.equal(w.applied, null);

  // A refusal with data left: each proxy is checked on its own again.
  const v = world();
  await v.controller.connect();
  const before = v.configCalls;
  await v.controller.verify({ refused: true });
  assert.equal(v.configCalls, before + 1);
  assert.equal((await v.controller.snapshot()).status, Status.ON);
});

test('the backend out of reach is told apart from a refusal', async () => {
  const w = world();
  w.answer = () => new ApiError(0, 'network');
  assert.equal((await w.controller.connect()).error, 'network');
  w.answer = () => new ApiError(500, '');
  assert.equal((await w.controller.connect()).error, 'server');
});

test('an unknown browser registers again and connects', async () => {
  const w = world();
  let first = true;
  w.answer = () => {
    if (first) {
      first = false;
      return new ApiError(404, '');
    }
    return { proxies: [PROXY], quota: QUOTA, refresh_after_s: 3600 };
  };
  await w.env.store.set({ registeredVersion: '2.3.0' });
  const snap = await w.controller.connect();
  assert.equal(snap.status, Status.ON);
  assert.equal(w.registered.length, 1);
});

test('another extension holding the proxy setting is reported', async () => {
  const w = world({ other: true });
  const snap = await w.controller.connect();
  assert.equal(snap.status, Status.OTHER);
  assert.equal(snap.wanted, false);
  assert.equal(w.applied, null);
});

test('a connection that stops carrying traffic, with the backend out of reach too, is turned off after two checks, then tried again', async () => {
  const w = world();
  await w.controller.connect();
  w.healthy = false;
  w.answer = () => new ApiError(0, 'network');
  await w.controller.tick();
  assert.equal((await w.controller.snapshot()).status, Status.ON, 'one missed check is not enough');
  await w.controller.tick();
  const snap = await w.controller.snapshot();
  assert.equal(snap.status, Status.FAILED);
  assert.equal(snap.error, 'stopped');
  assert.equal(w.applied, null);

  // Not at once: the next try waits five minutes.
  w.healthy = true;
  w.answer = () => ({ proxies: [PROXY], quota: QUOTA, refresh_after_s: 3600 });
  await w.controller.tick();
  assert.equal((await w.controller.snapshot()).status, Status.FAILED);
  w.clock += 5 * 60 * 1000 + 1;
  await w.controller.tick();
  assert.equal((await w.controller.snapshot()).status, Status.ON);
});

test('credentials are fetched again when they are due', async () => {
  const w = world();
  await w.controller.connect();
  const calls = w.configCalls;
  w.clock += 30 * 60 * 1000;
  await w.controller.tick();
  assert.equal(w.configCalls, calls, 'not due yet');
  w.clock += 31 * 60 * 1000;
  await w.controller.tick();
  assert.equal(w.configCalls, calls + 1);

  // The allowance ran out meanwhile: the proxies go off.
  w.answer = () => ({ proxies: [], quota: { ...QUOTA, remaining_bytes: 0, blocked: true } });
  w.clock += 61 * 60 * 1000;
  await w.controller.tick();
  assert.equal((await w.controller.snapshot()).status, Status.NO_DATA);
  assert.equal(w.applied, null);
});

test('turning it off clears the proxies and says so', async () => {
  const w = world();
  await w.controller.connect();
  w.clock += 90_000;
  const snap = await w.controller.disconnect();
  assert.equal(snap.status, Status.OFF);
  assert.equal(w.applied, null);
  assert.deepEqual(w.calls, ['register', 'configs']);
  // Off stays off: a check does nothing.
  w.clock += 60 * 60 * 1000;
  await w.controller.tick();
  assert.equal((await w.controller.snapshot()).status, Status.OFF);
});

test('only a new install shows the Terms line, as only a new install of the app does', async () => {
  // A new install starts without the press, and an update keeps that, so
  // the line stays until the shield is pressed.
  let w = world();
  await w.controller.installed('install');
  assert.equal(w.data.shieldPressed, false);
  await w.controller.installed('update');
  assert.equal(w.data.shieldPressed, false);
  // The press (popup.js) is kept through every later update.
  w.data.shieldPressed = true;
  await w.controller.installed('update');
  assert.equal(w.data.shieldPressed, true);
  // An install from before the line has no value: it counts as pressed.
  w = world();
  await w.controller.installed('update');
  assert.equal(w.data.shieldPressed, true);
  // A browser's own update changes nothing.
  w = world();
  await w.controller.installed('chrome_update');
  await w.controller.installed(undefined);
  assert.equal('shieldPressed' in w.data, false);
  assert.deepEqual(w.calls, []);
});

test('a code is applied and its refusal keeps the backend reason', async () => {
  const w = world();
  assert.deepEqual(await w.controller.redeem('GOOD'), { ok: true, kind: 'premium', moved: true });
  assert.deepEqual(await w.controller.redeem('OLD'), { ok: false, reason: 'expired', status: 400 });
});

test('a click and a check at once do one thing at a time', async () => {
  const w = world();
  await Promise.all([w.controller.connect(), w.controller.tick(), w.controller.connect()]);
  assert.equal((await w.controller.snapshot()).status, Status.ON);
});

test('a connect makes its backend calls direct, never through proxies saved before', async () => {
  // A server that has gone away, still in storage from the last connect,
  // even with the full rules stored as on, as a stopped background leaves
  // them.
  const w = world({ proxies: [B] });
  w.broken.add(A.host);
  await w.env.store.set({
    deviceId: EVEN_ID, wanted: true, status: Status.FAILED, error: 'stopped', lastTryAt: 0,
    proxies: [A], route: { mode: 'full', proxies: [A] },
  });
  w.route = { mode: 'full', proxies: [A] };
  await w.controller.tick();
  assert.deepEqual(w.via, ['off', 'off'], 'register and configs/browser went direct');
  assert.deepEqual(w.checks, [B.host]);
  const snap = await w.controller.snapshot();
  assert.equal(snap.status, Status.ON);
  assert.equal(snap.location, 'Two');
  assert.deepEqual(w.applied, [B]);
});

test('a proxy that answers with an error goes behind one that works', async () => {
  const w = world({ proxies: [A, B] });
  w.broken.add(A.host);
  await w.env.store.set({ deviceId: EVEN_ID });
  const snap = await w.controller.connect();
  assert.equal(snap.status, Status.ON);
  // Each was checked on its own, and the full rules were never checked.
  assert.deepEqual(w.checks, [A.host, B.host]);
  assert.deepEqual(w.applied, [B, A]);
  assert.equal(snap.location, 'Two');
  assert.deepEqual(await w.controller.credentialsFor(B.host, B.port), { username: 'fortiva', password: PASSWORD });
});

test('each browser starts the list at its own place, the same on every run', () => {
  const list = [A, B, PROXY];
  const firsts = ['00000000', '00000001', '00000002'].map((h) => rotate(list, spread(`${h}-0000-4000-8000-000000000000`))[0]);
  assert.deepEqual(firsts, [A, B, PROXY]);
  const id = 'c3f1a2b4-0000-4000-8000-000000000000';
  assert.deepEqual(rotate(list, spread(id)), rotate(list, spread(id)));
  assert.deepEqual(rotate([], 5), []);
  assert.equal(spread('not an id'), 0);
});

test('a failed check while connected switches to a proxy that still works', async () => {
  const w = world({ proxies: [A, B] });
  await w.env.store.set({ deviceId: EVEN_ID });
  await w.controller.connect();
  assert.deepEqual(w.applied, [A, B]);
  w.broken.add(A.host);
  w.checks = [];
  await w.controller.tick();
  assert.deepEqual(w.checks, ['full', A.host, B.host]);
  const snap = await w.controller.snapshot();
  assert.equal(snap.status, Status.ON);
  assert.equal(snap.location, 'Two');
  assert.deepEqual(w.applied, [B, A]);
  assert.equal(w.data.misses, 0);
});

test('tries after a failure never put the browser behind proxies that failed their check', async () => {
  const w = world({ proxies: [A, B] });
  w.broken.add(A.host);
  w.broken.add(B.host);
  const snap = await w.controller.connect();
  assert.equal(snap.status, Status.FAILED);
  assert.equal(snap.wanted, true);
  w.clock += 5 * 60 * 1000 + 1;
  await w.controller.tick();
  assert.equal((await w.controller.snapshot()).status, Status.FAILED);
  assert.equal(w.fulls, 0, 'the full rules were never turned on');
  assert.ok(!w.checks.includes('full'));
  assert.deepEqual(w.route, { mode: 'off' });
});

test('new servers from a refresh go after the ones that passed a check', async () => {
  const w = world({ proxies: [A] });
  await w.env.store.set({ deviceId: EVEN_ID });
  await w.controller.connect();
  w.answer = () => ({ proxies: [A, B], quota: QUOTA, refresh_after_s: 3600 });
  w.clock += 61 * 60 * 1000;
  w.checks = [];
  await w.controller.tick();
  assert.deepEqual(w.applied, [A, B]);
  assert.deepEqual(w.checks, ['full'], 'no proxy was checked on its own');

  // None of the proxies in use is sent any more: the new ones are checked
  // before they carry a page.
  const C = { ...B, host: 'c.example.com', label: 'Three' };
  w.answer = () => ({ proxies: [C], quota: QUOTA, refresh_after_s: 3600 });
  w.clock += 61 * 60 * 1000;
  w.checks = [];
  await w.controller.tick();
  assert.deepEqual(w.checks, [C.host, 'full']);
  assert.deepEqual(w.applied, [C]);
  assert.equal((await w.controller.snapshot()).location, 'Three');
});

test('turning it off after a failure stops the tries', async () => {
  const w = world({ healthy: false });
  assert.equal((await w.controller.connect()).wanted, true);
  const snap = await w.controller.disconnect();
  assert.equal(snap.status, Status.OFF);
  assert.equal(snap.wanted, false);
  const calls = w.configCalls;
  w.clock += 60 * 60 * 1000;
  await w.controller.tick();
  assert.equal(w.configCalls, calls);
});

test('another extension taking the proxy setting while connected turns ours off and says so', async () => {
  const w = world();
  await w.controller.connect();
  w.other = true;
  w.checks = [];
  await w.controller.tick();
  const snap = await w.controller.snapshot();
  assert.equal(snap.status, Status.OTHER);
  assert.equal(snap.error, 'other_controls');
  assert.equal(snap.wanted, false);
  assert.equal(w.applied, null, 'what is ours is cleared');
  assert.deepEqual(w.checks, [], 'the check would pass through the other extension');
  // verify, out of turn, does the same.
  const v = world();
  await v.controller.connect();
  v.other = true;
  await v.controller.verify();
  assert.equal((await v.controller.snapshot()).status, Status.OTHER);
});

test('a used-up allowance is found at the first failed check, from the backend, direct', async () => {
  const w = world();
  await w.controller.connect();
  // The panel switched this browser off: its proxy refuses every request.
  w.broken.add(PROXY.host);
  w.answer = () => ({ proxies: [], quota: { ...QUOTA, remaining_bytes: 0, blocked: true, resets_at: '2027-01-15T20:30:00Z' } });
  w.via = [];
  await w.controller.tick();
  const snap = await w.controller.snapshot();
  assert.equal(snap.status, Status.NO_DATA);
  assert.deepEqual(w.via, ['off'], 'the backend was asked direct');
  assert.equal(w.applied, null);
});

test('proxies that stop working while the backend answers are turned off at the first failed check', async () => {
  const w = world();
  await w.controller.connect();
  w.broken.add(PROXY.host);
  await w.controller.tick();
  const snap = await w.controller.snapshot();
  assert.equal(snap.status, Status.FAILED);
  assert.equal(snap.error, 'stopped');
  assert.equal(snap.wanted, true);
  assert.equal(w.applied, null);
});

test('the backend out of reach: the saved proxies are checked, then the backend is asked through them', async () => {
  const w = world({ proxies: [A, B] });
  await w.env.store.set({ deviceId: EVEN_ID });
  await w.controller.connect();
  await w.controller.disconnect();
  // The backend's name is filtered: only a call through a proxy gets there.
  const fresh = { ...B, label: 'Two, fresh' };
  w.answer = () => (w.route.mode === 'full' ? { proxies: [A, fresh], quota: QUOTA, refresh_after_s: 3600 } : new ApiError(0, 'network'));
  w.broken.add(A.host);
  w.via = [];
  w.checks = [];
  const snap = await w.controller.connect();
  assert.equal(snap.status, Status.ON);
  assert.deepEqual(w.checks, [A.host, B.host]);
  assert.deepEqual(w.via, ['off', 'full'], 'direct first, then through the proxy that passed');
  assert.deepEqual(w.applied, [fresh, A]);
  assert.equal(snap.location, 'Two, fresh');
});

test('the backend out of reach with no saved proxy, or refusing, is a failure with no check', async () => {
  const w = world();
  w.answer = () => new ApiError(0, 'network');
  assert.equal((await w.controller.connect()).error, 'network');
  assert.deepEqual(w.checks, []);
  // A refusal is not a backend out of reach, even with proxies saved.
  const r = world();
  await r.controller.connect();
  r.answer = () => new ApiError(403, '');
  r.checks = [];
  const snap = await r.controller.connect();
  assert.equal(snap.status, Status.FAILED);
  assert.equal(snap.error, 'server');
  assert.deepEqual(r.checks, []);
});

test('the saved proxies all failing while the backend is out of reach is a network failure', async () => {
  const w = world();
  await w.controller.connect();
  w.answer = () => new ApiError(0, 'network');
  w.broken.add(PROXY.host);
  const snap = await w.controller.connect();
  assert.equal(snap.status, Status.FAILED);
  assert.equal(snap.error, 'network');
  assert.equal(w.applied, null);
});

test('a code that brings data back to a browser out of data connects it again', async () => {
  const used = { ...QUOTA, remaining_bytes: 0, blocked: true, resets_at: '2027-01-15T20:30:00Z' };
  const w = world({ proxies: [], quota: used });
  assert.equal((await w.controller.connect()).status, Status.NO_DATA);
  w.answer = () => ({ proxies: [PROXY], quota: { ...QUOTA, remaining_bytes: 2 ** 30 }, refresh_after_s: 3600 });
  assert.equal((await w.controller.redeem('GOOD')).ok, true);
  assert.equal((await w.controller.snapshot()).status, Status.CONNECTING, 'the popup shows the connect at once');
  await w.controller.busy;
  assert.equal((await w.controller.snapshot()).status, Status.ON);
  assert.deepEqual(w.applied, [PROXY]);
});

test('a browser turned off while out of data stays off when data comes back', async () => {
  const used = { ...QUOTA, remaining_bytes: 0, blocked: true, resets_at: '2027-01-15T20:30:00Z' };
  const w = world({ proxies: [], quota: used });
  await w.controller.connect();
  await w.controller.disconnect();
  w.answer = () => ({ proxies: [PROXY], quota: QUOTA, refresh_after_s: 3600 });
  await w.controller.redeem('GOOD');
  await w.controller.busy;
  assert.equal((await w.controller.snapshot()).status, Status.OFF);
  assert.equal(w.applied, null);
});

test('out of data, a check connects again once the quota fetched since has data', async () => {
  const used = { ...QUOTA, remaining_bytes: 0, blocked: true, resets_at: '2027-01-15T20:30:00Z' };
  const w = world({ proxies: [], quota: used });
  await w.controller.connect();
  // Data came back, and the quota stored says so, but the reset is still
  // ahead.
  await w.env.store.set({ quota: { ...QUOTA, resets_at: '2027-01-15T20:30:00Z' } });
  w.answer = () => ({ proxies: [PROXY], quota: QUOTA, refresh_after_s: 3600 });
  w.clock += 2 * 60 * 1000;
  await w.controller.tick();
  assert.equal((await w.controller.snapshot()).status, Status.ON);
  // Opening the popup does the same.
  const p = world({ proxies: [], quota: used });
  await p.controller.connect();
  p.answer = () => ({ proxies: [PROXY], quota: QUOTA, refresh_after_s: 3600 });
  await p.controller.refreshQuota();
  await p.controller.busy;
  assert.equal((await p.controller.snapshot()).status, Status.ON);
});

// The allowance runs out and the backend's answer withholds the proxies.
// After the reset the backend's name is filtered where the browser is:
// only a call through a proxy gets there. The proxies of the last answer
// that had any still take this browser's credentials, now that the reset
// switched its client on again.
function resetWhileFiltered(w, fresh) {
  w.clock = Date.parse('2027-01-15T20:31:00Z');
  w.broken.clear();
  w.answer = () => (w.route.mode === 'full' ? { proxies: [fresh], quota: QUOTA, refresh_after_s: 3600 } : new ApiError(0, 'network'));
}

test('after the reset, a backend out of reach is asked through the proxies saved before the allowance ran out', async () => {
  const used = { ...QUOTA, remaining_bytes: 0, blocked: true, resets_at: '2027-01-15T20:30:00Z' };
  const w = world();
  await w.controller.connect();
  w.broken.add(PROXY.host);
  w.answer = () => ({ proxies: [], quota: used, refresh_after_s: 3600 });
  await w.controller.tick();
  assert.equal((await w.controller.snapshot()).status, Status.NO_DATA);
  const fresh = { ...PROXY, label: 'Germany, fresh' };
  resetWhileFiltered(w, fresh);
  w.checks = [];
  await w.controller.tick();
  const snap = await w.controller.snapshot();
  assert.equal(snap.status, Status.ON);
  assert.deepEqual(w.checks.slice(0, 1), [PROXY.host]);
  assert.equal(snap.quota.remaining_bytes, QUOTA.remaining_bytes, 'the quota is the new day\'s');
  assert.deepEqual(w.applied, [fresh]);
});

test('after the reset, the same holds when the used-up allowance was found through the proxies', async () => {
  const used = { ...QUOTA, remaining_bytes: 0, blocked: true, resets_at: '2027-01-15T20:30:00Z' };
  const w = world();
  await w.controller.connect();
  // The popup's refresh, through the proxies in use, gets the answer that
  // withholds them.
  w.answer = () => ({ proxies: [], quota: used, refresh_after_s: 3600 });
  await w.controller.refreshQuota();
  assert.equal((await w.controller.snapshot()).status, Status.NO_DATA);
  resetWhileFiltered(w, PROXY);
  await w.controller.tick();
  assert.equal((await w.controller.snapshot()).status, Status.ON);
});

test('out of data, opening the popup after the reset connects even when the backend is out of reach', async () => {
  const used = { ...QUOTA, remaining_bytes: 0, blocked: true, resets_at: '2027-01-15T20:30:00Z' };
  const w = world();
  await w.controller.connect();
  w.answer = () => ({ proxies: [], quota: used, refresh_after_s: 3600 });
  await w.controller.refreshQuota();
  resetWhileFiltered(w, PROXY);
  await w.controller.refreshQuota();
  assert.equal((await w.controller.snapshot()).status, Status.CONNECTING, 'the popup shows the connect at once');
  await w.controller.busy;
  assert.equal((await w.controller.snapshot()).status, Status.ON);
});

test('without the person\'s leave, the registration carries no browser, system or language, and says so', async () => {
  const w = world();
  w.env.info.shareTechnical = async () => false;
  await w.controller.connect();
  assert.equal(w.registered.length, 1);
  assert.deepEqual(Object.keys(w.registered[0]), ['device_id', 'share_diagnostics']);
  assert.equal(w.registered[0].share_diagnostics, false);
});

test('with the person\'s leave, the registration says nothing about sharing', async () => {
  const w = world();
  w.env.info.shareTechnical = async () => true;
  await w.controller.connect();
  assert.equal(w.registered[0].device_model, 'Chrome 131');
  assert.equal('share_diagnostics' in w.registered[0], false);
});

test('a leave that could not be read sends no browser, system or language, and does not say no', async () => {
  const w = world();
  w.env.info.shareTechnical = async () => null;
  await w.controller.connect();
  assert.deepEqual(Object.keys(w.registered[0]), ['device_id']);
});

const DE = { server_id: 13, host: 'de.example.com', port: 9443, label: 'Germany', username: 'fortiva', password: PASSWORD };
const FI1 = { server_id: 14, host: 'fi1.example.com', port: 9443, label: 'Finland', username: 'fortiva', password: PASSWORD };
const FI2 = { server_id: 17, host: 'fi2.example.com', port: 9443, label: 'Finland', username: 'fortiva', password: PASSWORD };

test('arrange keeps the backend order when it is ordered, and puts a chosen location first', () => {
  // A device id whose place in a list of three is not the start.
  const id = '00000001-0000-4000-8000-000000000000';
  assert.notEqual(spread(id) % 3, 0);
  assert.deepEqual(arrange([DE, FI1, FI2], { id, ordered: true }).map((p) => p.server_id), [13, 14, 17]);
  assert.deepEqual(arrange([DE, FI1, FI2], { id }), rotate([DE, FI1, FI2], spread(id)));
  assert.deepEqual(arrange([DE, FI1, FI2], { id, ordered: true, chosen: 'Finland' }).map((p) => p.server_id), [14, 17, 13]);
  // A location no longer offered changes nothing.
  assert.deepEqual(arrange([DE, FI1], { id, ordered: true, chosen: 'Japan' }).map((p) => p.server_id), [13, 14]);
  assert.deepEqual(locationsOf([DE, FI1, FI2]), ['Germany', 'Finland']);
});

test('an ordered answer is checked in its own order', async () => {
  const w = world({ proxies: [FI1, DE] });
  w.answer = () => ({ proxies: [FI1, DE], quota: QUOTA, refresh_after_s: 3600, ordered: true });
  w.broken.add(FI1.host);
  const snap = await w.controller.connect();
  // Finland first as the backend ordered it; it fails, so Germany carries.
  assert.deepEqual(w.checks.filter((c) => c !== 'direct'), [FI1.host, DE.host]);
  assert.equal(snap.location, 'Germany');
  assert.deepEqual(snap.locations, ['Finland', 'Germany']);
  assert.equal(snap.chosenLocation, '');
});

test('choosing a location connects again with it first, and falls back when it fails', async () => {
  const w = world({ proxies: [DE, FI1, FI2] });
  w.answer = () => ({ proxies: [DE, FI1, FI2], quota: QUOTA, refresh_after_s: 3600, ordered: true });
  assert.equal((await w.controller.connect()).location, 'Germany');
  let snap = await w.controller.setLocation('Finland');
  assert.equal(snap.status, Status.ON);
  assert.equal(snap.location, 'Finland');
  assert.equal(snap.chosenLocation, 'Finland');
  assert.deepEqual(w.applied.map((p) => p.server_id), [14, 17, 13]);

  // Both Finland servers fail: Germany still carries the browser.
  w.broken.add(FI1.host);
  w.broken.add(FI2.host);
  snap = await w.controller.connect();
  assert.equal(snap.status, Status.ON);
  assert.equal(snap.location, 'Germany');
  assert.equal(snap.chosenLocation, 'Finland');

  // Back to automatic.
  w.broken.clear();
  snap = await w.controller.setLocation('');
  assert.equal(snap.location, 'Germany');
  assert.equal(snap.chosenLocation, '');
});

test('choosing a location while off only keeps it for the next connect', async () => {
  const w = world({ proxies: [DE, FI1] });
  w.answer = () => ({ proxies: [DE, FI1], quota: QUOTA, refresh_after_s: 3600, ordered: true });
  const calls = w.configCalls;
  const snap = await w.controller.setLocation('Finland');
  assert.equal(snap.status, Status.OFF);
  assert.equal(w.configCalls, calls);
  assert.equal((await w.controller.connect()).location, 'Finland');
});

// Runs the event loop until cond holds, as a background's awaits would.
async function until(cond) {
  for (let i = 0; i < 200 && !cond(); i++) await new Promise((r) => setTimeout(r, 0));
  assert.ok(cond(), 'never happened');
}

test('the popup\'s first open registers the browser and shows the allowance and the locations, with nothing turned on', async () => {
  const w = world({ proxies: [DE, FI1] });
  const snap = await w.controller.refreshQuota();
  assert.deepEqual(w.calls, ['register', 'configs']);
  // Direct: nothing was on yet.
  assert.deepEqual(w.via, ['off', 'off']);
  assert.match(w.data.deviceId, /^[0-9a-f-]{36}$/);
  assert.equal(w.registered[0].device_id, w.data.deviceId);
  assert.equal(snap.status, Status.OFF);
  assert.deepEqual(snap.quota, QUOTA);
  // When it came, so the popup can tell an answer from before its reset.
  assert.equal(snap.fetchedAt, w.clock);
  assert.deepEqual(snap.locations, ['Germany', 'Finland']);
  assert.equal(w.fulls, 0);
  assert.deepEqual(w.checks, []);
  // The next open asks for the allowance again, and registers no more.
  await w.controller.refreshQuota();
  assert.deepEqual(w.calls, ['register', 'configs', 'configs']);
  // A connect after it uses the same device.
  const id = w.data.deviceId;
  assert.equal((await w.controller.connect()).status, Status.ON);
  assert.equal(w.data.deviceId, id);
  assert.equal(w.registered.length, 1);
});

test('the first open with the backend out of reach shows nothing it does not have', async () => {
  const w = world();
  w.answer = () => new ApiError(0, 'network');
  const snap = await w.controller.refreshQuota();
  assert.equal(snap.status, Status.OFF);
  assert.equal(snap.quota, null);
  assert.deepEqual(snap.locations, []);
});

test('a stop during a connect lands at once: the check under way ends and nothing is turned on', async () => {
  const w = world({ proxies: [A, B] });
  // Each check lasts until it is cut short, as a proxy that never answers.
  let checks = 0;
  w.env.health = (signal) => new Promise((resolve) => {
    checks++;
    signal.addEventListener('abort', () => resolve(false), { once: true });
  });
  const connecting = w.controller.connect();
  await until(() => checks === 1);
  assert.equal((await w.controller.snapshot()).status, Status.CONNECTING);
  const [, off] = await Promise.all([connecting, w.controller.disconnect()]);
  assert.equal(off.status, Status.OFF);
  assert.equal(off.wanted, false);
  // The second proxy was never checked, and the full rules never went on.
  assert.equal(checks, 1);
  assert.equal(w.fulls, 0);
  assert.equal(w.applied, null);
  assert.equal(w.route.mode, 'off');
  // The tries do not start again by themselves.
  w.clock += 60 * 60 * 1000;
  await w.controller.tick();
  assert.equal((await w.controller.snapshot()).status, Status.OFF);
});

test('a stop during the backend call ends the connect before any check, and the next connect works', async () => {
  const w = world({ proxies: [A, B] });
  let answer;
  const held = new Promise((r) => (answer = r));
  const plain = w.env.api.browserConfigs;
  w.env.api.browserConfigs = async (id) => {
    await held;
    return plain(id);
  };
  const connecting = w.controller.connect();
  await until(() => w.registered.length === 1);
  const off = w.controller.disconnect();
  answer();
  await Promise.all([connecting, off]);
  assert.equal((await off).status, Status.OFF);
  assert.deepEqual(w.checks, []);
  assert.equal(w.fulls, 0);
  // A stop is for the connect it stopped, not the next one.
  w.env.api.browserConfigs = plain;
  assert.equal((await w.controller.connect()).status, Status.ON);
});

test('a stop while a check finds the connection gone turns it off, not to a failure', async () => {
  const w = world({ proxies: [A, B] });
  await w.controller.connect();
  let checks = 0;
  w.env.health = (signal) => new Promise((resolve) => {
    checks++;
    // The check through the full rules fails at once; the checks of each
    // proxy on its own hang until they are cut short.
    if (checks === 1) resolve(false);
    else signal.addEventListener('abort', () => resolve(false), { once: true });
  });
  w.clock += 3 * 60 * 1000;
  const ticking = w.controller.tick();
  await until(() => checks === 2);
  const off = await Promise.all([ticking, w.controller.disconnect()]).then(([, s]) => s);
  assert.equal(off.status, Status.OFF);
  assert.equal(off.error, '');
  assert.equal(w.route.mode, 'off');
});

const SE = { server_id: 21, host: 'se.example.com', port: 9443, label: 'Sweden', username: 'fortiva', password: PASSWORD };
const NL = { server_id: 31, host: 'nl.example.com', port: 9443, label: 'Netherlands', username: 'fortiva', password: PASSWORD };
const spare = (p) => ({ ...p, spare: true });
const ids = (list) => list.map((p) => p.server_id);
const ordered = (proxies, more = {}) => ({ proxies, quota: QUOTA, refresh_after_s: 3600, ordered: true, ...more });

// A backend that knows the place of NL by name and sends its proxy once the
// browser asks for it. The word is what it says when it cannot.
function withName(w, { word = '' } = {}) {
  w.ready = true;
  w.env.api.browserConfigs = async (id, picked = 0) => {
    w.calls.push('configs');
    w.via.push(w.route.mode);
    w.configCalls++;
    w.picks.push(picked);
    if (w.unreachable) throw new ApiError(0, 'network');
    if (picked === NL.server_id && w.ready) return ordered([DE, FI1, NL]);
    return ordered([DE, FI1], { locations: [{ server_id: 31, country_code: 'NL', city: 'Amsterdam', label: 'Netherlands' }], ...(picked && word && { pick: word }) });
  };
  return w;
}

test('spare proxies are not in the list of locations, except the chosen one and the one in use', async () => {
  assert.deepEqual(locationsOf([DE, spare(FI1), spare(SE)]), ['Germany']);
  assert.deepEqual(locationsOf([DE, spare(FI1), spare(SE)], { label: 'Finland', serverId: 14 }), ['Germany', 'Finland']);
  assert.deepEqual(locationsOf([DE, spare(FI1), spare(SE)], null, (p) => p.server_id === 21), ['Germany', 'Sweden']);
  // Nothing would be left to show, so everything shows.
  assert.deepEqual(locationsOf([spare(DE), spare(FI1)]), ['Germany', 'Finland']);
  // Only a plain true marks a spare.
  assert.deepEqual(locationsOf([{ ...DE, spare: 'true' }, { ...FI1, spare: 1 }, spare(SE)]), ['Germany', 'Finland']);

  const w = world();
  w.answer = () => ordered([DE, spare(FI1), spare(SE)]);
  assert.deepEqual((await w.controller.connect()).locations, ['Germany']);
  // Germany fails, so a spare carries the browser, and the person sees where
  // they are.
  w.broken.add(DE.host);
  const snap = await w.controller.connect();
  assert.equal(snap.location, 'Finland');
  assert.deepEqual(snap.locations, ['Germany', 'Finland']);
});

test('a spare proxy is checked only when no other one passed, and still stands behind them', async () => {
  const w = world();
  w.answer = () => ordered([DE, FI1, spare(SE), spare(NL)]);
  w.broken.add(DE.host);
  await w.controller.connect();
  assert.deepEqual(w.checks, [DE.host, FI1.host]);
  // The ones that were not checked go before the one that failed.
  assert.deepEqual(ids(w.applied), [14, 21, 31, 13]);

  // Every other one failed: the spares, one at a time, until one passes.
  w.broken.add(FI1.host);
  w.checks = [];
  assert.equal((await w.controller.connect()).status, Status.ON);
  assert.deepEqual(w.checks, [DE.host, FI1.host, SE.host]);
  assert.deepEqual(ids(w.applied), [21, 31, 13, 14]);
  // The same when the connection fails while it is on.
  w.broken.add(SE.host);
  w.checks = [];
  await w.controller.tick();
  assert.deepEqual(w.checks, ['full', DE.host, FI1.host, SE.host, NL.host]);
  assert.equal((await w.controller.snapshot()).location, 'Netherlands');
});

test('a stop while the spares are checked turns nothing on', async () => {
  const w = world();
  w.answer = () => ordered([DE, spare(FI1), spare(SE)]);
  let checks = 0;
  w.env.health = (signal) => new Promise((resolve) => {
    checks++;
    if (checks === 1) resolve(false);
    else signal.addEventListener('abort', () => resolve(false), { once: true });
  });
  const connecting = w.controller.connect();
  await until(() => checks === 2);
  const [, off] = await Promise.all([connecting, w.controller.disconnect()]);
  assert.equal(off.status, Status.OFF);
  assert.equal(checks, 2);
  assert.equal(w.fulls, 0);
});

test('every call names the chosen server, and none while there is no choice', async () => {
  const w = world();
  w.answer = () => ordered([DE, FI1, FI2]);
  await w.controller.connect();
  await w.controller.setLocation('Finland');
  await w.controller.refreshQuota();
  w.broken.add(FI1.host);
  await w.controller.tick();
  await w.controller.setLocation('');
  assert.deepEqual(w.picks, [0, 14, 14, 14, 0]);
  assert.equal(w.data.pickedServerId, 0);
});

test('a choice kept by an older version gets its server before the first call', async () => {
  // Up to 2.8.0 only the label was kept, next to the proxies of the last
  // answer.
  const w = world();
  w.answer = () => ordered([DE, FI1, FI2]);
  await w.env.store.set({ chosenLocation: 'Finland', proxies: [DE, FI1, FI2] });
  assert.equal((await w.controller.connect()).location, 'Finland');
  assert.deepEqual(w.picks, [14]);

  // No saved proxy says which server it was: the answer does.
  const v = world();
  v.answer = () => ordered([DE, FI2]);
  await v.env.store.set({ chosenLocation: 'Finland' });
  await v.controller.refreshQuota();
  await v.controller.refreshQuota();
  assert.deepEqual(v.picks, [0, 17]);

  // A label no longer offered is automatic, as before.
  const u = world();
  u.answer = () => ordered([DE, FI1], { pick: 'no' });
  await u.env.store.set({ chosenLocation: 'Japan', proxies: [DE] });
  const snap = await u.controller.connect();
  assert.equal(snap.chosenLocation, '');
  assert.equal(snap.pickWaits, false);
  assert.equal(u.data.chosenLocation, 'Japan');
});

test('with an answer that has none of the new keys, a choice that is gone shows as automatic and is kept', async () => {
  const w = world();
  w.answer = () => ordered([DE, FI1]);
  await w.controller.connect();
  await w.controller.setLocation('Finland');
  w.answer = () => ordered([DE]);
  let snap = await w.controller.refreshQuota();
  assert.equal(snap.chosenLocation, '');
  assert.equal(snap.pickWaits, false);
  assert.deepEqual(snap.locations, ['Germany']);
  assert.deepEqual(snap.names, []);
  // Its proxy goes with it, as in the versions before.
  assert.deepEqual(ids(w.applied), [13]);
  w.answer = () => ordered([DE, FI1]);
  snap = await w.controller.refreshQuota();
  assert.equal(snap.chosenLocation, 'Finland');
});

test('the backend\'s other locations are names the person can choose, and a bad list is none', async () => {
  assert.deepEqual(namesOf([{ server_id: 31, country_code: 'NL', city: 'Amsterdam', label: 'Netherlands' }]), [{ server_id: 31, label: 'Netherlands' }]);
  for (const bad of [undefined, null, 'x', {}, [null, 3, {}, { server_id: '31', label: 'a' }, { server_id: 0, label: 'a' }, { server_id: 31 }, { server_id: 31, label: 5 }]]) {
    assert.deepEqual(namesOf(bad), []);
  }
  const w = withName(world());
  const snap = await w.controller.connect();
  // After the ones with a proxy, and a place with one is there once.
  assert.deepEqual(snap.locations, ['Germany', 'Finland', 'Netherlands']);
  assert.deepEqual(snap.names, ['Netherlands']);
  const v = world();
  v.answer = () => ordered([DE, FI1], { locations: 'nothing readable' });
  assert.deepEqual((await v.controller.connect()).locations, ['Germany', 'Finland']);
});

test('choosing a name fetches its proxy through the ones in use, and moves only once it is here', async () => {
  const w = withName(world());
  await w.controller.connect();
  w.ready = false;
  w.via = [];
  w.checks = [];
  const cleared = w.cleared;
  let snap = await w.controller.setLocation('Netherlands');
  // Not now: what works stays on, and the choice is kept.
  assert.deepEqual(w.via, ['full']);
  assert.deepEqual(w.checks, []);
  assert.equal(w.cleared, cleared, 'the rules were turned off');
  assert.equal(snap.status, Status.ON);
  assert.equal(snap.location, 'Germany');
  assert.equal(snap.chosenLocation, 'Netherlands');
  assert.equal(snap.pickWaits, true);

  // Tried again, it comes: only it is checked, and it goes in front.
  w.ready = true;
  snap = await w.controller.setLocation('Netherlands');
  assert.deepEqual(w.picks, [0, 31, 31]);
  assert.deepEqual(w.checks, [NL.host]);
  assert.equal(w.cleared, cleared);
  assert.equal(snap.location, 'Netherlands');
  assert.equal(snap.pickWaits, false);
  assert.deepEqual(snap.names, []);
  assert.deepEqual(ids(w.applied), [31, 13, 14]);
  assert.deepEqual(await w.controller.credentialsFor(NL.host, NL.port), { username: 'fortiva', password: PASSWORD });
  // The next answers keep it, because each call names it.
  snap = await w.controller.refreshQuota();
  assert.equal(snap.chosenLocation, 'Netherlands');
  assert.deepEqual(ids(w.applied), [31, 13, 14]);
});

test('the credentials of a fetched proxy are known before the browser is sent to it', async () => {
  const w = withName(world());
  await w.controller.connect();
  const asked = [];
  const probe = w.env.proxy.probe;
  w.env.proxy.probe = async (p) => {
    asked.push(await w.controller.credentialsFor(p.host, p.port));
    await probe(p);
  };
  await w.controller.setLocation('Netherlands');
  assert.deepEqual(asked, [{ username: 'fortiva', password: PASSWORD }]);
});

test('a fetched proxy that fails its check leaves the working ones as they were', async () => {
  const w = withName(world());
  await w.controller.connect();
  w.broken.add(NL.host);
  const snap = await w.controller.setLocation('Netherlands');
  assert.equal(snap.status, Status.ON);
  assert.equal(snap.location, 'Germany');
  assert.equal(snap.chosenLocation, 'Netherlands');
  assert.equal(snap.pickWaits, false);
  assert.deepEqual(ids(w.applied), [13, 14, 31]);
});

test('a chosen name waits through "later" and through a backend out of reach, and a later answer brings it', async () => {
  for (const unreachable of [false, true]) {
    const w = withName(world(), { word: 'later' });
    await w.controller.connect();
    w.ready = false;
    w.unreachable = unreachable;
    let snap = await w.controller.setLocation('Netherlands');
    assert.equal(snap.status, Status.ON);
    assert.equal(snap.pickWaits, true);
    assert.deepEqual(snap.locations, ['Germany', 'Finland', 'Netherlands']);
    w.unreachable = false;
    w.ready = true;
    w.clock += 61 * 60 * 1000;
    await w.controller.tick();
    snap = await w.controller.snapshot();
    assert.equal(snap.status, Status.ON);
    assert.equal(snap.location, 'Netherlands');
    assert.equal(snap.pickWaits, false);
  }
});

test('"later" keeps the chosen location in use, and says nothing failed', async () => {
  const w = world();
  w.answer = () => ordered([NL, DE, FI1]);
  await w.controller.connect();
  await w.controller.setLocation('Germany');
  assert.deepEqual(ids(w.applied), [13, 31, 14]);
  w.answer = () => ordered([NL, FI1], { pick: 'later' });
  w.checks = [];
  let snap = await w.controller.refreshQuota();
  assert.equal(snap.status, Status.ON);
  assert.equal(snap.location, 'Germany');
  assert.equal(snap.chosenLocation, 'Germany');
  assert.equal(snap.pickWaits, false);
  // In its old place, in the list and in the rules.
  assert.deepEqual(snap.locations, ['Netherlands', 'Germany', 'Finland']);
  assert.deepEqual(ids(w.applied), [13, 31, 14]);
  assert.deepEqual(ids(w.data.lastProxies), [31, 13, 14]);
  assert.deepEqual(w.checks, []);
  // Over more than one such answer, and at the next connect.
  await w.controller.refreshQuota();
  snap = await w.controller.connect();
  assert.equal(snap.location, 'Germany');

  // Another choice: its answer is all there is.
  w.answer = () => ordered([NL, FI1], { pick: 'later' });
  snap = await w.controller.setLocation('Finland');
  assert.deepEqual(ids(w.applied), [14, 31]);
  assert.deepEqual(ids(w.data.lastProxies), [31, 14]);
});

test('"later" keeps the only proxy that works while the backend is filtered when called direct', async () => {
  const w = world();
  w.answer = () => (w.route.mode === 'off' && w.filtered ? new ApiError(0, 'network') : ordered(w.list, w.more));
  w.list = [DE, FI1, NL];
  await w.controller.connect();
  await w.controller.setLocation('Netherlands');
  w.filtered = true;
  w.broken.add(DE.host).add(FI1.host);
  w.list = [DE, FI1];
  w.more = { pick: 'later' };
  await w.controller.refreshQuota();
  for (let i = 0; i < 5; i++) {
    w.clock += 2 * 60 * 1000;
    await w.controller.tick();
    const snap = await w.controller.snapshot();
    assert.equal(snap.status, Status.ON);
    assert.equal(snap.location, 'Netherlands');
  }
  // It fails for a moment: the browser finds its way back to it.
  w.broken.add(NL.host);
  await w.controller.tick();
  w.broken.delete(NL.host);
  w.clock += 2 * 60 * 1000;
  await w.controller.tick();
  assert.equal((await w.controller.snapshot()).location, 'Netherlands');
});

test('a chosen location that failed and that the backend cannot send says so, and is not checked at every answer', async () => {
  const w = world();
  w.answer = () => ordered([DE, FI1]);
  await w.controller.connect();
  await w.controller.setLocation('Finland');
  w.answer = () => ordered([DE], { pick: 'later' });
  w.broken.add(FI1.host);
  await w.controller.tick();
  let snap = await w.controller.snapshot();
  assert.equal(snap.location, 'Germany');
  assert.equal(snap.chosenLocation, 'Finland');
  assert.equal(snap.pickWaits, true);
  assert.deepEqual(ids(w.applied), [13, 14]);
  w.checks = [];
  await w.controller.refreshQuota();
  assert.deepEqual(w.checks, []);
  // An answer brings it: checked once, and in front again.
  w.broken.delete(FI1.host);
  w.answer = () => ordered([DE, FI1]);
  snap = await w.controller.refreshQuota();
  assert.deepEqual(w.checks, [FI1.host]);
  assert.equal(snap.location, 'Finland');
  assert.equal(snap.pickWaits, false);
});

test('a chosen location is kept through a used-up allowance, and that is no failure', async () => {
  const w = world();
  w.answer = () => ordered([DE, FI1]);
  await w.controller.connect();
  await w.controller.setLocation('Finland');
  const spent = { ...QUOTA, remaining_bytes: 0, blocked: true, resets_at: new Date(w.clock + 60 * 60 * 1000).toISOString() };
  w.answer = () => ({ proxies: [], quota: spent, refresh_after_s: 3600, pick: 'later' });
  let snap = await w.controller.refreshQuota();
  assert.equal(snap.status, Status.NO_DATA);
  assert.equal(snap.pickWaits, false);
  assert.equal(w.data.pickWaits, false);
  // After the reset its server is slow: its proxy is the one from before.
  w.answer = () => ordered([DE], { pick: 'later' });
  w.clock += 61 * 60 * 1000;
  await w.controller.tick();
  snap = await w.controller.snapshot();
  assert.equal(snap.status, Status.ON);
  assert.equal(snap.location, 'Finland');

  // One that waited when the data ran out: there is nothing to try again.
  const v = withName(world());
  await v.controller.connect();
  v.ready = false;
  assert.equal((await v.controller.setLocation('Netherlands')).pickWaits, true);
  v.env.api.browserConfigs = async () => ({ proxies: [], quota: spent, refresh_after_s: 3600 });
  snap = await v.controller.refreshQuota();
  assert.equal(snap.status, Status.NO_DATA);
  assert.equal(snap.pickWaits, false);
  assert.equal(snap.chosenLocation, 'Netherlands');
});

test('a place chosen with the data used up connects again once the answer has data', async () => {
  const w = world();
  w.answer = () => ({ proxies: [], quota: { ...QUOTA, remaining_bytes: 0, blocked: true }, refresh_after_s: 3600, locations: [{ server_id: 31, label: 'Netherlands' }] });
  assert.equal((await w.controller.connect()).status, Status.NO_DATA);
  w.answer = () => ordered([DE, NL]);
  const snap = await w.controller.setLocation('Netherlands');
  assert.equal(snap.status, Status.CONNECTING);
  await w.controller.busy;
  assert.equal((await w.controller.snapshot()).location, 'Netherlands');
});

test('a popup opened while a chosen name is asked for reads that, and no failure', async () => {
  for (const fails of [false, true]) {
    const w = withName(world());
    await w.controller.connect();
    const answer = w.env.api.browserConfigs;
    let release;
    const held = new Promise((resolve) => { release = resolve; });
    w.env.api.browserConfigs = async (id, picked) => {
      await held;
      return answer(id, picked);
    };
    const calls = w.picks.length;
    const choosing = w.controller.setLocation('Netherlands');
    await until(() => w.data.pickAsking > 0);
    let snap = await w.controller.snapshot();
    assert.equal(w.picks.length, calls);
    assert.equal(snap.chosenLocation, 'Netherlands');
    assert.equal(snap.status, Status.ON);
    assert.equal(snap.pickAsking, true);
    assert.equal(snap.pickWaits, false);
    // The browser stopped the background during the call: it is over.
    w.clock += 3 * 60 * 1000;
    snap = await w.controller.snapshot();
    assert.equal(snap.pickAsking, false);
    assert.equal(snap.pickWaits, true);
    w.clock -= 3 * 60 * 1000;
    w.unreachable = fails;
    release();
    snap = await choosing;
    assert.equal(snap.pickAsking, false);
    assert.equal(snap.pickWaits, fails);
    assert.equal((await w.controller.snapshot()).pickWaits, fails);
  }
});

test('a choice moves to the other server of its place when its own is gone', async () => {
  for (const more of [{}, { pick: 'no' }]) {
    const w = world();
    w.answer = () => ordered([DE, FI1]);
    await w.controller.connect();
    await w.controller.setLocation('Finland');
    w.answer = () => ordered([DE, FI2], more);
    let snap = await w.controller.refreshQuota();
    assert.equal(snap.chosenLocation, 'Finland');
    assert.equal(snap.pickWaits, false);
    assert.equal(w.data.pickedServerId, 17);
    // The word is from a backend that knows of places: the browser follows
    // at once. With any other it does as before.
    assert.equal(snap.location, more.pick ? 'Finland' : 'Germany');
    snap = await w.controller.connect();
    assert.equal(snap.location, 'Finland');
    assert.deepEqual(w.picks, [0, 14, 14, 17]);
  }
});

test('"no" next to the chosen proxy itself is none', async () => {
  const w = world();
  w.answer = () => ordered([DE, FI1], { pick: 'no' });
  await w.controller.connect();
  const snap = await w.controller.setLocation('Finland');
  assert.equal(snap.chosenLocation, 'Finland');
  assert.equal(snap.location, 'Finland');
  assert.equal(w.data.pickedServerId, 14);
});

test('a lost registration is made again, and the call after it names the choice too', async () => {
  const w = world();
  w.answer = () => ordered([DE, FI1]);
  await w.controller.connect();
  await w.controller.setLocation('Finland');
  w.calls = [];
  w.picks = [];
  w.answer = () => {
    w.answer = () => ordered([DE, FI1]);
    return new ApiError(404, 'unknown_device');
  };
  await w.controller.refreshQuota();
  assert.deepEqual(w.calls, ['configs', 'register', 'configs']);
  assert.deepEqual(w.picks, [14, 14]);
});

test('a choice follows the name the backend gives its place', async () => {
  const w = world();
  w.answer = () => ordered([DE, FI1]);
  await w.controller.connect();
  await w.controller.setLocation('Finland');
  w.answer = () => ordered([DE, { ...FI1, label: 'Fortiva FI Helsinki' }]);
  const snap = await w.controller.refreshQuota();
  assert.equal(snap.chosenLocation, 'Fortiva FI Helsinki');
  assert.equal(snap.location, 'Fortiva FI Helsinki');
  assert.equal(w.data.pickedServerId, 14);
});

test('of two servers in a place, the choice is the one in use, then one that is not spare', async () => {
  const w = world();
  w.answer = () => ordered([DE, spare(FI2), FI1]);
  await w.controller.refreshQuota();
  await w.controller.setLocation('Finland');
  assert.equal(w.data.pickedServerId, 14);
  // The other one carries the browser.
  await w.controller.setLocation('');
  w.broken.add(DE.host).add(FI1.host);
  assert.equal((await w.controller.connect()).location, 'Finland');
  assert.equal(w.applied[0].server_id, 17);
  await w.controller.setLocation('Finland');
  assert.equal(w.data.pickedServerId, 17);
});

test('the chosen server goes before the others of its place, and a spare one there waits its turn', async () => {
  assert.deepEqual(ids(arrange([DE, FI2, FI1], { ordered: true, chosen: 'Finland', server: 14 })), [14, 17, 13]);
  const pick = { label: 'Finland', serverId: 14 };
  assert.deepEqual(locationsOf([DE, spare(FI2)], pick), ['Germany']);
  assert.deepEqual(locationsOf([DE, spare(FI2)], { label: 'Finland', serverId: 0 }), ['Germany', 'Finland']);

  const w = world();
  w.answer = () => ordered([DE, spare(FI2), FI1]);
  await w.controller.connect();
  w.checks = [];
  const snap = await w.controller.setLocation('Finland');
  assert.deepEqual(w.checks, [FI1.host, DE.host]);
  assert.deepEqual(ids(w.applied), [14, 13, 17]);
  assert.equal(snap.location, 'Finland');
  // One there that is not spare comes second, whatever the order.
  w.answer = () => ordered([DE, FI2, FI1]);
  w.checks = [];
  await w.controller.connect();
  assert.deepEqual(w.checks, [FI1.host, FI2.host, DE.host]);

  // The same when its proxy is fetched while the browser is on: the spare
  // one of the place does not go in front of what works.
  const v = withName(world());
  await v.controller.connect();
  v.env.api.browserConfigs = async () => ordered([DE, { ...SE, label: 'Netherlands', spare: true }, NL]);
  v.broken.add(NL.host);
  v.checks = [];
  await v.controller.setLocation('Netherlands');
  assert.deepEqual(v.checks, [NL.host]);
  assert.equal(v.applied[0].server_id, 13);
});

test('a place the browser is on already is not checked again when an answer names it', async () => {
  const w = world();
  w.answer = () => ordered([DE, FI1]);
  await w.controller.connect();
  await w.env.store.set({ chosenLocation: 'Germany', pickedServerId: 99, pickWaits: true });
  w.checks = [];
  const snap = await w.controller.refreshQuota();
  assert.deepEqual(w.checks, []);
  assert.equal(snap.location, 'Germany');
  assert.equal(snap.pickWaits, false);
});

test('asking again for a place the last answer no longer names still names its server', async () => {
  const w = withName(world(), { word: 'later' });
  await w.controller.connect();
  w.ready = false;
  await w.controller.setLocation('Netherlands');
  w.env.api.browserConfigs = async (id, picked) => {
    w.picks.push(picked);
    return picked === 31 && w.ready ? ordered([DE, NL]) : ordered([DE]);
  };
  await w.controller.refreshQuota();
  assert.deepEqual(w.data.otherPlaces, []);
  w.ready = true;
  const snap = await w.controller.setLocation('Netherlands');
  assert.deepEqual(w.picks, [0, 31, 31, 31]);
  assert.equal(snap.location, 'Netherlands');
});

test('a location the backend refuses is forgotten', async () => {
  const w = withName(world(), { word: 'no' });
  await w.controller.connect();
  w.ready = false;
  const snap = await w.controller.setLocation('Netherlands');
  assert.equal(snap.chosenLocation, '');
  assert.equal(snap.pickWaits, false);
  assert.equal(snap.status, Status.ON);
  assert.equal(snap.location, 'Germany');
  await w.controller.refreshQuota();
  assert.deepEqual(w.picks, [0, 31, 0]);
});

test('a name chosen while off is asked for, with nothing turned on', async () => {
  const w = withName(world());
  await w.controller.refreshQuota();
  let snap = await w.controller.setLocation('Netherlands');
  assert.equal(snap.status, Status.OFF);
  assert.equal(snap.pickWaits, false);
  assert.equal(w.fulls, 0);
  assert.deepEqual(w.checks, []);
  snap = await w.controller.connect();
  assert.equal(snap.location, 'Netherlands');
});

test('a name chosen while off with the backend filtered comes through the proxies that work', async () => {
  const w = withName(world());
  await w.controller.connect();
  await w.controller.disconnect();
  const plain = w.env.api.browserConfigs;
  // Only a call through a proxy gets there.
  w.env.api.browserConfigs = async (id, picked) => {
    w.unreachable = w.route.mode !== 'full';
    return plain(id, picked);
  };
  let snap = await w.controller.setLocation('Netherlands');
  assert.equal(snap.status, Status.OFF);
  assert.equal(snap.pickWaits, true);
  w.via = [];
  snap = await w.controller.connect();
  assert.equal(snap.status, Status.ON);
  assert.equal(snap.location, 'Netherlands');
  assert.deepEqual(w.via, ['off', 'full']);
});

test('another extension holding the proxy setting is found before a fetched proxy is checked', async () => {
  const w = withName(world());
  await w.controller.connect();
  w.other = true;
  w.checks = [];
  const snap = await w.controller.setLocation('Netherlands');
  assert.equal(snap.status, Status.OTHER);
  assert.deepEqual(w.checks, []);
  assert.equal(w.applied, null);
});

test('a stop while a fetched proxy is checked turns everything off', async () => {
  const w = withName(world());
  await w.controller.connect();
  const fulls = w.fulls;
  let checks = 0;
  w.env.health = (signal) => new Promise((resolve) => {
    checks++;
    signal.addEventListener('abort', () => resolve(false), { once: true });
  });
  const choosing = w.controller.setLocation('Netherlands');
  await until(() => checks === 1);
  const [, off] = await Promise.all([choosing, w.controller.disconnect()]);
  assert.equal(off.status, Status.OFF);
  assert.equal(w.route.mode, 'off');
  // The refresh put the new proxy behind the ones in use, and no more.
  assert.equal(w.fulls, fulls + 1);
});

test('the allowance found used up while a name is fetched turns the proxies off', async () => {
  const w = world();
  w.answer = () => ordered([DE], { locations: [{ server_id: 31, label: 'Netherlands' }] });
  await w.controller.connect();
  w.answer = () => ({ proxies: [], quota: { ...QUOTA, remaining_bytes: 0, blocked: true }, refresh_after_s: 3600, pick: 'later' });
  const snap = await w.controller.setLocation('Netherlands');
  assert.equal(snap.status, Status.NO_DATA);
  assert.equal(w.applied, null);
});

// --- session events ----------------------------------------------------------

const MIN = 60 * 1000;
const iso = (t) => new Date(t).toISOString();
// The session events the backend took, in order.
const sentEvents = (w) => w.batches.flatMap((b) => b.events);
// What a test reads of each event.
const brief = (e) => [e.type, e.client_ts, e.duration_seconds, e.diag];

test('session events stay off while the backend does not turn them on', async () => {
  const w = world();
  await w.controller.connect();
  for (let i = 0; i < 4; i++) {
    w.clock += 2 * MIN;
    await w.controller.tick();
  }
  await w.controller.disconnect();
  await w.controller.send();
  assert.equal(w.calls.includes('events'), false);
  assert.equal(w.data.sessionEvents, false);
  assert.equal('session' in w.data, false);
  assert.equal('eventQueue' in w.data, false);
});

test('a session sends its start, a beat once five minutes have passed, and its end with its length', async () => {
  const w = world({ sessionEvents: true });
  const t0 = w.clock;
  await w.controller.connect();
  // The checks come every two minutes, and a beat with the first one at
  // least five minutes after the start.
  for (let i = 0; i < 3; i++) {
    w.clock += 2 * MIN;
    await w.controller.tick();
  }
  w.clock += MIN;
  await w.controller.disconnect();
  await w.controller.send();
  const events = sentEvents(w);
  // The person turned it off: no reason, as the app sends none.
  assert.deepEqual(events.map(brief), [
    ['connected', iso(t0), undefined, undefined],
    ['heartbeat', iso(t0 + 6 * MIN), 360, undefined],
    ['disconnected', iso(t0 + 7 * MIN), 420, undefined],
  ]);
  for (const e of events) {
    assert.equal(e.platform, 'browser');
    assert.equal(e.app_version, '2.3.0');
    for (const key of ['server_host', 'door', 'network_type', 'carrier', 'os_version', 'bytes_up', 'bytes_down']) {
      assert.equal(key in e, false, key);
    }
  }
  assert.equal(w.batches[0].id, w.data.deviceId);
  assert.equal(w.data.session, null);
  assert.deepEqual(w.data.eventQueue, []);
});

test('a session that stops says why it ended', async () => {
  // The proxies stopped carrying, and none passed its own check.
  const stopped = world({ sessionEvents: true });
  await stopped.controller.connect();
  stopped.clock += 2 * MIN;
  stopped.healthy = false;
  await stopped.controller.tick();
  await stopped.controller.send();
  assert.equal(stopped.data.status, Status.FAILED);
  assert.deepEqual(sentEvents(stopped).map(brief).slice(1), [['disconnected', iso(stopped.clock), 120, { reason: 'stopped' }]]);

  // The allowance ran out, found when the popup opened.
  const used = world({ sessionEvents: true });
  await used.controller.connect();
  used.clock += 3 * MIN;
  const resets = iso(used.clock + 60 * MIN);
  used.answer = () => ({ proxies: [], quota: { ...QUOTA, remaining_bytes: 0, blocked: true, resets_at: resets }, refresh_after_s: 3600, session_events: true });
  await used.controller.refreshQuota();
  await used.controller.send();
  assert.equal(used.data.status, Status.NO_DATA);
  assert.deepEqual(sentEvents(used).map(brief).slice(1), [['disconnected', iso(used.clock), 180, { reason: 'out_of_data' }]]);

  // Another extension took the proxy setting.
  const other = world({ sessionEvents: true });
  await other.controller.connect();
  other.clock += 2 * MIN;
  other.other = true;
  await other.controller.verify();
  await other.controller.send();
  assert.deepEqual(sentEvents(other).map(brief).slice(1), [['disconnected', iso(other.clock), 120, { reason: 'other_controls' }]]);
});

test('a recovery onto another proxy is part of the session', async () => {
  const w = world({ proxies: [A, B], sessionEvents: true });
  w.data.deviceId = EVEN_ID;
  await w.controller.connect();
  assert.equal(w.applied[0].host, A.host);
  w.broken.add(A.host);
  w.clock += 2 * MIN;
  await w.controller.tick();
  assert.equal(w.data.status, Status.ON);
  assert.equal(w.applied[0].host, B.host);
  w.clock += 4 * MIN;
  await w.controller.tick();
  await w.controller.send();
  assert.deepEqual(sentEvents(w).map((e) => [e.type, e.duration_seconds]), [['connected', undefined], ['heartbeat', 360]]);
});

test('a session not seen for ten minutes ended when it was last seen, and the browser on after it is in a new one', async () => {
  const w = world({ sessionEvents: true });
  const t0 = w.clock;
  await w.controller.connect();
  w.clock += 2 * MIN;
  await w.controller.tick();
  // The computer slept for an hour.
  w.clock += 60 * MIN;
  await w.controller.tick();
  await w.controller.send();
  assert.equal(w.data.status, Status.ON);
  assert.deepEqual(sentEvents(w).map(brief), [
    ['connected', iso(t0), undefined, undefined],
    ['disconnected', iso(t0 + 2 * MIN), 120, { reason: 'asleep' }],
    ['connected', iso(t0 + 62 * MIN), undefined, undefined],
  ]);
});

test('a session open when the browser closed ended when it was last seen', async () => {
  const w = world({ sessionEvents: true });
  const t0 = w.clock;
  await w.controller.connect();
  w.clock += 2 * MIN;
  await w.controller.tick();
  // The browser closes and starts again three minutes later, with a new
  // background. Its proxy setting stays, so it is on again at once.
  w.clock += 3 * MIN;
  const again = new Controller(w.env);
  await again.started();
  await again.tick();
  await again.send();
  assert.deepEqual(sentEvents(w).map(brief), [
    ['connected', iso(t0), undefined, undefined],
    ['disconnected', iso(t0 + 2 * MIN), 120, { reason: 'closed' }],
    ['connected', iso(t0 + 5 * MIN), undefined, undefined],
  ]);
});

test('a connect made while on that fails ends the session with why', async () => {
  const cases = [
    // No proxy passed its check.
    ['unreachable', (w) => { w.healthy = false; }],
    // No answer from the backend, and the saved proxies failed their check.
    ['network', (w) => { w.answer = () => new ApiError(0, 'network'); w.healthy = false; }],
    // The backend refused the call.
    ['server', (w) => { w.answer = () => new ApiError(403); }],
    // No server takes browsers now.
    ['no_servers', (w) => { w.answer = () => ({ proxies: [], quota: QUOTA, refresh_after_s: 3600, session_events: true }); }],
  ];
  for (const [reason, fail] of cases) {
    const w = world({ proxies: [A, B], sessionEvents: true });
    w.data.deviceId = EVEN_ID;
    await w.controller.connect();
    assert.equal(w.applied[0].label, 'One');
    w.clock += 2 * MIN;
    fail(w);
    // The person picks the other location.
    await w.controller.setLocation('Two');
    await w.controller.send();
    assert.equal(w.data.status, Status.FAILED, reason);
    assert.deepEqual(sentEvents(w).map(brief), [
      ['connected', iso(w.clock - 2 * MIN), undefined, undefined],
      ['disconnected', iso(w.clock), 120, { reason }],
    ]);
  }
});

// Every reason a session can end with (diag.reason), as browser/README.md
// lists them in its section "Session events".
const END_REASONS = ['asleep', 'closed', 'network', 'no_servers', 'other_controls', 'out_of_data', 'server', 'stopped', 'unreachable'];

test('the README lists every reason a session can end with, and the code sends no other', () => {
  const code = readFileSync(new URL('../src/core.js', import.meta.url), 'utf8');
  const literals = (text) => [...text.matchAll(/'([a-z_]+)'/g)].map((m) => m[1]);
  // endReason passes on the error code stored with the status, and names
  // out_of_data itself. started and sessions name closed and asleep.
  const stored = [...code.matchAll(/\berror: ([^,}]+)/g)].flatMap((m) => literals(m[1]));
  const named = [...code.matchAll(/this\.ended\([^;]*?\)/g)].flatMap((m) => literals(m[0]));
  const own = literals(/function endReason\(s\) \{([\s\S]*?)\n\}/.exec(code)[1]);
  const sent = [...new Set([...stored, ...named, ...own])].sort();
  assert.deepEqual(sent, END_REASONS, 'a new reason goes in README.md, section "Session events", and in END_REASONS');
  // With no error code stored, endReason would pass on the status. A
  // failed or other_controls status is never stored without one.
  const failures = [...code.matchAll(/set\(\{([^}]*Status\.(?:FAILED|OTHER)[^}]*)\}\)/g)];
  assert.ok(failures.length >= 5, String(failures.length));
  for (const m of failures) assert.match(m[1], /\berror: /, m[0]);

  const readme = readFileSync(new URL('../README.md', import.meta.url), 'utf8');
  const section = readme.split(/^## /m).find((s) => s.startsWith('Session events\n'));
  const listed = [...section.matchAll(/^ {2}- `([a-z_]+)`:/gm)].map((m) => m[1]).sort();
  assert.deepEqual(listed, END_REASONS);
});

test('where the browser asks, session events go only with the person\'s leave for technical data', async () => {
  for (const leave of [false, null]) {
    const w = world({ sessionEvents: true });
    w.env.info = { ...w.env.info, shareTechnical: async () => leave };
    await w.controller.connect();
    w.clock += 6 * MIN;
    await w.controller.tick();
    await w.controller.disconnect();
    await w.controller.send();
    assert.equal(w.calls.includes('events'), false, String(leave));
    assert.equal('session' in w.data, false);
  }

  // A leave taken back drops what waits.
  let leave = true;
  const w = world({ sessionEvents: true });
  w.env.info = { ...w.env.info, shareTechnical: async () => leave };
  w.eventsAnswer = new ApiError(0, 'network');
  await w.controller.connect();
  await w.controller.send();
  assert.equal(w.data.eventQueue.length, 1);
  leave = false;
  w.eventsAnswer = null;
  w.clock += 2 * MIN;
  await w.controller.tick();
  await w.controller.send();
  assert.deepEqual(w.batches, []);
  assert.deepEqual(w.data.eventQueue, []);
  assert.equal(w.data.session, null);
});

test('events the backend did not take wait for the next try, whatever it answered but a 422', async () => {
  const w = world({ sessionEvents: true });
  w.eventsAnswer = new ApiError(0, 'network');
  await w.controller.connect();
  await w.controller.send();
  assert.equal(w.data.eventQueue.length, 1);
  // A 403 from something in front of the backend, a 404 before the
  // browser registers again, and the rest, as in the app.
  for (const status of [400, 401, 403, 404, 408, 409, 413, 429, 500, 503]) {
    w.eventsAnswer = new ApiError(status);
    w.clock += MIN / 6;
    await w.controller.tick();
    await w.controller.send();
    assert.equal(w.data.eventQueue.length, 1, String(status));
  }
  // The next check sends them.
  w.eventsAnswer = null;
  w.clock += MIN / 6;
  await w.controller.tick();
  await w.controller.send();
  assert.deepEqual(sentEvents(w).map((e) => e.type), ['connected']);
  assert.deepEqual(w.data.eventQueue, []);
  // An event the backend refuses as it is would stay at the head for good.
  w.eventsAnswer = new ApiError(422);
  w.clock += 5 * MIN;
  await w.controller.tick();
  await w.controller.send();
  assert.deepEqual(w.data.eventQueue, []);
  assert.equal(sentEvents(w).length, 1);
});

test('a 422 drops only the event the backend refuses, and the events behind it are sent', async () => {
  for (const [name, at] of [['the oldest', 0], ['one in the first call', 10], ['the last of the first call', 49], ['one in a later call', 75], ['the newest', 119]]) {
    const w = world({ sessionEvents: true });
    w.eventsAnswer = new ApiError(503);
    // 60 sessions of a minute: 120 events.
    for (let i = 0; i < 60; i++) {
      w.clock += MIN;
      await w.controller.connect();
      w.clock += MIN;
      await w.controller.disconnect();
    }
    await w.controller.send();
    const queued = w.data.eventQueue;
    assert.equal(queued.length, 120);
    const bad = JSON.stringify(queued[at]);
    w.eventsAnswer = (batch) => (batch.some((e) => JSON.stringify(e) === bad) ? new ApiError(422) : null);
    const want = queued.filter((e, i) => i !== at);
    // A sending makes at most 8 calls, and the events it did not get to
    // wait for the next one, in their order.
    for (let sends = 1; w.data.eventQueue.length; sends++) {
      assert.ok(sends <= 10, `${name}: still ${w.data.eventQueue.length} waiting`);
      const before = w.calls.filter((c) => c === 'events').length;
      await w.controller.send();
      assert.ok(w.calls.filter((c) => c === 'events').length - before <= 8, name);
    }
    assert.deepEqual(sentEvents(w), want, name);
  }

  // The refused call, then seven events one at a time.
  const w = world({ sessionEvents: true });
  w.eventsAnswer = new ApiError(503);
  for (let i = 0; i < 30; i++) {
    w.clock += MIN;
    await w.controller.connect();
    w.clock += MIN;
    await w.controller.disconnect();
  }
  await w.controller.send();
  const bad = JSON.stringify(w.data.eventQueue[10]);
  w.eventsAnswer = (batch) => (batch.some((e) => JSON.stringify(e) === bad) ? new ApiError(422) : null);
  const calls = w.calls.length;
  await w.controller.send();
  assert.equal(w.calls.length - calls, 8);
  assert.deepEqual(w.batches.map((b) => b.events.length), [1, 1, 1, 1, 1, 1, 1]);
  assert.equal(w.data.eventQueue.length, 60 - 7);
});

test('the backend turning the events off drops the session and what waits', async () => {
  const w = world({ sessionEvents: true });
  w.eventsAnswer = new ApiError(0, 'network');
  await w.controller.connect();
  await w.controller.send();
  assert.equal(w.data.eventQueue.length, 1);
  w.answer = () => ({ proxies: [PROXY], quota: QUOTA, refresh_after_s: 3600 });
  await w.controller.refreshQuota();
  assert.equal(w.data.sessionEvents, false);
  assert.equal(w.data.session, null);
  assert.deepEqual(w.data.eventQueue, []);
  w.eventsAnswer = null;
  w.clock += 6 * MIN;
  await w.controller.tick();
  await w.controller.disconnect();
  await w.controller.send();
  assert.deepEqual(w.batches, []);
});

test('at most 200 events wait, the oldest dropped first, and a call carries at most 50', async () => {
  const w = world({ sessionEvents: true });
  const t0 = w.clock;
  w.eventsAnswer = new ApiError(503);
  // 130 sessions of a minute: 260 events.
  for (let i = 0; i < 130; i++) {
    w.clock += MIN;
    await w.controller.connect();
    w.clock += MIN;
    await w.controller.disconnect();
  }
  await w.controller.send();
  assert.equal(w.data.eventQueue.length, 200);
  w.eventsAnswer = null;
  await w.controller.send();
  assert.deepEqual(w.batches.map((b) => b.events.length), [50, 50, 50, 50]);
  // The first 30 sessions are gone; the 31st started at minute 61.
  assert.deepEqual(brief(sentEvents(w)[0]), ['connected', iso(t0 + 61 * MIN), undefined, undefined]);
  assert.deepEqual(w.data.eventQueue, []);
});

test('a recovery the browser stopped in the middle is still part of the session', async () => {
  const w = world({ sessionEvents: true });
  await w.controller.connect();
  // The background was stopped while it checked the proxies again, and
  // starts again for the next check, a minute later.
  w.clock += MIN;
  await w.env.store.set({ status: Status.CONNECTING, lastTryAt: w.clock });
  const again = new Controller(w.env);
  w.clock += MIN;
  await again.tick();
  // The check after that starts the connect again, which lands.
  w.clock += 2 * MIN;
  await again.tick();
  await again.send();
  await w.controller.send();
  assert.equal(w.data.status, Status.ON);
  assert.deepEqual(sentEvents(w).map((e) => e.type), ['connected']);
});

// --- Premium and the website that sells it ------------------------------------

// The backend's answer to GET devices/{id}/billing, with a made-up key.
const BILLING = {
  enabled: true,
  premium: { active: true, until: '2027-01-21T12:00:00Z', plan: 'premium_monthly', source: 'voucher', auto_renewing: null, code: 'AAAA-BBBB-CCCC-DDDD' },
  plans: [{ code: 'premium_monthly', days: 30 }],
  rails: { google_play: true, crypto: false, telegram: false, codes: true, play_restore: true },
  networks: [],
  move_limit: 3,
  move_window_days: 30,
};
const asked = (w) => w.calls.filter((c) => c === 'billing').length;

test('the Premium answer keeps whether keys are sold and the day Premium ends, and never the key', async () => {
  const w = world();
  w.billingAnswer = BILLING;
  await w.controller.refreshQuota();
  const snap = await w.controller.billing();
  assert.deepEqual(snap.billing, { enabled: true, codes: true, premium: { active: true, until: '2027-01-21T12:00:00Z' } });
  assert.deepEqual(w.data.billing, snap.billing);
  assert.doesNotMatch(JSON.stringify(w.data), /AAAA-BBBB/);
  // Google Play is not a way this browser can pay.
  assert.deepEqual(billingOf({ enabled: true, rails: { google_play: true } }), { enabled: true, codes: false, premium: { active: false, until: '' } });
  assert.deepEqual(billingOf({ enabled: 'yes', rails: { codes: 1 }, premium: { active: true, until: 'soon' } }), { enabled: false, codes: false, premium: { active: true, until: '' } });
  assert.equal(billingOf(null), null);
  assert.equal(billingOf('enabled'), null);
});

test('Premium is asked about at most once a minute, and two popups at once make one call', async () => {
  const w = world();
  w.billingAnswer = BILLING;
  await w.controller.refreshQuota();
  await w.controller.billing();
  await w.controller.billing();
  w.clock += 59 * 1000;
  assert.equal((await w.controller.billing()).billing.codes, true);
  assert.equal(asked(w), 1);
  w.clock += 2 * 1000;
  w.billingAnswer = { ...BILLING, rails: { codes: false } };
  assert.equal((await w.controller.billing()).billing.codes, false);
  assert.equal(asked(w), 2);
  w.clock += 61 * 1000;
  await Promise.all([w.controller.billing(), w.controller.billing()]);
  assert.equal(asked(w), 3);
});

test('a Premium call that fails leaves no answer, and the next one waits its minute too', async () => {
  const w = world();
  w.billingAnswer = BILLING;
  await w.controller.refreshQuota();
  assert.ok((await w.controller.billing()).billing);
  for (const error of [new ApiError(0, 'network'), new ApiError(404, ''), new ApiError(429, 'rate_limited'), new ApiError(503, '')]) {
    w.clock += 61 * 1000;
    w.billingAnswer = BILLING;
    assert.ok((await w.controller.billing()).billing);
    w.clock += 61 * 1000;
    w.billingAnswer = error;
    assert.equal((await w.controller.billing()).billing, null, String(error.status));
  }
  w.clock += 30 * 1000;
  w.billingAnswer = BILLING;
  assert.equal((await w.controller.billing()).billing, null);
  w.clock += 31 * 1000;
  assert.ok((await w.controller.billing()).billing);
});

test('a browser with no device id yet asks nothing about Premium and makes no id', async () => {
  const w = world();
  w.billingAnswer = BILLING;
  assert.equal((await w.controller.billing()).billing, null);
  assert.deepEqual(w.calls, []);
  assert.equal(w.data.deviceId, undefined);
});

test('a Premium call does not hold up a connect, nor a connect it', async () => {
  const w = world();
  await w.controller.refreshQuota();
  const late = (what) => new Promise((_, no) => setTimeout(() => no(new Error(what)), 2000));
  let answer;
  w.billingAnswer = () => new Promise((r) => (answer = r));
  const asking = w.controller.billing();
  const snap = await Promise.race([w.controller.connect(), late('the connect waited for the Premium call')]);
  assert.equal(snap.status, Status.ON);
  answer(BILLING);
  assert.equal((await asking).billing.codes, true);
  // A connect whose check hangs does not hold up the Premium call.
  await w.controller.disconnect();
  let pass;
  w.env.health = () => new Promise((r) => (pass = r));
  const connecting = w.controller.connect();
  w.clock += 61 * 1000;
  w.billingAnswer = { ...BILLING, enabled: false };
  assert.equal((await Promise.race([w.controller.billing(), late('the Premium call waited for the connect')])).billing.enabled, false);
  while (!pass) await new Promise((r) => setTimeout(r, 1));
  pass(true);
  assert.equal((await connecting).status, Status.ON);
  // Neither a connect nor a check asks about Premium.
  assert.equal(asked(w), 2);
});

test('a key applied shows the day Premium ends at once, with no other call', async () => {
  const w = world();
  w.billingAnswer = { ...BILLING, premium: { active: false, until: null } };
  await w.controller.refreshQuota();
  await w.controller.billing();
  w.env.api.redeem = async () => ({
    kind: 'premium',
    moved: false,
    premium: { active: true, until: '2027-02-01T12:00:00Z', code: 'AAAA-BBBB-CCCC-DDDD' },
    quota: { ...QUOTA, unlimited: true },
  });
  assert.equal((await w.controller.redeem('AAAA-BBBB-CCCC-DDDD')).ok, true);
  assert.deepEqual(w.data.billing, { enabled: true, codes: true, premium: { active: true, until: '2027-02-01T12:00:00Z' } });
  assert.doesNotMatch(JSON.stringify(w.data.billing), /AAAA/);
  assert.equal(asked(w), 1);
});
