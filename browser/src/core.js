// What the extension does, apart from any browser: get this browser's
// proxies from the backend, check each one, turn on the ones that carry
// traffic, and turn them off when they stop. background.js gives it the
// browser's storage, proxy settings and network; the tests give it fakes.
//
// Everything that must survive is in storage, because a browser stops the
// extension's background whenever it is idle and starts it again for the
// next event. That includes the rules in effect, the "route":
//
//   {mode: 'off'}                    every request goes direct
//   {mode: 'probe', proxies: [p]}    only the check goes through p
//   {mode: 'full', proxies: [...]}   the full rules (pac.js)
//
// Firefox answers each request from the route, so a background that
// starts again takes up the same rules.

import { ApiError } from './api.js';
import { validProxy } from './pac.js';

export const Status = Object.freeze({
  OFF: 'off',
  CONNECTING: 'connecting',
  ON: 'on',
  FAILED: 'failed',
  NO_DATA: 'out_of_data',
  OTHER: 'other_controls',
});

// How often the checks run (background.js sets an alarm with this period).
export const TICK_MINUTES = 2;
// Checks in a row that must fail before the proxies are turned off, while
// the backend is out of reach too. When the backend answers, one is enough.
const MISSES = 2;
// The least time between two tries after a failure.
const RETRY_MS = 5 * 60 * 1000;
// How long a "connecting" may last before a check starts it again: the
// browser may have stopped the background in the middle of it.
const STUCK_MS = 2 * 60 * 1000;

// Session events (sessions, below). The app beats every 5 minutes while
// connected. Here a beat comes with the first check at least that long
// after the one before, so 5 to 7 minutes apart, never sooner: the backend
// counts each beat as the 5 minutes before it online.
const BEAT_MS = 5 * 60 * 1000;
// A session not seen for this long ended when it was last seen: the
// computer slept, or the background could not run. Five checks missed.
const GAP_MS = 10 * 60 * 1000;
// At most this many events wait, the oldest dropped first, and one call
// carries at most this many (the backend's limit), as in the app.
const EVENTS_KEPT = 200;
const EVENTS_PER_CALL = 50;
// The most events calls one sending makes (send), as on the router. 200
// events take 4. Only a sending that goes one event at a time after a 422
// gets here, and the events not sent wait for the next one.
const CALLS_PER_SEND = 8;

// The least time between two asks for Premium and the ways to get it
// (billing). The popup asks each time it opens.
const BILLING_MS = 60 * 1000;

// Whether the backend refuses the events as they are (422), so the same
// call would be refused again, as the app's VpnEventReporter._flushEvents
// reads it. Every other failure keeps the events for the next try: a 403
// from something in front of the backend, a 5xx, no answer, and a 404 too,
// because the browser registers again at its next fetch of the proxies
// (fetchConfigs).
function invalid(e) {
  return e instanceof ApiError && e.status === 422;
}

// Why a session ended, as diag.reason: none when the person turned it off,
// as the app sends none then.
function endReason(s) {
  if (s.status === Status.OFF) return '';
  if (s.status === Status.NO_DATA) return 'out_of_data';
  return s.error || s.status || '';
}

const seconds = (ms) => Math.max(0, Math.floor(ms / 1000));

// retryWait is how long a failed connect waits before a check tries again.
// When the backend answered but sent no proxy, its refresh_after_s says when
// asking again can change that: 5 minutes while a server's panel did not
// answer, an hour when no server takes browsers. It is never less than
// RETRY_MS.
function retryWait(s) {
  if (s.error !== 'no_servers') return RETRY_MS;
  return Math.max(RETRY_MS, (s.refreshAfterS || 0) * 1000);
}

