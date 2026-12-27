import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/api/event_gift_service.dart';
import 'package:fortiva_vpn/api/server_clock.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/core/state/event_gift_state.dart';
import 'package:fortiva_vpn/data/models/gift_event.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What Home's gift card shows, and the tap that takes the gift: nothing is
/// added before the tap, a gift is taken once, a failure keeps the way to
/// try again, a closed card keeps a way to take it, and the card is
/// reported as seen once, only while the user shares diagnostics. A gift of
/// Premium days adds no data, and moves the end of Premium.

final _ends = DateTime.now().toUtc().add(const Duration(days: 3));

GiftEvent _event({int id = 7, bool claimed = false, DateTime? ends}) =>
    GiftEvent(
      id: id,
      endsAt: ends ?? _ends,
      bytesPerDay: 3 << 30,
      picture: GiftPicture.snow,
      claimed: claimed,
    );

/// The same event on a device with Premium.
GiftEvent _premiumEvent({int id = 7, bool claimed = false}) => GiftEvent(
  id: id,
  endsAt: _ends,
  bytesPerDay: 0,
  premiumDays: 7,
  picture: GiftPicture.snow,
  claimed: claimed,
);

const _withGift = QuotaStatus(
  unlimited: false,
  limitBytes: 6 << 30,
  usedBytes: 0,
  remainingBytes: 6 << 30,
  blocked: false,
  eventGiftBytes: 3 << 30,
);

/// The device's servers state with a fixed event, recording what the gift
/// state asks of it.
class _Dedicated extends DedicatedState {
  _Dedicated(this.gift);

  GiftEvent? gift;
  final adopted = <QuotaStatus>[];
  int refreshes = 0;

  @override
  GiftEvent? get giftEvent => gift;

  @override
  void adoptQuota(QuotaStatus quota) => adopted.add(quota);

  @override
  Future<void> refresh({bool? viaTunnel}) async => refreshes++;
}

