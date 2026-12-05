import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/models/review_prompt_rules.dart';
import '../../services/review_ask_report.dart';
import '../../services/vpn_event_reporter.dart';
import '../../services/tunnel_channels.dart';
import '../android_package.dart';
import 'billing_state.dart';
import 'dedicated_state.dart';

/// The moments the rating card may be asked for. See ReviewPrompt.
enum ReviewMoment {
  /// While the tunnel is up, once it has been up [ReviewPrompt.minSession].
  connected,

  /// Right after the user ended a checked session of at least
  /// [ReviewPrompt.minSession] with the power button.
  afterStop,

  /// Soon after good news: Premium started, or an invite paid more data.
  goodNews,
}

/// Asks people the app works for to rate it on Google Play, through Play's
/// own in-app review card. See clients #191.
///
/// Google's rules decide most of the shape. Nothing is shown before the
/// card and nothing asks how the user feels about the app, because Google
/// forbids both. The card is never behind a button either: the Settings
/// item opens the store listing instead.
///
/// What keeps unhappy users from being asked is when this fires: only on a
/// Play install, only after verified connects on several different days,
/// never within a day of a failed attempt, a drop or the daily allowance
/// running out, never while the backend holds the ask (the phone's carrier
/// is having a bad day), and only at a good moment (ReviewMoment): the
/// tunnel up for a while, a long session the user just ended, or Premium or
/// an invite reward that just arrived. Play never says whether the card
/// appeared or what the user chose, so this counts asks, not ratings, and
/// stops after a number of them. See clients #585.
///
/// Each ask, and Play's answer to it, is reported to the backend while
/// Share connection diagnostics is on (ReviewAskReport). The report never
/// delays the ask or stops it.
///
/// Nothing here may get in the way of connecting. Every failure is caught
/// and logged, and the outcome hook only writes to preferences.
class ReviewPrompt extends ChangeNotifier {
  ReviewPrompt({
    Future<String?> Function()? installer,
    Future<Object?> Function()? request,
    Future<bool> Function()? openListing,
    DateTime Function()? clock,
    Future<SharedPreferences> Function()? prefs,
    ReviewAskReport? report,
    ReviewPromptRules? Function()? rules,
  }) : _installer = installer ?? _platformInstaller,
       _request = request ?? _platformRequest,
       _openListing = openListing ?? _platformOpenListing,
       _clock = clock ?? DateTime.now,
       _prefs = prefs ?? SharedPreferences.getInstance,
       _report = report ?? ReviewAskReport(),
       _rules = rules ?? _noRules {
    unawaited(_resolveInstaller());
    unawaited(_loadGoodNews());
  }

  static ReviewPromptRules? _noRules() => null;

  /// Where the record of good days, the last failure and the asks lives.
  /// It is about this install and survives an account deletion
  /// (AccountService.keptPrefKeys).
  static const stateKey = 'review_prompt_state';

  /// Where the rest of the record lives: whether the device had Premium,
  /// what invites paid, when its allowance last ran out, and good news not
  /// yet asked about. It is about the account, so an account deletion
  /// clears it (AccountService.accountPrefKeys).
  static const standingKey = 'review_prompt_standing';

  /// The package that installs from Google Play. Only an account that
  /// installed the app from Play can rate it, so any other installer (the
  /// channel APK, a file manager) never gets the card.
  static const playInstaller = 'com.android.vending';

  /// Different Tehran days with a verified connect before the first ask.
  /// Connects come in bursts (retries, server switches), so counting
  /// connects would ask on the first day; days pick people who came back.
  /// The backend may send its own (ReviewPromptRules.minDays), up to
  /// [keptDays].
  static const minDays = 2;

  /// How many of the latest good days the record keeps, and so the most
  /// days the backend can ask for.
  static const keptDays = 7;

  /// How long after a failed attempt, a drop or the daily allowance running
  /// out nothing is asked.
  static const quietAfterFailure = Duration(hours: 24);

  /// How long a session must have lasted: the current tunnel's, or the one
  /// the user just ended.
  static const minSession = Duration(minutes: 5);

  /// How long after good news (Premium, an invite reward) the card may
  /// still be asked for it, when the run it came in had no moment free.
  static const goodNewsFresh = Duration(hours: 24);

  /// The shortest gap between two asks. Play shows the card at most about
  /// once a month and says nothing when it does not. The backend may send
  /// its own (ReviewPromptRules.everyDays).
  static const askGap = Duration(days: 30);

