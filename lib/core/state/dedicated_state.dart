import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../api/api_client.dart';
import '../../api/config_service.dart';
import '../../api/device_service.dart';
import '../../api/server_clock.dart';
import '../../data/models/door_outbound.dart';
import '../../data/models/gift_event.dart';
import '../../data/models/psiphon_settings.dart';
import '../../data/models/server.dart';
import '../../data/models/server_location.dart';
import '../../data/models/variant_test.dart';
import '../../services/ping_service.dart';
import '../../utils/tls_fragment.dart';
import '../../utils/vless_link.dart';

/// This device's own servers, and the quota they are metered against.
///
/// These are not the community or official lists. Those are shared links,
/// handed out to whoever asks for them; this is a set provisioned for this
/// install alone, one client per reachable server, and it is what the app
/// connects through. The shared lists are the fallback for the case where
/// provisioning has not finished. They are not a fallback for a spent
/// allowance: the shared links are unmetered, so the home screen withholds
/// them while [isBlocked] is set.
///
/// The whole list is dialled: the connect flow, the standby doors and the
/// door checks read [servers] and [paths]. Your servers shows
/// [shownServers], which leaves out the ones the backend marks spare.
///
/// Nothing here needs an account. Provisioning is keyed on the device id,
/// so a fresh install has its own servers before it has a user.
class DedicatedState extends ChangeNotifier {
  DedicatedState({
    Future<SharedPreferences> Function()? prefs,
    DateTime Function()? now,
    @visibleForTesting
    Future<DedicatedConfigs> Function({bool? viaTunnel})? fetch,
    @visibleForTesting
    Future<DedicatedConfigs> Function(
      String deviceId, {
      bool? viaTunnel,
      int? pickedServerId,
    })?
    provision,
    @visibleForTesting DeviceService? deviceService,
    @visibleForTesting Duration Function()? giftEndWait,
    @visibleForTesting Duration Function()? refillWait,
  }) : _prefs = prefs ?? SharedPreferences.getInstance,
       _now = now ?? DateTime.now,
       _fetch = fetch,
       _provision = provision,
       _deviceService = deviceService ?? DeviceService(),
       _giftEndWait = giftEndWait ?? _randomGiftEndWait,
       _refillWait = refillWait ?? _randomRefillWait;

  /// How long a new install's first server list call waits for its
  /// register (DeviceService.registerFirst). After that the call goes out,
  /// and a 404 is recovered from ([_fetchProvisioning]). Without a limit, a
  /// phone the backend already knows (a reinstall: the flag and the kept
  /// servers are gone, the id is the same) and a line that cuts our API
  /// would both get their list later than when the two calls went out
  /// together.
  ///
  /// The time counts from the refresh, also on a phone that takes longer
  /// than this to say its id. The two calls then leave together. A phone
  /// the backend knows gets its list at once. A new one gets a 404 at about
  /// the time its register is answered, and asks again then.
  static const registerWait = Duration(seconds: 2);

  /// The longest wait, after a taken gift's event ends, before the servers
  /// are asked for again (_watchGiftEnd). Each phone waits a random part
  /// of it, so the phones that took the gift do not all call at once.
  static const giftEndSpread = Duration(minutes: 5);
  final Duration Function() _giftEndWait;

  static Duration _randomGiftEndWait() =>
      Duration(seconds: Random().nextInt(giftEndSpread.inSeconds + 1));

  /// The longest wait, after a spent allowance resets, before the servers
  /// are asked for again (_watchRefill). The reset is the same moment for
  /// everyone, so each phone waits a random part of this, and the phones
  /// whose allowance is spent do not all call in the same second.
  static const refillSpread = Duration(seconds: 30);
  final Duration Function() _refillWait;

  static Duration _randomRefillWait() =>
      Duration(milliseconds: Random().nextInt(refillSpread.inMilliseconds + 1));

  final DeviceService _deviceService;
  final PingService _pingService = PingService();
  final Future<SharedPreferences> Function() _prefs;
  final DateTime Function() _now;
  final Future<DedicatedConfigs> Function({bool? viaTunnel})? _fetch;
  final Future<DedicatedConfigs> Function(
    String deviceId, {
    bool? viaTunnel,
    int? pickedServerId,
  })?
  _provision;

  /// The server the tunnel is on now (VpnService.tunnelServerId), or null
  /// without one. Set at launch (main.dart).
  int? Function()? tunnelServerId;

  /// The backend's last answer, and when it came, kept for a launch that
  /// cannot reach the backend.
  ///
  /// Until 2026-10-11 this device's servers lived in memory only, so every
  /// launch had to fetch them, and a launch on a network that cuts our
  /// calls had none: the Connect button had only shared links behind it,
  /// or nothing. The servers themselves were fine; it was the call to us
  /// that failed. In the week before, 24 of 487 new phones in Iran never
  /// got their servers at all.
  static const prefSaved = 'fortiva_dedicated_saved';

  /// How old a kept answer may be and still be used. Older, the servers in
  /// it have probably moved, and the shared links do better.
  static const savedMaxAge = Duration(days: 30);

  /// Survives relaunches so the app comes back on the server the user left
  /// it on, rather than silently moving them to whichever one the backend
  /// happens to list first.
  static const _prefSelectedId = 'fortiva_dedicated_server_id';

  /// Whether the server under [_prefSelectedId] is one the user picked.
  /// See [selectedByUser].
  static const _prefSelectedByUser = 'fortiva_dedicated_server_by_user';

  /// The backend's id of the server the user picked by hand
  /// ([pickedServerId]).
  static const prefPickedId = 'fortiva_dedicated_picked_id';

  /// Whether that server is selected once an answer brings it
  /// ([_pickWaits]).
  static const prefPickWaits = 'fortiva_dedicated_pick_waits';

  List<String> _configs = [];
  List<Server> _servers = [];
  List<Server> _paths = [];
  Server? _selectedServer;
  bool _byUser = false;
  Set<int> _spares = const {};
  List<ServerLocation> _locations = const [];

  /// Whether an answer had a field of an offer
  /// ([DedicatedConfigs.hasOffer]), in this run or in the one that kept the
  /// servers this one started with.
  bool _offered = false;
  QuotaStatus? _quota;
  bool _isLoading = false;
  String? _errorMessage;
  TestPointConfig? _testPoint;
  DoorPairCheck? _doorPair;
  List<VariantTest> _variantTests = const [];
  VariantTestParams? _variantTestParams;
  bool? _psiphon;
  GiftEvent? _giftEvent;

  final Map<String, int> _pingResults = {};
  final Set<String> _pinging = {};
  bool _isPingingAll = false;