void main() {
  late List<(String, int)> claims;
  late List<(String, int)> seen;
  late List<bool> premiumClaims;
  late List<bool> premiumSeen;
  late List<DateTime?> extended;
  late List<GiftClaim> answers;
  late bool sharing;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ServerClock.resetForTest();
    claims = [];
    seen = [];
    premiumClaims = [];
    premiumSeen = [];
    extended = [];
    answers = [];
    sharing = true;
  });

  Future<EventGiftState> made(
    DedicatedState dedicated, {
    Future<GiftClaim> Function()? answer,
  }) async {
    final state = EventGiftState(
      dedicated: dedicated,
      deviceId: () async => 'DEV-1',
      claim: (device, event, {bool premiumDays = false}) async {
        claims.add((device, event));
        premiumClaims.add(premiumDays);
        if (answer != null) return answer();
        return answers.removeAt(0);
      },
      seen: (device, event, {bool premiumDays = false}) async {
        seen.add((device, event));
        premiumSeen.add(premiumDays);
      },
      premiumExtended: (until) async => extended.add(until),
      sharing: () async => sharing,
    );
    addTearDown(state.dispose);
    await state.ready;
    return state;
  }

  test('no event, no card, and nothing to take', () async {
    final state = await made(_Dedicated(null));
    expect(state.event, isNull);
    expect(state.showsCard, isFalse);
    expect(state.showsWaiting, isFalse);
    expect(state.showsAdded, isFalse);
    await state.claim();
    expect(claims, isEmpty);
  });

  test(
    'a live event shows the card, and nothing is added before the tap',
    () async {
      final dedicated = _Dedicated(_event());
      final state = await made(dedicated);
      expect(state.showsCard, isTrue);
      expect(state.showsAdded, isFalse);
      expect(claims, isEmpty);
      expect(dedicated.adopted, isEmpty);
    },
  );

  test('a tap takes the gift: the allowance with it at once, the line, '
      'and a fresh answer', () async {
    final dedicated = _Dedicated(_event());
    final state = await made(dedicated);
    answers.add(
      GiftClaim(GiftClaimOutcome.added, quota: _withGift, until: _ends),
    );
    await state.claim();
    expect(claims, [('DEV-1', 7)]);
    // A gift of data is claimed as before, and leaves Premium alone.
    expect(premiumClaims, [false]);
    expect(extended, isEmpty);
    expect(dedicated.adopted.single.eventGiftBytes, 3 << 30);
    expect(dedicated.refreshes, 1);
    expect(state.showsCard, isFalse);
    expect(state.showsAdded, isTrue);
    expect(state.event!.claimed, isTrue);

    // Taken once: another tap asks nothing.
    await state.claim();
    expect(claims, hasLength(1));

    // The phone keeps it, so an answer kept before the tap shows the line.
    final again = await made(_Dedicated(_event()));
    expect(again.showsAdded, isTrue);
    expect(again.showsCard, isFalse);
  });

  test('a second tap while the first is on its way asks nothing', () async {
    final state = await made(_Dedicated(_event()));
    final gate = Completer<GiftClaim>();
    final made2 = EventGiftState(
      dedicated: _Dedicated(_event()),
      deviceId: () async => 'DEV-1',
      claim: (device, event, {bool premiumDays = false}) {
        claims.add((device, event));
        return gate.future;
      },
      seen: (_, _, {bool premiumDays = false}) async {},
      sharing: () async => true,
    );
    addTearDown(made2.dispose);
    await made2.ready;
    final first = made2.claim();
    await Future<void>.delayed(Duration.zero);
    expect(made2.claiming, isTrue);
    await made2.claim();
    await made2.claim();
    expect(claims, hasLength(1));
    gate.complete(const GiftClaim(GiftClaimOutcome.added, quota: _withGift));
    await first;
    expect(made2.claiming, isFalse);
    expect(made2.showsAdded, isTrue);
    expect(state.showsCard, isTrue);
  });

  test('already taken shows the line, and asks for a fresh answer', () async {
    final dedicated = _Dedicated(_event());
    final state = await made(dedicated);
    answers.add(GiftClaim(GiftClaimOutcome.already, until: _ends));
    await state.claim();
    expect(state.showsAdded, isTrue);
    expect(dedicated.adopted, isEmpty);
    expect(dedicated.refreshes, 1);
    expect(extended, isEmpty);
  });

  group('a gift of Premium days', () {
    final premiumEnd = DateTime.utc(2027, 2, 14, 9);

    test('a tap takes it as Premium days: Premium ends later, the day\'s '
        'data is left alone, and the servers are asked for again', () async {
      final dedicated = _Dedicated(_premiumEvent());
      final state = await made(dedicated);
      expect(state.showsCard, isTrue);
      expect(claims, isEmpty);
      answers.add(
        // The backend sends the allowance too, Unlimited as before.
        GiftClaim(
          GiftClaimOutcome.added,
          quota: _withGift,
          until: _ends,
          premiumUntil: premiumEnd,
        ),
      );
      await state.claim();
      expect(claims, [('DEV-1', 7)]);
      expect(premiumClaims, [true]);
      expect(dedicated.adopted, isEmpty);
      expect(extended, [premiumEnd]);
      expect(dedicated.refreshes, 1);
      expect(state.showsCard, isFalse);
      expect(state.showsAdded, isTrue);
      expect(state.event!.claimed, isTrue);
      expect(state.event!.premiumDays, 7);

      // Taken once: another tap asks nothing.
      await state.claim();
      expect(claims, hasLength(1));
    });

    test('already taken shows the line, and asks for Premium and the '
        'servers again', () async {
      final dedicated = _Dedicated(_premiumEvent());
      final state = await made(dedicated);
      answers.add(GiftClaim(GiftClaimOutcome.already, until: _ends));
      await state.claim();
      expect(state.showsAdded, isTrue);
      expect(dedicated.adopted, isEmpty);
      expect(extended, [null]);
      expect(dedicated.refreshes, 1);
    });

    for (final outcome in [
      GiftClaimOutcome.ended,
      GiftClaimOutcome.notEligible,
      GiftClaimOutcome.off,
    ]) {
      test('${outcome.name}: the card goes away, and Premium is not asked '
          'about', () async {
        final state = await made(_Dedicated(_premiumEvent()));
        answers.add(GiftClaim(outcome));
        await state.claim();
        expect(state.event, isNull);
        expect(state.showsCard, isFalse);
        expect(state.showsWaiting, isFalse);
        expect(state.showsAdded, isFalse);
        expect(extended, isEmpty);
      });
    }

    test('a failure keeps the card, and Premium is not asked about', () async {
      final state = await made(_Dedicated(_premiumEvent()));
      answers.add(const GiftClaim(GiftClaimOutcome.failed));
      await state.claim();
      expect(state.failed, isTrue);
      expect(state.showsCard, isTrue);
      expect(extended, isEmpty);
    });

    test('a Premium that cannot be loaded again costs nothing', () async {
      final dedicated = _Dedicated(_premiumEvent());
      final state = EventGiftState(
        dedicated: dedicated,
        deviceId: () async => 'DEV-1',
        claim: (_, _, {bool premiumDays = false}) async =>
            GiftClaim(GiftClaimOutcome.added, premiumUntil: premiumEnd),
        seen: (_, _, {bool premiumDays = false}) async {},
        premiumExtended: (_) async => throw StateError('boom'),
        sharing: () async => true,
      );
      addTearDown(state.dispose);
      await state.ready;
      await state.claim();
      await pumpEventQueue();
      expect(state.showsAdded, isTrue);
      expect(dedicated.refreshes, 1);
    });

    test('the app tells its payments, which it makes before the gift\'s '
        'state', () {
      final main = File('lib/main.dart').readAsStringSync();
      expect(
        main,
        contains('premiumExtended: ctx.read<BillingState>().premiumExtended'),
      );
      // A provider reads only the ones listed before it.
      expect(
        main.indexOf('=> BillingState('),
        allOf(greaterThan(0), lessThan(main.indexOf('=> EventGiftState('))),
      );
    });

    test('the seen report says that the card offered Premium days', () async {
      final state = await made(_Dedicated(_premiumEvent()));
      await state.shown(7, premiumDays: true);
      await state.shown(7, premiumDays: true);
      expect(seen, [('DEV-1', 7)]);
      expect(premiumSeen, [true]);
      await state.shown(8);
      expect(premiumSeen, [true, false]);
    });
  });

  for (final outcome in [
    GiftClaimOutcome.ended,
    GiftClaimOutcome.notEligible,
    GiftClaimOutcome.off,
  ]) {
    test('${outcome.name}: the card goes away for this event', () async {
      final dedicated = _Dedicated(_event());
      final state = await made(dedicated);
      answers.add(GiftClaim(outcome));
      await state.claim();
      expect(state.event, isNull);
      expect(state.showsCard, isFalse);
      expect(state.showsWaiting, isFalse);
      expect(state.showsAdded, isFalse);
      expect(dedicated.refreshes, 0);

      // Another event is offered as any.
      dedicated.gift = _event(id: 8);
      expect(state.showsCard, isTrue);
    });
  }

  test('a failure keeps the button and says to try again; the next tap '
      'can take it', () async {
    final dedicated = _Dedicated(_event());
    final state = await made(dedicated);
    answers.add(const GiftClaim(GiftClaimOutcome.failed));
    await state.claim();
    expect(state.failed, isTrue);
    expect(state.showsCard, isTrue);
    expect(dedicated.refreshes, 0);

    answers.add(const GiftClaim(GiftClaimOutcome.added, quota: _withGift));
    final second = state.claim();
    // The words about the failure go while the next try runs.
    expect(state.failed, isFalse);
    await second;
    expect(claims, hasLength(2));
    expect(state.showsAdded, isTrue);
  });

  test('a claim that throws is a failure, not a crash', () async {
    final state = await made(
      _Dedicated(_event()),
      answer: () async => throw StateError('boom'),
    );
    await state.claim();
    expect(state.failed, isTrue);
    expect(state.claiming, isFalse);
  });

  test(
    'close keeps a row that takes the gift, also after a relaunch',
    () async {
      final dedicated = _Dedicated(_event());
      final state = await made(dedicated);
      state.close();
      expect(state.showsCard, isFalse);
      expect(state.showsWaiting, isTrue);
      await Future<void>.delayed(Duration.zero);

      final again = await made(_Dedicated(_event()));
      expect(again.showsCard, isFalse);
      expect(again.showsWaiting, isTrue);

      answers.add(const GiftClaim(GiftClaimOutcome.added, quota: _withGift));
      await again.claim();
      expect(again.showsWaiting, isFalse);
      expect(again.showsAdded, isTrue);

      // A new event has its own card.
      final next = await made(_Dedicated(_event(id: 9)));
      expect(next.showsCard, isTrue);
    },
  );

  test('the lists on the phone keep the newest ids only', () async {
    final dedicated = _Dedicated(_event(id: 1));
    final state = await made(dedicated);
    for (var id = 1; id <= EventGiftState.keptIds + 5; id++) {
      dedicated.gift = _event(id: id);
      state.close();
    }
    await Future<void>.delayed(Duration.zero);
    final prefs = await SharedPreferences.getInstance();
    final kept = jsonDecode(prefs.getString(EventGiftState.closedKey)!) as List;
    expect(kept, hasLength(EventGiftState.keptIds));
    expect(kept.last, EventGiftState.keptIds + 5);
  });

  test('a list on the phone that cannot be read is empty', () async {
    SharedPreferences.setMockInitialValues({
      EventGiftState.closedKey: 'not json',
      EventGiftState.claimedKey: '{"a":1}',
      EventGiftState.seenKey: '["7", -1, 7]',
    });
    final state = await made(_Dedicated(_event()));
    expect(state.showsCard, isTrue);
    await state.shown(7);
    expect(seen, isEmpty);
  });

  test('the card is reported as seen once per event', () async {
    final dedicated = _Dedicated(_event());
    final state = await made(dedicated);
    await Future.wait([state.shown(7), state.shown(7)]);
    await state.shown(7);
    expect(seen, [('DEV-1', 7)]);
    await Future<void>.delayed(Duration.zero);

    final again = await made(_Dedicated(_event()));
    await again.shown(7);
    expect(seen, hasLength(1));
    await again.shown(8);
    expect(seen, [('DEV-1', 7), ('DEV-1', 8)]);
  });

  test(
    'nothing is reported while the user does not share diagnostics',
    () async {
      sharing = false;
      final state = await made(_Dedicated(_event()));
      await state.shown(7);
      expect(seen, isEmpty);
      sharing = true;
      await state.shown(7);
      expect(seen, [('DEV-1', 7)]);
    },
  );

  test(
    'the sharing setting is read from the phone when no check is given',
    () async {
      SharedPreferences.setMockInitialValues({
        VpnEventReporter.sharePrefKey: false,
      });
      final state = EventGiftState(
        dedicated: _Dedicated(_event()),
        deviceId: () async => 'DEV-1',
        claim: (_, _, {bool premiumDays = false}) async =>
            const GiftClaim(GiftClaimOutcome.failed),
        seen: (device, event, {bool premiumDays = false}) async =>
            seen.add((device, event)),
      );
      addTearDown(state.dispose);
      await state.shown(7);
      expect(seen, isEmpty);
    },
  );

  test('a new account starts with nothing taken or closed', () async {
    final dedicated = _Dedicated(_event());
    final state = await made(dedicated);
    state.close();
    expect(state.showsWaiting, isTrue);
    dedicated.reset();
    expect(state.showsCard, isTrue);
  });

  test('a deletion that failed keeps what was closed and seen', () async {
    final dedicated = _Dedicated(_event());
    final state = await made(dedicated);
    await state.shown(7);
    state.close();
    expect(state.showsWaiting, isTrue);
    // Settings starts the deletion, and the call to the backend fails.
    dedicated.forgetAccount();
    dedicated.keepAccount();
    expect(state.showsCard, isFalse);
    expect(state.showsWaiting, isTrue);
    await state.shown(7);
    expect(seen, [('DEV-1', 7)]);
  });

  test('a change of the app\'s language asks again for a held event, in the '
      'new language', () async {
    final dedicated = _Dedicated(_event());
    final state = await made(dedicated);
    // The language at launch is only noted.
    state.languageChanged('en');
    expect(dedicated.refreshes, 0);
    state.languageChanged('en');
    expect(dedicated.refreshes, 0);
    state.languageChanged('fa');
    expect(dedicated.refreshes, 1);
    // No event, nothing to ask for.
    dedicated.gift = null;
    state.languageChanged('ru');
    expect(dedicated.refreshes, 1);
  });

  group('a claim and the calls for the servers', () {
    Map<String, dynamic> body({
      required bool blocked,
      required bool claimed,
      int gift = 0,
      DateTime? ends,
      DateTime? resets,
    }) => {
      'configs': blocked
          ? <String>[]
          : ['vless://u@192.0.2.10:443?security=reality#DE'],
      'quota': {
        'unlimited': false,
        'limit_bytes': (1 << 30) + gift,
        'used_bytes': 1 << 30,
        'remaining_bytes': blocked ? 0 : gift,
        'blocked': blocked,
        if (resets != null) 'resets_at': resets.toUtc().toIso8601String(),
        'event_gift_bytes': gift,
      },
      'gift_event': {
        'id': 7,
        'picture': 'snow',
        'ends_at': (ends ?? _ends).toUtc().toIso8601String(),
        'bytes_per_day': 3 << 30,
        'claimed': claimed,
      },
    };

    test(
      'a claim while a call is on its way: the answer made before the '
      'claim does not take the gift away, and a call goes out after it',
      () async {
        final calls = <Completer<DedicatedConfigs>>[];
        final dedicated = DedicatedState(
          fetch: ({bool? viaTunnel}) {
            final call = Completer<DedicatedConfigs>();
            calls.add(call);
            return call.future;
          },
        );
        addTearDown(dedicated.dispose);
        // The answer at launch: the day's data spent, and the event's card.
        final launch = dedicated.refresh();
        await pumpEventQueue();
        calls[0].complete(
          DedicatedConfigs.fromJson(body(blocked: true, claimed: false)),
        );
        await launch;
        expect(dedicated.isBlocked, isTrue);

        // Another call leaves before the tap. The backend answers it before
        // the claim, and the answer comes after the claim's.
        final before = dedicated.refresh();
        await pumpEventQueue();
        expect(calls, hasLength(2));
        final state = await made(dedicated);
        expect(state.showsCard, isTrue);
        answers.add(
          GiftClaim(GiftClaimOutcome.added, quota: _withGift, until: _ends),
        );
        await state.claim();
        expect(dedicated.isBlocked, isFalse);
        calls[1].complete(
          DedicatedConfigs.fromJson(body(blocked: true, claimed: false)),
        );
        await before;
        expect(dedicated.isBlocked, isFalse);
        expect(dedicated.quota!.eventGiftBytes, 3 << 30);
        expect(state.showsAdded, isTrue);
        expect(state.showsCard, isFalse);

        // The call after the claim brings the servers the gift opens.
        await pumpEventQueue();
        expect(calls, hasLength(3));
        calls[2].complete(
          DedicatedConfigs.fromJson(
            body(blocked: false, claimed: true, gift: 3 << 30),
          ),
        );
        await pumpEventQueue();
        expect(dedicated.hasServers, isTrue);
        expect(dedicated.isBlocked, isFalse);
        expect(dedicated.giftEvent!.claimed, isTrue);
        expect(state.showsAdded, isTrue);
      },
    );

    for (final outcome in [
      GiftClaimOutcome.notEligible,
      GiftClaimOutcome.off,
    ]) {
      test('${outcome.name}: the card comes back with an answer to a call '
          'sent after the refusal that names the event, as on the browser '
          'extension and the router', () async {
        final calls = <Completer<DedicatedConfigs>>[];
        final dedicated = DedicatedState(
          fetch: ({bool? viaTunnel}) {
            final call = Completer<DedicatedConfigs>();
            calls.add(call);
            return call.future;
          },
        );
        addTearDown(dedicated.dispose);
        final launch = dedicated.refresh();
        await pumpEventQueue();
        calls[0].complete(
          DedicatedConfigs.fromJson(body(blocked: false, claimed: false)),
        );
        await launch;
        final state = await made(dedicated);
        expect(state.showsCard, isTrue);

        // A call leaves before the tap, and its answer comes after the
        // refusal: it was made before it, so the card stays away.
        final before = dedicated.refresh();
        await pumpEventQueue();
        answers.add(GiftClaim(outcome));
        await state.claim();
        expect(state.showsCard, isFalse);
        calls[1].complete(
          DedicatedConfigs.fromJson(body(blocked: false, claimed: false)),
        );
        await before;
        expect(state.showsCard, isFalse);
        expect(state.event, isNull);

        // The team turns gifts on again: the next answer names the event.
        final after = dedicated.refresh();
        await pumpEventQueue();
        calls[2].complete(
          DedicatedConfigs.fromJson(body(blocked: false, claimed: false)),
        );
        await after;
        expect(state.showsCard, isTrue);
        answers.add(
          GiftClaim(GiftClaimOutcome.added, quota: _withGift, until: _ends),
        );
        await state.claim();
        expect(claims, hasLength(2));
        expect(state.showsAdded, isTrue);
      });
    }

    test('ended: the card stays away for the run, whatever later answers '
        'say', () async {
      final dedicated = DedicatedState(
        fetch: ({bool? viaTunnel}) async =>
            DedicatedConfigs.fromJson(body(blocked: false, claimed: false)),
      );
      addTearDown(dedicated.dispose);
      await dedicated.refresh();
      final state = await made(dedicated);
      answers.add(const GiftClaim(GiftClaimOutcome.ended));
      await state.claim();
      await dedicated.refresh();
      await dedicated.refresh();
      expect(state.event, isNull);
      expect(state.showsCard, isFalse);
    });

    test('a change of language while a call is on its way sends a call of '
        'its own after it, in the new language', () async {
      final calls = <Completer<DedicatedConfigs>>[];
      final dedicated = DedicatedState(
        fetch: ({bool? viaTunnel}) {
          final call = Completer<DedicatedConfigs>();
          calls.add(call);
          return call.future;
        },
      );
      addTearDown(dedicated.dispose);
      final launch = dedicated.refresh();
      await pumpEventQueue();
      calls[0].complete(
        DedicatedConfigs.fromJson(body(blocked: false, claimed: false)),
      );
      await launch;
      final state = await made(dedicated);
      state.languageChanged('en');

      // A call in the old language is on its way when the language changes.
      final running = dedicated.refresh();
      await pumpEventQueue();
      expect(calls, hasLength(2));
      state.languageChanged('fa');
      await pumpEventQueue();
      expect(calls, hasLength(2));
      calls[1].complete(
        DedicatedConfigs.fromJson(body(blocked: false, claimed: false)),
      );
      await running;
      await pumpEventQueue();
      expect(calls, hasLength(3));
      calls[2].complete(
        DedicatedConfigs.fromJson(body(blocked: false, claimed: false)),
      );
      await pumpEventQueue();
    });

    test('an answer made before a claim is kept on the phone with the '
        'allowance the claim brought, so a launch before the next answer '
        'shows the gift', () async {
      final now = DateTime.now();
      final calls = <Completer<DedicatedConfigs>>[];
      final dedicated = DedicatedState(
        now: () => now,
        fetch: ({bool? viaTunnel}) {
          final call = Completer<DedicatedConfigs>();
          calls.add(call);
          return call.future;
        },
      );
      addTearDown(dedicated.dispose);
      final launch = dedicated.refresh();
      await pumpEventQueue();
      calls[0].complete(
        DedicatedConfigs.fromJson(body(blocked: true, claimed: false)),
      );
      await launch;

      final before = dedicated.refresh();
      await pumpEventQueue();
      final state = await made(dedicated);
      answers.add(
        GiftClaim(GiftClaimOutcome.added, quota: _withGift, until: _ends),
      );
      await state.claim();
      calls[1].complete(
        DedicatedConfigs.fromJson(body(blocked: true, claimed: false)),
      );
      await before;
      await pumpEventQueue();

      final prefs = await SharedPreferences.getInstance();
      final kept =
          jsonDecode(prefs.getString(DedicatedState.prefSaved)!) as Map;
      final quota = (kept['body'] as Map)['quota'] as Map;
      expect(quota['blocked'], isFalse);
      expect(quota['event_gift_bytes'], 3 << 30);
      expect(quota['limit_bytes'], 6 << 30);

      // The app is closed before the call after the claim is answered.
      final next = DedicatedState(
        now: () => now,
        fetch: ({bool? viaTunnel}) => Completer<DedicatedConfigs>().future,
      );
      addTearDown(next.dispose);
      await next.restoreSaved();
      expect(next.isBlocked, isFalse);
      expect(next.quota!.eventGiftBytes, 3 << 30);
      expect(next.quota!.remainingBytes, 6 << 30);
    });

    test('a claim with no call on its way is kept on the phone at once, so '
        'a launch before the next answer shows the gift', () async {
      final now = DateTime.now();
      final calls = <Completer<DedicatedConfigs>>[];
      final dedicated = DedicatedState(
        now: () => now,
        fetch: ({bool? viaTunnel}) {
          final call = Completer<DedicatedConfigs>();
          calls.add(call);
          return call.future;
        },
      );
      addTearDown(dedicated.dispose);
      // The answer at launch: the day's data spent until later today, and
      // the event's card.
      final launch = dedicated.refresh();
      await pumpEventQueue();
      calls[0].complete(
        DedicatedConfigs.fromJson(
          body(
            blocked: true,
            claimed: false,
            resets: now.add(const Duration(hours: 6)),
          ),
        ),
      );
      await launch;
      await pumpEventQueue();
      expect(dedicated.isBlocked, isTrue);

      // No call is on its way at the tap. The call after the claim never
      // answers: the app is closed first, or the network drops it.
      final state = await made(dedicated);
      answers.add(
        GiftClaim(GiftClaimOutcome.added, quota: _withGift, until: _ends),
      );
      await state.claim();
      await pumpEventQueue();
      expect(calls, hasLength(2));

      final prefs = await SharedPreferences.getInstance();
      final kept =
          jsonDecode(prefs.getString(DedicatedState.prefSaved)!) as Map;
      final quota = (kept['body'] as Map)['quota'] as Map;
      expect(quota['blocked'], isFalse);
      expect(quota['event_gift_bytes'], 3 << 30);
      expect(quota['remaining_bytes'], 6 << 30);

      final next = DedicatedState(
        now: () => now,
        fetch: ({bool? viaTunnel}) => Completer<DedicatedConfigs>().future,
      );
      addTearDown(next.dispose);
      await next.restoreSaved();
      expect(next.isBlocked, isFalse);
      expect(next.quota!.eventGiftBytes, 3 << 30);
      expect(next.quota!.remainingBytes, 6 << 30);
      // The rest of the kept answer is as the launch answer left it.
      expect(next.giftEvent?.id, 7);
    });

    test('an allowance taken for an account deleted meanwhile is not kept '
        'with the next account\'s answer', () async {
      Completer<void>? hold;
      var answer = body(blocked: true, claimed: false);
      final dedicated = DedicatedState(
        prefs: () async {
          final wait = hold;
          if (wait != null) await wait.future;
          return SharedPreferences.getInstance();
        },
        fetch: ({bool? viaTunnel}) async => DedicatedConfigs.fromJson(answer),
      );
      addTearDown(dedicated.dispose);
      await dedicated.refresh();
      await pumpEventQueue();

      // The disk is slow when a claim brings its allowance, and the account
      // is deleted before the write. The next account gets its own answer.
      final slow = hold = Completer<void>();
      dedicated.adoptQuota(_withGift);
      hold = null;
      dedicated.forgetAccount();
      dedicated.reset();
      answer = body(blocked: false, claimed: false);
      await dedicated.refresh();
      await pumpEventQueue();
      slow.complete();
      await pumpEventQueue();

      final prefs = await SharedPreferences.getInstance();
      final kept =
          jsonDecode(prefs.getString(DedicatedState.prefSaved)!) as Map;
      final quota = (kept['body'] as Map)['quota'] as Map;
      expect(quota['event_gift_bytes'], 0);
      expect(quota['limit_bytes'], 1 << 30);
    });

    test('the allowance kept on the phone reads back as it was', () {
      final quota = QuotaStatus(
        unlimited: false,
        limitBytes: 6 << 30,
        usedBytes: 1 << 30,
        remainingBytes: 5 << 30,
        blocked: false,
        resetsAt: DateTime.utc(2026, 12, 24, 20, 30),
        bonusBytes: 1 << 30,
        eventGiftBytes: 3 << 30,
      );
      final back = QuotaStatus.fromJson(
        jsonDecode(jsonEncode(quota.toJson())) as Map<String, dynamic>,
      );
      expect(back.unlimited, quota.unlimited);
      expect(back.limitBytes, quota.limitBytes);
      expect(back.usedBytes, quota.usedBytes);
      expect(back.remainingBytes, quota.remainingBytes);
      expect(back.blocked, quota.blocked);
      expect(back.resetsAt, quota.resetsAt);
      expect(back.bonusBytes, quota.bonusBytes);
      expect(back.eventGiftBytes, quota.eventGiftBytes);
      expect(
        QuotaStatus.fromJson(const {}).toJson().containsKey('resets_at'),
        isFalse,
      );
    });

    test('refreshAfter with no call on its way sends one call', () async {
      var calls = 0;
      final dedicated = DedicatedState(
        fetch: ({bool? viaTunnel}) async {
          calls++;
          return DedicatedConfigs.fromJson(
            body(blocked: false, claimed: false),
          );
        },
      );
      addTearDown(dedicated.dispose);
      await dedicated.refreshAfter();
      expect(calls, 1);
    });

    test('a claim the team cleared: an answer to a call sent after the '
        'claim brings the card back', () async {
      var next = body(blocked: false, claimed: false);
      final dedicated = DedicatedState(
        fetch: ({bool? viaTunnel}) async => DedicatedConfigs.fromJson(next),
      );
      addTearDown(dedicated.dispose);
      await dedicated.refresh();
      final state = await made(dedicated);
      answers.add(
        GiftClaim(GiftClaimOutcome.added, quota: _withGift, until: _ends),
      );
      next = body(blocked: false, claimed: true, gift: 3 << 30);
      await state.claim();
      await pumpEventQueue();
      expect(state.showsAdded, isTrue);

      // The team clears its test devices' claims in the dashboard.
      next = body(blocked: false, claimed: false);
      await dedicated.refresh();
      expect(state.showsAdded, isFalse);
      expect(state.showsCard, isTrue);
      await pumpEventQueue();
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString(EventGiftState.claimedKey)!), isEmpty);

      // The gift can be taken again.
      answers.add(
        GiftClaim(GiftClaimOutcome.added, quota: _withGift, until: _ends),
      );
      await state.claim();
      expect(claims, hasLength(2));
      expect(state.showsAdded, isTrue);
    });

    test(
      'a gift taken in an earlier run: the kept answer shows the line, '
      'and a fresh answer that says it is not taken shows the card',
      () async {
        final now = DateTime.now();
        SharedPreferences.setMockInitialValues({
          EventGiftState.claimedKey: '[7]',
          DedicatedState.prefSaved: jsonEncode({
            'at': now.toUtc().toIso8601String(),
            'body': body(blocked: false, claimed: false),
          }),
        });
        final fresh = Completer<DedicatedConfigs>();
        final dedicated = DedicatedState(
          now: () => now,
          fetch: ({bool? viaTunnel}) => fresh.future,
        );
        addTearDown(dedicated.dispose);
        await dedicated.restoreSaved();
        final state = await made(dedicated);
        expect(state.showsAdded, isTrue);
        final refresh = dedicated.refresh();
        fresh.complete(
          DedicatedConfigs.fromJson(body(blocked: false, claimed: false)),
        );
        await refresh;
        expect(state.showsAdded, isFalse);
        expect(state.showsCard, isTrue);
      },
    );

    for (final taken in [true, false]) {
      test(
        'the end of the event ${taken ? 'of a taken gift' : 'of a gift '
                  'not taken'}: the allowance stops naming the gift'
        '${taken ? ', and the servers are asked for again a while later' : ''}',
        () {
          fakeAsync((async) {
            final start = DateTime.utc(2026, 12, 24, 12);
            final ends = start.add(const Duration(minutes: 30));
            var calls = 0;
            final dedicated = DedicatedState(
              now: () => start.add(async.elapsed),
              giftEndWait: () => const Duration(minutes: 2),
              fetch: ({bool? viaTunnel}) async {
                calls++;
                return DedicatedConfigs.fromJson(
                  calls == 1
                      ? body(
                          blocked: false,
                          claimed: taken,
                          gift: taken ? 3 << 30 : 0,
                          ends: ends,
                        )
                      : ({...body(blocked: false, claimed: false)}
                          ..remove('gift_event')),
                );
              },
            );
            unawaited(dedicated.refresh());
            async.flushMicrotasks();
            expect(calls, 1);
            expect(dedicated.giftEvent, isNotNull);
            expect(dedicated.quota!.hasEventGift, taken);

            async.elapse(const Duration(minutes: 30, seconds: 1));
            expect(dedicated.giftEvent, isNull);
            expect(dedicated.quota!.hasEventGift, isFalse);
            // The numbers stay the backend's until its next answer.
            expect(
              dedicated.quota!.limitBytes,
              (1 << 30) + (taken ? 3 << 30 : 0),
            );
            expect(calls, 1);

            async.elapse(const Duration(minutes: 2));
            expect(calls, taken ? 2 : 1);
            expect(dedicated.quota!.limitBytes, 1 << 30);
            dedicated.dispose();
          });
        },
      );
    }
  });

  group('the event from the answer for the servers', () {
    Future<DedicatedState> kept(Map<String, dynamic> body, DateTime at) async {
      SharedPreferences.setMockInitialValues({
        DedicatedState.prefSaved: jsonEncode({
          'at': at.toUtc().toIso8601String(),
          'body': body,
        }),
      });
      final dedicated = DedicatedState(
        now: () => at,
        fetch: ({bool? viaTunnel}) async => throw StateError('offline'),
      );
      addTearDown(dedicated.dispose);
      await dedicated.restoreSaved();
      return dedicated;
    }

    Map<String, dynamic> answer(DateTime ends) => {
      'configs': ['vless://u@192.0.2.10:443?security=reality#DE'],
      'quota': {
        'unlimited': false,
        'limit_bytes': 6 << 30,
        'used_bytes': 0,
        'remaining_bytes': 6 << 30,
        'blocked': false,
        'event_gift_bytes': 3 << 30,
      },
      'gift_event': {
        'id': 7,
        'picture': 'lantern',
        'ends_at': ends.toUtc().toIso8601String(),
        'bytes_per_day': 3 << 30,
        'claimed': false,
      },
    };

    test('a kept answer shows its event while the event runs', () async {
      final now = DateTime.now();
      final dedicated = await kept(
        answer(now.add(const Duration(hours: 5))),
        now,
      );
      expect(dedicated.giftEvent!.id, 7);
      expect(dedicated.giftEvent!.picture, GiftPicture.lantern);
      expect(dedicated.quota!.eventGiftBytes, 3 << 30);
      final state = await made(dedicated);
      expect(state.showsCard, isTrue);
    });

    test('a kept answer past the event\'s end shows nothing', () async {
      final now = DateTime.now();
      final dedicated = await kept(
        answer(now.subtract(const Duration(minutes: 1))),
        now,
      );
      expect(dedicated.giftEvent, isNull);
      final state = await made(dedicated);
      expect(state.event, isNull);
      expect(state.showsCard, isFalse);
      expect(state.showsWaiting, isFalse);
      expect(state.showsAdded, isFalse);
    });

    test('a fresh answer without an event takes the card away', () async {
      var body = answer(DateTime.now().add(const Duration(hours: 5)));
      final dedicated = DedicatedState(
        fetch: ({bool? viaTunnel}) async => DedicatedConfigs.fromJson(body),
      );
      addTearDown(dedicated.dispose);
      await dedicated.refresh();
      expect(dedicated.giftEvent!.id, 7);
      body = {...body}..remove('gift_event');
      await dedicated.refresh();
      expect(dedicated.giftEvent, isNull);
    });

    test('an account deletion forgets the event', () async {
      final dedicated = DedicatedState(
        fetch: ({bool? viaTunnel}) async => DedicatedConfigs.fromJson(
          answer(DateTime.now().add(const Duration(hours: 5))),
        ),
      );
      addTearDown(dedicated.dispose);
      await dedicated.refresh();
      expect(dedicated.giftEvent, isNotNull);
      dedicated.reset();
      expect(dedicated.giftEvent, isNull);
    });
  });
}
