// Calls to the Fortiva backend, the ones the app makes, as the browser
// extension makes them. Of the app's events it sends only the session's
// start, beats and end, and only while the backend's answer turns them on
// (core.js, session_events).

export const API_BASE = 'https://api.fortivavpn.com';

// onThisComputer says whether value is an address on this computer, as the
// tests and development set in storage for the backend (apiBase,
// background.js) and the website (siteBase, popup.js). Nothing else is
// taken, so neither setting can send the extension's calls or the person
// to another host.
export function onThisComputer(value) {
  return typeof value === 'string' && /^http:\/\/(127\.0\.0\.1|localhost):\d{1,5}$/.test(value);
}

// The app gives one call 10 seconds (ApiConfig.timeout).
const TIMEOUT_MS = 10000;

// localTimeZone is this computer's time zone as the browser names it, such
// as "Asia/Tehran", or '' when it names none.
export function localTimeZone() {
  try {
    const zone = new Intl.DateTimeFormat().resolvedOptions().timeZone;
    return typeof zone === 'string' ? zone.trim() : '';
  } catch {
    return '';
  }
}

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

// giftBody names an event's gift. A gift of data is named by its event
// alone, as before Premium days.
function giftBody(eventId, premiumDays) {
  return { event_id: eventId, ...(premiumDays && { gift: 'premium_days' }) };
}

export class Api {
  // fetchImpl, base and timeZone are for tests.
  constructor({ version, fetchImpl = globalThis.fetch.bind(globalThis), base = API_BASE, timeoutMs = TIMEOUT_MS, timeZone = localTimeZone }) {
    this.version = version;
    this.fetch = fetchImpl;
    this.base = base;
    this.timeoutMs = timeoutMs;
    this.timeZone = timeZone;
  }

  post(path, body) {
    return this.call('POST', path, body);
  }

  get(path) {
    return this.call('GET', path);
  }

  // call sends one request and returns the answer's JSON. A GET has no body
  // and so no Content-Type.
  async call(method, path, body) {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), this.timeoutMs);
    let res;
    try {
      res = await this.fetch(this.base + path, {
        method,
        headers: {
          ...(body !== undefined && { 'Content-Type': 'application/json' }),
          Accept: 'application/json',
          // The headers every app call carries (ApiClient in the app).
          'X-App-Version': this.version,
          'X-App-Platform': 'browser',
        },
        ...(body !== undefined && { body: JSON.stringify(body) }),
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

  // register carries where the computer is, as the app's register carries
  // the phone's place: here the time zone alone, because a browser can read
  // no cell network or SIM. The backend places the browser by it before the
  // address the call came from, which is another VPN's while one is on.
  // It is location data, so Firefox sends it with or without the leave for
  // technical data (README.md, "What the extension sends").
  register(body) {
    const zone = this.timeZone();
    return this.post('/api/v1/devices/register', {
      ...body,
      platform: 'browser',
      app_version: this.version,
      ...(typeof zone === 'string' && zone !== '' && { place: { time_zone: zone } }),
    });
  }

  // The proxies this browser may use, its credentials and its allowance.
  // offers says that this version reads spare, locations and pick
  // (core.js), event_gifts that it shows an event's gift card (gift_event),
  // and event_gifts_premium that it also shows the one that gives Premium
  // days to a browser with Premium. pickedServerId is the server of the
  // location the person chose, left out while there is none. lang is the
  // popup's language, so the card's words come in it; left out when there
  // is none.
  async browserConfigs(deviceId, pickedServerId = 0, lang = '') {
    const data = await this.post('/api/v1/configs/browser', {
      device_id: deviceId,
      offers: true,
      event_gifts: true,
      event_gifts_premium: true,
      ...(pickedServerId > 0 && { picked_server_id: pickedServerId }),
      ...(typeof lang === 'string' && lang !== '' && { lang }),
    });
    if (!data || !Array.isArray(data.proxies) || typeof data.quota !== 'object' || data.quota === null) {
      throw new ApiError(0, 'format', 'the backend sent an answer without proxies or quota');
    }
    return data;
  }

  // Takes the gift of an event for this browser: extra data every day
  // until the event ends, or with premiumDays the Premium days its card
  // offered. The backend gives the gift the card showed or refuses. The
  // answer holds the allowance with the gift in it (quota), and for Premium
  // days when Premium ends with them (premium_until). A refusal says why in
  // its reason (giftOutcome in core.js).
  claimGift(deviceId, eventId, premiumDays = false) {
    return this.post(`/api/v1/devices/${encodeURIComponent(deviceId)}/event-gift/claim`, giftBody(eventId, premiumDays));
  }

  // That the event's card was in the popup, once an event, for the team's
  // count, and with premiumDays that it offered Premium days. Only with the
  // leave for technical data (core.js, giftShown).
  giftSeen(deviceId, eventId, premiumDays = false) {
    return this.post(`/api/v1/devices/${encodeURIComponent(deviceId)}/event-gift/seen`, giftBody(eventId, premiumDays));
  }

  redeem(deviceId, code) {
    return this.post(`/api/v1/devices/${encodeURIComponent(deviceId)}/billing/redeem`, { code });
  }

  // A creator's code: its terms before it is applied, as the app's code
  // box asks (CodesService in lib/features/codes). Writes nothing. The
  // backend answers 404 while it has creators' codes off.
  codePreview(deviceId, code) {
    return this.get(`/api/v1/devices/${encodeURIComponent(deviceId)}/codes/${encodeURIComponent(code)}/preview`);
  }

  // The creators' codes this browser uses, for the popup's "Your code".
  codes(deviceId) {
    return this.get(`/api/v1/devices/${encodeURIComponent(deviceId)}/codes`);
  }

  // Applies a creator's code the person saw the terms of and said yes to.
  codeRedeem(deviceId, code) {
    return this.post(`/api/v1/devices/${encodeURIComponent(deviceId)}/codes/redeem`, { code, source: 'typed' });
  }

  // Premium and the ways to get it, as the app's Premium screen asks
  // (BillingState). The popup reads whether sales are on, whether the
  // backend takes keys (rails.codes), and this browser's Premium.
  billing(deviceId) {
    return this.get(`/api/v1/devices/${encodeURIComponent(deviceId)}/billing`);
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