  /// Asks per install, ever. Play decides itself whether the card shows,
  /// and never shows it to someone who has rated already, so asking again
  /// a month later costs nothing. The backend may send its own
  /// (ReviewPromptRules.maxAsks).
  static const maxAsks = 12;

  /// How often the allowance running out is written down while it stays
  /// spent. Each write starts [quietAfterFailure] again.
  static const _limitNoteEvery = Duration(hours: 1);

  static final _channel = TunnelChannels.method;

  final Future<String?> Function() _installer;
  final Future<Object?> Function() _request;
  final Future<bool> Function() _openListing;
  final DateTime Function() _clock;
  final Future<SharedPreferences> Function() _prefs;
  final ReviewAskReport _report;
  final ReviewPromptRules? Function() _rules;

  bool? _fromPlay;
  bool _askedThisRun = false;

  /// When the latest good news arrived that no ask has followed yet, as far
  /// as this run knows. See [goodNewsWaiting].
  DateTime? _goodNewsAt;

  /// What [noteStanding] last saw in this run, so a state that notifies
  /// often does not read the record each time.
  bool? _seenPremium;
  int? _seenInviteBytes;

  /// Whether this run has already forgotten the last invite bytes while
  /// the quota is unlimited. See [_dedicatedChanged].
  bool _inviteBytesForgotten = false;

  /// When this run last wrote the allowance running out. See [noteLimit].
  DateTime? _limitNotedAt;

  /// What [follow] listens to, for [dispose].
  DedicatedState? _dedicated;
  BillingState? _billing;

  /// The last queued change to the saved record. See [_update].
  Future<void> _writing = Future.value();

  /// Whether this install came from Google Play. False until known.
  bool get fromPlay => _fromPlay ?? false;

  /// Whether the card was asked for in this run of the app. Nothing else
  /// pops up after it in the same run.
  bool get askedThisRun => _askedThisRun;

  /// The calendar day in Tehran, which is how every Fortiva report counts
  /// days. Iran has kept UTC+3:30 all year since 2022.
  static String tehranDay(DateTime t) => t
      .toUtc()
      .add(const Duration(hours: 3, minutes: 30))
      .toIso8601String()
      .substring(0, 10);

  Future<void> _resolveInstaller() async {
    try {
      _fromPlay = await _installer() == playInstaller;
    } catch (e) {
      debugPrint('ReviewPrompt: installer unknown ($e)');
      _fromPlay = false;
    }
    notifyListeners();
  }

  /// Note one tunnel outcome. Set as VpnService.onOutcome.
  void record(VpnEventType type) {
    final failed =
        type == VpnEventType.connectFailed ||
        type == VpnEventType.verifyFailed ||
        type == VpnEventType.dropped;
    if (type != VpnEventType.connected && !failed) return;
    final now = _clock();
    _update((state) {
      if (failed) {
        state.failedAt = now;
        return;
      }
      final day = tehranDay(now);
      if (!state.days.contains(day)) state.days.add(day);
      // Only whether there have been enough is ever read.
      while (state.days.length > keptDays) {
        state.days.removeAt(0);
      }
    });
  }

  /// Listen to the allowance and to Premium, for [noteLimit] and
  /// [noteStanding]. Called once, where the prompt is made.
  void follow({DedicatedState? dedicated, BillingState? billing}) {
    _dedicated = dedicated;
    _billing = billing;
    dedicated?.addListener(_dedicatedChanged);
    billing?.addListener(_billingChanged);
    _dedicatedChanged();
    _billingChanged();
  }

  void _dedicatedChanged() {
    try {
      final dedicated = _dedicated;
      if (dedicated == null) return;
      if (dedicated.isBlocked) noteLimit();
      final quota = dedicated.quota;
      if (quota == null) return;
      if (!quota.unlimited) {
        _inviteBytesForgotten = false;
        noteStanding(inviteBytes: quota.bonusBytes);
        return;
      }
      // An unlimited quota (Premium) carries no invite bytes, while what
      // invites pay can still grow. The last reading is forgotten, so the
      // first one after Premium is only written down: Premium ending is
      // not good news.
      if (_inviteBytesForgotten) return;
      _inviteBytesForgotten = true;
      _seenInviteBytes = null;
      unawaited(_update((state) => state.inviteBytes = null));
    } catch (e) {
      debugPrint('ReviewPrompt: allowance not read ($e)');
    }
  }