function uuid() {
  if (globalThis.crypto && crypto.randomUUID) return crypto.randomUUID();
  const b = crypto.getRandomValues(new Uint8Array(16));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  const h = [...b].map((x) => x.toString(16).padStart(2, '0')).join('');
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

export const OFF_ROUTE = Object.freeze({ mode: 'off' });

// The most proxy addresses kept as ones this extension has used
// (usedProxies, ownsProxy).
const USED_MAX = 64;

function where(host, port) {
  return `${String(host).toLowerCase()}:${Number(port)}`;
}

// unreachable says whether a failed call means the backend could not be
// reached: no answer, or an answer from something in front of it (5xx).
function unreachable(e) {
  return !(e instanceof ApiError) || e.status === 0 || e.status >= 500;
}

// The usable proxies of a list from storage or the backend.
function usable(list) {
  return Array.isArray(list) ? list.filter(validProxy) : [];
}

// The proxies the full rules use now, or none.
function inUse(route) {
  return route && route.mode === 'full' ? usable(route.proxies) : [];
}

// spread is a number taken from the device id, the same on every run. The
// backend sends the proxies in server id order; each browser starts its
// list at its own place, so browsers do not all start on the same server.
export function spread(id) {
  const n = parseInt(String(id || '').replace(/-/g, '').slice(0, 8), 16);
  return Number.isFinite(n) ? n : 0;
}

// rotate starts list at place n, wrapping round.
export function rotate(list, n) {
  if (!list.length) return [];
  const k = n % list.length;
  return [...list.slice(k), ...list.slice(0, k)];
}

// arrange is the order in which this browser checks and uses proxies. The
// backend's order when it says the list is ordered for this browser's
// network (POST /configs/browser, ordered); otherwise the list from this
// device's own place (spread), so browsers do not all start on the same
// server. The chosen server goes first, then the others of the location the
// person chose, then the rest, so a chosen location that fails still leaves
// a way through.
export function arrange(list, { id, ordered = false, chosen = '', server = 0 } = {}) {
  const start = ordered ? [...list] : rotate(list, spread(id));
  const turn = (p) => (server > 0 && p.server_id === server ? 0 : chosen && p.label === chosen ? 1 : 2);
  return [0, 1, 2].flatMap((n) => start.filter((p) => turn(p) === n));
}

// A server's id as the backend writes it: a whole number from 1.
function serverId(v) {
  return Number.isInteger(v) && v > 0 ? v : 0;
}

// isPick says whether p belongs to the location the person chose: the
// chosen server itself, or another one in the same place.
function isPick(p, pick) {
  return !!pick && (serverId(p.server_id) > 0 && p.server_id === pick.serverId || !!p.label && p.label === pick.label);
}

// pickOf is the location the person chose, from storage, or null for
// automatic. serverId is 0 until an answer holds a server for the label, as
// after an update from a version that kept the label alone.
function pickOf(s) {
  if (typeof s.chosenLocation !== 'string' || !s.chosenLocation) return null;
  return { label: s.chosenLocation, serverId: serverId(s.pickedServerId) };
}

// shownOf leaves out the proxies the backend marks spare, except those of
// the chosen server and those inUse says carry the browser now. While the
// chosen server is not known (pickOf), its location counts instead. The
// spares still work (rank). When every proxy is spare, all of them show.
export function shownOf(list, pick = null, inUse = () => false) {
  const chosen = (p) => !!pick && (pick.serverId ? p.server_id === pick.serverId : p.label === pick.label);
  const shown = usable(list).filter((p) => p.spare !== true || chosen(p) || inUse(p));
  return shown.length ? shown : usable(list);
}

// withServer puts the proxies old holds for a server into an answer without
// them, in their old place. An answer with no proxy at all stays as it is.
function withServer(proxies, old, server) {
  const own = old.filter((p) => server > 0 && p.server_id === server);
  if (!own.length || !proxies.length || proxies.some((p) => p.server_id === server)) return proxies;
  const at = old.indexOf(own[0]);
  return [...proxies.slice(0, at), ...own, ...proxies.slice(at)];
}

// The locations of a list of proxies, each once, in the order given.
export function locationsOf(list, pick = null, inUse = undefined) {
  return [...new Set(shownOf(list, pick, inUse).map((p) => p.label).filter(Boolean))];
}

// namesOf reads the backend's other locations: places this browser may
// choose whose proxies come once it does. They are names only. Anything
// that is not an entry with a server and a label is left out.
export function namesOf(list) {
  if (!Array.isArray(list)) return [];
  return list
    .filter((l) => l && serverId(l.server_id) && typeof l.label === 'string' && l.label)
    .map((l) => ({ server_id: l.server_id, label: l.label }));
}

const same = (a, b) => a.host === b.host && a.port === b.port && a.username === b.username && a.password === b.password;

export function outOfData(quota) {
  if (!quota) return false;
  return quota.blocked === true || (!quota.unlimited && quota.limit_bytes > 0 && quota.remaining_bytes <= 0);
}

// premiumOf is this browser's Premium from a backend answer: whether it is
// on, and the day it ends ('' when the answer names none).
function premiumOf(p) {
  const until = p && typeof p.until === 'string' && Number.isFinite(Date.parse(p.until)) ? p.until : '';
  return { active: !!p && p.active === true, until };
}

// billingOf is what is kept of the backend's billing answer: whether
// Premium is on sale here (enabled), whether the backend takes keys
// (rails.codes), and this browser's Premium. The key itself
// (premium.code) and the plans are not kept. null for no answer. token,
// only while a creator's code gives this browser a discount, is what the
// website's Premium page opens with to give it (offers.creator.link).
export function billingOf(data) {
  if (!data || typeof data !== 'object') return null;
  const creator = data.offers && typeof data.offers === 'object' ? data.offers.creator : null;
  const token = creator && typeof creator.link === 'string' && /^[A-Za-z0-9_-]{16,24}$/.test(creator.link) ? creator.link : '';
  return {
    enabled: data.enabled === true,
    codes: !!data.rails && data.rails.codes === true,
    premium: premiumOf(data.premium),
    ...(token && { token }),
  };
}

// codesGive says whether the backend gives what creators' codes promise,
// from the mode its answers carry (codesGive in
// lib/features/codes/code_models.dart). Only 'on' gives. In 'shadow' it
// records a use and gives nothing, and a missing mode gives nothing too.
export function codesGive(mode) {
  return mode === 'on';
}

// codesOf keeps the newest creator's code of the backend's list (GET
// .../codes) for the popup's "Your code": the code, its gift while it
// runs, and its discount while it can be bought. Null for no code, an
// answer that is not a list, or a backend that gives nothing yet.
export function codesOf(data) {
  const list = data && codesGive(data.mode) && Array.isArray(data.codes) ? data.codes : [];
  const first = list.find((c) => c && typeof c.code === 'string' && c.code !== '');
  if (!first) return null;
  const gift = first.gift && Number.isInteger(first.gift.bytes_per_day) ? first.gift : null;
  const discount = first.discount && Number.isInteger(first.discount.pct) ? first.discount : null;
  return {
    code: first.code,
    gift: gift && { bytes_per_day: gift.bytes_per_day, until: String(gift.until || '') },
    discount: discount && {
      pct: discount.pct,
      open_until: String(discount.open_until || ''),
      open: discount.open === true,
      used: discount.used === true,
    },
  };
}

// waitsForReset says whether a browser out of data has nothing to try
// before its allowance resets: the quota says it is used up, and the reset
// is still ahead.
function waitsForReset(quota, now) {
  const reset = quota && Date.parse(quota.resets_at);
  return outOfData(quota) && !!reset && reset > now;
}

// --- event gifts ----------------------------------------------------------------

// The pictures an event's card can have (event_gifts.PICTURES in the
// backend). A name this version does not know is drawn as the gift.
export const GIFT_PICTURES = Object.freeze(['gift', 'tree', 'snow', 'fireworks', 'flowers', 'lantern']);

// How many event ids each list in storage keeps: the gifts taken
// (giftClaimed), the cards closed (giftClosed), the events that ended
// (giftGone), the events the backend refused for a reason that can pass
// (giftRefused) and the cards reported as seen (giftSeen).
const GIFT_IDS_KEPT = 20;

// giftTextOf is the team's words for a card, in the language they came in,
// or null when the answer has none. An empty part means the popup's own
// words for it.
function giftTextOf(t) {
  if (!t || typeof t !== 'object' || typeof t.language !== 'string' || !t.language.trim()) return null;
  const part = (key) => (typeof t[key] === 'string' ? t[key].trim() : '');
  return { language: t.language.trim().toLowerCase(), title: part('title'), body: part('body'), button: part('button'), added: part('added') };
}

// giftOf is an event's gift from the backend's answer (gift_event), as the
// app reads it (GiftEvent.fromJson in lib/data/models/gift_event.dart): its
// id, its end, the data it adds each day, its picture, whether this browser
// took it, and the team's words. A gift for a browser with Premium has
// premiumDays, the Premium days it adds, and adds no data. null for a
// missing key and for anything that cannot be a gift: no positive whole id,
// neither an amount of a byte or more nor Premium days, or no end time.
export function giftOf(g) {
  if (!g || typeof g !== 'object') return null;
  const { id, bytes_per_day: bytes, premium_days: days, ends_at: ends } = g;
  if (!Number.isSafeInteger(id) || id <= 0) return null;
  const premium = Number.isSafeInteger(days) && days > 0;
  if (!premium && (typeof bytes !== 'number' || !Number.isFinite(bytes) || bytes < 1)) return null;
  if (typeof ends !== 'string' || !Number.isFinite(Date.parse(ends))) return null;
  return {
    id,
    endsAt: new Date(Date.parse(ends)).toISOString(),
    bytesPerDay: premium ? 0 : Math.floor(bytes),
    ...(premium && { premiumDays: days }),
    picture: GIFT_PICTURES.includes(g.picture) ? g.picture : 'gift',
    claimed: g.claimed === true,
    text: giftTextOf(g.text),
  };
}

function idsOf(v) {
  return Array.isArray(v) ? v.filter((x) => Number.isSafeInteger(x) && x > 0) : [];
}

// withId is the list v with id last, and only the newest GIFT_IDS_KEPT.
function withId(v, id) {
  return [...idsOf(v).filter((x) => x !== id), id].slice(-GIFT_IDS_KEPT);
}

// giftFor is the gift the popup shows, from storage (s) at now: null when
// the last answer had none, when it has ended, or when the backend refused
// it to this browser. claimed is also true once this browser took it,
// before an answer says so, and closed once the person closed its card.
export function giftFor(s, now) {
  const gift = giftOf(s && s.giftEvent);
  if (!gift || Date.parse(gift.endsAt) <= now) return null;
  if (idsOf(s.giftGone).includes(gift.id) || idsOf(s.giftRefused).includes(gift.id)) return null;
  return {
    ...gift,
    claimed: gift.claimed || idsOf(s.giftClaimed).includes(gift.id),
    closed: idsOf(s.giftClosed).includes(gift.id),
  };
}

// quotaShown is the allowance of storage (s) as the popup shows it at now.
// Once the event of the last answer's gift has ended, it no longer names
// the gift (event_gift_bytes), as the app's DedicatedState.quota: the
// backend stops adding the gift then, and its next answer says so. The
// numbers stay the backend's until that answer.
export function quotaShown(s, now) {
  const quota = (s && s.quota) || null;
  const gift = giftOf(s && s.giftEvent);
  if (!quota || !gift || Date.parse(gift.endsAt) > now || !(quota.event_gift_bytes > 0)) return quota;
  return { ...quota, event_gift_bytes: 0 };
}

// The longest wait, after the event of a gift taken ends, before the
// allowance is asked for again (giftEndAt). Each browser waits a random
// part of it (giftEndWaitS), so the browsers that took the gift do not all
// call at once, as the app waits (DedicatedState.giftEndSpread).
export const GIFT_END_SPREAD_S = 300;

// giftEndKey names the end of an event's gift, for giftEndAsked.
function giftEndKey(gift) {
  return `${gift.id}@${gift.endsAt}`;
}

// giftEndAt is when the allowance of storage (s) is to be asked for again
// because the event of the gift in it ended, in ms, or 0 for no such call.
// The backend stops adding the gift at the end, and its next answer says
// so, as the app asks (DedicatedState._watchGiftEnd). The call is due
// once: the allowance names the gift, it came before the end, and no call
// for that end was made yet (giftEndAsked).
export function giftEndAt(s) {
  const gift = giftOf(s && s.giftEvent);
  const quota = s && s.quota;
  if (!gift || !quota || quota.unlimited || !(quota.event_gift_bytes > 0)) return 0;
  const ends = Date.parse(gift.endsAt);
  if (!((s.fetchedAt || 0) < ends) || s.giftEndAsked === giftEndKey(gift)) return 0;
  const w = s.giftEndWaitS;
  const wait = Number.isInteger(w) && w >= 0 ? Math.min(w, GIFT_END_SPREAD_S) : GIFT_END_SPREAD_S;
  return ends + wait * 1000;
}

// giftEndDue says whether the call of giftEndAt is due at now.
export function giftEndDue(s, now) {
  const at = giftEndAt(s);
  return at > 0 && now >= at;
}

// giftOutcome is what a refused claim means, as the app reads it
// (EventGiftService.refusal in lib/api/event_gift_service.dart): the
// backend's reason first, then the status alone for a plain refusal. A
// lost device (404) hides the card, and the answer after the next
// registration brings it back (fetchConfigs). "failed" is everything that
// can go well on another try: no answer, too many tries, a backend error.
export function giftOutcome(e) {
  const reason = e instanceof ApiError ? e.reason : '';
  const status = e instanceof ApiError ? e.status : 0;
  const read = { already_claimed: 'already', ended: 'ended', not_eligible: 'not_eligible', off: 'off' }[reason];
  if (read) return read;
  if (status === 409) return 'already';
  if (status === 404) return 'off';
  if (status === 422) return 'not_eligible';
  return 'failed';
}

export class Controller {
  // env: {store: {get(keys), set(obj)}, proxy: {full(proxies),
  // probe(proxy), clear(), controlledByOther()}, api: Api,
  // health(signal): Promise<boolean> (false once signal aborts),
  // info: {version, model, os, language(),
  // shareTechnical(): Promise<boolean or null>}, now(): ms,
  // random(): a number from 0 up to 1, wakeAt(ms): a tick at that time}
  constructor(env) {
    this.env = env;
    this.now = env.now || Date.now;
    this.busy = null;
    // Aborted when the person turns it off. A connect or a recovery under
    // way sees it between its steps and ends, and the check it is waiting
    // for is cut short (health's signal), so a stop lands in a moment, not
    // after every proxy's check. disconnect makes a new one once it runs.
    this.stop = new AbortController();
    // The sending of events under way (send), and the changes of the
    // waiting events, one at a time (withQueue).
    this.sending = null;
    this.queueLock = Promise.resolve();
    // The ask for Premium under way (billing).
    this.asking = null;
    // The events whose card is being reported as seen (giftShown).
    this.seeing = new Set();
  }

  get stopping() {
    return this.stop.signal.aborted;
  }

  // One change at a time: a click and an alarm can arrive together. After
  // each one the session events follow the status it left (sessions).
  serial(fn) {
    const step = async (arg) => {
      try {
        return await fn(arg);
      } finally {
        await this.sessions().catch(() => {});
      }
    };
    const run = (this.busy || Promise.resolve()).then(step, step);
    this.busy = run.catch(() => {});
    return run;
  }

  async read() {
    return this.env.store.get([
      'deviceId', 'wanted', 'status', 'error', 'proxies', 'route', 'quota', 'fetchedAt',
      'refreshAfterS', 'registeredVersion', 'misses', 'lastTryAt', 'language',
      'chosenLocation', 'ordered', 'pickedServerId', 'pickWaits', 'pickAsking', 'otherPlaces',
      'billing', 'giftEvent', 'giftClaimed', 'giftClosed', 'giftGone', 'giftRefused',
      'giftEndWaitS', 'giftEndAsked', 'codes',
    ]);
  }

  async deviceId() {
    const { deviceId } = await this.env.store.get(['deviceId']);
    if (typeof deviceId === 'string' && UUID_RE.test(deviceId)) return deviceId;
    const id = uuid();
    await this.env.store.set({ deviceId: id });
    return id;
  }

  // installed runs when the browser installs the extension or updates it
  // (runtime.onInstalled's reason). The popup shows the Terms line until
  // the shield is first pressed, and then keeps shieldPressed true. Only
  // new installs see the line, as only new installs of the app see it on
  // their first run: a new install starts with false, and an install from
  // before the line, which has no value, is kept as one that pressed it.
  async installed(reason) {
    if (reason === 'install') {
      await this.env.store.set({ shieldPressed: false });
      return;
    }
    if (reason !== 'update') return;
    const { shieldPressed } = await this.env.store.get(['shieldPressed']);
    if (shieldPressed === undefined) await this.env.store.set({ shieldPressed: true });
  }

  // What the popup shows. The location is the first proxy the rules use.
  async snapshot() {
    const s = await this.read();
    const first = inUse(s.route)[0];
    const pick = pickOf(s);
    const places = locationsOf(s.proxies, pick, (p) => !!first && same(p, first));
    // The places known by name only, after the ones with a proxy here.
    const names = namesOf(s.otherPlaces).map((l) => l.label).filter((label) => !places.includes(label));
    // The last answer lacks the chosen location, or none came yet.
    const lacks = !!pick && s.pickWaits === true;
    if (lacks && !places.includes(pick.label) && !names.includes(pick.label)) names.push(pick.label);
    const asking = lacks && this.now() - (s.pickAsking || 0) < STUCK_MS;
    // Nothing failed while the browser is on it, or while it is out of data
    // and gets no proxy of any location. One whose proxy is here from an
    // earlier answer failed only once the browser is on another one.
    const on = s.status === Status.ON;
    const here = lacks && usable(s.proxies).some((p) => isPick(p, pick));
    const waits = lacks && !asking && !outOfData(s.quota) && (here ? on && !!first && !isPick(first, pick) : true);
    return {
      status: s.status || Status.OFF,
      wanted: s.wanted === true,
      error: s.error || '',
      quota: quotaShown(s, this.now()),
      // When that quota came from the backend (ms, 0 for never), so the
      // popup can tell an answer from before its reset time (shownQuota in
      // view.js).
      fetchedAt: Number.isFinite(s.fetchedAt) ? s.fetchedAt : 0,
      location: s.status === Status.ON && first ? first.label || '' : '',
      language: s.language || '',
      // The locations the person can choose, and the chosen one ('' for
      // automatic, also when the chosen one is no longer offered).
      locations: [...places, ...names],
      chosenLocation: pick && (lacks || places.includes(pick.label)) ? pick.label : '',
      // The ones of them whose proxies have to be fetched first, whether
      // those of the chosen one are asked for now, and whether they could
      // not be had.
      names,
      pickAsking: asking,
      pickWaits: waits,
      // The last answer about Premium (billingOf), or null.
      billing: s.billing || null,
      // The event's gift the popup shows (giftFor), or null.
      gift: giftFor(s, this.now()),
      // The creator's code this browser uses (codesOf), or null.
      codes: s.codes || null,
    };
  }

  // useRoute puts route in storage, then in the browser. Storage comes
  // first: a background stopped between the two starts again with the new
  // rules.
  // The proxies of the new rules and of the rules they replace are also
  // kept in usedProxies (ownsProxy).
  async useRoute(route) {
    const { usedProxies, route: before } = await this.env.store.get(['usedProxies', 'route']);
    const old = Array.isArray(usedProxies) ? usedProxies : [];
    const added = [...usable(route.proxies), ...usable(before && before.proxies)].map((p) => where(p.host, p.port));
    const used = [...new Set([...added, ...old])].slice(0, USED_MAX);
    const values = { route };
    if (used.length !== old.length || used.some((k, i) => k !== old[i])) values.usedProxies = used;
    await this.env.store.set(values);
    if (route.mode === 'full') await this.env.proxy.full(route.proxies);
    else if (route.mode === 'probe') await this.env.proxy.probe(route.proxies[0]);
    else await this.env.proxy.clear();
  }

  // rank checks each proxy on its own: only the check goes through it, and
  // every other request goes direct, so a proxy that answers 502 or 407
  // cannot hide behind one that works, and no page waits on a dead one.
  // The list goes in this browser's order (arrange). The spare ones are
  // checked only when none of the others passed, until one does. It returns
  // the proxies that passed, the spare ones it did not have to check, and
  // those that failed, each in the order of the list.
  async rank(id, proxies) {
    const passed = [];
    const failed = [];
    const s = await this.env.store.get(['ordered', 'chosenLocation', 'pickedServerId']);
    const pick = pickOf(s);
    const list = arrange(proxies, { id, ordered: s.ordered === true, ...(pick && { chosen: pick.label, server: pick.serverId }) });
    const shown = shownOf(list, pick);
    const untried = list.filter((p) => !shown.includes(p));
    const check = async (p) => {
      await this.useRoute({ mode: 'probe', proxies: [p] });
      const ok = await this.env.health(this.stop.signal);
      (ok ? passed : failed).push(p);
    };
    for (const p of shown) {
      if (this.stopping) break;
      await check(p);
    }
    while (!passed.length && untried.length && !this.stopping) await check(untried.shift());
    return { passed, untried, failed };
  }

  // switchTo checks candidates (rank) and turns on the full rules with the
  // ones that passed first and the others after them. It reports
  // whether any passed; when none did, the last check's rules are left on.
  // After a stop it turns nothing on: the stop clears the rules next.
  async switchTo(id, candidates) {
    const { passed, untried, failed } = await this.rank(id, candidates);
    if (!passed.length || this.stopping) return false;
    await this.useRoute({ mode: 'full', proxies: [...passed, ...untried, ...failed] });
    await this.env.store.set({ status: Status.ON, error: '', misses: 0 });
    return true;
  }

  connect() {
    return this.serial(() => this.connectNow());
  }

  async connectNow() {
    await this.env.store.set({ wanted: true, status: Status.CONNECTING, error: '', lastTryAt: this.now() });
    if (await this.env.proxy.controlledByOther()) return this.lostControl();
    // No proxy carries anything until it has passed its own check, so the
    // calls below go direct, and old proxies that stopped working cannot
    // hold them up.
    await this.useRoute(OFF_ROUTE);
    const id = await this.deviceId();
    await this.register(id);
    // A stop asked meanwhile: the disconnect waiting behind this connect
    // turns everything off.
    if (this.stopping) return this.snapshot();

    let cfg = null;
    let proxies;
    try {
      cfg = await this.fetchConfigs(id);
      proxies = usable(cfg.proxies);
    } catch (e) {
      // The backend out of reach, as where a network filters its name. The
      // proxies of its last answer that had any still take this browser's
      // credentials, since the password is the device id: they are checked,
      // and the backend is asked again through the ones that pass. An answer
      // to a browser out of data has none, and until 2026-12-15 it left
      // nothing to check: after the reset such a browser could only ask
      // direct, and on a network that filters the backend's name it stayed
      // out of data for good.
      const { proxies: saved, lastProxies } = await this.env.store.get(['proxies', 'lastProxies']);
      proxies = usable(lastProxies);
      if (!proxies.length) proxies = usable(saved);
      if (!unreachable(e) || !proxies.length) {
        await this.env.store.set({ status: Status.FAILED, error: e instanceof ApiError && e.status === 0 ? 'network' : 'server' });
        return this.snapshot();
      }
    }
    if (this.stopping) return this.snapshot();
    if (!proxies.length) return this.noProxies(cfg.quota);

    if (!(await this.switchTo(id, proxies))) {
      if (this.stopping) return this.snapshot();
      await this.useRoute(OFF_ROUTE);
      await this.env.store.set({ status: Status.FAILED, error: cfg ? 'unreachable' : 'network' });
      return this.snapshot();
    }
    if (!cfg) await this.refreshWhileOn(id);
    return this.snapshot();
  }

  // lostControl clears what is ours once another extension controls the
  // proxy setting: ours would change nothing, and the person must be told.
  async lostControl() {
    await this.useRoute(OFF_ROUTE);
    await this.env.store.set({ wanted: false, status: Status.OTHER, error: 'other_controls' });
    return this.snapshot();
  }

  // noProxies turns everything off when the backend sent no proxy: the
  // allowance is used up, or no server takes browsers.
  async noProxies(quota) {
    await this.useRoute(OFF_ROUTE);
    const noData = outOfData(quota);
    await this.env.store.set({ status: noData ? Status.NO_DATA : Status.FAILED, error: noData ? '' : 'no_servers', lastTryAt: this.now() });
    return this.snapshot();
  }

  // disconnect turns it off. It is asked at once, also while a connect or a
  // check runs (stop), and runs right after that ends.
  disconnect() {
    this.stop.abort();
    return this.serial(async () => {
      this.stop = new AbortController();
      await this.useRoute(OFF_ROUTE);
      await this.env.store.set({ wanted: false, status: Status.OFF, error: '', misses: 0 });
      return this.snapshot();
    });
  }

  // tick runs on the alarm: it keeps a working connection fresh, turns off
  // one that stopped carrying traffic, and tries again after a failure.
  // When the event of a gift taken has ended, it asks for the allowance
  // again (giftEndDue): through the proxies while on (checkOn), with the
  // connect when one starts, and direct otherwise (afterGiftEnd).
  tick() {
    return this.serial(async () => {
      const s = await this.read();
      const now = this.now();
      if (!s.wanted) return this.afterGiftEnd(s, now);

      if (s.status === Status.ON) {
        await this.checkOn(s);
        return;
      }

      if (s.status === Status.NO_DATA) {
        // It waits for the reset, unless the quota fetched since says there
        // is data again.
        if (waitsForReset(s.quota, now)) return this.afterGiftEnd(s, now);
      } else if (s.status === Status.CONNECTING) {
        if (now - (s.lastTryAt || 0) < STUCK_MS) return;
      } else if (now - (s.lastTryAt || 0) < retryWait(s)) {
        return this.afterGiftEnd(s, now);
      }
      await this.connectNow();
    });
  }

  // afterGiftEnd asks the backend, direct, for the allowance once the
  // event of a gift taken has ended and this browser's wait has passed
  // (giftEndDue). It asks once for that end, as the app does: a call that
  // fails leaves it to the next fetch.
  async afterGiftEnd(s, now) {
    if (!giftEndDue(s, now) || !s.deviceId) return;
    await this.env.store.set({ giftEndAsked: giftEndKey(giftOf(s.giftEvent)) });
    try {
      await this.fetchConfigs(s.deviceId);
    } catch {
      // The allowance updates with the next fetch.
    }
  }

  // verify checks a working connection at once, out of turn: background.js
  // asks for it when another extension took the proxy setting, or, with
  // refused, when a proxy refused the credentials it was given. After a
  // refusal it asks the backend first (recover), because a used-up
  // allowance is the usual reason and only the backend can say so. A check
  // through the proxy that refused can hang: Chrome does not end a request
  // whose proxy credentials the extension cancelled.
  verify({ refused = false } = {}) {
    return this.serial(async () => {
      const s = await this.read();
      if (!s.wanted || s.status !== Status.ON) return;
      if (!refused) {
        await this.checkOn(s);
        return;
      }
      if (await this.env.proxy.controlledByOther()) {
        await this.lostControl();
        return;
      }
      await this.recover(s);
    });
  }

  // checkOn checks a working connection: that the proxy setting is still
  // ours, then the proxies again when they are due, then the check page
  // through the full rules. Another extension's proxy, or none, would carry
  // the check as well as ours.
  async checkOn(s) {
    if (await this.env.proxy.controlledByOther()) {
      await this.lostControl();
      return;
    }
    const giftEnded = giftEndDue(s, this.now());
    if (giftEnded) await this.env.store.set({ giftEndAsked: giftEndKey(giftOf(s.giftEvent)) });
    if (giftEnded || this.now() - (s.fetchedAt || 0) > (s.refreshAfterS || 3600) * 1000) {
      if (await this.refreshWhileOn(s.deviceId)) return;
    }
    if (await this.env.health()) {
      if (s.misses) await this.env.store.set({ misses: 0 });
      return;
    }
    await this.recover(await this.read());
  }

  // recover runs when a check failed while connected. Before it calls the
  // connection failed, it asks the backend, direct, for the proxies: a
  // used-up allowance looks like a proxy that refuses every request (407),
  // and only the backend can tell the two apart. Then it checks each proxy
  // on its own and switches to the ones that pass. While it does, every
  // other request goes direct, so the popup says "connecting".
  async recover(s) {
    const used = inUse(s.route);
    await this.env.store.set({ status: Status.CONNECTING, lastTryAt: this.now() });
    await this.useRoute(OFF_ROUTE);
    let candidates = used;
    let reached = false;
    try {
      const cfg = await this.fetchConfigs(s.deviceId);
      reached = true;
      candidates = usable(cfg.proxies);
      if (!candidates.length) {
        await this.noProxies(cfg.quota);
        return;
      }
    } catch {
      // Out of reach: the proxies in use are all there is to check.
    }
    if (await this.switchTo(s.deviceId, candidates)) return;
    if (this.stopping) return;
    const misses = (s.misses || 0) + 1;
    if (!reached && misses < MISSES && used.length) {
      // Neither the backend nor a proxy answers, so the network itself may
      // be down for a moment. The rules go back on until the next check:
      // a page fails rather than leaves without Fortiva.
      await this.useRoute({ mode: 'full', proxies: used });
      await this.env.store.set({ status: Status.ON, misses });
      return;
    }
    await this.useRoute(OFF_ROUTE);
    await this.env.store.set({ status: Status.FAILED, error: 'stopped', misses: 0, lastTryAt: this.now() });
  }

  // refreshWhileOn fetches the proxies again, through the proxies in use.
  // It reports true when the browser is not on after it, because the
  // allowance ran out or no server is left. When the answer brings the
  // proxies of a chosen location that waited for them, or names another
  // server for one whose server is gone, the browser moves to it (toPick).
  async refreshWhileOn(id) {
    const { pickWaits: waited } = await this.env.store.get(['pickWaits']);
    let cfg;
    try {
      cfg = await this.fetchConfigs(id);
    } catch {
      return false;
    }
    const fresh = usable(cfg.proxies);
    if (!fresh.length) {
      await this.noProxies(cfg.quota);
      return true;
    }
    const { route } = await this.env.store.get(['route']);
    const used = inUse(route);
    // The proxies in use that the backend still sends keep their places,
    // so the ones that passed a check stay first. New ones go after them:
    // a browser moves on to them only when the ones before cannot be
    // reached.
    const kept = used.map((u) => fresh.find((f) => same(f, u))).filter(Boolean);
    const s = await this.read();
    const pick = pickOf(s);
    const added = arrange(fresh, { id, ordered: s.ordered === true, ...(pick && { chosen: pick.label, server: pick.serverId }) }).filter((f) => !kept.includes(f));
    if (kept.length) {
      await this.useRoute({ mode: 'full', proxies: [...kept, ...added] });
      return waited && s.pickWaits !== true || cfg.pick === 'no' ? this.toPick(id) : false;
    }
    // None of the proxies in use is left: the new ones are checked first.
    await this.env.store.set({ status: Status.CONNECTING, lastTryAt: this.now() });
    if (!(await this.switchTo(id, fresh))) {
      if (this.stopping) return false;
      await this.useRoute({ mode: 'full', proxies: used.length ? used : fresh });
      await this.env.store.set({ status: Status.ON });
    }
    return false;
  }

  // toPick moves a browser that is on to the location the person chose,
  // once its proxies are here: each is checked on its own, and the first
  // that passes goes in front of the proxies in use. When none does, those
  // stay as they were. It reports true when the browser is not on after it.
  async toPick(id) {
    const s = await this.read();
    const pick = pickOf(s);
    const used = inUse(s.route);
    if (!pick || isPick(used[0], pick)) return false;
    const picked = arrange(shownOf(used, pick).filter((p) => isPick(p, pick)), { id, ordered: s.ordered === true, server: pick.serverId });
    if (!picked.length) return false;
    if (await this.env.proxy.controlledByOther()) {
      await this.lostControl();
      return true;
    }
    await this.env.store.set({ status: Status.CONNECTING, error: '', lastTryAt: this.now() });
    let proxies = used;
    for (const p of picked) {
      if (this.stopping) return true;
      await this.useRoute({ mode: 'probe', proxies: [p] });
      if (await this.env.health(this.stop.signal)) {
        proxies = [p, ...used.filter((u) => u !== p)];
        break;
      }
    }
    if (this.stopping) return true;
    await this.useRoute({ mode: 'full', proxies });
    await this.env.store.set({ status: Status.ON, misses: 0 });
    return false;
  }

  // pickFor is what to keep of the chosen location (s, from storage) once an
  // answer (cfg) came, as values to store. proxies is what it leaves this
  // browser with, and kept says that the chosen server's are those of an
  // earlier answer. The choice is a place: when its server is gone and the
  // place has another one, it moves there. "no" is the backend's word for a
  // location this browser can no longer have, and the choice is forgotten.
  // Otherwise it is kept: "later", or an answer without it and without a
  // word, can still bring it next time.
  pickFor(s, cfg, proxies, kept) {
    const pick = pickOf(s);
    if (!pick) return {};
    const place = proxies.filter((p) => isPick(p, pick));
    const held = place.find((p) => pick.serverId && p.server_id === pick.serverId) || place.find((p) => p.spare !== true) || place[0];
    if (held) {
      return { chosenLocation: held.label || pick.label, pickedServerId: serverId(held.server_id) || pick.serverId, pickWaits: kept };
    }
    if (pick.serverId && cfg.pick === 'no') return { chosenLocation: '', pickedServerId: 0, pickWaits: false };
    // A browser out of data gets no proxy at all, and that says nothing
    // about the location.
    return cfg.pick === 'later' && proxies.length ? { pickWaits: true } : {};
  }

  // fetchConfigs asks the backend for this browser's proxies and quota,
  // through whatever rules are in effect, and keeps the answer. The proxies
  // of the last answer that had any are kept apart (lastProxies): they are
  // the way to the backend when it cannot be reached direct (connectNow),
  // also once an answer withheld them because the data ran out. The call
  // names the location the person chose, so the answer holds its proxies.
  // When it says "later" instead, those of the last answer stay: they still
  // work, and the browser may be on them. It returns the answer with the
  // proxies this browser has after it.
  //
  // An answer that names an event's gift has the backend's word on it.
  // The calls go one at a time (serial), so it was made after any claim
  // this browser sent. A refusal that can pass (giftRefused) no longer
  // holds: the event is offered again. A gift taken (giftClaimed) that the
  // answer names as not taken is no longer marked: the team cleared the
  // claims of its test devices.
  async fetchConfigs(id) {
    const s = await this.env.store.get(['chosenLocation', 'pickedServerId', 'proxies', 'lastProxies', 'giftClaimed', 'giftRefused']);
    const pick = pickOf(s);
    if (pick && !pick.serverId) {
      // A choice kept by a version that stored the label alone: its server
      // is in the answer that version saved.
      const held = [...usable(s.proxies), ...usable(s.lastProxies)].find((p) => isPick(p, pick));
      s.pickedServerId = held ? serverId(held.server_id) : 0;
      if (s.pickedServerId) await this.env.store.set({ pickedServerId: s.pickedServerId });
    }
    const picked = pick ? serverId(s.pickedServerId) : 0;
    // The popup's language, so an event's card comes in it. Firefox sends
    // it only with the person's leave, as the language at registration.
    const lang = this.env.info.language && (await this.sharing()) ? this.env.info.language() : '';
    let cfg;
    try {
      cfg = await this.env.api.browserConfigs(id, picked, lang);
    } catch (e) {
      // An unknown device: the registration was lost or never made. Make
      // it now and ask once more.
      if (!(e instanceof ApiError) || e.status !== 404) throw e;
      await this.env.store.set({ registeredVersion: '' });
      await this.register(id);
      cfg = await this.env.api.browserConfigs(id, picked, lang);
    }
    const fresh = cfg.proxies.filter(validProxy);
    const last = usable(s.lastProxies);
    const proxies = cfg.pick === 'later' ? withServer(fresh, last.length ? last : usable(s.proxies), picked) : fresh;
    const gift = giftOf(cfg.gift_event);
    const refused = idsOf(s.giftRefused);
    const claimed = idsOf(s.giftClaimed);
    await this.env.store.set({
      proxies,
      ...(proxies.length && { lastProxies: proxies }),
      otherPlaces: namesOf(cfg.locations),
      ...this.pickFor(s, cfg, proxies, proxies !== fresh),
      quota: cfg.quota,
      fetchedAt: this.now(),
      refreshAfterS: Number.isFinite(cfg.refresh_after_s) && cfg.refresh_after_s >= 60 ? cfg.refresh_after_s : 3600,
      ordered: cfg.ordered === true,
      // The switch for the session events: off unless the answer turns
      // them on, as no backend did when this was written (sessions).
      sessionEvents: cfg.session_events === true,
      // An event's gift (giftOf), or null when the answer has none, and
      // this browser's wait after its end (giftEndAt).
      giftEvent: gift ? cfg.gift_event : null,
      ...(gift && { giftEndWaitS: Math.floor((this.env.random || Math.random)() * (GIFT_END_SPREAD_S + 1)) }),
      ...(gift && refused.includes(gift.id) && { giftRefused: refused.filter((x) => x !== gift.id) }),
      ...(gift && !gift.claimed && claimed.includes(gift.id) && { giftClaimed: claimed.filter((x) => x !== gift.id) }),
    });
    await this.wakeForGiftEnd();
    return { ...cfg, proxies };
  }

  // wakeForGiftEnd asks the browser for a tick at the time of giftEndAt,
  // so the call after a gift's end waits for no regular tick. The regular
  // ticks make it all the same when the browser dropped that alarm.
  async wakeForGiftEnd() {
    if (!this.env.wakeAt) return;
    const at = giftEndAt(await this.env.store.get(['quota', 'giftEvent', 'fetchedAt', 'giftEndWaitS', 'giftEndAsked']));
    if (!(at > 0)) return;
    try {
      await this.env.wakeAt(at);
    } catch {
      // The regular ticks make the call.
    }
  }

  // The allowance and the locations for the popup, fresh from the backend
  // when they can be had. The popup asks each time it opens. On a new
  // install that is before any connect: this makes the device id and
  // registers the browser, so the popup shows the allowance and the
  // locations from the first time it opens, as the app's first screen does.
  // Until 2026-11-16 it waited for the first connect, and the popup showed
  // neither.
  refreshQuota() {
    return this.serial(async () => {
      const s = await this.read();
      if (s.status === Status.CONNECTING) return this.snapshot();
      const id = await this.deviceId();
      try {
        if (s.status === Status.ON) {
          await this.refreshWhileOn(id);
        } else {
          await this.register(id);
          await this.fetchConfigs(id);
        }
      } catch {
        // The popup shows what it had.
      }
      await this.resumeIfData();
      return this.snapshot();
    });
  }

  // resumeIfData connects again, after the work at hand, when the quota
  // just fetched brought data back to a browser that was out of it and is
  // still wanted on: a code was redeemed, or the allowance was reset. Also
  // when the fetch failed but the reset the quota named has passed, as a
  // check does (tick): the connect asks the backend through the saved
  // proxies when it cannot be reached direct. The status says "connecting"
  // at once, so the popup shows it.
  async resumeIfData() {
    const s = await this.read();
    if (!s.wanted || s.status !== Status.NO_DATA || waitsForReset(s.quota, this.now())) return;
    await this.env.store.set({ status: Status.CONNECTING, error: '', lastTryAt: this.now() });
    this.serial(() => this.connectNow());
  }

  // register tells the backend about this browser, once per version. The
  // browser, the system and the language go only with the person's leave
  // where the browser asks for it (info.shareTechnical). Without it the
  // registration says so (share_diagnostics), as the app does with sharing
  // off, and the backend empties the browser and the system it kept. A
  // leave that could not be read (null) sends neither the three nor that.
  async register(id) {
    const { registeredVersion } = await this.env.store.get(['registeredVersion']);
    if (registeredVersion === this.env.info.version) return;
    const share = this.env.info.shareTechnical ? await this.env.info.shareTechnical() : true;
    try {
      await this.env.api.register({
        device_id: id,
        ...(share && {
          device_model: this.env.info.model,
          os_version: this.env.info.os,
          language: this.env.info.language(),
        }),
        ...(share === false && { share_diagnostics: false }),
      });
      await this.env.store.set({ registeredVersion: this.env.info.version });
    } catch {
      // configs/browser registers nothing; it will say so, and the next
      // connect registers again.
    }
  }

  // The credentials for a proxy that asked for them (Chrome's
  // onAuthRequired), or null for a proxy that is not ours.
  async credentialsFor(host, port) {
    const { proxies, route } = await this.env.store.get(['proxies', 'route']);
    const p = [...usable(route && route.proxies), ...usable(proxies)].find((x) => x.host === host && x.port === port);
    return p ? { username: p.username, password: p.password } : null;
  }

  // ownsProxy says whether host:port is a proxy of this extension: in the
  // rules now, in the backend's last answer, or used before. A request sent
  // through a proxy just before the rules changed can be refused by it after
  // they did, as when the allowance runs out with pages loading. That
  // refusal must not reach the person as a password dialog either.
  async ownsProxy(host, port) {
    if (await this.credentialsFor(host, port)) return true;
    const { usedProxies } = await this.env.store.get(['usedProxies']);
    return Array.isArray(usedProxies) && usedProxies.includes(where(host, port));
  }

  // previewCode asks for the terms of a creator's code before it is
  // applied, as the app's code box does. It returns {ok: true, preview},
  // {ok: false, notCreator: true} when the backend does not know the code
  // as a creator's (or has creators' codes off), so the sheet sends it on
  // as a key or a gift code, or {ok: false, reason, status}.
  async previewCode(code) {
    const id = await this.deviceId();
    try {
      await this.register(id);
      const preview = await this.env.api.codePreview(id, String(code).trim());
      if (!preview || typeof preview.code !== 'string') return { ok: false, reason: 'format', status: 200 };
      return { ok: true, preview };
    } catch (e) {
      const status = e.status || 0;
      const reason = e.reason || (status === 0 ? 'network' : '');
      if (status === 404 || reason === 'unknown_code' || reason === 'invalid_code') return { ok: false, notCreator: true };
      return { ok: false, reason, status };
    }
  }

  // redeem applies a Premium key or a gift code to this browser, or with
  // creator a creator's code whose terms the person saw. It returns
  // {ok, kind, moved, gift, discount} or {ok: false, reason, status}.
  redeem(code, creator = false) {
    return this.serial(async () => {
      const id = await this.deviceId();
      await this.register(id);
      let res;
      try {
        const clean = String(code).trim();
        res = creator ? await this.env.api.codeRedeem(id, clean) : await this.env.api.redeem(id, clean);
      } catch (e) {
        return { ok: false, reason: e.reason || (e.status === 0 ? 'network' : ''), status: e.status || 0 };
      }
      const s = await this.read();
      // The answer names this browser's Premium now, so the allowance line
      // shows the day it ends without another ask.
      if (s.billing && res && res.premium) await this.env.store.set({ billing: { ...s.billing, premium: premiumOf(res.premium) } });
      try {
        if (s.status === Status.ON) await this.refreshWhileOn(id);
        else await this.fetchConfigs(id);
      } catch {
        // The quota updates on the next check.
      }
      await this.resumeIfData();
      const kind = res && res.kind || (creator ? 'creator' : 'premium');
      if (kind === 'creator') {
        // While the backend gives nothing (shadow), the code names no gift
        // and no discount, and "Your code" stays empty.
        const live = codesGive(res.mode);
        await this.env.store.set({ codes: codesOf({ mode: res.mode, codes: [res] }) });
        return {
          ok: true, kind, moved: false, gift: live && res.gift || null, discount: live && res.discount || null,
        };
      }
      return { ok: true, kind, moved: !!(res && res.moved) };
    });
  }

  // billing asks the backend about Premium (Api.billing), as the app's
  // Premium screen does, for the popup's code sheet and allowance line,
  // and keeps the answer (billingOf). It asks at most once a minute, and a
  // call that fails leaves no answer. It returns the snapshot. It does not
  // wait its turn behind a connect or a check (serial), nor they behind
  // it: it changes nothing they read. A browser with no device id yet has
  // nothing to ask about; the popup's refresh makes the id first.
  billing() {
    if (!this.asking) {
      this.asking = this.askBilling()
        .catch(() => {})
        .finally(() => {
          this.asking = null;
        });
    }
    return this.asking.then(() => this.snapshot());
  }

  async askBilling() {
    const { deviceId, billingAt } = await this.env.store.get(['deviceId', 'billingAt']);
    if (typeof deviceId !== 'string' || !UUID_RE.test(deviceId)) return;
    const now = this.now();
    if (Number.isFinite(billingAt) && now >= billingAt && now - billingAt < BILLING_MS) return;
    await this.env.store.set({ billingAt: now });
    let billing = null;
    try {
      billing = billingOf(await this.env.api.billing(deviceId));
    } catch {
      // No answer: the popup offers nothing and shows no end day.
    }
    // The creator's code in use. The backend answers 404 while it has
    // creators' codes off, and the popup then shows none.
    let codes = null;
    try {
      codes = codesOf(await this.env.api.codes(deviceId));
    } catch {
      // No answer: no "Your code" line.
    }
    await this.env.store.set({ billing, codes });
  }

  // claimGift takes the gift of the event whose card the popup shows, as
  // the app's card does (EventGiftState.claim in
  // lib/core/state/event_gift_state.dart). Taken, or taken before
  // ("already"): the card turns into the "gift added" line, and the
  // proxies and the allowance are fetched again, so the allowance shows the
  // gift. A browser out of data that the gift brings back connects again
  // (resumeIfData). A gift of Premium days adds nothing to the day's data:
  // this browser's Premium has its new end at once, from the claim's
  // answer, and the backend is asked for it again. Refused because the
  // event ended: the card goes for good (giftGone). Refused because this
  // browser cannot have it or gifts are off: the card goes until an answer
  // names the event again (giftRefused, fetchConfigs). Any other failure
  // leaves the card for another try. It returns the snapshot after it, with
  // the outcome in giftOutcome.
  claimGift(eventId) {
    return this.serial(async () => {
      if (!Number.isSafeInteger(eventId) || eventId <= 0) return { ...(await this.snapshot()), giftOutcome: 'failed' };
      const id = await this.deviceId();
      const premium = await this.givesPremium(eventId);
      await this.register(id);
      let res = null;
      let outcome = 'added';
      try {
        res = await this.env.api.claimGift(id, eventId, premium);
      } catch (e) {
        outcome = giftOutcome(e);
      }
      const s = await this.env.store.get(['giftClaimed', 'giftGone', 'giftRefused', 'status']);
      if (outcome === 'added' || outcome === 'already') {
        const quota = !premium && res && typeof res.quota === 'object' && res.quota !== null ? res.quota : null;
        await this.env.store.set({
          giftClaimed: withId(s.giftClaimed, eventId),
          // The allowance with the gift in it, from the claim's answer, in
          // case the fetch below gets no answer.
          ...(quota && { quota, fetchedAt: this.now() }),
        });
        try {
          if (s.status === Status.ON) await this.refreshWhileOn(id);
          else await this.fetchConfigs(id);
        } catch {
          // The allowance updates on the next check.
        }
        if (premium) await this.premiumExtended(res && res.premium_until);
        await this.resumeIfData();
      } else if (outcome === 'ended') {
        await this.env.store.set({ giftGone: withId(s.giftGone, eventId) });
      } else if (outcome !== 'failed') {
        await this.env.store.set({ giftRefused: withId(s.giftRefused, eventId) });
      }
      return { ...(await this.snapshot()), giftOutcome: outcome };
    });
  }

  // givesPremium says whether the event's card offers Premium days
  // (giftOf), which its claim and its seen report name.
  async givesPremium(eventId) {
    const gift = giftOf((await this.env.store.get(['giftEvent'])).giftEvent);
    return !!gift && gift.id === eventId && gift.premiumDays > 0;
  }

  // premiumExtended keeps until, when this browser's Premium ends with an
  // event's Premium days in it, from the claim's answer. Then it asks the
  // backend about Premium again (askBilling), also within a minute of the
  // last ask. An ask under way may bring the end from before the gift, so
  // the new one starts after it. An ask that gets no answer leaves the end
  // from the claim. Nothing waits for the new ask: its answer reaches an
  // open popup through storage.
  async premiumExtended(until) {
    const premium = premiumOf({ active: true, until });
    const keep = async () => {
      if (!premium.until) return;
      const { billing } = await this.env.store.get(['billing']);
      await this.env.store.set({ billing: { ...(billing || billingOf({})), premium } });
    };
    await keep();
    Promise.resolve(this.asking)
      .then(keep)
      .then(() => this.env.store.set({ billingAt: 0 }))
      .then(() => this.billing())
      .then((snap) => snap.billing || keep())
      .catch(() => {});
  }

  // closeGift hides the card of an event. Until the gift is taken, a line
  // under the allowance says it waits, with a button that takes it. It
  // does not wait its turn behind a connect: it changes only that list.
  async closeGift(eventId) {
    if (Number.isSafeInteger(eventId) && eventId > 0) {
      const { giftClosed } = await this.env.store.get(['giftClosed']);
      await this.env.store.set({ giftClosed: withId(giftClosed, eventId) });
    }
    return this.snapshot();
  }

  // giftShown tells the backend once that an event's card was in the
  // popup, for the team's count, as the app does (EventGiftState.shown):
  // only with the person's leave where the browser asks for it (sharing),
  // and again the next time the card shows when the call failed.
  async giftShown(eventId) {
    if (!Number.isSafeInteger(eventId) || eventId <= 0 || this.seeing.has(eventId)) return;
    this.seeing.add(eventId);
    try {
      const { deviceId, giftSeen } = await this.env.store.get(['deviceId', 'giftSeen']);
      if (typeof deviceId !== 'string' || !UUID_RE.test(deviceId)) return;
      if (idsOf(giftSeen).includes(eventId) || !(await this.sharing())) return;
      await this.env.api.giftSeen(deviceId, eventId, await this.givesPremium(eventId));
      const { giftSeen: now } = await this.env.store.get(['giftSeen']);
      await this.env.store.set({ giftSeen: withId(now, eventId) });
    } catch {
      // Not counted this time.
    } finally {
      this.seeing.delete(eventId);
    }
  }

  async setLanguage(code) {
    await this.env.store.set({ language: code || '' });
  }

  // setLocation keeps the location the person chose ('' for automatic) and,
  // while the browser is on or trying, connects again with it first. The
  // proxies of a place known by name only are asked for first, and nothing
  // that works is turned off before they are here.
  setLocation(label) {
    return this.serial(async () => {
      const before = await this.read();
      const pick = this.choice(before, typeof label === 'string' ? label : '');
      // A popup opened meanwhile reads that they are asked for (snapshot).
      // It is a time, because the browser may stop the background during
      // the call.
      await this.env.store.set({ ...pick, pickAsking: pick.pickWaits ? this.now() : 0 });
      const trying = before.wanted && before.status !== Status.NO_DATA && before.status !== Status.OTHER;
      try {
        if (!pick.pickWaits) {
          if (trying) await this.connectNow();
        } else if (before.status === Status.ON) {
          await this.refreshWhileOn(await this.deviceId());
        } else if (trying) {
          await this.connectNow();
        } else {
          await this.askForPick();
        }
      } finally {
        await this.env.store.set({ pickAsking: 0 });
      }
      return this.snapshot();
    });
  }

  // choice is what to store for a chosen label: its server, and whether its
  // proxies still have to come (pickWaits).
  choice(s, label) {
    if (!label) return { chosenLocation: '', pickedServerId: 0, pickWaits: false };
    const pick = { label, serverId: 0 };
    const used = inUse(s.route).find((p) => isPick(p, pick));
    // Of the servers in that place: the one that comes first in the rules
    // now, otherwise the first one that is not spare.
    const here = usable(s.proxies).filter((p) => isPick(p, pick));
    const proxy = here.find((p) => used && same(p, used)) || here.find((p) => p.spare !== true) || here[0];
    if (proxy) return { chosenLocation: label, pickedServerId: serverId(proxy.server_id), pickWaits: false };
    const name = namesOf(s.otherPlaces).find((l) => l.label === label);
    // Asked again: the place may not be among the names of the last answer.
    const again = s.chosenLocation === label ? serverId(s.pickedServerId) : 0;
    const id = name ? name.server_id : again;
    return { chosenLocation: label, pickedServerId: id, pickWaits: id > 0 };
  }

  // askForPick asks for the proxies of a chosen location while the browser
  // is off. Without an answer the choice waits for the next one.
  async askForPick() {
    const id = await this.deviceId();
    try {
      await this.register(id);
      await this.fetchConfigs(id);
    } catch {
      // The popup says that the location could not be loaded.
    }
    await this.resumeIfData();
  }

  // --- session events ------------------------------------------------------

  // sessions sends what the app and the Windows app send about a session:
  // "connected" once the browser is on, a "heartbeat" with the time since
  // then at least BEAT_MS after the one before while it stays on, and
  // "disconnected" with the session's length once it is not. A connect or
  // a recovery under way ("connecting") is part of the session it runs in.
  // The session is kept in storage, because the browser stops the
  // background whenever it is idle. Nothing is kept or sent unless the
  // backend's last answer turned the events on (sessionEvents) and the
  // person allowed technical data where the browser asks (shareTechnical);
  // when either says no, what waits is dropped.
  async sessions() {
    const s = await this.env.store.get(['status', 'error', 'session', 'sessionEvents', 'eventQueue']);
    const open = s.session && Number.isFinite(s.session.startedAt) ? s.session : null;
    if (s.sessionEvents !== true || !(await this.sharing())) {
      if (open || (Array.isArray(s.eventQueue) && s.eventQueue.length)) {
        await this.withQueue(() => ({ session: null, eventQueue: [] }));
      }
      return;
    }
    const now = this.now();
    const on = s.status === Status.ON;
    const rows = [];
    let session = open;
    // Not seen for GAP_MS: the session ended when it was last seen, and
    // the browser on now is on in a new one.
    if (session && now - session.aliveAt > GAP_MS) {
      rows.push(this.ended(session, session.aliveAt, 'asleep'));
      session = null;
    }
    if (!session && on) {
      rows.push(this.row('connected', now));
      session = { startedAt: now, beatAt: now };
    } else if (session && !on && s.status !== Status.CONNECTING) {
      rows.push(this.ended(session, now, endReason(s)));
      session = null;
    } else if (session && on && now - session.beatAt >= BEAT_MS) {
      rows.push(this.row('heartbeat', now, { duration_seconds: seconds(now - session.startedAt) }));
      session = { ...session, beatAt: now };
    }
    if (session) session = { ...session, aliveAt: now };
    if (session || open) {
      await this.withQueue((queue) => ({ session, eventQueue: [...queue, ...rows].slice(-EVENTS_KEPT) }));
    }
    this.send();
  }

  // started runs when the browser starts. A session still open is one that
  // ended when the browser closed: it ends when it was last seen. The proxy
  // setting outlives the browser, so a browser that was on is on again, in
  // a new session.
  started() {
    return this.serial(async () => {
      const { session } = await this.env.store.get(['session']);
      if (!session || !Number.isFinite(session.startedAt)) return;
      await this.withQueue((queue) => ({
        session: null,
        eventQueue: [...queue, this.ended(session, session.aliveAt, 'closed')].slice(-EVENTS_KEPT),
      }));
    });
  }

  // Whether the person lets the extension send technical data, where the
  // browser asks (background.js, shareTechnical). Not when it cannot say.
  async sharing() {
    return this.env.info.shareTechnical ? (await this.env.info.shareTechnical()) === true : true;
  }

  // One event as the app writes it (VpnEventReporter), without a server, a
  // door or a network: the backend reads a row that names a server as one
  // about that server's doors, which these proxies are not. A beat carries
  // no bytes, because an extension cannot count what its proxies carry.
  row(type, at, extra = {}) {
    return { type, app_version: this.env.info.version, platform: 'browser', client_ts: new Date(at).toISOString(), ...extra };
  }

  // The end of session at a time, and why (endReason). It is "disconnected"
  // whatever the reason, also when the proxies stopped carrying: the
  // backend reads a drop as a failure of the server it names, and these
  // rows name none.
  ended(session, at, reason) {
    return this.row('disconnected', at, {
      duration_seconds: seconds(at - session.startedAt),
      ...(reason && { diag: { reason } }),
    });
  }

  // Every change of the waiting events goes through this, one at a time,
  // because the sending runs beside the other work and changes them too. fn
  // gets the waiting events and returns the values to store.
  withQueue(fn) {
    const run = this.queueLock.then(async () => {
      const { eventQueue } = await this.env.store.get(['eventQueue']);
      await this.env.store.set(fn(Array.isArray(eventQueue) ? eventQueue : []));
    });
    this.queueLock = run.catch(() => {});
    return run;
  }

  // send sends the waiting events, EVENTS_PER_CALL in a call, oldest first,
  // through the rules in effect. One run at a time, beside the other work,
  // so a backend that is slow to answer holds nothing up. A failed call
  // keeps the events for the next try, after the next check, unless the
  // backend refuses them as they are (invalid). Then the rest of this run
  // goes one event at a time, and only an event refused on its own is
  // dropped, so one bad event does not take the others with it.
  send() {
    if (!this.sending) {
      this.sending = this.sendWaiting()
        .catch(() => {})
        .finally(() => {
          this.sending = null;
        });
    }
    return this.sending;
  }

  async sendWaiting() {
    const { deviceId, sessionEvents } = await this.env.store.get(['deviceId', 'sessionEvents']);
    if (sessionEvents !== true || typeof deviceId !== 'string' || !UUID_RE.test(deviceId)) return;
    let size = EVENTS_PER_CALL;
    for (let calls = 0; calls < CALLS_PER_SEND; calls++) {
      // Read again each round: events kept meanwhile are in storage.
      const { eventQueue } = await this.env.store.get(['eventQueue']);
      const batch = (Array.isArray(eventQueue) ? eventQueue : []).slice(0, size);
      if (!batch.length || !(await this.sharing())) return;
      try {
        await this.env.api.events(deviceId, batch, this.now());
      } catch (e) {
        if (!invalid(e)) return;
        if (batch.length > 1) {
          // Find the event it refuses: the rest go one by one.
          size = 1;
          continue;
        }
      }
      const sent = new Set(batch.map((e) => JSON.stringify(e)));
      await this.withQueue((queue) => ({ eventQueue: queue.filter((e) => !sent.has(JSON.stringify(e))) }));
    }
  }
}