  List<String> get configs => List.unmodifiable(_configs);

  /// This device's servers, in the order the backend returned them.
  List<Server> get servers => List.unmodifiable(_servers);

  /// The servers the screens list, in the order of [servers]: every one the
  /// backend does not mark spare ([DedicatedPath.spare]). The selected
  /// server, the picked one and the one the tunnel is on are always listed,
  /// whether or not the tunnel is up. All of [servers] when that leaves
  /// none.
  ///
  /// For the screens only. What is dialled and checked is [paths].
  List<Server> get shownServers {
    final all = servers;
    if (_spares.isEmpty) return all;
    final selected = selectedServer;
    final tunnel = tunnelServerId?.call();
    bool shown(Server s) =>
        !_spares.contains(s.serverId) ||
        s.id == selected?.id ||
        s.serverId == _pickedId ||
        s.serverId == tunnel;
    final some = all.where(shown).toList();
    return some.isEmpty ? all : List.unmodifiable(some);
  }

  /// Other places this device may pick, none of them in [servers]. A pick
  /// of one goes through [pickLocation].
  List<ServerLocation> get locations => List.unmodifiable(_locations);

  /// Every door of every server, in the order the backend says to try
  /// them for the network the last refresh came from. This is what the
  /// connect button walks; [servers] is what the servers screen shows.
  /// Falls back to one path per server, with no door, on a backend that
  /// predates doors.
  List<Server> get paths => List.unmodifiable(_paths);

  /// The one the app connects through, or null before provisioning lands.
  Server? get selectedServer => _selectedServer;

  /// Whether [selectedServer] is one the user picked: on the servers
  /// screen, or from the error bar's offer of it. False for the backend's
  /// first server, and for one the connect flow moved the selection to
  /// because a tap landed there.
  ///
  /// Only a picked server has its doors tried first (dialServer). The
  /// others keep the backend's door order, which puts the doors that work
  /// on the phone's carrier first. Up to 1.7.0 every server the flow moved
  /// to was kept like a pick, and every later tap checked all of its doors
  /// before any other server's, even when that server's IPv4 addresses
  /// rarely passed on the phone's carrier and another server's mostly did.
  /// Some of those taps failed.
  bool get selectedByUser => _byUser && _selectedServer != null;

  /// The backend's id of the server the user picked by hand last, or null
  /// without a pick. Every call for the servers names it
  /// (ConfigService.getDedicatedConfigs), so that the answer holds it.
  ///
  /// Not the same as [selectedByUser]: a tap that lands on another server
  /// moves the selection there and leaves the pick, and so does an answer
  /// without the picked server. Only another pick, an answer that says the
  /// device cannot have it ([PickAnswer.no]) or an account deletion ends it.
  int? get pickedServerId => _pickedId;
  int? _pickedId;

  /// Where the pick is, when it was one of [locations]. The place stays on
  /// the list until its link is here ([_keepingPicked]).
  ServerLocation? _pickedPlace;

  /// Whether the pick is not the selection only because no answer has
  /// brought its server yet, so another server stands in for it. The answer
  /// that brings it selects it ([_adoptConfigs]), unless the user or a
  /// connect has moved the selection since ([select]).
  bool _pickWaits = false;

  /// Whether this run knows the pick: read from the phone, or changed by
  /// the user since. What is read later then changes nothing.
  bool _pickKnown = false;

  /// Whether [server] is the user's pick ([pickedServerId]), as the servers
  /// screen marks it. Never before an answer had a field of an offer
  /// ([_offered]): until then the screen works as it did before there were
  /// any.
  bool isPicked(Server server) =>
      _offered && server.serverId != null && server.serverId == _pickedId;

  /// A spent allowance that has refilled by its reset time while the
  /// backend could not be asked reads as refilled: nothing used, nothing
  /// blocked (see [_refilled]).
  ///
  /// Once the taken gift's event has ended, the allowance no longer names
  /// the gift: the backend stops adding it then, and the next answer says
  /// so (see [_watchGiftEnd]).
  QuotaStatus? get quota {
    var quota = _quota;
    if (quota != null && quota.eventGiftBytes > 0 && _giftEnded) {
      quota = quota.withoutEventGiftPart;
    }
    if (quota == null || !_refilled) return quota;
    return QuotaStatus(
      unlimited: quota.unlimited,
      limitBytes: quota.limitBytes,
      usedBytes: 0,
      remainingBytes: quota.limitBytes,
      blocked: false,
      bonusBytes: quota.bonusBytes,
      eventGiftBytes: quota.eventGiftBytes,
    );
  }

  /// An event's gift for this device (Home's gift card), from the last
  /// answer that came, fresh or kept from an earlier run. Null once its
  /// end has passed on the backend's clock (ServerClock), so a kept answer
  /// never shows a gift that has ended, and null while there is none.
  GiftEvent? get giftEvent => _giftEnded ? null : _giftEvent;

  /// Whether the gift of the last answer has ended on the backend's clock.
  bool get _giftEnded {
    final gift = _giftEvent;
    return gift != null && !gift.endsAt.isAfter(ServerClock.notBefore(_now()));
  }

  /// How many calls for this device's servers this run has sent. With
  /// [giftFrom] it tells an answer to a call sent after a change on the
  /// backend, such as a gift taken (EventGiftState), from an answer made
  /// before it.
  int get fetchesSent => _fetchesSent;
  int _fetchesSent = 0;

  /// Which call brought [giftEvent]: its number in [fetchesSent], or 0 for
  /// an answer kept from an earlier run.
  int get giftFrom => _giftFrom;
  int _giftFrom = 0;

  /// [fetchesSent] when [adoptQuota] last took an allowance. The answer to
  /// a call sent before then may have been made before that allowance, so
  /// it does not replace it.
  int _quotaAdoptedAt = 0;

  /// How many times this run has started a new account ([reset]). Unlike
  /// [generation], a deletion that failed ([keepAccount]) leaves it as it
  /// was.
  int get accounts => _accounts;
  int _accounts = 0;

  /// Set when the backend says this phone is a test point.
  TestPointConfig? get testPoint => _testPoint;

  /// Set while this phone's carrier has a paired door test. Only from a
  /// fresh answer: a kept one may name a test that has ended.
  DoorPairCheck? get doorPair => _doorPair;

  /// Variants of this device's doors to check in the background, from the
  /// last fresh answer (VariantTester). Never from a kept answer, whose
  /// tests are past their deadline or already tried. Empty while the
  /// backend's variant tests are off.
  List<VariantTest> get variantTests => _variantTests;

