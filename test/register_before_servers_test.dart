import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/account_service.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/api/device_facts.dart';
import 'package:fortiva_vpn/api/device_identity.dart';
import 'package:fortiva_vpn/api/device_service.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/services/device_place.dart';
import 'package:fortiva_vpn/services/test_lab.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A new install's first call for its servers waits for a register.
///
/// The backend answers that call with 404 for a device it has not seen.
/// The call used to go out beside the launch register, and on 2026-11-27
/// 2,384 of 3,743 new phones that connected got the 404 and had to
/// register and ask again. The register the call waits for never waits for
/// the install source, and the 404 is still recovered from.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('test/register_before_servers');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const id = 'new-phone-under-test';
  const organic = {'utm_source': 'google-play', 'utm_medium': 'organic'};

  final servers = DedicatedConfigs(
    configs: const [],
    paths: const [],
    quota: QuotaStatus(
      unlimited: false,
      limitBytes: 100,
      usedBytes: 10,
      remainingBytes: 90,
      blocked: false,
    ),
  );

  /// What reached the backend, in order: 'register' or 'configs'.
  late List<String> calls;

  /// The body of each register, in order.
  late List<Map<String, dynamic>> bodies;

  /// Whether the backend has the device. A register it answers adds it.
  late bool known;

  /// How many registers are cut on the network before one gets through.
  late int cuts;

  /// When set, the backend answers a register only once this completes.
  Completer<void>? hold;

  /// How often the install source was marked as sent.
  late int sent;

  DeviceService devices({
    required Future<Map<String, String>?> Function() source,
  }) {
    final client = ApiClient.forTest(
      direct: MockClient((request) async {
        calls.add('register');
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (cuts > 0) {
          cuts--;
          throw http.ClientException('cut');
        }
        await hold?.future;
        known = true;
        return http.Response(
          jsonEncode({
            'id': 1,
            'device_id': id,
            'platform': 'android',
            'app_version': '2.4.0',
            'created_at': '2026-11-27T00:00:00Z',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
      tunnelSocks: () async => null,
    );
    return DeviceService.forTest(
      client: client,
      place: DevicePlace(channel: channel),
      testLab: TestLab(channel: channel, android: false),
      facts: DeviceFacts(isAndroid: false),
      installSource: source,
      sourceSent: () async => sent++,
    );
  }

  /// The backend's server list call: 404 until it has the device.
  Future<DedicatedConfigs> provision(
    String _, {
    bool? viaTunnel,
    int? pickedServerId,
  }) async {
    calls.add('configs');
    if (!known) {
      throw ApiException(statusCode: 404, message: 'Device not found');
    }
    return servers;
  }

  DedicatedState dedicated(
    DeviceService devices, {
    Duration registerWait = DedicatedState.registerWait,
  }) {
    final state = DedicatedState(
      deviceService: devices,
      provision: provision,
      registerWait: registerWait,
    );
    addTearDown(state.dispose);
    return state;
  }

  /// Waits in real time, up to 2 s, until [done].
  Future<void> waitFor(bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Iterable<String> sourceKeys(Map<String, dynamic> body) =>
      body.keys.where((k) => k.startsWith('utm_'));

  void prefs([Map<String, Object> more = const {}]) {
    SharedPreferences.setMockInitialValues({
      // A stored id, so registering derives nothing from the platform.
      DeviceIdentity.legacyPrefsKey: id,
      ...more,
    });
  }

  /// Turns the event loop until [done], for a call that has to pass the
  /// reads before it goes out.
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 50 && !done(); i++) {
      await pumpEventQueue();
    }
  }

  setUpAll(() async {
    // Found once, because the first look asks the platform's secure
    // storage, which takes more turns than a test waits.
    prefs();
    await DeviceIdentity.instance.resolve();
  });

  setUp(() {
    calls = [];
    bodies = [];
    known = false;
    cuts = 0;
    hold = null;
    sent = 0;
    prefs();
    messenger.setMockMethodCallHandler(channel, (_) async => null);
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  group('on a first run', () {
    test('the first server list call waits for the register, and that '
        'register does not wait for Play', () async {
      var asked = 0;
      final d = devices(
        source: () {
          asked++;
          return Completer<Map<String, String>?>().future;
        },
      );
      final state = dedicated(d);
      hold = Completer<void>();

      final refreshed = state.refresh();
      await until(() => calls.isNotEmpty);
      // Turns enough for the server list call to reach the backend.
      await pumpEventQueue(times: 500);
      expect(calls, ['register']);

      hold!.complete();
      await refreshed;
      expect(calls, ['register', 'configs']);
      expect(state.lastRefreshErred, isFalse);
      expect(state.quota?.remainingBytes, 90);
      expect(asked, 0);
      expect(sourceKeys(bodies.single), isEmpty);
      final kept = await SharedPreferences.getInstance();
      expect(kept.getBool(DeviceService.prefRegistered), isTrue);
    });

    test('a launch register already on its way is the one it waits for, '
        'with no second register', () async {
      final d = devices(source: () async => organic);
      final state = dedicated(d);
      hold = Completer<void>();

      final launch = d.registerDevice();
      await until(() => calls.isNotEmpty);
      expect(calls, ['register']);

      final refreshed = state.refresh();
      // Turns enough for a second register to reach the backend.
      await pumpEventQueue(times: 500);
      expect(calls, ['register']);

      hold!.complete();
      await launch;
      await refreshed;
      expect(calls, ['register', 'configs']);
      expect(bodies.single['utm_source'], 'google-play');
      expect(sent, 1);
      expect(state.lastRefreshErred, isFalse);
    });

    test('a launch register still waiting for Play takes that answer when '
        'Play has no source', () async {
      final read = Completer<Map<String, String>?>();
      final d = devices(source: () => read.future);
      final state = dedicated(d);

      final launch = d.registerDevice();
      await state.refresh();
      expect(calls, ['register', 'configs']);
      expect(state.lastRefreshErred, isFalse);

      read.complete(null);
      final device = await launch;
      expect(device.deviceId, id);
      expect(calls, ['register', 'configs']);
      expect(sent, 0);
    });

    test('and sends the source in a register of its own when Play has '
        'one', () async {
      final read = Completer<Map<String, String>?>();
      final d = devices(source: () => read.future);
      final state = dedicated(d);

      final launch = d.registerDevice();
      await state.refresh();
      expect(calls, ['register', 'configs']);
      expect(sourceKeys(bodies.first), isEmpty);

      read.complete(organic);
      await launch;
      expect(calls, ['register', 'configs', 'register']);
      expect(bodies.last['utm_source'], 'google-play');
      expect(bodies.last['utm_medium'], 'organic');
      expect(sent, 1);
    });

    test('two calls at once send one register', () async {
      final d = devices(source: () async => null);
      hold = Completer<void>();

      final first = d.registerFirst();
      final second = d.registerFirst();
      await until(() => calls.isNotEmpty);
      await pumpEventQueue();
      hold!.complete();
      await Future.wait([first, second]);
      expect(calls, ['register']);
    });
  });

  group('the wait for the register has a limit', () {
    test('a reinstall the backend knows gets its list without the '
        'register\'s answer', () async {
      // A reinstall or cleared storage: no flag and no kept servers, but
      // the same id, so the backend still has the device.
      known = true;
      hold = Completer<void>();
      addTearDown(() {
        if (!hold!.isCompleted) hold!.complete();
      });
      final state = dedicated(
        devices(source: () async => null),
        registerWait: const Duration(milliseconds: 20),
      );

      await state.refresh();
      expect(calls, ['register', 'configs']);
      expect(state.lastRefreshErred, isFalse);
      expect(state.quota?.remainingBytes, 90);
    });

    test('a new install whose register is slow asks after the wait and '
        'recovers from the 404', () async {
      hold = Completer<void>();
      final state = dedicated(
        devices(source: () async => null),
        registerWait: const Duration(milliseconds: 20),
      );

      final refreshed = state.refresh();
      await waitFor(() => calls.contains('configs'));
      // The list call went out while the register had no answer.
      expect(calls.take(2), ['register', 'configs']);
      expect(known, isFalse);

      hold!.complete();
      await refreshed;
      expect(calls.last, 'configs');
      expect(state.lastRefreshErred, isFalse);
      expect(state.quota?.remainingBytes, 90);
    });
  });

  group('an account deletion', () {
    test('that starts during the register sends no list call for the old '
        'id', () async {
      hold = Completer<void>();
      final state = dedicated(devices(source: () async => null));

      final refreshed = state.refresh();
      await until(() => calls.isNotEmpty);
      state.forgetAccount();
      hold!.complete();
      await refreshed;
      expect(calls, ['register']);
    });

    test('makes the next refresh register first again', () async {
      final state = dedicated(devices(source: () async => null));
      await state.refresh();
      expect(calls, ['register', 'configs']);

      state.reset();
      // AccountService clears the flag with the account.
      final kept = await SharedPreferences.getInstance();
      await kept.remove(DeviceService.prefRegistered);
      await kept.remove(DedicatedState.prefSaved);
      known = false;
      calls.clear();

      await state.refresh();
      expect(calls, ['register', 'configs']);
    });
  });

  group('later runs', () {
    test(
      'a phone the backend has answered a register for asks at once',
      () async {
        prefs({DeviceService.prefRegistered: true});
        known = true;
        final state = dedicated(devices(source: () async => null));

        await state.refresh();
        expect(calls, ['configs']);
        expect(state.lastRefreshErred, isFalse);
      },
    );

    test('servers kept by an earlier build count as known', () async {
      prefs({
        DedicatedState.prefSaved: jsonEncode({
          'at': DateTime.now().toUtc().toIso8601String(),
          'body': {
            'configs': <String>[],
            'paths': <Object>[],
            'quota': {
              'unlimited': false,
              'limit_bytes': 100,
              'used_bytes': 10,
              'remaining_bytes': 90,
              'blocked': false,
            },
          },
        }),
      });
      known = true;
      final state = dedicated(devices(source: () async => null));

      await state.refresh();
      expect(calls, ['configs']);
    });

    test('a refresh after the first answer does not register again', () async {
      final state = dedicated(devices(source: () async => null));
      await state.refresh();
      await state.refresh();
      expect(calls, ['register', 'configs', 'configs']);
    });

    test('nor does one in the same run when the saved flag and servers '
        'are gone', () async {
      final state = dedicated(devices(source: () async => null));
      await state.refresh();
      // The answer itself is what counts in this run, so a lost write of
      // the flag or the kept servers costs no register.
      final kept = await SharedPreferences.getInstance();
      await kept.remove(DeviceService.prefRegistered);
      await kept.remove(DedicatedState.prefSaved);

      await state.refresh();
      expect(calls, ['register', 'configs', 'configs']);
    });
  });

  group('the 404 is still recovered from', () {
    test('when the register before the first call is cut', () async {
      cuts = 1;
      final state = dedicated(devices(source: () async => null));

      await state.refresh();
      expect(calls, ['register', 'configs', 'register', 'configs']);
      expect(state.lastRefreshErred, isFalse);
      expect(state.quota?.remainingBytes, 90);
      for (final body in bodies) {
        expect(sourceKeys(body), isEmpty);
      }
    });

    test('when the backend lost a device the phone had registered', () async {
      prefs({DeviceService.prefRegistered: true});
      final state = dedicated(devices(source: () async => null));

      await state.refresh();
      expect(calls, ['configs', 'register', 'configs']);
      expect(state.lastRefreshErred, isFalse);
    });
  });

  group('register', () {
    test('one that waited for a register that failed sends its own', () async {
      final read = Completer<Map<String, String>?>();
      final d = devices(source: () => read.future);

      final launch = d.registerDevice();
      cuts = 1;
      await d.registerFirst();
      expect(calls, ['register']);
      expect(known, isFalse);

      read.complete(null);
      await launch;
      expect(calls, ['register', 'register']);
      expect(known, isTrue);
    });

    test('one begun after the last was sent sends its own', () async {
      final d = devices(source: () async => null);
      await d.registerDevice();
      await d.registerDevice(waitForSource: false);
      expect(calls, ['register', 'register']);
    });

    test('an answer that lands while an account deletion runs is not kept '
        'as registered', () async {
      addTearDown(() => DeviceService.deletionRuns(false));
      final d = devices(source: () async => null);
      hold = Completer<void>();

      final register = d.registerDevice(waitForSource: false);
      await until(() => calls.isNotEmpty);
      DeviceService.deletionRuns(true);
      hold!.complete();
      await register;
      DeviceService.deletionRuns(false);

      final kept = await SharedPreferences.getInstance();
      expect(kept.getBool(DeviceService.prefRegistered), isNull);
    });

    test('an account deletion clears that the backend has the device', () {
      expect(
        AccountService.accountPrefKeys,
        contains(DeviceService.prefRegistered),
      );
    });
  });
}
