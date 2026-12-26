import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Android keeps the report of a crash of its tunnel core until an event
/// has carried it, and the reporter tells it once such an event is in the
/// queue (clients #627, CoreCrash.told in handler/CoreCrash.kt). Before,
/// the second tunnel start removed the report, and Android's own restart
/// of the tunnel after a crash, which files no event, counted as the first.
///
/// Turning Share connection diagnostics off or on removes the report, and
/// while it is off the tunnel's process keeps none (CoreCrash.sharing).
/// Before, a crash of a time sharing was off went out with the first event
/// after it was turned on again.

class _CrashDiagnostics extends ConnectDiagnostics {
  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async => const {'control': 'ok'};

  @override
  Future<Map<String, dynamic>> platformReport() async => {
    'carrier': 'MCI',
    'core_crash': true,
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fortiva/tunnel');
  const android = 'android/app/src/main/java/com/vpn/fortivavpn';

  late List<Map<String, dynamic>> sent;
  late int told;
  late List<bool> sharingTold;
  late Duration sinceStart;
  final tellCrashSharing = VpnEventReporter.tellCrashSharing;

  VpnEventReporter reporter({Future<void> Function()? crashTold}) =>
      VpnEventReporter(
        post: (path, body) async {
          if (path.endsWith('/events')) {
            sent.addAll((body['events'] as List).cast<Map<String, dynamic>>());
          }
        },
        deviceId: () async => 'DEV-1',
        appVersion: () async => '2.9.0',
        platform: 'android',
        networkType: () async => 'mobile',
        queues: const [],
        crashTold:
            crashTold ??
            () async {
              told++;
            },
      );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    sent = [];
    told = 0;
    sharingTold = [];
    VpnEventReporter.tellCrashSharing = (on) async => sharingTold.add(on);
    sinceStart = const Duration(minutes: 5);
    VpnEventReporter.elapsed = () => sinceStart;
    VpnEventReporter.startNewRunForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => null);
  });
  tearDown(() {
    VpnEventReporter.tellCrashSharing = tellCrashSharing;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('an event that carries a crash tells the platform once it is '
      'queued', () async {
    final r = reporter();
    await r.record(
      VpnEventType.connected,
      diag: {'carrier': 'MCI', 'core_crash': true},
    );
    expect(told, 1);
    await r.flush();
    expect((sent.single['diag'] as Map)['core_crash'], isTrue);
  });

  test('a failure and a drop that carry it tell too', () async {
    final r = reporter();
    await r.record(
      VpnEventType.connectFailed,
      diag: {'core_crash': true, 'core_log': 'x'},
    );
    await r.record(VpnEventType.dropped, diag: {'core_crash': true});
    expect(told, 2);
  });

  test('an event without a crash tells nothing', () async {
    final r = reporter();
    await r.record(VpnEventType.connected, diag: {'core_crash': false});
    await r.record(VpnEventType.dropped);
    await r.record(VpnEventType.heartbeat, bytesUp: 1, bytesDown: 2);
    expect(told, 0);
  });

  test('turning sharing off tells Android, which removes the report, and '
      'no event is told while it is off', () async {
    final r = reporter();
    await VpnEventReporter.setSharing(false);
    expect(sharingTold, [false]);
    await r.record(VpnEventType.connected, diag: {'core_crash': true});
    expect(told, 0);
    expect(await r.pending(), 0);
  });

  test('turning sharing on tells Android too, so a crash of the time it '
      'was off never goes', () async {
    SharedPreferences.setMockInitialValues({
      VpnEventReporter.sharePrefKey: false,
    });
    await VpnEventReporter.setSharing(true);
    expect(sharingTold, [true]);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(VpnEventReporter.sharePrefKey), isTrue);
  });

  test('a platform that does not answer still lets the switch go off, '
      'with the queue dropped', () async {
    final r = reporter();
    await r.record(VpnEventType.dropped);
    expect(await r.pending(), 1);
    VpnEventReporter.tellCrashSharing = (on) async =>
        throw MissingPluginException('no handler');
    await VpnEventReporter.setSharing(false);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(VpnEventReporter.sharePrefKey), isFalse);
    expect(await r.pending(), 0);
  });

  test('at the start, Android is told only when sharing is off', () async {
    await VpnEventReporter.tellCrashSharingIfOff();
    expect(sharingTold, isEmpty, reason: 'unset means on');
    SharedPreferences.setMockInitialValues({
      VpnEventReporter.sharePrefKey: true,
    });
    await VpnEventReporter.tellCrashSharingIfOff();
    expect(sharingTold, isEmpty);
    SharedPreferences.setMockInitialValues({
      VpnEventReporter.sharePrefKey: false,
    });
    await VpnEventReporter.tellCrashSharingIfOff();
    expect(sharingTold, [false]);
  });

  test('iOS, Windows and macOS are not told: their flag lasts one tunnel '
      'start', () async {
    VpnEventReporter.tellCrashSharing = tellCrashSharing;
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
    // A test runs on a computer, not on Android.
    await VpnEventReporter.setSharing(false);
    await VpnEventReporter.tellCrashSharingIfOff();
    expect(calls, isEmpty);
  });

  test('a held row is not told, and the record that fills it in is', () async {
    final r = reporter();
    final held = r.hold(
      VpnEventType.connected,
      attemptId: 'tap-1',
      diag: {'core_crash': true},
    );
    await held.stored;
    expect(told, 0);
    await r.recordHeld(
      held,
      VpnEventType.connected,
      attemptId: 'tap-1',
      diag: {'carrier': 'MCI', 'core_crash': true},
    );
    expect(told, 1);
  });

  test('a late record that adds nothing to the queue tells nothing', () async {
    final r = reporter();
    final held = r.hold(VpnEventType.connected, attemptId: 'tap-1');
    await held.stored;
    sinceStart += VpnEventReporter.holdFor;
    await r.flush();
    await r.recordHeld(
      held,
      VpnEventType.connected,
      attemptId: 'tap-1',
      diag: {'core_crash': true},
    );
    expect(told, 0);
    expect(sent, hasLength(1));
  });

  test('a platform that does not answer leaves the event as it is', () async {
    final r = reporter(
      crashTold: () async => throw MissingPluginException('no handler'),
    );
    await r.record(VpnEventType.connected, diag: {'core_crash': true});
    await r.flush();
    expect((sent.single['diag'] as Map)['core_crash'], isTrue);
  });

  test('the connected event of a tap tells it', () async {
    final events = reporter();
    final service = VpnService(
      events: events,
      diagnostics: _CrashDiagnostics(),
    );
    await service.reportConnected('edge.example', null);
    expect(told, 1);
    await events.flush();
    final connected = sent.where((e) => e['type'] == 'connected').single;
    expect((connected['diag'] as Map)['core_crash'], isTrue);
  });

  test('Android answers the calls, and no tunnel start removes the '
      'report', () {
    final main = File('$android/MainActivity.kt').readAsStringSync();
    final call = main.indexOf('"${VpnEventReporter.crashToldMethod}" ->');
    expect(call, greaterThan(0));
    expect(main.indexOf('CoreCrash.told(filesDir)', call), greaterThan(call));
    final sharing = main.indexOf('"${VpnEventReporter.crashSharingMethod}" ->');
    expect(sharing, greaterThan(0));
    final on = main.indexOf('call.argument<Boolean>("on") == true', sharing);
    expect(on, greaterThan(sharing));
    expect(
      main.indexOf('CoreCrash.sharing(filesDir, on)', on),
      greaterThan(on),
    );
    // Every start of the app tells Android when sharing is off.
    expect(
      File('lib/main.dart').readAsStringSync(),
      contains('unawaited(VpnEventReporter.tellCrashSharingIfOff());'),
    );
    final manager = File(
      '$android/service/V2RayServiceManager.kt',
    ).readAsStringSync();
    expect(manager, isNot(contains('CoreCrash.started')));
  });
}