  /// How [variantTests] are run, from the same answer. Null when it said
  /// nothing usable, which runs none.
  VariantTestParams? get variantTestParams => _variantTestParams;

  /// Bumped by [forgetAccount] and [reset]. Anything read from this state
  /// before the number changed belongs to an account whose deletion has
  /// started since.
  int get generation => _generation;

  /// Whether the backend lets this device use the backup network, from the
  /// last /configs/dedicated answer that said, in this run or kept from an
  /// earlier one. Null when no answer has said yet. See PsiphonSettings.
  bool? get psiphon => _psiphon;

  /// What the connect flow reads before it dials the backup network.
  PsiphonDevice get psiphonDevice => PsiphonDevice(
    allowed: _psiphon,
    blocked: isBlocked,
    quota: quota,
    quotaFresh: _quotaFresh,
  );

  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  /// Whether the last refresh got no answer from the backend.
  bool get lastRefreshFailed => _lastRefreshFailed;
  bool _lastRefreshFailed = false;

  /// Whether the last refresh ended without this device's doors, for a
  /// reason a later call can mend: no answer ([lastRefreshFailed]), a 404
  /// from a backend that did not know the device yet, a server error such
  /// as the 503 of a call that waited on another one, or an answer with no
  /// doors while the allowance is not spent. A 404 or server error counts
  /// only while the phone holds no doors, kept or not. A tunnel that comes
  /// up after one is a new way to ask (askOwnServersAgain).
  ///
  /// Before 2.9.0 only no answer counted. A new install whose first call
  /// came back with a 404 or no doors stayed on the stand-in link its tap
  /// found, and asked for its doors again only at its next tap or 45
  /// minutes into the session (DoorRefresh).
  bool get lastRefreshMissed => _lastRefreshMissed;
  bool _lastRefreshMissed = false;

  /// Whether the last refresh ended without an answer to read the
  /// allowance from: no answer, as [lastRefreshFailed], or one with an
  /// error status. The connect flow asks again after one (askAllowance).
  bool get lastRefreshErred => _lastRefreshErred;
  bool _lastRefreshErred = false;

  /// Whether the servers in memory are the ones an earlier run kept, and
  /// no refresh in this run has replaced them yet.
  bool get fromSaved => _fromSaved;
  bool _fromSaved = false;

  Future<void>? _restoring;

  /// Whether the allowance in memory is the backend's answer to the last
  /// refresh. False for a kept one and after any refresh that did not get
  /// an answer with configs, whatever its status: a 502 at the reset time
  /// must not hold a spent allowance in force.
  bool _quotaFresh = false;

  /// Set by [forgetAccount] until [reset] or [keepAccount]: no answer is
  /// taken up or kept on the phone while an account deletion runs.
  bool _forgetting = false;

  /// Set once the phone holds an answer for these servers, from this run
  /// or kept from an earlier one: the backend knew the device then. Until
  /// it is set, the call for them first waits for a register
  /// (DeviceService.registerFirst). Cleared by [reset].
  bool _answered = false;

  /// The last answer taken up, so the next one can keep a server of it
  /// ([_keepingPicked]). With the servers it was given that way.
  DedicatedConfigs? _answer;

  /// The last run of [pickLocation], until it ends, and the one whose place
  /// the backend said no to ([PickAnswer.no]). A run counts only while its
  /// place is the pick, so any newer pick ends it.
  Object? _asking;
  Object? _refused;

  /// The pick the call for the servers named that is on its way, or that
  /// ended last.
  int? _named;

  /// Bumped by [reset]. An answer that arrives for an earlier generation
  /// belongs to an account that was deleted meanwhile, and is dropped.
  int _generation = 0;

  bool get hasConfigs => _configs.isNotEmpty;

  /// Whether the device has servers of its own to connect through.
  bool get hasServers => _servers.isNotEmpty;

  /// True when the server withheld configs because the window is spent.
  ///
  /// The server returns an empty list in that case rather than links plus
  /// a flag, so that a client which ignored the flag could not keep using
  /// credentials it is no longer entitled to.
  ///
  bool get isBlocked => quota?.blocked ?? false;

  /// Whether the spent allowance in memory has refilled by its reset time,
  /// when the backend could not be asked since.
  ///
  /// Only for an answer kept from an earlier run, or after a refresh that
  /// failed: a phone whose network cuts our calls would otherwise hold back
  /// every link until restarted. A fresh answer from the backend decides by
  /// itself, whatever this phone's clock says, so setting the clock ahead
  /// does not end a block. Compared on the backend's clock when an answer
  /// in this run has given it (ServerClock).
  bool get _refilled {
    final quota = _quota;
    if (quota == null || !quota.blocked) return false;
    if (_quotaFresh) return false;
    final resets = quota.resetsAt;
    return resets != null && !resets.isAfter(ServerClock.notBefore(_now()));
  }

  /// Latency in ms for one of this device's servers, -1 for a timeout,
  /// null when it has not been measured yet.
  int? pingFor(String serverId) => _pingResults[serverId];

  bool isPinging(String serverId) => _pinging.contains(serverId);

  bool get isPingingAll => _isPingingAll;

  /// Fetch (and on first call, provision) this device's servers.
  ///
  /// Safe on every launch — the endpoint is idempotent. [viaTunnel] says
  /// whether the request leaves through the tunnel; the backend orders
  /// the doors for the network it came from only when it did not.
  ///
  /// A call made while one is in flight waits for that one. The connect
  /// button asks for these servers before it falls back to a shared link,
  /// and returning at once would send it to that link a second before
  /// the answer arrived.
  Future<void> refresh({bool? viaTunnel}) => _refreshing ??= _refresh(
    viaTunnel,
  ).whenComplete(() => _refreshing = null);

  Future<void>? _refreshing;

  /// [refresh] once any call on its way has ended, for a change the
  /// backend has just made, such as a gift taken: a call on its way may
  /// bring an answer made before the change. Never throws.
  Future<void> refreshAfter() async {
    final running = _refreshing;
    if (running != null) {
      try {
        await running;
      } catch (_) {
        // That call's failure is not this one's.
      }
    }
    try {
      await refresh();
    } catch (e) {
      debugPrint('DedicatedState: refresh after a change failed ($e)');
    }
  }

