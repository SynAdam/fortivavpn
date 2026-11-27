import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/account_service.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/services/report_queue.dart';
import 'package:fortiva_vpn/services/review_ask_report.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The report of each time the app asked Google Play for its rating card:
/// Play's answer folded to a short code, the two rows of one ask, and the
/// queue they wait in.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<({String path, Map<String, dynamic> body})> posts;
  late Object? Function(String path)? fail;
  late int registers;
  late DateTime now;

  /// When the app asked: 10:00 in Tehran on 2026-12-03.
  final askedAt = DateTime.utc(2026, 12, 3, 6, 30, 2, 123, 456);
  const askedStamp = '2026-12-03T06:30:02.123456Z';

  ReportQueue queue() => ReportQueue.reviewAsks(
    post: (p, body) async {
      final error = fail?.call(p);
      if (error != null) throw error;
      posts.add((path: p, body: jsonDecode(jsonEncode(body))));
    },
    deviceId: () async => 'DEV-1',
    register: () async => registers++,
    clock: () => now,
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ReportQueue.resetForTest();
    posts = [];
    fail = null;
    registers = 0;
    now = askedAt;
  });

  group('answerOf', () {
    test('Play took the request', () {
      expect(ReviewAskReport.answerOf({'ok': true}, null), (
        ok: true,
        error: null,
      ));
    });

    test("Play's number for an error is sent as text", () {
      for (final code in [-1, -2, -100, 9999, -9999]) {
        expect(ReviewAskReport.answerOf({'ok': false, 'error': code}, null), (
          ok: false,
          error: '$code',
        ), reason: '$code');
      }
    });

    test('activity_gone is kept', () {
      expect(
        ReviewAskReport.answerOf({'ok': false, 'error': 'activity_gone'}, null),
        (ok: false, error: 'activity_gone'),
      );
    });

    test('the text of an exception is never sent', () async {
      const text = 'Failed to bind to the service on 192.0.2.7';
      final answer = {'ok': false, 'error': text};
      expect(ReviewAskReport.answerOf(answer, null), (
        ok: false,
        error: 'exception',
      ));
      await ReviewAskReport(
        queue: queue(),
      ).answered(ask: 1, at: askedAt, answer: answer);
      expect(posts.single.body['items'], [
        {'ask': 1, 'client_ts': askedStamp, 'ok': false, 'error': 'exception'},
      ]);
      expect(jsonEncode(posts.single.body), isNot(contains('192.0.2.7')));
    });

    test('a platform without the call is no_plugin', () {
      expect(
        ReviewAskReport.answerOf(
          null,
          MissingPluginException('No implementation found for requestReview'),
        ),
        (ok: false, error: 'no_plugin'),
      );
    });

    test('any other error the call threw is exception', () {
      for (final thrown in [
        PlatformException(code: 'x', message: 'some text'),
        Exception('broke'),
        StateError('broke'),
        'a thrown string',
      ]) {
        expect(ReviewAskReport.answerOf({'ok': true}, thrown), (
          ok: false,
          error: 'exception',
        ), reason: '$thrown');
      }
    });

    test('no answer, or one of another shape, is other', () {
      for (final answer in <Object?>[
        null,
        true,
        'ok',
        1,
        <Object?>[],
        <String, Object?>{},
        {'ok': false},
        {'ok': 'true'},
        {'ok': false, 'error': 10000},
        {'ok': false, 'error': 1.5},
        {'ok': false, 'error': null},
      ]) {
        expect(ReviewAskReport.answerOf(answer, null), (
          ok: false,
          error: 'other',
        ), reason: '$answer');
      }
    });
  });

  test('a row holds the ask, its time in UTC, the answer and a code only '
      'with a refusal', () {
    expect(ReviewAskReport.item(ask: 2, at: askedAt.toLocal()), {
      'ask': 2,
      'client_ts': askedStamp,
      'ok': null,
    });
    expect(ReviewAskReport.item(ask: 2, at: askedAt, ok: true), {
      'ask': 2,
      'client_ts': askedStamp,
      'ok': true,
    });
    expect(ReviewAskReport.item(ask: 2, at: askedAt, ok: false, error: '-1'), {
      'ask': 2,
      'client_ts': askedStamp,
      'ok': false,
      'error': '-1',
    });
  });

  test('the queue: its endpoint, a wait of 30 days, and its storage dropped '
      'with sharing and with the account', () {
    final q = ReportQueue.reviewAsks();
    expect(q.path, 'review-asks');
    expect(q.storageKey, 'fortiva_review_asks_queue');
    expect(q.keptFor, const Duration(days: 30));
    expect(ReportQueue.allKeys, contains(ReportQueue.reviewAsksKey));
    expect(AccountService.accountPrefKeys, contains(ReportQueue.reviewAsksKey));
  });

  test('asked stores the row with no answer and sends nothing', () async {
    final q = queue();
    await ReviewAskReport(queue: q).asked(ask: 1, at: askedAt);
    expect(await q.pending(), [
      {'ask': 1, 'client_ts': askedStamp, 'ok': null},
    ]);
    expect(posts, isEmpty);
  });

  test('answered sends the answer at once, with the time of the ask, and '
      'the waiting row goes with a later flush', () async {
    final q = queue();
    final report = ReviewAskReport(queue: q);
    await report.asked(ask: 1, at: askedAt);
    now = askedAt.add(const Duration(seconds: 7));
    await report.answered(
      ask: 1,
      at: askedAt,
      answer: {'ok': false, 'error': -1},
    );

    final post = posts.single;
    expect(post.path, '/api/v1/devices/DEV-1/review-asks');
    expect(post.body.keys, ['items', 'sent_at']);
    expect(post.body['sent_at'], '2026-12-03T06:30:09.123456Z');
    expect(post.body['items'], [
      {'ask': 1, 'client_ts': askedStamp, 'ok': false, 'error': '-1'},
    ]);

    // The waiting row has the same client_ts, so the backend keeps one row
    // for the two.
    final waiting = [
      {'ask': 1, 'client_ts': askedStamp, 'ok': null},
    ];
    expect(await q.pending(), waiting);
    await q.flush();
    expect(posts, hasLength(2));
    expect(posts.last.body['items'], waiting);
    expect(await q.pending(), isEmpty);
  });

  test('an answer that could not be sent waits with the asked row', () async {
    final q = queue();
    final report = ReviewAskReport(queue: q);
    fail = (_) => ApiException(statusCode: 0, message: 'No internet');
    await report.asked(ask: 3, at: askedAt);
    await report.answered(ask: 3, at: askedAt, answer: {'ok': true});
    expect(posts, isEmpty);
    expect(await q.pending(), [
      {'ask': 3, 'client_ts': askedStamp, 'ok': null},
      {'ask': 3, 'client_ts': askedStamp, 'ok': true},
    ]);

    fail = null;
    await q.flush();
    final sent = [
      for (final p in posts)
        for (final item in p.body['items'] as List) item,
    ];
    // The answer first: rows an immediate send could not send go ahead of
    // the rows that waited longer.
    expect(sent, [
      {'ask': 3, 'client_ts': askedStamp, 'ok': true},
      {'ask': 3, 'client_ts': askedStamp, 'ok': null},
    ]);
    expect(await q.pending(), isEmpty);
  });

  test('nothing is stored or sent while sharing is off', () async {
    SharedPreferences.setMockInitialValues({
      VpnEventReporter.sharePrefKey: false,
    });
    final q = queue();
    final report = ReviewAskReport(queue: q);
    await report.asked(ask: 1, at: askedAt);
    await report.answered(ask: 1, at: askedAt, answer: {'ok': true});
    await q.flush();
    expect(posts, isEmpty);
    expect(await q.pending(), isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(ReportQueue.reviewAsksKey), isFalse);
  });

  test('turning sharing off drops the asks waiting', () async {
    final q = queue();
    await ReviewAskReport(queue: q).asked(ask: 1, at: askedAt);
    expect(await q.pending(), hasLength(1));
    await VpnEventReporter.setSharing(false);
    expect(await q.pending(), isEmpty);
  });

  test('a 404 registers the device and sends once more', () async {
    final q = queue();
    var calls = 0;
    fail = (_) => calls++ == 0
        ? ApiException(statusCode: 404, message: 'Device not found')
        : null;
    await ReviewAskReport(
      queue: q,
    ).answered(ask: 2, at: askedAt, answer: {'ok': true});
    expect(registers, 1);
    expect(calls, 2);
    expect(posts.single.body['items'], [
      {'ask': 2, 'client_ts': askedStamp, 'ok': true},
    ]);
    expect(await q.pending(), isEmpty);
  });

  test('a row 29 days old is still sent', () async {
    final q = queue();
    await ReviewAskReport(queue: q).asked(ask: 1, at: askedAt);
    now = askedAt.add(const Duration(days: 29));
    await q.flush();
    expect(posts.single.body['items'], [
      {'ask': 1, 'client_ts': askedStamp, 'ok': null},
    ]);
  });

  test('a row 31 days old is dropped', () async {
    final q = queue();
    await ReviewAskReport(queue: q).asked(ask: 1, at: askedAt);
    now = askedAt.add(const Duration(days: 31));
    await q.flush();
    expect(posts, isEmpty);
    expect(await q.pending(), isEmpty);
  });

  test('a waiting ask goes with the other reports when the reporter '
      'flushes', () async {
    final sent = <String>[];
    final reporter = VpnEventReporter(
      send: (_, _, _) async {},
      post: (path, _) async => sent.add(path),
      deviceId: () async => 'DEV-1',
      register: () async {},
      clock: () => now,
    );
    await ReviewAskReport(
      queue: ReportQueue.reviewAsks(clock: () => now),
    ).asked(ask: 1, at: askedAt);

    await reporter.flush();

    expect(sent, ['/api/v1/devices/DEV-1/review-asks']);
  });
}
