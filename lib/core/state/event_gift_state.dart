import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../api/device_identity.dart';
import '../../api/event_gift_service.dart';
import '../../data/models/gift_event.dart';
import '../../services/vpn_event_reporter.dart';
import 'dedicated_state.dart';

/// Takes an event's gift for a device. premiumDays says that its card
/// offered Premium days (GiftEvent.givesPremium).
typedef GiftClaimCall =
    Future<GiftClaim> Function(
      String deviceId,
      int eventId, {
      bool premiumDays,
    });

/// Says that a device's gift card was on screen. premiumDays as on
/// [GiftClaimCall].
typedef GiftSeenCall =
    Future<void> Function(String deviceId, int eventId, {bool premiumDays});

/// What Home's gift card shows, and the tap that takes the gift.
///
/// The event comes from the backend's answer for this device's servers
/// (DedicatedState.giftEvent). Nothing is added before the user taps the
/// card's button ([claim]): the backend adds the gift then, for every day
/// left until the event ends, or as Premium days after the ones a device
/// with Premium already has. The app writes no amount, date or gift of its
/// own.
///
/// Kept on the phone, by event id: the cards the user closed, so a closed
/// card stays a one-line row; the gifts taken, so the "gift added" line
/// shows also from an answer made before the tap, until an answer to a
/// call sent after it says otherwise; and the cards already reported as
/// seen.
class EventGiftState extends ChangeNotifier {
  EventGiftState({
    required DedicatedState dedicated,
    GiftClaimCall? claim,
    GiftSeenCall? seen,
    Future<void> Function(DateTime? until)? premiumExtended,
    Future<String> Function()? deviceId,
    Future<bool> Function()? sharing,
    Future<SharedPreferences> Function()? prefs,
  }) : _dedicated = dedicated,
       _claim = claim ?? EventGiftService().claim,
       _seen = seen ?? EventGiftService().seen,
       _premiumExtended = premiumExtended,
       _deviceId = deviceId ?? DeviceIdentity.instance.resolve,
       _sharingCheck = sharing,
       _prefs = prefs ?? SharedPreferences.getInstance {
    _account = dedicated.accounts;
    dedicated.addListener(_dedicatedChanged);
    ready = _load();
  }

  /// The ids of the events whose card the user closed.
  static const closedKey = 'event_gift_closed';

  /// The ids of the events whose gift this device took.
  static const claimedKey = 'event_gift_claimed';

  /// The ids of the events whose card was reported as seen.
  static const seenKey = 'event_gift_seen';

  /// How many ids each list keeps, newest last. An event runs for days and
  /// there is one at a time, so this is many months of them.
  static const keptIds = 20;

  final DedicatedState _dedicated;
  final GiftClaimCall _claim;
  final GiftSeenCall _seen;

  /// Told when a gift of Premium days is this device's, with the new end of
  /// its Premium when the claim's answer named it
  /// (BillingState.premiumExtended).
  final Future<void> Function(DateTime? until)? _premiumExtended;
  final Future<String> Function() _deviceId;
  final Future<bool> Function()? _sharingCheck;
  final Future<SharedPreferences> Function() _prefs;

  /// Done once the lists kept on the phone are read. No card shows before,
  /// so a card the user closed does not flash up at launch.
  late final Future<void> ready;
  bool _loaded = false;

  List<int> _closed = [];
  List<int> _claimed = [];
  List<int> _seenIds = [];

  /// Events whose end the backend gave as the reason it refused a claim
  /// in this run. Their card stays away for the run.
  final Set<int> _gone = {};

  /// Events the backend refused in this run for a reason that can pass
  /// (gifts off, not for this device, or a device it lost), each with
  /// DedicatedState.fetchesSent when the refusal came. An answer to a call
  /// sent after it that names the event offers it again
  /// ([_dedicatedChanged]), as on the browser extension and the router.
  final Map<int, int> _refusedAt = {};
  final Set<int> _seenSending = {};

  /// For each gift taken in this run, DedicatedState.fetchesSent when the
  /// claim's answer came. A gift in [_claimed] from an earlier run has
  /// none, and every call of this run came after it.
  final Map<int, int> _claimedAt = {};

  bool _claiming = false;
  int? _failedFor;
  int _account = 0;
  String? _language;
  bool _disposed = false;