  void _billingChanged() {
    try {
      final billing = _billing;
      if (billing == null || !billing.hasLoaded) return;
      noteStanding(premium: billing.premium.active);
    } catch (e) {
      debugPrint('ReviewPrompt: Premium not read ($e)');
    }
  }

  @override
  void dispose() {
    _dedicated?.removeListener(_dedicatedChanged);
    _billing?.removeListener(_billingChanged);
    super.dispose();
  }

  /// Note that the daily allowance is spent now. Nothing is asked for
  /// [quietAfterFailure] after, because a person who just ran out is the
  /// least likely to rate well. Written at most once every
  /// [_limitNoteEvery] while it stays spent. Not while the device has
  /// Premium, which has no allowance to run out. Never throws.
  void noteLimit() {
    if (_seenPremium == true) return;
    final now = _clock();
    final last = _limitNotedAt;
    if (last != null && now.difference(last) < _limitNoteEvery) return;
    _limitNotedAt = now;
    _update((state) => state.limitedAt = now);
  }

  /// Note whether this device has Premium ([premium]) and how much of its
  /// allowance invites pay ([inviteBytes]). Premium that starts, or invite
  /// bytes that grow, is good news: the card may be asked for soon after
  /// (ReviewMoment.goodNews). The first reading on an install is only
  /// written down, because nothing is known to have changed.
  ///
  /// Premium that starts also ends the hold after a spent allowance
  /// ([noteLimit]), because Premium has no allowance. Premium that ends
  /// takes back good news not asked about yet, such as Premium refunded
  /// within the day. Never throws.
  void noteStanding({bool? premium, int? inviteBytes}) {
    final newPremium = premium == _seenPremium ? null : premium;
    final newBytes = inviteBytes == _seenInviteBytes ? null : inviteBytes;
    if (newPremium == null && newBytes == null) return;
    if (newPremium != null) _seenPremium = newPremium;
    if (newBytes != null) _seenInviteBytes = newBytes;
    final now = _clock();
    var news = false;
    var ended = false;
    unawaited(
      _update((state) {
        if (newPremium != null) {
          if (newPremium && state.premium == false) {
            news = true;
            state.limitedAt = null;
          }
          if (!newPremium && state.premium == true) ended = true;
          state.premium = newPremium;
        }
        if (newBytes != null) {
          final before = state.inviteBytes;
          if (before != null && newBytes > before) news = true;
          state.inviteBytes = newBytes;
        }
        if (ended) state.goodNewsAt = null;
        if (news) state.goodNewsAt = now;
      }).then((_) {
        if (!news && !ended) return;
        _goodNewsAt = news ? now : null;
        notifyListeners();
      }),
    );
  }

  /// Forget what this run and the record know about the account, after it
  /// was deleted: Premium, invite bytes, the allowance and good news. The
  /// days and the asks stay, because they are about this install. Queued
  /// behind earlier changes, so none of them writes it back. Never throws.
  Future<void> forgetAccount() {
    _seenPremium = null;
    _seenInviteBytes = null;
    _inviteBytesForgotten = false;
    _limitNotedAt = null;
    _goodNewsAt = null;
    notifyListeners();
    return _update((state) {
      state.premium = null;
      state.inviteBytes = null;
      state.limitedAt = null;
      state.goodNewsAt = null;
    });
  }

  /// Whether good news arrived within [goodNewsFresh] that no ask has
  /// followed yet, so the screen may look for a moment for it. The record
  /// decides in [due].
  bool get goodNewsWaiting {
    final at = _goodNewsAt;
    return at != null && _clock().difference(at) < goodNewsFresh;
  }

  /// When the good news [goodNewsWaiting] is about arrived, or null when
  /// none waits. The screen keeps it to know it has asked about this news.
  DateTime? get goodNewsAt => goodNewsWaiting ? _goodNewsAt : null;

  Future<void> _loadGoodNews() async {
    try {
      await _writing;
      final at = (await _read()).goodNewsAt;
      if (at == null || _goodNewsAt != null) return;
      _goodNewsAt = at;
      if (goodNewsWaiting) notifyListeners();
    } catch (e) {
      debugPrint('ReviewPrompt: could not read ($e)');
    }
  }

