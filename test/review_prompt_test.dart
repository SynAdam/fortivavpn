import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/account_service.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/core/state/review_prompt.dart';
import 'package:fortiva_vpn/data/models/app_config.dart';
import 'package:fortiva_vpn/data/models/review_prompt_rules.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/invite_home.dart' show FakeDedicated;
import 'helpers/review_ask_report.dart';

/// 10:00 in Tehran on 2026-10-06.
final _t0 = DateTime.utc(2026, 10, 6, 6, 30);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DateTime now;
  late String? installer;
  late int requests;
  late Object? requestError;
  late FakeReviewAskReport report;

  /// What the report had been told when Play was asked.
  late List<ReviewAskCall>? reportedBeforeRequest;

  /// How long Play takes to answer, on the test clock.
  late Duration requestTakes;

  /// What the backend sent in the register answer's review_prompt block.
  late ReviewPromptRules? rules;

  ReviewPrompt make() => ReviewPrompt(
    installer: () async => installer,
    request: () async {
      requests++;
      reportedBeforeRequest = [...report.calls];
      now = now.add(requestTakes);
      if (requestError != null) throw requestError!;
      return {'ok': true};
    },
    openListing: () async => true,
    clock: () => now,
    report: report,
    rules: () => rules,
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    now = _t0;
    installer = ReviewPrompt.playInstaller;
    requests = 0;
    requestError = null;
    report = FakeReviewAskReport();
    reportedBeforeRequest = null;
    requestTakes = Duration.zero;
    rules = null;
  });

  /// Let the record's queued writes, and what follows them, finish.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  /// A verified connect on each of [days] Tehran days, ending at [_t0].
  Future<void> goodDays(ReviewPrompt review, int days) async {
    for (var i = days - 1; i >= 0; i--) {
      now = _t0.subtract(Duration(days: i));
      review.record(VpnEventType.connected);
      // A second connect the same day counts once.
      review.record(VpnEventType.connected);
    }
    now = _t0;
  }

  /// A tunnel up long enough, as of now.
  DateTime longEnough() => now.subtract(ReviewPrompt.minSession);

  test('due on the second day with a tunnel up five minutes', () async {
    final review = make();
    await goodDays(review, 2);
    expect(await review.due(enabled: true, upSince: longEnough()), isTrue);
  });

  test('not due after one day, however many connects', () async {
    final review = make();
    await goodDays(review, 1);
    for (var i = 0; i < 10; i++) {
      review.record(VpnEventType.connected);
    }
    expect(await review.due(enabled: true, upSince: longEnough()), isFalse);
  });

  test('not due while the switch is off', () async {
    final review = make();
    await goodDays(review, 3);
    expect(await review.due(enabled: false, upSince: longEnough()), isFalse);
  });

  test('not due on an install that did not come from Play', () async {
    for (final other in [
      null,
      'org.telegram.messenger',
      'com.google.android.packageinstaller',
    ]) {
      SharedPreferences.setMockInitialValues({});
      installer = other;
      final review = make();
      await goodDays(review, 3);
      expect(
        await review.due(enabled: true, upSince: longEnough()),
        isFalse,
        reason: '$other',
      );
      expect(review.fromPlay, isFalse);
    }
  });

  test('knows a Play install, for the Settings item', () async {
    final review = make();
    await review.due(enabled: false, upSince: null);
    expect(review.fromPlay, isTrue);
  });

  test('not due until the tunnel has been up five minutes', () async {
    final review = make();
    await goodDays(review, 3);
    final justUp = now.subtract(const Duration(minutes: 4, seconds: 59));
    expect(await review.due(enabled: true, upSince: justUp), isFalse);
    expect(await review.due(enabled: true, upSince: null), isFalse);
  });

  test('a failure or a drop holds the ask for a day', () async {
    for (final failure in [
      VpnEventType.connectFailed,
      VpnEventType.verifyFailed,
      VpnEventType.dropped,
    ]) {
      SharedPreferences.setMockInitialValues({});
      final review = make();
      await goodDays(review, 3);
      review.record(failure);
      now = _t0.add(const Duration(hours: 23, minutes: 59));
      expect(
        await review.due(enabled: true, upSince: longEnough()),
        isFalse,
        reason: '$failure',
      );
      now = _t0.add(const Duration(hours: 24));
      expect(
        await review.due(enabled: true, upSince: longEnough()),
        isTrue,
        reason: '$failure',
      );
    }
  });

  test('a user disconnect or a heartbeat is not a failure', () async {
    final review = make();
    await goodDays(review, 3);
    review.record(VpnEventType.disconnected);
    review.record(VpnEventType.heartbeat);
    review.record(VpnEventType.doorSwitched);
    expect(await review.due(enabled: true, upSince: longEnough()), isTrue);
  });

  test('days are Tehran days', () async {
    final review = make();
    // 23:59 and 00:01 in Tehran: the same UTC date, two Tehran days.
    now = DateTime.utc(2026, 10, 4, 20, 29);
    review.record(VpnEventType.connected);
    now = DateTime.utc(2026, 10, 4, 20, 30);
    expect(await review.due(enabled: true, upSince: longEnough()), isFalse);
    now = DateTime.utc(2026, 10, 4, 20, 31);
    review.record(VpnEventType.connected);
    expect(await review.due(enabled: true, upSince: longEnough()), isTrue);
    expect(
      ReviewPrompt.tehranDay(DateTime.utc(2026, 10, 4, 20, 29)),
      '2026-10-04',
    );
    expect(
      ReviewPrompt.tehranDay(DateTime.utc(2026, 10, 4, 20, 30)),
      '2026-10-05',
    );
  });

  test('asks once per run, then waits 30 days, at most twelve times', () async {
    expect(ReviewPrompt.askGap, const Duration(days: 30));
    expect(ReviewPrompt.maxAsks, 12);
    var review = make();
    await goodDays(review, 3);
    await review.ask();
    expect(requests, 1);
    expect(review.askedThisRun, isTrue);
    expect(await review.due(enabled: true, upSince: longEnough()), isFalse);
    await review.ask();
    expect(requests, 1);

    // A new run the next day: the gap holds.
    now = _t0.add(const Duration(days: 1));
    review = make();
    expect(await review.due(enabled: true, upSince: longEnough()), isFalse);

    // After each gap once more, up to the most, and then never again.
    for (var ask = 2; ask <= ReviewPrompt.maxAsks; ask++) {
      now = now.add(ReviewPrompt.askGap);
      review = make();
      expect(
        await review.due(enabled: true, upSince: longEnough()),
        isTrue,
        reason: 'ask $ask',
      );
      await review.ask();
    }
    expect(requests, ReviewPrompt.maxAsks);
    now = now.add(ReviewPrompt.askGap * 4);
    review = make();
    expect(await review.due(enabled: true, upSince: longEnough()), isFalse);
  });

  test('a failed request still counts as an ask and never throws', () async {
    final review = make();
    await goodDays(review, 3);
    requestError = Exception('Play is not there');
    await review.ask();
    expect(requests, 1);
    now = _t0.add(const Duration(days: 1));
    expect(await make().due(enabled: true, upSince: longEnough()), isFalse);
  });

  group('the backend rules', () {
    test('a hold stops the ask, and nothing else does', () async {
      final review = make();
      await goodDays(review, 2);
      rules = const ReviewPromptRules(hold: true);
      expect(await review.due(enabled: true, upSince: longEnough()), isFalse);
      rules = const ReviewPromptRules();
      expect(await review.due(enabled: true, upSince: longEnough()), isTrue);
    });

    test('a hold stops every moment', () async {
      final review = make();
      await goodDays(review, 2);
      review.noteStanding(premium: false);
      await settle();
      review.noteStanding(premium: true);
      await settle();
      rules = const ReviewPromptRules(hold: true);
      for (final moment in ReviewMoment.values) {
        expect(
          await review.due(
            enabled: true,
            moment: moment,
            upSince: longEnough(),
            endedAt: now,
          ),
          isFalse,
          reason: '$moment',
        );
      }
    });

    test('its numbers replace the app\'s own', () async {
      rules = const ReviewPromptRules(minDays: 3, everyDays: 7, maxAsks: 2);
      var review = make();
      await goodDays(review, 2);
      expect(await review.due(enabled: true, upSince: longEnough()), isFalse);
      await goodDays(review, 3);
      expect(await review.due(enabled: true, upSince: longEnough()), isTrue);
      await review.ask();
      now = now.add(const Duration(days: 6, hours: 23));
      review = make();
      expect(await review.due(enabled: true, upSince: longEnough()), isFalse);
      now = now.add(const Duration(hours: 1));
      expect(await review.due(enabled: true, upSince: longEnough()), isTrue);
      await review.ask();
      now = now.add(const Duration(days: 60));
      review = make();
      expect(await review.due(enabled: true, upSince: longEnough()), isFalse);
    });

    test('more good days than the record keeps are capped', () async {
      rules = const ReviewPromptRules(minDays: 30);
      final review = make();
      await goodDays(review, ReviewPrompt.keptDays - 1);
      expect(await review.due(enabled: true, upSince: longEnough()), isFalse);
      await goodDays(review, ReviewPrompt.keptDays + 3);
      expect(await review.due(enabled: true, upSince: longEnough()), isTrue);
    });

    test('a missing block is read as none, not as a broken answer', () {
      expect(ReviewPromptRules.fromJson(null), isNull);
      expect(ReviewPromptRules.fromJson('hold'), isNull);
      final read = ReviewPromptRules.fromJson({
        'hold': 'yes',
        'min_days': 0,
        'every_days': '30',
        'max_asks': 4,
      })!;
      expect(read.hold, isFalse);
      expect(read.minDays, isNull);
      expect(read.everyDays, isNull);
      expect(read.maxAsks, 4);
      expect(ReviewPromptRules.fromJson({'hold': true})!.hold, isTrue);
    });
  });

  test('a spent allowance holds the ask for a day', () async {
    final review = make();
    await goodDays(review, 2);
    review.noteLimit();
    now = _t0.add(const Duration(hours: 23, minutes: 59));
    expect(await review.due(enabled: true, upSince: longEnough()), isFalse);
    now = _t0.add(const Duration(hours: 24));
    expect(await review.due(enabled: true, upSince: longEnough()), isTrue);
  });

  test('an allowance that stays spent keeps the hold going', () async {
    final review = make();
    await goodDays(review, 2);
    review.noteLimit();
    // Noted again within the hour: not written.
    now = _t0.add(const Duration(minutes: 30));
    review.noteLimit();
    now = _t0.add(const Duration(hours: 24));
    expect(await review.due(enabled: true, upSince: longEnough()), isTrue);
    // Still spent an hour after the first note: written again.
    now = _t0.add(const Duration(hours: 2));
    review.noteLimit();
    now = _t0.add(const Duration(hours: 25));
    expect(await review.due(enabled: true, upSince: longEnough()), isFalse);
  });

  group('after a stop', () {
    test('due when the session the user ended lasted five minutes', () async {
      final review = make();
      await goodDays(review, 2);
      final ended = now.subtract(const Duration(seconds: 2));
      expect(
        await review.due(
          enabled: true,
          moment: ReviewMoment.afterStop,
          upSince: ended.subtract(ReviewPrompt.minSession),
          endedAt: ended,
        ),
        isTrue,
      );
    });

    test('not after a short session, nor without its times', () async {
      final review = make();
      await goodDays(review, 2);
      final ended = now.subtract(const Duration(seconds: 2));
      expect(
        await review.due(
          enabled: true,
          moment: ReviewMoment.afterStop,
          upSince: ended.subtract(const Duration(minutes: 4, seconds: 59)),
          endedAt: ended,
        ),
        isFalse,
      );
      expect(
        await review.due(
          enabled: true,
          moment: ReviewMoment.afterStop,
          upSince: longEnough(),
        ),
        isFalse,
      );
    });

    test('not within a day of a failure', () async {
      final review = make();
      await goodDays(review, 2);
      review.record(VpnEventType.dropped);
      final ended = now.add(const Duration(hours: 1));
      now = ended;
      expect(
        await review.due(
          enabled: true,
          moment: ReviewMoment.afterStop,
          upSince: ended.subtract(const Duration(minutes: 30)),
          endedAt: ended,
        ),
        isFalse,
      );
    });
  });

  group('good news', () {
    Future<bool> dueForNews(ReviewPrompt review) =>
        review.due(enabled: true, moment: ReviewMoment.goodNews, upSince: null);

    test('Premium that starts is good news, with no tunnel needed', () async {
      final review = make();
      await goodDays(review, 2);
      review.noteStanding(premium: false);
      await settle();
      expect(review.goodNewsWaiting, isFalse);
      expect(await dueForNews(review), isFalse);
      var heard = 0;
      review.addListener(() => heard++);
      review.noteStanding(premium: true);
      await settle();
      expect(review.goodNewsWaiting, isTrue);
      expect(review.goodNewsAt, _t0);
      expect(heard, 1);
      expect(await dueForNews(review), isTrue);
    });

    test('the first reading on an install is not news', () async {
      final review = make();
      await goodDays(review, 2);
      review.noteStanding(premium: true, inviteBytes: 1 << 30);
      await settle();
      expect(review.goodNewsWaiting, isFalse);
      expect(await dueForNews(review), isFalse);
    });

    test('Premium that goes on is not news, nor is it ending', () async {
      final review = make();
      await goodDays(review, 2);
      review.noteStanding(premium: true);
      await settle();
      // A later run reads it again.
      final later = make();
      later.noteStanding(premium: true);
      await settle();
      later.noteStanding(premium: false);
      await settle();
      expect(later.goodNewsWaiting, isFalse);
      expect(await dueForNews(later), isFalse);
    });

    test(
      'invite bytes that grow are good news, and shrinking is not',
      () async {
        final review = make();
        await goodDays(review, 2);
        review.noteStanding(inviteBytes: 1 << 30);
        await settle();
        review.noteStanding(inviteBytes: 1 << 29);
        await settle();
        expect(review.goodNewsWaiting, isFalse);
        review.noteStanding(inviteBytes: 1 << 30);
        await settle();
        expect(review.goodNewsWaiting, isTrue);
        expect(await dueForNews(review), isTrue);
      },
    );

    test('it waits for the next run, for a day', () async {
      var review = make();
      await goodDays(review, 2);
      review.noteStanding(premium: false);
      await settle();
      review.noteStanding(premium: true);
      await settle();
      now = _t0.add(const Duration(hours: 23));
      review = make();
      await settle();
      expect(review.goodNewsWaiting, isTrue);
      expect(await dueForNews(review), isTrue);
      now = _t0.add(const Duration(hours: 24));
      review = make();
      await settle();
      expect(review.goodNewsWaiting, isFalse);
      expect(await dueForNews(review), isFalse);
    });

    test('an ask answers it', () async {
      var review = make();
      await goodDays(review, 2);
      review.noteStanding(premium: false);
      await settle();
      review.noteStanding(premium: true);
      await settle();
      await review.ask();
      expect(review.goodNewsWaiting, isFalse);
      now = now.add(ReviewPrompt.askGap);
      review = make();
      await settle();
      expect(review.goodNewsWaiting, isFalse);
      expect(await dueForNews(review), isFalse);
    });

    test('still needs the good days', () async {
      final review = make();
      await goodDays(review, 1);
      review.noteStanding(premium: false);
      await settle();
      review.noteStanding(premium: true);
      await settle();
      expect(review.goodNewsWaiting, isTrue);
      expect(await dueForNews(review), isFalse);
    });

    test('Premium that ends takes back the news not asked about yet', () async {
      var review = make();
      await goodDays(review, 2);
      review.noteStanding(premium: false);
      await settle();
      review.noteStanding(premium: true);
      await settle();
      expect(review.goodNewsWaiting, isTrue);
      // Refunded two hours later, before any ask.
      now = _t0.add(const Duration(hours: 2));
      var heard = 0;
      review.addListener(() => heard++);
      review.noteStanding(premium: false);
      await settle();
      expect(heard, 1);
      expect(review.goodNewsWaiting, isFalse);
      expect(await dueForNews(review), isFalse);
      // Nor in the next run within the day.
      review = make();
      await settle();
      expect(review.goodNewsWaiting, isFalse);
      expect(await dueForNews(review), isFalse);
    });

    test('Premium that starts ends the hold after a spent allowance', () async {
      final review = make();
      await goodDays(review, 2);
      review.noteStanding(premium: false);
      await settle();
      // Bought from the limit sheet, minutes after the allowance ran out.
      review.noteLimit();
      now = _t0.add(const Duration(minutes: 3));
      review.noteStanding(premium: true);
      await settle();
      expect(await dueForNews(review), isTrue);
      expect(await review.due(enabled: true, upSince: longEnough()), isTrue);
      // With Premium there is no allowance to note.
      now = _t0.add(const Duration(hours: 2));
      review.noteLimit();
      await settle();
      expect(await review.due(enabled: true, upSince: longEnough()), isTrue);
    });

    test('invite bytes from before Premium are forgotten while it lasts, so '
        'Premium ending is not news', () async {
      final review = make();
      await goodDays(review, 2);
      QuotaStatus limited(int bonus) => QuotaStatus(
        unlimited: false,
        limitBytes: 100 << 20,
        usedBytes: 10 << 20,
        remainingBytes: 90 << 20,
        blocked: false,
        bonusBytes: bonus,
      );
      final dedicated = FakeDedicated(limited(1 << 30));
      review.follow(dedicated: dedicated);
      await settle();
      dedicated.become(
        const QuotaStatus(
          unlimited: true,
          limitBytes: 0,
          usedBytes: 0,
          remainingBytes: 0,
          blocked: false,
        ),
      );
      await settle();
      // Friends kept qualifying meanwhile; Premium ends.
      dedicated.become(limited(3 << 30));
      await settle();
      expect(review.goodNewsWaiting, isFalse);
      expect(await dueForNews(review), isFalse);
      // Growth after that is news again.
      dedicated.become(limited(4 << 30));
      await settle();
      expect(review.goodNewsWaiting, isTrue);
      expect(await dueForNews(review), isTrue);
      review.dispose();
    });
  });

  group('what is about the account', () {
    test('lives under its own key, which an account deletion clears', () async {
      final review = make();
      await goodDays(review, 2);
      review.noteStanding(premium: false, inviteBytes: 1 << 30);
      await settle();
      review.noteLimit();
      await settle();
      final prefs = await SharedPreferences.getInstance();
      final install =
          jsonDecode(prefs.getString(ReviewPrompt.stateKey)!)
              as Map<String, dynamic>;
      final account =
          jsonDecode(prefs.getString(ReviewPrompt.standingKey)!)
              as Map<String, dynamic>;
      expect(install.keys.toSet(), {'days', 'asks'});
      expect(account.keys.toSet(), {'premium', 'invite_bytes', 'limited_at'});
      expect(
        AccountService.accountPrefKeys,
        contains(ReviewPrompt.standingKey),
      );
      expect(AccountService.keptPrefKeys, contains(ReviewPrompt.stateKey));
      expect(
        AccountService.keptPrefKeys,
        isNot(contains(ReviewPrompt.standingKey)),
      );
    });

    test('forgetAccount drops it, in this run as well, and keeps the days '
        'and asks', () async {
      final review = make();
      await goodDays(review, 2);
      review.noteStanding(premium: false);
      await settle();
      review.noteStanding(premium: true);
      await settle();
      expect(review.goodNewsWaiting, isTrue);
      await review.forgetAccount();
      expect(review.goodNewsWaiting, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString(ReviewPrompt.standingKey)!), isEmpty);
      // The new account's first reading is only written down.
      review.noteStanding(premium: true);
      await settle();
      expect(review.goodNewsWaiting, isFalse);
      // The days are still there.
      expect(await review.due(enabled: true, upSince: longEnough()), isTrue);
    });

    test('an unreadable account part starts over and keeps the rest', () async {
      final review = make();
      await goodDays(review, 2);
      await settle();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(ReviewPrompt.standingKey, '[1, 2');
      expect(await make().due(enabled: true, upSince: longEnough()), isTrue);
    });
  });

  test('an unreadable record starts over instead of failing', () async {
    SharedPreferences.setMockInitialValues({ReviewPrompt.stateKey: '{nope'});
    final review = make();
    expect(await review.due(enabled: true, upSince: longEnough()), isFalse);
    await goodDays(review, 3);
    expect(await review.due(enabled: true, upSince: longEnough()), isTrue);
  });

  group('reports each ask', () {
    test('the ask is reported before Play is asked', () async {
      final review = make();
      await goodDays(review, 3);
      await review.ask();
      final before = reportedBeforeRequest!;
      expect(before, hasLength(1));
      expect(before.single.kind, 'asked');
      expect(before.single.ask, 1);
      expect(before.single.at, _t0);
    });

    test('the ask number is 1, then 2 in a later run past the gap', () async {
      var review = make();
      await goodDays(review, 3);
      await review.ask();

      // A new run on the same saved record, once the gap has passed.
      now = _t0.add(ReviewPrompt.askGap);
      review = make();
      expect(await review.due(enabled: true, upSince: longEnough()), isTrue);
      await review.ask();

      expect([for (final c in report.of('asked')) c.ask], [1, 2]);
      expect([for (final c in report.of('answered')) c.ask], [1, 2]);
      expect(report.of('asked').last.at, _t0.add(ReviewPrompt.askGap));
    });

    test('the answer is reported once it arrives, with the time of the '
        'ask', () async {
      requestTakes = const Duration(seconds: 40);
      final review = make();
      await goodDays(review, 3);
      await review.ask();

      expect([for (final c in reportedBeforeRequest!) c.kind], ['asked']);
      expect([for (final c in report.calls) c.kind], ['asked', 'answered']);
      final answered = report.of('answered').single;
      expect(answered.ask, 1);
      expect(answered.at, _t0);
      expect(answered.answer, {'ok': true});
      expect(answered.thrown, isNull);
    });

    test('a request that throws is still reported as answered, with the '
        'error', () async {
      final error = Exception('Play is not there');
      requestError = error;
      final review = make();
      await goodDays(review, 3);
      await review.ask();

      final answered = report.of('answered').single;
      expect(answered.ask, 1);
      expect(answered.at, _t0);
      expect(answered.answer, isNull);
      expect(answered.thrown, same(error));
    });

    test('a second ask in the same run reports nothing', () async {
      final review = make();
      await goodDays(review, 3);
      await review.ask();
      await review.ask();
      expect(requests, 1);
      expect([for (final c in report.calls) c.kind], ['asked', 'answered']);
    });

    test('an ask whose record cannot be read is reported as ask 0', () async {
      final review = ReviewPrompt(
        installer: () async => installer,
        request: () async => {'ok': true},
        clock: () => now,
        prefs: () => Future.error(StateError('no preferences')),
        report: report,
      );
      await review.ask();
      expect([for (final c in report.calls) c.ask], [0, 0]);
    });

    test('a report that never finishes does not delay the ask', () async {
      report = FakeReviewAskReport(neverDone: true);
      final review = make();
      await goodDays(review, 3);
      await review.ask().timeout(const Duration(seconds: 1));

      expect(requests, 1);
      expect([for (final c in report.calls) c.kind], ['asked', 'answered']);
      final prefs = await SharedPreferences.getInstance();
      final saved =
          jsonDecode(prefs.getString(ReviewPrompt.stateKey)!)
              as Map<String, dynamic>;
      expect(saved['asks'], 1);
    });

    for (final broken in ['throws at once', 'fails later']) {
      test('a report that $broken never stops the ask, and the record still '
          'counts it', () async {
        report = FakeReviewAskReport(
          throwNow: broken == 'throws at once',
          failLater: broken == 'fails later',
        );
        final review = make();
        await goodDays(review, 3);
        await review.ask();
        // Let a failed future's error arrive, so an unhandled one fails the
        // test.
        await pumpEventQueue();

        expect(requests, 1);
        expect([for (final c in report.calls) c.kind], ['asked', 'answered']);
        final prefs = await SharedPreferences.getInstance();
        final saved =
            jsonDecode(prefs.getString(ReviewPrompt.stateKey)!)
                as Map<String, dynamic>;
        expect(saved['asks'], 1);
        expect(saved['asked_at'], _t0.millisecondsSinceEpoch);
        now = _t0.add(const Duration(days: 1));
        expect(await make().due(enabled: true, upSince: longEnough()), isFalse);
      });
    }
  });

  group('review_prompt flag', () {
    test('defaults to off and reads only a true', () {
      expect(FeatureFlags.fromJson({}).reviewPrompt, isFalse);
      expect(
        FeatureFlags.fromJson({'review_prompt': true}).reviewPrompt,
        isTrue,
      );
      expect(
        FeatureFlags.fromJson({'review_prompt': false}).reviewPrompt,
        isFalse,
      );
    });

    test('a value of the wrong type is off, not a broken config', () {
      for (final bad in ['true', 1, <String, dynamic>{}, null]) {
        expect(
          FeatureFlags.fromJson({'review_prompt': bad}).reviewPrompt,
          isFalse,
          reason: '$bad',
        );
      }
    });
  });
}