  /// The event the card is about, or null while there is none: no event in
  /// the answer, its end passed, or the backend refused it in this run and
  /// no answer to a later call named it since. Marked claimed once this
  /// device took it, until an answer to a call sent after the claim says
  /// it has not ([_clearedSince]).
  GiftEvent? get event {
    if (!_loaded) return null;
    final gift = _dedicated.giftEvent;
    if (gift == null || _gone.contains(gift.id)) return null;
    if (_refusedAt.containsKey(gift.id)) return null;
    if (gift.claimed || !_claimed.contains(gift.id)) return gift;
    return _clearedSince(gift) ? gift : gift.asClaimed;
  }

  /// Whether [gift], held as not taken, comes from an answer to a call
  /// sent after this device took it. The backend's word then stands: the
  /// team cleared the claims of its test devices, for one.
  bool _clearedSince(GiftEvent gift) =>
      !gift.claimed && _dedicated.giftFrom > (_claimedAt[gift.id] ?? 0);

  /// Whether the card shows: an event not taken, whose card is open.
  bool get showsCard {
    final gift = event;
    return gift != null && !gift.claimed && !_closed.contains(gift.id);
  }

  /// Whether the one-line row that brings the gift back shows: the card
  /// was closed and the gift is not taken.
  bool get showsWaiting {
    final gift = event;
    return gift != null && !gift.claimed && _closed.contains(gift.id);
  }

  /// Whether the "gift added" line shows: the gift is taken and runs.
  bool get showsAdded => event?.claimed ?? false;

  /// Whether a claim is on its way. The button shows progress and takes no
  /// taps meanwhile.
  bool get claiming => _claiming;

  /// Whether the last claim of this event failed, and the card says to try
  /// again.
  bool get failed {
    final gift = event;
    return gift != null && _failedFor == gift.id;
  }

  /// Take the gift of [event]. Does nothing while a claim runs, and for a
  /// gift already taken.
  Future<void> claim() async {
    final gift = event;
    if (gift == null || gift.claimed || _claiming) return;
    final generation = _dedicated.generation;
    _claiming = true;
    _failedFor = null;
    _notify();
    GiftClaim result;
    try {
      final id = await _deviceId();
      result = await _claim(id, gift.id, premiumDays: gift.givesPremium);
    } catch (e) {
      debugPrint('EventGiftState: claim failed ($e)');
      result = const GiftClaim(GiftClaimOutcome.failed);
    }
    _claiming = false;
    // An account deletion started while the claim was on its way.
    if (generation != _dedicated.generation) {
      _notify();
      return;
    }
    switch (result.outcome) {
      case GiftClaimOutcome.added:
        _took(gift.id);
        // Premium days add nothing to the day's data.
        final quota = gift.givesPremium ? null : result.quota;
        if (quota != null) _dedicated.adoptQuota(quota);
        if (gift.givesPremium) unawaited(_extendPremium(result.premiumUntil));
        unawaited(_dedicated.refreshAfter());
      case GiftClaimOutcome.already:
        _took(gift.id);
        if (gift.givesPremium) unawaited(_extendPremium(null));
        unawaited(_dedicated.refreshAfter());
      case GiftClaimOutcome.ended:
        _gone.add(gift.id);
      case GiftClaimOutcome.notEligible:
      case GiftClaimOutcome.off:
        _refusedAt[gift.id] = _dedicated.fetchesSent;
      case GiftClaimOutcome.failed:
        _failedFor = gift.id;
    }
    _notify();
  }

  Future<void> _extendPremium(DateTime? until) async {
    try {
      await _premiumExtended?.call(until);
    } catch (e) {
      debugPrint('EventGiftState: could not load Premium again ($e)');
    }
  }

  /// [id]'s gift is this device's. Answers to calls sent before now may
  /// still say it is not (refreshAfter asks again).
  void _took(int id) {
    _claimedAt[id] = _dedicated.fetchesSent;
    _remember(claimedKey, _claimed, id);
  }

  /// The app's language is now [code]. The team's words come in the
  /// language the call for the servers named, so a held event is asked for
  /// again in the new one, by a call that leaves after any call already on
  /// its way, which names the old language (DedicatedState.refreshAfter).
  /// Until the answer, the card has the app's own words (GiftWords). The
  /// first call only notes the language.
  void languageChanged(String code) {
    if (code == _language) return;
    final first = _language == null;
    _language = code;
    if (first || _dedicated.giftEvent == null) return;
    unawaited(_dedicated.refreshAfter());
  }

