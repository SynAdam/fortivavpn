import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/local_socks.dart';
import 'package:fortiva_vpn/services/app_notice_check.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The background check for messages in the app's own engine
/// (lib/services/app_notice_check.dart), asked for by NoticeJobService.

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel(AppNoticeCheck.channelName);
  const codec = StandardMethodCodec();
  final now = DateTime.utc(2026, 12, 23, 12);

  /// What Dart said to Android on the channel.
  late List<String> toAndroid;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    toAndroid = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      toAndroid.add(call.method);
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    channel.setMethodCallHandler(null);
  });

  /// Every answer Android gets to one ask, as it decodes them. The list
  /// fills in as the answers come.
  List<Object?> ask({String method = 'runCheck', int? startBy}) {
    final answers = <Object?>[];
    unawaited(
      messenger.handlePlatformMessage(
        AppNoticeCheck.channelName,
        codec.encodeMethodCall(
          MethodCall(method, {
            'startBy':
                startBy ??
                now.add(const Duration(seconds: 8)).millisecondsSinceEpoch,
          }),
        ),
        (reply) {
          if (reply == null) {
            answers.add('not implemented');
            return;
          }
          try {
            answers.add(codec.decodeEnvelope(reply));
          } on PlatformException catch (e) {
            answers.add('error ${e.code}');
          }
        },
      ),
    );
    return answers;
  }

  /// Let every pending future and short timer run.
  Future<void> settle([Duration wait = Duration.zero]) =>
      Future<void>.delayed(wait + const Duration(milliseconds: 20));

  AppNoticeCheck listening({
    required Future<Object?> Function() check,
    Duration budget = const Duration(seconds: 5),
  }) {
    final checks = AppNoticeCheck(
      check: check,
      budget: budget,
      clock: () => now,
      android: true,
    );
    checks.listen();
    return checks;
  }

  test('answers once with where the messages came from', () async {
    var after = 0;
    final checks = listening(check: () async => 'backend');
    checks.afterCheck = () async => after++;
    final answers = ask();
    await settle();
    expect(answers, ['backend']);
    // It said it took the check up, so the service did not start its own.
    expect(toAndroid, ['checking']);
    // The list took up what the check saved.
    expect(after, 1);
  });

  test('answers once when the check throws', () async {
    var after = 0;
    final checks = listening(check: () async => throw StateError('broken'));
    checks.afterCheck = () async => after++;
    final answers = ask();
    await settle();
    expect(answers, ['failed']);
    expect(after, 1);
  });

  test('answers once when the check runs out of time', () async {
    final hung = Completer<Object?>();
    var after = 0;
    final checks = listening(
      check: () => hung.future,
      budget: const Duration(milliseconds: 50),
    );
    checks.afterCheck = () async => after++;
    final answers = ask();
    await settle(const Duration(milliseconds: 50));
    expect(answers, ['timeout']);
    // The list takes it up only when the check has really ended.
    expect(after, 0);
    hung.complete('file');
    await settle();
    expect(answers, ['timeout']);
    expect(after, 1);
  });

  test('never runs two checks at once', () async {
    final first = Completer<Object?>();
    var runs = 0;
    listening(
      check: () {
        runs++;
        return first.future;
      },
      budget: const Duration(milliseconds: 100),
    );
    final one = ask();
    final two = ask();
    await settle();
    expect(runs, 1);
    expect(toAndroid, ['checking', 'checking']);
    // The first ask gave up, and the check still runs: a third waits for it.
    await settle(const Duration(milliseconds: 100));
    expect(one, ['timeout']);
    expect(two, ['timeout']);
    final three = ask();
    await settle();
    expect(runs, 1);
    first.complete('backend');
    await settle();
    expect(three, ['backend']);
    expect(runs, 1);
    // Once it has ended, the next ask runs a new one.
    final four = ask();
    await settle();
    expect(runs, 2);
    expect(four, ['backend']);
    expect(one, ['timeout']);
    expect(two, ['timeout']);
  });

  test('an ask taken up after its start-by time runs nothing', () async {
    var runs = 0;
    listening(
      check: () async {
        runs++;
        return 'backend';
      },
    );
    final answers = ask(
      startBy: now
          .subtract(const Duration(milliseconds: 1))
          .millisecondsSinceEpoch,
    );
    await settle();
    expect(answers, [AppNoticeCheck.tooLate]);
    expect(runs, 0);
    // The service already started one of its own.
    expect(toAndroid, isEmpty);
  });

  test('any other call is not implemented', () async {
    listening(check: () async => 'backend');
    final answers = ask(method: 'done');
    await settle();
    expect(answers, ['not implemented']);
    expect(toAndroid, isEmpty);
  });

  test('the check keeps the app\'s routes through the tunnel', () async {
    Future<LocalSocks?> appSocks() async => null;
    Future<bool?> appOnCommunity() async => false;
    ApiClient.tunnelSocks = appSocks;
    ApiClient.tunnelOnCommunity = appOnCommunity;
    addTearDown(() {
      ApiClient.tunnelSocks = null;
      ApiClient.tunnelOnCommunity = null;
    });
    // The real check. With no language chosen it reads nothing more.
    final checks = AppNoticeCheck(clock: () => now, android: true)..listen();
    var after = 0;
    checks.afterCheck = () async => after++;
    final answers = ask();
    await settle();
    expect(answers, ['none']);
    expect(after, 1);
    expect(ApiClient.tunnelSocks, same(appSocks));
    expect(ApiClient.tunnelOnCommunity, same(appOnCommunity));
  });

  test('listens only on Android', () async {
    AppNoticeCheck(
      check: () async => 'backend',
      clock: () => now,
      android: false,
    ).listen();
    final answers = ask();
    await settle();
    // Nothing listens, so nothing runs.
    expect(answers, ['not implemented']);
    expect(toAndroid, isEmpty);
  });
}
