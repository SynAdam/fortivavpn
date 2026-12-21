import assert from 'node:assert/strict';
import { test } from 'node:test';

import { Api } from '../src/api.js';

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

test('the call for proxies says what this version reads, and names the chosen server only when there is one', async () => {
  const { a, sent } = api();
  await a.browserConfigs('made-up-id');
  await a.browserConfigs('made-up-id', 0);
  await a.browserConfigs('made-up-id', 31);
  assert.deepEqual(sent.map((s) => s.path), Array(3).fill('/api/v1/configs/browser'));
  assert.deepEqual(sent.map((s) => s.body), [
    { device_id: 'made-up-id', offers: true },
    { device_id: 'made-up-id', offers: true },
    { device_id: 'made-up-id', offers: true, picked_server_id: 31 },
  ]);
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