  /// Close the card of [event]. A one-line row stays in its place until the
  /// gift is taken or the event ends.
  void close() {
    final gift = event;
    if (gift == null || _closed.contains(gift.id)) return;
    _remember(closedKey, _closed, gift.id);
    _notify();
  }

  /// The card of [eventId] is on screen, offering Premium days when
  /// [premiumDays]. Reported once per event, and only while the user shares
  /// diagnostics, as message receipts are.
  Future<void> shown(int eventId, {bool premiumDays = false}) async {
    if (!_loaded) await ready;
    if (_seenIds.contains(eventId) || !_seenSending.add(eventId)) return;
    final account = _account;
    try {
      if (!await _sharing()) return;
      final id = await _deviceId();
      await _seen(id, eventId, premiumDays: premiumDays);
      if (account == _account) _remember(seenKey, _seenIds, eventId);
    } catch (e) {
      debugPrint('EventGiftState: could not report the card seen ($e)');
    } finally {
      _seenSending.remove(eventId);
    }
  }

  /// A new account (DedicatedState.reset) starts with nothing taken,
  /// closed or seen. The lists on the phone go with the account
  /// (AccountService.accountPrefKeys). A deletion that failed changes
  /// nothing. An answer to a call sent after a refusal that can pass names
  /// the event again: the backend offers it again, so its card shows. A
  /// gift the backend says, in an answer to a call sent after the claim,
  /// that this device has not taken leaves the list of those taken, so its
  /// card shows again.
  void _dedicatedChanged() {
    if (_dedicated.accounts != _account) {
      _account = _dedicated.accounts;
      _closed = [];
      _claimed = [];
      _seenIds = [];
      _claimedAt.clear();
      _gone.clear();
      _refusedAt.clear();
      _failedFor = null;
      _claiming = false;
      return;
    }
    final gift = _dedicated.giftEvent;
    if (gift == null) return;
    final refused = _refusedAt[gift.id];
    if (refused != null && _dedicated.giftFrom > refused) {
      _refusedAt.remove(gift.id);
    }
    if (!_loaded || !_claimed.contains(gift.id)) return;
    if (!_clearedSince(gift)) return;
    _claimedAt.remove(gift.id);
    _forget(claimedKey, _claimed, gift.id);
  }

  Future<bool> _sharing() async {
    final check = _sharingCheck;
    if (check != null) return check();
    // Unset means on, as for the connection reports.
    final prefs = await _prefs();
    return prefs.get(VpnEventReporter.sharePrefKey) != false;
  }

  Future<void> _load() async {
    try {
      final prefs = await _prefs();
      _closed = _merge(_ids(prefs, closedKey), _closed);
      _claimed = _merge(_ids(prefs, claimedKey), _claimed);
      _seenIds = _merge(_ids(prefs, seenKey), _seenIds);
    } catch (e) {
      debugPrint('EventGiftState: could not read the kept lists ($e)');
    }
    _loaded = true;
    _notify();
  }

  static List<int> _ids(SharedPreferences prefs, String key) {
    final raw = prefs.getString(key);
    if (raw == null) return [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return [];
      return [
        for (final id in list)
          if (id is int && id > 0) id,
      ];
    } catch (_) {
      return [];
    }
  }

  /// [kept] from the phone with [added] in this run before the read.
  static List<int> _merge(List<int> kept, List<int> added) => [
    ...kept.where((id) => !added.contains(id)),
    ...added,
  ];

  /// Add [id] to [list] and keep the list under [key].
  void _remember(String key, List<int> list, int id) {
    list.remove(id);
    list.add(id);
    if (list.length > keptIds) list.removeRange(0, list.length - keptIds);
    _keep(key, list);
  }

  /// Take [id] out of [list] and keep the list under [key].
  void _forget(String key, List<int> list, int id) {
    list.remove(id);
    _keep(key, list);
  }

  void _keep(String key, List<int> list) {
    final copy = List<int>.of(list);
    unawaited(
      _prefs()
          .then((prefs) => prefs.setString(key, jsonEncode(copy)))
          .then<void>(
            (_) {},
            onError: (Object e) {
              debugPrint('EventGiftState: could not keep $key ($e)');
            },
          ),
    );
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _dedicated.removeListener(_dedicatedChanged);
    super.dispose();
  }
}
