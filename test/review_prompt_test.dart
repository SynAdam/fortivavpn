import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/review_prompt.dart';
import 'package:fortiva_vpn/data/models/app_config.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  });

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

  test('due on the third day with a tunnel up five minutes', () async {
    final review = make();
    await goodDays(review, 3);
    expect(await review.due(enabled: true, upSince: longEnough()), isTrue);
  });

  test('not due after two days, however many connects', () async {
    final review = make();
    await goodDays(review, 2);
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
    now = DateTime.utc(2026, 10, 4, 20, 31);
    review.record(VpnEventType.connected);
    now = DateTime.utc(2026, 10, 5, 20, 31);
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

  test('asks once per run, then waits 90 days, at most three times', () async {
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

    // After the gap, twice more, and then never again.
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