  Future<void> _refresh(bool? viaTunnel) async {
    _named = null;
    // While an account deletion runs, no request goes out: one for the old
    // device id would get a 404, register it again and provision servers
    // for it that this phone could never name or delete.
    if (_forgetting) return;
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    // The kept answer first, so the servers are there while the fetch runs
    // and stay there if it fails.
    await restoreSaved();
    final generation = _generation;
    try {
      final fetch = _fetch;
      if (fetch == null && !_answered) {
        // A new install: see _fetchProvisioning. The register goes on
        // after the wait ends.
        await _deviceService.registerFirst().timeout(
          registerWait,
          onTimeout: () {},
        );
        // An account deletion started meanwhile: no call for the old id.
        if (generation != _generation || _forgetting) return;
      }
      final deviceId = fetch != null ? '' : await _deviceService.getDeviceId();
      // Read last, so the call names the pick as it is when it leaves.
      final asked = _named = _pickedId;
      // The tile of a place that did not load says it is being asked for.
      if (asked != null && _byId(asked) == null) notifyListeners();
      // Counted before the call leaves, so no call sent after a change on
      // the backend is ever taken for one sent before it.
      final sent = ++_fetchesSent;
      final answer = fetch != null
          ? await fetch(viaTunnel: viaTunnel)
          : await _fetchProvisioning(
              deviceId,
              viaTunnel: viaTunnel,
              pickedServerId: asked,
            );
      // The account was deleted while this was on its way.
      if (generation != _generation || _forgetting) return;
      _answered = true;
      _offered |= answer.hasOffer;
      final wanted = _asking == null ? null : _pickedId;
      _hearPick(answer, asked);
      final result = _keepingPicked(answer, asked, wanted);
      // An allowance taken from a newer answer meanwhile (adoptQuota)
      // stays: this one may have been made before it. It is kept on the
      // phone with this answer (_save), so a launch before the next answer
      // does not show the allowance from before a claim or a purchase.
      final adopted = sent > _quotaAdoptedAt ? null : _quota;
      if (adopted == null) _quota = result.quota;
      _giftEvent = result.giftEvent;
      _giftFrom = sent;
      _watchGiftEnd();
      _testPoint = result.testPoint;
      _variantTests = result.variantTests;
      _variantTestParams = result.variantTestParams;
      // An answer from a backend older than the field keeps what an
      // earlier answer said. So does an answer with the allowance spent:
      // the backend says no to every blocked device, and that no would
      // outlast the block on a phone that cannot ask again once the
      // allowance refills. The block keeps the network off meanwhile
      // (isBlocked).
      if (!result.quota.blocked) _psiphon = result.psiphon ?? _psiphon;
      await _adoptConfigs(result.configs, result.paths, fresh: true);
      if (generation != _generation) return;
      _adoptPaths(result.paths);
      // Set with the doors, never before them: the pair names one of
      // them, and the await above would leave a reader the new pair with
      // the old doors (ConnectFlow._sweepAfter).
      _doorPair = result.doorPair;
      _adoptOffer(result);
      _fromSaved = false;
      _lastRefreshFailed = false;
      // The backend withholds every door while the allowance is spent, and
      // asking again changes nothing until it refills.
      _lastRefreshMissed =
          answer.configs.isEmpty &&
          answer.paths.isEmpty &&
          !answer.quota.blocked;
      _lastRefreshErred = false;
      _quotaFresh = true;
      _watchRefill();
      unawaited(_save(result, generation, psiphon: _psiphon, quota: adopted));
    } on ApiException catch (e) {
      _quotaFresh = false;
      _errorMessage = e.message;
      // An answer of any status came from the backend: it was reached.
      _lastRefreshFailed = e.statusCode == 0;
      // Not a refusal such as a 429, which asking again at once only
      // repeats. Nor a 404 or server error on a phone that still holds
      // its doors: those stay, and a busy backend would get a call from
      // every phone that connects (DoorRefresh asks later).
      _lastRefreshMissed =
          _lastRefreshFailed ||
          (!hasServers && (e.isNotFound || e.isServerError));
      _lastRefreshErred = true;
    } catch (e) {
      _quotaFresh = false;
      _errorMessage = 'Could not load your servers. Check your connection.';
      _lastRefreshFailed = true;
      _lastRefreshMissed = true;
      _lastRefreshErred = true;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Show the servers an earlier run kept, while none are in memory. Once
  /// per run; [refresh] runs it first.
  ///
  /// The pick is read before them, so the first call for the servers names
  /// it even when no servers were kept.
  Future<void> restoreSaved() =>
      _restoring ??= _readPick().then((_) => _restoreSaved());

  Future<void> _restoreSaved() async {
    if (_servers.isNotEmpty || _quota != null) return;
    final generation = _generation;
    try {
      final prefs = await _prefs();
      final raw = prefs.getString(prefSaved);
      if (raw == null) return;
      // Kept by a build from before DeviceService.prefRegistered, so the
      // first launch after an update does not wait for a register.
      if (generation == _generation) _answered = true;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      if (generation == _generation && decoded['offered'] == true) {
        _offered = true;
      }
      final at = DateTime.tryParse('${decoded['at']}');
      final body = decoded['body'];
      if (at == null || body is! Map) return;
      if (_now().difference(at) > savedMaxAge) return;
      final saved = DedicatedConfigs.fromJson(body.cast<String, dynamic>());
      // Read before the checks below, which can set the rest of the answer
      // aside: whether this device may use the backup network does not
      // depend on its allowance. A kept answer carries what the last
      // answer without a spent allowance said (_save). A fresh answer that
      // came meanwhile wins.
      if (generation == _generation) _psiphon ??= saved.psiphon;
      // A spent allowance whose refill time has passed is no longer true,
      // and it would hold the shared links back from a phone that cannot
      // ask again.
      final resets = saved.quota.resetsAt;
      if (saved.quota.blocked && (resets == null || resets.isBefore(_now()))) {
        return;
      }
      // Something newer arrived during the read, or the account is gone.
      if (_servers.isNotEmpty || _quota != null) return;
      if (generation != _generation) return;
      _quota = saved.quota;
      _giftEvent = saved.giftEvent;
      _giftFrom = 0;
      _watchGiftEnd();
      await _adoptConfigs(saved.configs, saved.paths);
      if (generation != _generation) return;
      _adoptPaths(saved.paths, kept: true);
      _adoptOffer(saved);
      _fromSaved = true;
      _watchRefill();
      notifyListeners();
    } catch (e) {
      debugPrint('DedicatedState: could not read the kept servers ($e)');
    }
  }

  /// Keep [result] for a launch that cannot reach the backend, with
  /// [psiphon], the backup network's answer as this phone holds it, in
  /// place of the one the answer carried ([_refresh]), and with [quota],
  /// when given, in place of the answer's allowance: one taken from a
  /// newer answer ([adoptQuota]).
  Future<void> _save(
    DedicatedConfigs result,
    int generation, {
    bool? psiphon,
    QuotaStatus? quota,
  }) async {
    final raw = result.raw;
    if (raw == null) return;
    // Variant tests are not kept: each is checked once, from the answer
    // that handed it out. The doors' own outbounds are kept with the doors.
    // The google block is not kept either. The backend still sends it for
    // old builds, and this build reads nothing from it. Nor is what the
    // answer said about the pick, which was about that one call.
    final body = {...raw}
      ..remove('psiphon')
      ..remove('pick')
      ..remove('variant_tests')
      ..remove('variant_test_params')
      ..remove('google');
    if (psiphon != null) body['psiphon'] = psiphon;
    if (quota != null) body['quota'] = quota.toJson();
    try {
      final prefs = await _prefs();
      // The account was deleted while this was on its way.
      if (generation != _generation || _forgetting) return;
      await prefs.setString(
        prefSaved,
        jsonEncode({
          'at': _now().toUtc().toIso8601String(),
          // For a launch whose answers have no field of an offer.
          if (_offered) 'offered': true,
          'body': body,
        }),
      );
    } catch (e) {
      debugPrint('DedicatedState: could not keep the servers ($e)');
    }
  }

  /// Ask for the device's configs, registering it first if the backend has
  /// never seen it.
  ///
  /// The provisioning endpoint 404s for an unregistered device, and
  /// registration is fired at launch without being awaited. So until the
  /// phone knows the backend has the device, [_refresh] first waits for a
  /// register that does not wait for the install source
  /// (DeviceService.registerFirst). A 404 that comes all the same, because
  /// that register took longer than [registerWait] or failed, or because the
  /// backend lost the device, is recovered from rather than reported: it
  /// costs the app the servers it connects through. The servers are asked
  /// for once more at the first answer to a register since the call left,
  /// whichever register it is for (DeviceService.registerAfter404).
  Future<DedicatedConfigs> _fetchProvisioning(
    String deviceId, {
    bool? viaTunnel,
    int? pickedServerId,
  }) async {
    final generation = _generation;
    final provision = _provision ?? ConfigService().getDedicatedConfigs;
    final registers = _deviceService.registersAnswered;
    try {
      return await provision(
        deviceId,
        viaTunnel: viaTunnel,
        pickedServerId: pickedServerId,
      );
    } on ApiException catch (e) {
      if (!e.isNotFound) rethrow;
      // The 404 may be the account deletion that started meanwhile: never
      // register a device that is being deleted, or servers would be
      // provisioned for an id nobody can name or delete again.
      if (_forgetting || generation != _generation) rethrow;
      await _deviceService.registerAfter404(registers);
      // The deletion can have started during the register too.
      if (_forgetting || generation != _generation) rethrow;
      return provision(
        deviceId,
        viaTunnel: viaTunnel,
        pickedServerId: pickedServerId,
      );
    }
  }

  /// Read the pick an earlier run saved. A pick made meanwhile wins.
  Future<void> _readPick() async {
    if (_pickKnown) return;
    final generation = _generation;
    try {
      final prefs = await _prefs();
      if (_pickKnown || generation != _generation) return;
      _pickedId = Server.backendId(prefs.get(prefPickedId));
      _pickWaits = _pickedId != null && prefs.get(prefPickWaits) == true;
      _pickKnown = true;
    } catch (e) {
      debugPrint('DedicatedState: could not read the pick ($e)');
    }
  }

  /// Forget the pick when [answer], to a call that named [asked], says this
  /// device cannot have it. A pick made since the call went out stays.
  ///
  /// The server before it that the user had picked too, and that is still
  /// selected, is the pick again: the one refused never took its place.
  void _hearPick(DedicatedConfigs answer, int? asked) {
    if (answer.pick != PickAnswer.no || asked == null) return;
    if (_pickedId != asked) return;
    _refused = _asking;
    final before = _byUser ? _selectedServer?.serverId : null;
    if (before == null || before == asked) {
      _forgetPick();
    } else {
      _setPick(before);
    }
  }

  /// [answer], to a call that named [asked], with the servers the user would
  /// miss kept as the last answer held them, when it has none of them:
  ///
  /// * the pick, unless the answer says no to it. The answer then says
  ///   later, or nothing, and the links the phone has are still good;
  /// * the server the tunnel is on, also one the answer says no to;
  /// * the selected server, when [wanted], the place [pickLocation] is
  ///   asking for, did not come. So a place that does not load never takes
  ///   away the one that works. The answers after it can.
  ///
  /// The place the user picked stays among the other places for as long as
  /// its link is not here, so its tile can say so and ask again. Not when
  /// the answer names that city with another server.
  ///
  /// Before an answer had a field of an offer only the server the tunnel is
  /// on is kept: the rest of each answer is the whole list. A server lent to
  /// a phone can leave its list while the phone is connected to it, and the
  /// home card then named another server than the one in use. No server is
  /// kept when the allowance is spent, because no link may outlast it.
  DedicatedConfigs _keepingPicked(
    DedicatedConfigs answer,
    int? asked,
    int? wanted,
  ) {
    final before = _answer;
    if (before == null) return answer;
    var result = answer;
    if (!answer.quota.blocked) {
      final given = {for (final p in answer.paths) p.serverId};
      final tunnel = tunnelServerId?.call();
      final keep = <int>{
        if (_offered) ?_pickedId,
        if (_offered && wanted != null && !given.contains(wanted))
          ?_selectedServer?.serverId,
      };
      if (answer.pick == PickAnswer.no) keep.remove(asked);
      if (tunnel != null) keep.add(tunnel);
      keep.removeAll(given);
      if (keep.isNotEmpty) result = answer.withServersOf(before, keep);
    }
    if (!_offered) return result;
    final place = _pickedPlace;
    if (place == null ||
        result.paths.any((p) => p.serverId == place.serverId) ||
        result.locations.any(place.isSamePlace)) {
      return result;
    }
    return result.withPlace(place);
  }

  /// Take up which servers of [answer] are spare and which other places it
  /// names. A server is spare only when every door of it says so. A place
  /// that has a server in the list is not another place.
  void _adoptOffer(DedicatedConfigs answer) {
    _answer = answer;
    final spare = {
      for (final p in answer.paths)
        if (p.spare) p.serverId,
    };
    for (final p in answer.paths) {
      if (!p.spare) spare.remove(p.serverId);
    }
    _spares = spare;
    bool listed(ServerLocation place) =>
        _servers.any((s) => s.serverId == place.serverId || place.isPlaceOf(s));
    _locations = [
      for (final place in answer.locations)
        if (!listed(place)) place,
    ];
    // Picked in an earlier run.
    _pickedPlace ??= answer.locations
        .where((l) => l.serverId == _pickedId)
        .firstOrNull;
  }

  /// What a refresh does with the backend's answer, for tests that have
  /// no backend.
  @visibleForTesting
  Future<void> adoptForTest(
    List<String> configs,
    List<DedicatedPath> paths,
  ) async {
    await _adoptConfigs(configs, paths);
    _adoptPaths(paths);
  }

  /// [kept] is true for an answer an earlier run kept ([_restoreSaved]).
  /// Its doors are adopted as not busy ([Server.busy]) and not to be
  /// emptied ([Server.drain]): which server was busy is a reading of that
  /// moment, and a kept answer can be a day old.
  void _adoptPaths(List<DedicatedPath> paths, {bool kept = false}) {
    TlsFragment.doorSpec = _doorSplit(paths);
    DoorOutbounds.adopt({
      for (final p in paths)
        if (p.outbound != null && p.uri.isNotEmpty) p.uri: p.outbound!,
    });
    if (paths.isEmpty) {
      // A backend without doors: each server's one link is its one path.
      _paths = List.of(_servers);
      return;
    }
    _paths = [
      for (var i = 0; i < paths.length; i++)
        Server.fromDedicatedPath(
          uri: paths[i].uri,
          door: paths[i].door,
          doorLabel: paths[i].label,
          serverId: paths[i].serverId,
          penaltyMs: paths[i].penaltyMs,
          busy: !kept && paths[i].busy,
          drain: !kept && paths[i].drain,
          index: i,
        ),
    ];
  }

  /// The split the backend wrote into this phone's TLS door links, when
  /// the core can use it; null otherwise. See [TlsFragment.doorSpec].
  ///
  /// A door named `...-tls` is one the backend writes its splits into
  /// (is_tls_door in door_experiments.py), and it writes the same value
  /// into all of them. `off` and the ech and ff arms (which carry
  /// `fragment=off`) give null: those links dial through no splitter, so
  /// the tests keep the app's split.
  static String? _doorSplit(List<DedicatedPath> paths) {
    for (final p in paths) {
      if (!p.door.endsWith('-tls')) continue;
      final value = VlessLink.param(p.uri, 'fragment');
      if (value == null) continue;
      return TlsFragment.usable(value) ? value.trim() : null;
    }
    return null;
  }

  /// [paths] lend each server its backend id. A server's link is its first
  /// door's link, so the path with the same link is that server. With the
  /// id, the server the user chose is known to be the same server as any
  /// of its doors, whatever address each one is dialled at.
  ///
  /// [fresh] is true for an answer of this run ([_refresh]). Only one of
  /// those selects a pick that waits: at a launch the app does not know yet
  /// which server the tunnel is on.
  Future<void> _adoptConfigs(
    List<String> configs,
    List<DedicatedPath> paths, {
    bool fresh = false,
  }) async {
    _configs = configs;
    final ids = {
      for (final p in paths)
        if (p.serverId > 0 && p.uri.isNotEmpty) p.uri: p.serverId,
    };
    _servers = [
      for (var i = 0; i < configs.length; i++)
        Server.fromDedicatedUri(
          configs[i],
          index: i,
        ).copyWith(serverId: ids[configs[i]]),
    ];

    // A server that has dropped off the fleet must not leave its latency
    // behind, or the list shows a reading for something that is gone.
    final live = _servers.map((s) => s.id).toSet();
    _pingResults.removeWhere((id, _) => !live.contains(id));

    if (_servers.isEmpty) {
      _selectedServer = null;
      _byUser = false;
      return;
    }

    final stored = _selectedServer == null ? await _storedSelection() : null;
    // A selection made while storage was read wins over what it held.
    final current = _selectedServer;
    if (current == null) _byUser = _storedIsPick(stored);
    final wanted = current?.id ?? stored?.id;
    // A picked server is also known by its id on the backend: the id above
    // is the address its first door reaches, which a later answer can give
    // another of.
    final came = fresh ? _pickThatCame() : null;
    final kept =
        came ??
        _servers.where((s) => s.id == wanted).firstOrNull ??
        (_byUser ? _byId(current?.serverId) ?? _byId(_pickedId) : null);
    _selectedServer = kept ?? _servers.first;
    if (came != null) {
      _byUser = true;
      _persistSelection(came.id, byUser: true);
      _setPick(_pickedId);
    } else if (kept == null) {
      // A picked server that is not listed is not the selection any more. It
      // stays the pick (pickedServerId), and the stored selection stays too.
      // The first server stands in for it.
      if (_byUser && _offered && _pickedId != null) {
        _setPick(_pickedId, place: _pickedPlace, waits: true);
      }
      _byUser = false;
    }
    // A pick saved by a build that kept no id for it.
    final id = kept?.serverId;
    if (_byUser && _pickedId == null && id != null) _setPick(id);
  }

  /// The pick, when it was not in the list before and is now ([_pickWaits]).
  /// Null while the tunnel is on another server, because the home card names
  /// the selection, and while [pickLocation] runs, whose caller selects it.
  Server? _pickThatCame() {
    if (!_pickWaits || _asking != null) return null;
    final tunnel = tunnelServerId?.call();
    return tunnel == null || tunnel == _pickedId ? _byId(_pickedId) : null;
  }

  /// The entry of [servers] with the backend's [id]. Null without one.
  Server? _byId(int? id) =>
      id == null ? null : _servers.where((s) => s.serverId == id).firstOrNull;

  /// The selection an earlier run saved. Its by-user flag is null when the
  /// run was 1.7.0 or older, which saved no flag.
  Future<({String? id, bool? byUser})?> _storedSelection() async {
    try {
      final prefs = await _prefs();
      return (
        id: prefs.getString(_prefSelectedId),
        byUser: prefs.getBool(_prefSelectedByUser),
      );
    } catch (_) {
      return null;
    }
  }

  /// Whether the selection an earlier run saved was the user's pick.
  ///
  /// A selection saved by 1.7.0 or older has no flag. Those builds saved
  /// every server the connect flow moved to under the same key as a pick,
  /// so it counts as not picked: its doors keep the backend's order, and
  /// the door remembered for the network still goes first.
  ///
  /// On a device with Premium it counts as a pick, because a paying user
  /// must never be moved off a Premium server they chose. The phone cannot
  /// tell which of its servers are Premium ones: /configs/dedicated sends
  /// no tier, [Server.isPremium] is read only off the Official list, which
  /// leaves Premium servers out, and the locked list names them only to a
  /// device without Premium. So every old selection of a device with
  /// Premium stays a pick. The backend reports the allowance as unlimited
  /// only for such a device.
  /// [_quota] is already the answer being adopted: [_refresh] and
  /// [_restoreSaved] set it before they call [_adoptConfigs].
  bool _storedIsPick(({String? id, bool? byUser})? stored) {
    if (stored == null || stored.id == null) return false;
    return stored.byUser ?? (_quota?.unlimited ?? false);
  }

  /// Move this device onto one of its other servers.
  ///
  /// [server] can be one of a server's doors rather than its entry in
  /// [servers]: the connect flow follows the core onto another server's
  /// door. The entry for that server is what gets selected. A door's id
  /// matched no entry, so the servers screen marked no server, or the
  /// first one after a refresh, while the traffic went through another.
  ///
  /// [byUser] is false when the connect flow moved the selection because a
  /// tap landed on, or the core moved to, a door of [server]. The user did
  /// not pick it, and the next tap keeps the backend's door order instead
  /// of trying its doors first (see [selectedByUser]). A server the user
  /// picked stays picked until a tap lands on another one.
  void select(Server server, {bool byUser = true}) {
    if (!server.isDedicated) return;
    final entry =
        _servers.where((s) => s.sameServerAs(server)).firstOrNull ?? server;
    // A connect can land on the pick before an answer has selected it
    // ([_pickWaits]). It is the user's pick all the same.
    final picked = byUser || (_pickWaits && entry.serverId == _pickedId);
    _selectedServer = entry;
    _byUser = picked;
    if (picked) {
      _setPick(entry.serverId);
    } else if (_pickWaits) {
      _setPick(_pickedId, place: _pickedPlace);
    }
    notifyListeners();
    _persistSelection(entry.id, byUser: picked);
  }

  /// Make [id] the pick, or with null leave none, and save it. [place] is
  /// where it is, when its link has not come. [waits] is [_pickWaits].
  void _setPick(int? id, {ServerLocation? place, bool waits = false}) {
    _pickedId = id;
    _pickedPlace = place;
    _pickWaits = waits;
    _pickKnown = true;
    _write((prefs) async {
      if (id == null) {
        await prefs.remove(prefPickedId);
      } else {
        await prefs.setInt(prefPickedId, id);
      }
      if (waits) {
        await prefs.setBool(prefPickWaits, true);
      } else {
        await prefs.remove(prefPickWaits);
      }
    });
  }

  void _forgetPick() {
    _byUser = false;
    _setPick(null);
    // Or the next launch would take the stored selection for a pick.
    _write((prefs) => prefs.setBool(_prefSelectedByUser, false));
  }

  /// Whether [place] is the one the user picked. The list can name it with
  /// another server than the pick by now.
  bool _isPickedPlace(ServerLocation place) =>
      place.serverId == _pickedId ||
      (_pickedPlace?.isSamePlace(place) ?? false);

  /// Whether the link of [place], the user's pick, is being asked for now:
  /// by [pickLocation], or by any other call that names the pick.
  bool isAskingFor(ServerLocation place) =>
      _isPickedPlace(place) &&
      (_asking != null || (_isLoading && _named == _pickedId));

  /// Whether [place] is on the list of [locations] as the user's pick whose
  /// link has not come. The pick stays, and [pickLocation] asks again.
  bool couldNotLoad(ServerLocation place) =>
      _locations.any(place.isSamePlace) &&
      _isPickedPlace(place) &&
      !isAskingFor(place) &&
      _byId(_pickedId) == null;

  /// Pick [place], one of [locations], and ask for the servers again: the
  /// answer brings its link. Nothing is selected and no tunnel is touched
  /// here. The caller moves onto the server this returns.
  ///
  /// A call that is already on its way is waited for. The servers are asked
  /// for again unless that call named this pick too. A pick of another
  /// server or place meanwhile replaces this one, and so does a second pick
  /// of the same place.
  Future<LocationPick> pickLocation(ServerLocation place) async {
    // The list can name another server for the place by now.
    final now = _locations.where(place.isSamePlace).firstOrNull ?? place;
    final id = now.serverId;
    final asking = _asking = Object();
    _setPick(id, place: now, waits: true);
    notifyListeners();
    bool stands() => identical(_asking, asking) && _pickedId == id;
    var asked = false;
    while (_refreshing != null) {
      await _refreshing;
      asked = _named == id;
    }
    if (stands() && !asked && _byId(id) == null) await refresh();
    final wanted = stands();
    if (identical(_asking, asking)) {
      _asking = null;
      notifyListeners();
    }
    if (identical(_refused, asking)) return const LocationPick.refused();
    if (!wanted) return const LocationPick.replaced();
    final server = _byId(id);
    return server == null
        ? const LocationPick.notLoaded()
        : LocationPick.ready(server);
  }

  /// The chain of writes of the selection, so that two quick moves land in
  /// the order they were made. Exposed so a test can wait for the write it
  /// just triggered.
  @visibleForTesting
  Future<void> selectionWritten = Future<void>.value();

  /// Not awaited by the caller: failing to persist the choice costs the
  /// next launch its starting server, which is not worth blocking the move
  /// on.
  void _persistSelection(String id, {required bool byUser}) =>
      _write((prefs) async {
        await prefs.setString(_prefSelectedId, id);
        await prefs.setBool(_prefSelectedByUser, byUser);
      });

  void _write(Future<void> Function(SharedPreferences prefs) body) {
    selectionWritten = selectionWritten.then((_) async {
      try {
        await body(await _prefs());
      } catch (_) {
        // The choice still holds for this run.
      }
    });
  }

  /// Measure one server's latency through the tunnel core.
  Future<void> pingServer(Server server) async {
    if (_pinging.contains(server.id)) return;
    _pinging.add(server.id);
    notifyListeners();
    try {
      _pingResults[server.id] = await _pingService.pingServer(server);
    } finally {
      _pinging.remove(server.id);
      notifyListeners();
    }
  }

  /// Measure every server the screen lists ([shownServers]), one at a time.
  ///
  /// One at a time. [PingService.pingAllServers] says why.
  Future<void> pingAll() async {
    if (_isPingingAll || _servers.isEmpty) return;
    _isPingingAll = true;
    notifyListeners();
    try {
      await _pingService.pingAllServers(
        shownServers,
        onBeforePing: (id) {
          _pinging.add(id);
          notifyListeners();
        },
        onResult: (id, latencyMs) {
          _pinging.remove(id);
          _pingResults[id] = latencyMs;
          notifyListeners();
        },
      );
    } finally {
      _pinging.clear();
      _isPingingAll = false;
      notifyListeners();
    }
  }

  /// Take the allowance another answer carried, such as a redeemed key or
  /// a confirmed purchase, so the quota card shows it at once instead of
  /// after the next refresh. Callers refresh as well, because a device
  /// whose allowance was spent has no servers until the next fetch.
  ///
  /// An answer to a call sent before this one leaves it in place. Callers
  /// that need the servers use [refreshAfter], so a call goes out after it.
  ///
  /// The answer kept on the phone gets it at once ([_keepQuota]), so a
  /// launch before the next answer does not show the allowance from before.
  void adoptQuota(QuotaStatus quota) {
    _quota = quota;
    _quotaAdoptedAt = _fetchesSent;
    _watchRefill();
    notifyListeners();
    unawaited(_keepQuota(quota, _generation));
  }

  /// Put [quota] in the answer kept on the phone ([_save]) in place of its
  /// own allowance. The rest of that answer stays as it was, its time
  /// included, because its servers are no newer. Nothing is written when
  /// no answer is kept, or when the account was deleted meanwhile.
  Future<void> _keepQuota(QuotaStatus quota, int generation) async {
    try {
      final prefs = await _prefs();
      // The account was deleted while this was on its way.
      if (generation != _generation || _forgetting) return;
      final raw = prefs.getString(prefSaved);
      if (raw == null) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final body = decoded['body'];
      if (body is! Map) return;
      body['quota'] = quota.toJson();
      await prefs.setString(prefSaved, jsonEncode(decoded));
    } catch (e) {
      debugPrint('DedicatedState: could not keep the allowance ($e)');
    }
  }

  /// Wake the screens at the reset time of a spent allowance, so the button
  /// and the cards follow it without waiting for something else to change,
  /// and ask the backend again a random part of [refillSpread] later. A tap
  /// on Connect in between asks by itself.
  Timer? _refillTimer;

  void _watchRefill() {
    _refillTimer?.cancel();
    _refillTimer = null;
    final quota = _quota;
    final resets = quota?.resetsAt;
    if (quota == null || !quota.blocked || resets == null) return;
    final wait = resets.difference(ServerClock.notBefore(_now()));
    if (wait.isNegative) return;
    _refillTimer = Timer(wait + const Duration(seconds: 1), () {
      _refillTimer = null;
      notifyListeners();
      _refillTimer = Timer(_refillWait(), () {
        _refillTimer = null;
        unawaited(refresh());
      });
    });
  }

  /// Wakes the screens when the gift's event ends, so its card and its
  /// line go away then without waiting for something else to change. When
  /// the allowance holds the gift, the servers are asked for again a random
  /// part of [giftEndSpread] later, for the allowance without it.
  Timer? _giftEndTimer;

  void _watchGiftEnd() {
    _giftEndTimer?.cancel();
    _giftEndTimer = null;
    final gift = _giftEvent;
    if (gift == null) return;
    final wait = gift.endsAt.difference(ServerClock.notBefore(_now()));
    if (wait.isNegative) return;
    _giftEndTimer = Timer(wait + const Duration(seconds: 1), () {
      _giftEndTimer = null;
      notifyListeners();
      if (!(_quota?.hasEventGift ?? false)) return;
      _giftEndTimer = Timer(_giftEndWait(), () {
        _giftEndTimer = null;
        unawaited(refresh());
      });
    });
  }

  /// Drop any answer still on its way, before an account deletion starts
  /// clearing what this phone keeps. [reset] does the rest afterwards.
  void forgetAccount() {
    _generation++;
    _forgetting = true;
    _refillTimer?.cancel();
    _refillTimer = null;
  }

  /// The deletion [forgetAccount] was for did not happen: answers count
  /// again.
  void keepAccount() {
    _forgetting = false;
    // forgetAccount stopped the refill timer, and refreshes asked for
    // during the deletion went nowhere. One refresh covers both, and a
    // reset time that passed meanwhile.
    _watchRefill();
    notifyListeners();
    unawaited(refresh());
  }

  @override
  void dispose() {
    _refillTimer?.cancel();
    _giftEndTimer?.cancel();
    super.dispose();
  }

  /// Drop the provisioned servers and quota after account deletion.
  ///
  /// The VLESS clients behind these links have been removed from the
  /// panels, so holding on to them would leave the app offering
  /// credentials that no longer authenticate anywhere.
  ///
  /// In-memory only. The persisted choice of server is cleared by
  /// [AccountService], which owns the list of keys a deletion touches so
  /// that a single test can assert none was forgotten.
  void reset() {
    _generation++;
    _accounts++;
    _forgetting = false;
    _quotaFresh = false;
    // The next id is new to the backend.
    _answered = false;
    // A save that passed its checks just before this cannot outlive it.
    unawaited(
      _prefs()
          .then((prefs) => prefs.remove(prefSaved))
          .catchError((_) => false),
    );
    _refillTimer?.cancel();
    _refillTimer = null;
    _fromSaved = false;
    _lastRefreshFailed = false;
    _lastRefreshMissed = false;
    _lastRefreshErred = false;
    _configs = [];
    _servers = [];
    _paths = [];
    TlsFragment.doorSpec = null;
    DoorOutbounds.adopt(const {});
    _selectedServer = null;
    _byUser = false;
    _pickedId = null;
    _pickedPlace = null;
    _pickWaits = false;
    _pickKnown = true;
    _answer = null;
    _spares = const {};
    _locations = const [];
    _offered = false;
    _quota = null;
    _giftEvent = null;
    _giftFrom = 0;
    _giftEndTimer?.cancel();
    _giftEndTimer = null;
    _doorPair = null;
    _variantTests = const [];
    _variantTestParams = null;
    _psiphon = null;
    _errorMessage = null;
    _isLoading = false;
    _pingResults.clear();
    _pinging.clear();
    _isPingingAll = false;
    notifyListeners();
  }

  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }
}

/// How a pick of a place that was not in the list ended
/// ([DedicatedState.pickLocation]).
class LocationPick {
  /// The answer brought the server.
  const LocationPick.ready(Server this.server)
    : replaced = false,
      refused = false;

  /// No answer, or one without the server. The pick stays.
  const LocationPick.notLoaded()
    : server = null,
      replaced = false,
      refused = false;

  /// This device cannot have the server, and it is not the pick any more.
  const LocationPick.refused()
    : server = null,
      replaced = false,
      refused = true;

  /// The user picked again meanwhile.
  const LocationPick.replaced()
    : server = null,
      replaced = true,
      refused = false;

  final Server? server;
  final bool replaced;
  final bool refused;
}