  /// Change the saved record. Queued behind earlier changes, so two
  /// outcomes reported together never read the same old record and lose
  /// one of them. Never throws.
  Future<void> _update(void Function(_Record state) change) {
    return _writing = _writing.then((_) async {
      try {
        final state = await _read();
        change(state);
        await _write(state);
      } catch (e) {
        debugPrint('ReviewPrompt: could not save ($e)');
      }
    });
  }

  /// Whether this install may be asked now at [moment], as far as the
  /// record goes. [upSince] is when the session came up: the current
  /// tunnel's for ReviewMoment.connected, and the ended one's, with
  /// [endedAt], for ReviewMoment.afterStop. The screen checks the rest (on
  /// screen, calm, nothing else showing).
  Future<bool> due({
    required bool enabled,
    required DateTime? upSince,
    ReviewMoment moment = ReviewMoment.connected,
    DateTime? endedAt,
  }) async {
    try {
      if (!enabled || _askedThisRun) return false;
      final rules = _rules();
      if (rules?.hold ?? false) return false;
      if (_fromPlay == null) await _resolveInstaller();
      if (!fromPlay) return false;
      final now = _clock();
      switch (moment) {
        case ReviewMoment.connected:
          if (upSince == null || now.difference(upSince) < minSession) {
            return false;
          }
        case ReviewMoment.afterStop:
          if (upSince == null || endedAt == null) return false;
          if (endedAt.difference(upSince) < minSession) return false;
        case ReviewMoment.goodNews:
          break;
      }
      await _writing;
      final state = await _read();
      if (moment == ReviewMoment.goodNews) {
        final news = state.goodNewsAt;
        if (news == null || now.difference(news) >= goodNewsFresh) {
          return false;
        }
      }
      if (state.days.length < _minDaysFor(rules)) return false;
      if (state.asks >= (rules?.maxAsks ?? maxAsks)) return false;
      final gap = rules?.everyDays == null
          ? askGap
          : Duration(days: rules!.everyDays!);
      final asked = state.askedAt;
      if (asked != null && now.difference(asked) < gap) return false;
      for (final bad in [state.failedAt, state.limitedAt]) {
        if (bad != null && now.difference(bad) < quietAfterFailure) {
          return false;
        }
      }
      return true;
    } catch (e) {
      debugPrint('ReviewPrompt: could not decide ($e)');
      return false;
    }
  }

  /// The good days needed: the backend's, at most [keptDays], else
  /// [minDays].
  static int _minDaysFor(ReviewPromptRules? rules) {
    final days = rules?.minDays;
    if (days == null) return minDays;
    return days > keptDays ? keptDays : days;
  }

  /// The Tehran day the card was last asked for, or null. The home screen
  /// reads it so the invite card never shows on that day. Never throws.
  Future<String?> lastAskDay() async {
    try {
      await _writing;
      final asked = (await _read()).askedAt;
      return asked == null ? null : tehranDay(asked);
    } catch (e) {
      debugPrint('ReviewPrompt: could not read ($e)');
      return null;
    }
  }

  /// Ask Play for the card. The ask is counted before the call, so an app
  /// that dies while the card is up never asks twice in a row.
  ///
  /// The ask is reported twice, with the same time: once before Play is
  /// called, so it is not lost if the app dies while the card is up, and
  /// once with Play's answer. Neither report is waited for.
  Future<void> ask() async {
    if (_askedThisRun) return;
    _askedThisRun = true;
    final now = _clock();
    // Which ask of this install this is. It stays 0 only when the record
    // cannot be read; the backend keeps 0 as no number.
    var number = 0;
    _goodNewsAt = null;
    await _update((state) {
      state.asks += 1;
      state.askedAt = now;
      // The ask answers any good news so far.
      state.goodNewsAt = null;
      number = state.asks;
    });
    _reportAside(() => _report.asked(ask: number, at: now));
    Object? answer;
    Object? thrown;
    try {
      answer = await _request();
      debugPrint('ReviewPrompt: asked ($answer)');
    } catch (e) {
      thrown = e;
      debugPrint('ReviewPrompt: ask failed ($e)');
    }
    _reportAside(
      () => _report.answered(
        ask: number,
        at: now,
        answer: answer,
        thrown: thrown,
      ),
    );
  }

  /// Start [report] without waiting for it. An error it throws, at once or
  /// later, is only logged, so a report can never delay or break the ask.
  static void _reportAside(Future<void> Function() report) {
    try {
      unawaited(
        report().catchError((Object e) {
          debugPrint('ReviewPrompt: could not report the ask ($e)');
        }),
      );
    } catch (e) {
      debugPrint('ReviewPrompt: could not report the ask ($e)');
    }
  }

