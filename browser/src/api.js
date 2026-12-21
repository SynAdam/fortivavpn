// Calls to the Fortiva backend, the ones the app makes, as the browser
// extension makes them. Of the app's events it sends only the session's
// start, beats and end, and only while the backend's answer turns them on
// (core.js, session_events).

export const API_BASE = 'https://api.fortivavpn.com';

// The app gives one call 10 seconds (ApiConfig.timeout).
const TIMEOUT_MS = 10000;

// ApiError is an answer from the backend that was not a success, or a call
// that got no answer (status 0). reason is the backend's detail.reason when
// it sent one, as the payment calls do ({"detail": {"reason": "expired"}}).
export class ApiError extends Error {
  constructor(status, reason, message) {
    super(message || `backend answered ${status}${reason ? ` (${reason})` : ''}`);
    this.status = status;
    this.reason = reason || '';
  }
}

export class Api {
  // fetchImpl and base are for tests.
  constructor({ version, fetchImpl = globalThis.fetch.bind(globalThis), base = API_BASE, timeoutMs = TIMEOUT_MS }) {
    this.version = version;
    this.fetch = fetchImpl;
    this.base = base;
    this.timeoutMs = timeoutMs;
  }

  async post(path, body) {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), this.timeoutMs);
    let res;
    try {
      res = await this.fetch(this.base + path, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Accept: 'application/json',
          // The headers every app call carries (ApiClient in the app).
          'X-App-Version': this.version,
          'X-App-Platform': 'browser',
        },
        body: JSON.stringify(body),
        cache: 'no-store',
        credentials: 'omit',
        signal: ctrl.signal,
      });
    } catch (e) {
      throw new ApiError(0, 'network', String(e && e.message || e));
    } finally {
      clearTimeout(timer);
    }
    let data = null;
    try {
      data = await res.json();
    } catch {
      data = null;
    }
    if (!res.ok) {
      const detail = data && data.detail;
      const reason = detail && typeof detail === 'object' && typeof detail.reason === 'string' ? detail.reason : '';
      throw new ApiError(res.status, reason);
    }
    return data;
  }

  register(body) {
    return this.post('/api/v1/devices/register', { ...body, platform: 'browser', app_version: this.version });
  }

  // The proxies this browser may use, its credentials and its allowance.
  // offers says that this version reads spare, locations and pick
  // (core.js). pickedServerId is the server of the location the person
  // chose, left out while there is none.
  async browserConfigs(deviceId, pickedServerId = 0) {
    const data = await this.post('/api/v1/configs/browser', {
      device_id: deviceId,
      offers: true,
      ...(pickedServerId > 0 && { picked_server_id: pickedServerId }),
    });
    if (!data || !Array.isArray(data.proxies) || typeof data.quota !== 'object' || data.quota === null) {
      throw new ApiError(0, 'format', 'the backend sent an answer without proxies or quota');
    }
    return data;
  }

  redeem(deviceId, code) {
    return this.post(`/api/v1/devices/${encodeURIComponent(deviceId)}/billing/redeem`, { code });
  }

  // A batch of session events, as the app sends its own. via_tunnel is
  // always true, also for a batch that goes direct: the backend then files
  // no carrier and no country from the address the batch came from.
  // sent_at lets the backend correct each client_ts by this computer's
  // clock.
  events(deviceId, events, sentAt) {
    return this.post(`/api/v1/devices/${encodeURIComponent(deviceId)}/events`, {
      events,
      via_tunnel: true,
      sent_at: new Date(sentAt).toISOString(),
    });
  }
}
