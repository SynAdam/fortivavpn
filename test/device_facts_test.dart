import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/device_facts.dart';
import 'package:fortiva_vpn/api/device_identity.dart';
import 'package:fortiva_vpn/api/device_service.dart';
import 'package:fortiva_vpn/services/device_place.dart';
import 'package:fortiva_vpn/services/test_lab.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The backend has had device_model and os_version since the first
/// release, and on 2026-10-09 they were empty on every device looked at:
/// no build sent them. Register now does, on Android and on iOS, while the
/// user shares diagnostics. With sharing off it sends neither and says
/// sharing is off (share_diagnostics), so the backend empties both.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('test/device_facts');
  const samsung = (
    manufacturer: 'samsung',
    model: 'SM-A515F',
    release: '13',
    sdk: 33,
  );

  late List<Map<String, dynamic>> bodies;
  late int reads;

  const iphone = (machine: 'iPhone15,2', systemVersion: '27.2');

  late int iosReads;

  DeviceService service({
    AndroidBuild build = samsung,
    bool android = true,
    DeviceFacts? facts,
    Future<bool?> Function()? sharing,
  }) {
    final client = ApiClient.forTest(
      direct: MockClient((request) async {
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(
          jsonEncode({
            'id': 1,
            'device_id': 'known-to-the-backend',
            'platform': 'android',
            'app_version': '1.6.18',
            'created_at': '2026-10-09T00:00:00Z',
          }),
          200,
        );
      }),
      tunnelSocks: () async => null,
    );
    return DeviceService.forTest(
      client: client,
      place: DevicePlace(channel: channel),
      testLab: TestLab(channel: channel, android: false),
      facts:
          facts ??
          DeviceFacts(
            android: () async {
              reads++;
              return build;
            },
            isAndroid: android,
            isIos: false,
          ),
      sharing: sharing,
    );
  }

  /// A service on iOS whose device answers with [ask].
  DeviceService onIos([Future<IosBuild> Function()? ask]) => service(
    facts: DeviceFacts(
      android: () async {
        reads++;
        return samsung;
      },
      ios:
          ask ??
          () async {
            iosReads++;
            return iphone;
          },
      isAndroid: false,
      isIos: true,
    ),
  );

  setUp(() {
    bodies = [];
    reads = 0;
    iosReads = 0;
    SharedPreferences.setMockInitialValues({
      DeviceIdentity.legacyPrefsKey: 'known-to-the-backend',
    });
  });

  group('register', () {
    test('sends the model and the Android version', () async {
      await service().registerDevice();
      expect(bodies.single['device_model'], 'samsung SM-A515F');
      expect(bodies.single['os_version'], 'Android 13 (API 33)');
    });

    test('sends them on every register, read from the phone once', () async {
      final devices = service();
      await devices.registerDevice();
      await devices.registerDevice();
      expect(bodies.map((b) => b['device_model']), [
        'samsung SM-A515F',
        'samsung SM-A515F',
      ]);
      expect(reads, 1);
    });

    test('a caller that names them wins', () async {
      await service().registerDevice(deviceModel: 'x', osVersion: 'y');
      expect(bodies.single['device_model'], 'x');
      expect(bodies.single['os_version'], 'y');
    });

    test('sends neither while sharing is off, and says it is off', () async {
      SharedPreferences.setMockInitialValues({
        DeviceIdentity.legacyPrefsKey: 'known-to-the-backend',
        VpnEventReporter.sharePrefKey: false,
      });
      await service().registerDevice();
      expect(bodies.single.containsKey('device_model'), isFalse);
      expect(bodies.single.containsKey('os_version'), isFalse);
      expect(bodies.single['share_diagnostics'], isFalse);
      expect(bodies.single['device_id'], 'known-to-the-backend');
    });

    test('while sharing is on, sends both and no word on sharing', () async {
      // Unset is on.
      await service().registerDevice();
      SharedPreferences.setMockInitialValues({
        DeviceIdentity.legacyPrefsKey: 'known-to-the-backend',
        VpnEventReporter.sharePrefKey: true,
      });
      await service().registerDevice();
      for (final body in bodies) {
        expect(body['device_model'], 'samsung SM-A515F');
        expect(body['os_version'], 'Android 13 (API 33)');
        expect(body.containsKey('share_diagnostics'), isFalse);
      }
      expect(bodies, hasLength(2));
    });

    test(
      'turning sharing off and on again changes the next register',
      () async {
        final devices = service();
        await devices.registerDevice();
        await VpnEventReporter.setSharing(false);
        await devices.registerDevice();
        await VpnEventReporter.setSharing(true);
        await devices.registerDevice();
        expect(bodies.map((b) => b['device_model']), [
          'samsung SM-A515F',
          null,
          'samsung SM-A515F',
        ]);
        expect(bodies.map((b) => b['os_version']), [
          'Android 13 (API 33)',
          null,
          'Android 13 (API 33)',
        ]);
        expect(bodies.map((b) => b['share_diagnostics']), [null, false, null]);
        expect(bodies[1].containsKey('device_model'), isFalse);
        expect(bodies[1].containsKey('os_version'), isFalse);
      },
    );

    test('a switch that cannot be read sends neither and no word', () async {
      await service(sharing: () async => null).registerDevice();
      expect(bodies.single.containsKey('device_model'), isFalse);
      expect(bodies.single.containsKey('os_version'), isFalse);
      expect(bodies.single.containsKey('share_diagnostics'), isFalse);
      expect(bodies.single['device_id'], 'known-to-the-backend');
    });

    test('off Android and iOS sends neither, as before', () async {
      await service(android: false).registerDevice();
      expect(bodies.single.containsKey('device_model'), isFalse);
      expect(bodies.single.containsKey('os_version'), isFalse);
      expect(bodies.single.containsKey('share_diagnostics'), isFalse);
      expect(reads, 0);
    });

    test('off Android and iOS still says when sharing is off', () async {
      SharedPreferences.setMockInitialValues({
        DeviceIdentity.legacyPrefsKey: 'known-to-the-backend',
        VpnEventReporter.sharePrefKey: false,
      });
      await service(android: false).registerDevice();
      expect(bodies.single['share_diagnostics'], isFalse);
      expect(bodies.single.containsKey('device_model'), isFalse);
    });

    test('a phone that will not say still registers', () async {
      final devices = DeviceService.forTest(
        client: ApiClient.forTest(
          direct: MockClient((request) async {
            bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
            return http.Response(
              jsonEncode({
                'id': 1,
                'device_id': 'known-to-the-backend',
                'platform': 'android',
                'app_version': '1.6.18',
                'created_at': '2026-10-09T00:00:00Z',
              }),
              200,
            );
          }),
          tunnelSocks: () async => null,
        ),
        place: DevicePlace(channel: channel),
        testLab: TestLab(channel: channel, android: false),
        facts: DeviceFacts(
          android: () async => throw PlatformException(code: 'boom'),
          isAndroid: true,
        ),
      );
      await devices.registerDevice();
      expect(bodies.single.containsKey('device_model'), isFalse);
    });
  });

  group('the words', () {
    test('the model is the maker and the model, trimmed', () {
      expect(DeviceFacts.modelOf(samsung), 'samsung SM-A515F');
      expect(
        DeviceFacts.modelOf((
          manufacturer: ' Xiaomi ',
          model: '',
          release: null,
          sdk: null,
        )),
        'Xiaomi',
      );
      expect(
        DeviceFacts.modelOf((
          manufacturer: null,
          model: null,
          release: '14',
          sdk: 34,
        )),
        isNull,
      );
    });

    test('the version names Android and the API level', () {
      expect(DeviceFacts.osVersionOf(samsung), 'Android 13 (API 33)');
      expect(
        DeviceFacts.osVersionOf((
          manufacturer: null,
          model: null,
          release: null,
          sdk: 29,
        )),
        '(API 29)',
      );
      expect(
        DeviceFacts.osVersionOf((
          manufacturer: null,
          model: null,
          release: ' ',
          sdk: null,
        )),
        isNull,
      );
    });

    test('both fit the backend columns, or register would fail', () {
      final long = (
        manufacturer: 'm' * 200,
        model: 'n' * 200,
        release: 'r' * 80,
        sdk: 35,
      );
      expect(DeviceFacts.modelOf(long)!.length, 255);
      expect(DeviceFacts.osVersionOf(long)!.length, 50);
    });
  });

  group('register on iOS', () {
    test('sends the machine identifier and the iOS version', () async {
      await onIos().registerDevice();
      expect(bodies.single['device_model'], 'iPhone15,2');
      expect(bodies.single['os_version'], 'iOS 27.2');
      expect(reads, 0);
    });

    test('sends them on every register, read from the device once', () async {
      final devices = onIos();
      await devices.registerDevice();
      await devices.registerDevice();
      expect(bodies.map((b) => b['os_version']), ['iOS 27.2', 'iOS 27.2']);
      expect(iosReads, 1);
    });

    test('sends neither while sharing is off, and says it is off', () async {
      SharedPreferences.setMockInitialValues({
        DeviceIdentity.legacyPrefsKey: 'known-to-the-backend',
        VpnEventReporter.sharePrefKey: false,
      });
      await onIos().registerDevice();
      expect(bodies.single.containsKey('device_model'), isFalse);
      expect(bodies.single.containsKey('os_version'), isFalse);
      expect(bodies.single['share_diagnostics'], isFalse);
      expect(bodies.single['device_id'], 'known-to-the-backend');
    });

    test('while sharing is on, sends both and no word on sharing', () async {
      await onIos().registerDevice();
      expect(bodies.single['device_model'], 'iPhone15,2');
      expect(bodies.single['os_version'], 'iOS 27.2');
      expect(bodies.single.containsKey('share_diagnostics'), isFalse);
    });

    test('a device that will not say still registers', () async {
      await onIos(
        () async => throw PlatformException(code: 'boom'),
      ).registerDevice();
      expect(bodies.single.containsKey('device_model'), isFalse);
      expect(bodies.single.containsKey('os_version'), isFalse);
      expect(bodies.single['device_id'], 'known-to-the-backend');
    });

    // Waits out DeviceFacts.timeout in real time: register's other reads do
    // not run under fakeAsync.
    test('a device that does not answer in time still registers', () async {
      final stalled = Completer<IosBuild>();
      await onIos(() => stalled.future).registerDevice();
      expect(bodies.single.containsKey('device_model'), isFalse);
      expect(bodies.single.containsKey('os_version'), isFalse);
      expect(bodies.single['device_id'], 'known-to-the-backend');
    });
  });

  group('the words on iOS', () {
    test('the model is the machine identifier, trimmed', () {
      expect(DeviceFacts.iosModelOf(iphone), 'iPhone15,2');
      expect(
        DeviceFacts.iosModelOf((machine: ' iPad14,1 ', systemVersion: null)),
        'iPad14,1',
      );
      expect(
        DeviceFacts.iosModelOf((machine: ' ', systemVersion: '27.2')),
        isNull,
      );
      expect(
        DeviceFacts.iosModelOf((machine: null, systemVersion: '27.2')),
        isNull,
      );
    });

    test('a simulator is sent as it reports itself', () {
      expect(
        DeviceFacts.iosModelOf((machine: 'arm64', systemVersion: '27.2')),
        'arm64',
      );
    });

    test('the version is iOS and the system version, on an iPad too', () {
      expect(DeviceFacts.iosVersionOf(iphone), 'iOS 27.2');
      expect(
        DeviceFacts.iosVersionOf((machine: 'iPad14,1', systemVersion: '26.5 ')),
        'iOS 26.5',
      );
      expect(
        DeviceFacts.iosVersionOf((machine: 'iPhone15,2', systemVersion: '')),
        isNull,
      );
      expect(
        DeviceFacts.iosVersionOf((machine: 'iPhone15,2', systemVersion: null)),
        isNull,
      );
    });

    test('both fit the backend columns, or register would fail', () {
      final long = (machine: 'm' * 300, systemVersion: '1' * 80);
      expect(DeviceFacts.iosModelOf(long)!.length, 255);
      final version = DeviceFacts.iosVersionOf(long)!;
      expect(version.length, 50);
      expect(version, startsWith('iOS 111'));
    });
  });

  test('a device on iOS that never answers is asked again next time', () {
    fakeAsync((async) {
      var asked = 0;
      final stalled = Completer<IosBuild>();
      final facts = DeviceFacts(
        ios: () {
          asked++;
          return stalled.future;
        },
        isAndroid: false,
        isIos: true,
      );
      ({String? model, String? osVersion})? first;
      facts.read().then((v) => first = v);
      async.elapse(DeviceFacts.timeout);
      expect(first, isNotNull);
      expect(first?.model, isNull);
      expect(first?.osVersion, isNull);

      facts.read();
      async.flushMicrotasks();
      expect(asked, 2);
      async.elapse(DeviceFacts.timeout);
    });
  });

  test('a phone that never answers is asked again next time', () {
    fakeAsync((async) {
      var asked = 0;
      final stalled = Completer<AndroidBuild>();
      final facts = DeviceFacts(
        android: () {
          asked++;
          return stalled.future;
        },
        isAndroid: true,
      );
      ({String? model, String? osVersion})? first;
      facts.read().then((v) => first = v);
      async.elapse(DeviceFacts.timeout);
      expect(first?.model, isNull);
      expect(first, isNotNull);

      facts.read();
      async.flushMicrotasks();
      expect(asked, 2);
      async.elapse(DeviceFacts.timeout);
    });
  });
}