  /// Open the store listing, for the Settings item. Never the card: Google
  /// says a button must go to the store.
  Future<void> openListing() async {
    try {
      if (await _openListing()) return;
    } catch (e) {
      debugPrint('ReviewPrompt: could not open the Play Store ($e)');
    }
    try {
      await launchUrl(
        Uri.parse(
          'https://play.google.com/store/apps/details?id=$androidPackage',
        ),
        mode: LaunchMode.externalApplication,
      );
    } catch (e) {
      debugPrint('ReviewPrompt: could not open the listing ($e)');
    }
  }

  Future<_Record> _read() async {
    final prefs = await _prefs();
    return _Record.fromJson(
      _readJson(prefs, stateKey),
      _readJson(prefs, standingKey),
    );
  }

  /// The saved map under [key], or an empty one when there is none or it
  /// cannot be read, so that part of the record starts over.
  static Map<String, dynamic> _readJson(SharedPreferences prefs, String key) {
    final raw = prefs.getString(key);
    if (raw == null) return const {};
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (e) {
      debugPrint('ReviewPrompt: unreadable $key, starting over ($e)');
      return const {};
    }
  }

  Future<void> _write(_Record state) async {
    final prefs = await _prefs();
    await prefs.setString(stateKey, jsonEncode(state.toJson()));
    await prefs.setString(standingKey, jsonEncode(state.standingJson()));
  }

  static Future<String?> _platformInstaller() async =>
      (await PackageInfo.fromPlatform()).installerStore;

  static Future<Object?> _platformRequest() =>
      _channel.invokeMethod<Object?>('requestReview');

  static Future<bool> _platformOpenListing() async =>
      await _channel.invokeMethod<bool>('openPlayListing') ?? false;
}

/// What is kept between runs: under [ReviewPrompt.stateKey] what is about
/// the install, and under [ReviewPrompt.standingKey] what is about the
/// account.
class _Record {
  _Record({
    List<String>? days,
    this.failedAt,
    this.askedAt,
    this.asks = 0,
    this.limitedAt,
    this.goodNewsAt,
    this.premium,
    this.inviteBytes,
  }) : days = days ?? [];

  /// Tehran days with a verified connect, oldest first, at most
  /// [ReviewPrompt.keptDays].
  final List<String> days;
  DateTime? failedAt;
  DateTime? askedAt;
  int asks;

  /// When the daily allowance was last seen spent.
  DateTime? limitedAt;

  /// When the latest good news arrived that no ask has followed yet.
  DateTime? goodNewsAt;

  /// Whether the device had Premium at the last look, or null before the
  /// first.
  bool? premium;

  /// How much of the allowance invites paid at the last look, or null
  /// before the first.
  int? inviteBytes;

  factory _Record.fromJson(
    Map<String, dynamic> json,
    Map<String, dynamic> standing,
  ) => _Record(
    days: [
      for (final d in json['days'] as List? ?? const [])
        if (d is String) d,
    ],
    failedAt: _time(json['failed_at']),
    askedAt: _time(json['asked_at']),
    asks: json['asks'] is int ? json['asks'] as int : 0,
    limitedAt: _time(standing['limited_at']),
    goodNewsAt: _time(standing['good_news_at']),
    premium: standing['premium'] is bool ? standing['premium'] as bool : null,
    inviteBytes: standing['invite_bytes'] is int
        ? standing['invite_bytes'] as int
        : null,
  );

  /// The part under [ReviewPrompt.stateKey].
  Map<String, dynamic> toJson() => {
    'days': days,
    if (failedAt != null) 'failed_at': failedAt!.millisecondsSinceEpoch,
    if (askedAt != null) 'asked_at': askedAt!.millisecondsSinceEpoch,
    'asks': asks,
  };

  /// The part under [ReviewPrompt.standingKey].
  Map<String, dynamic> standingJson() => {
    if (limitedAt != null) 'limited_at': limitedAt!.millisecondsSinceEpoch,
    if (goodNewsAt != null) 'good_news_at': goodNewsAt!.millisecondsSinceEpoch,
    'premium': ?premium,
    'invite_bytes': ?inviteBytes,
  };

  static DateTime? _time(Object? v) =>
      v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;
}
