import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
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
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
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

  DedicatedState dedicated(DeviceService devices) {
    final state = DedicatedState(deviceService: devices, provision: provision);
    addTearDown(state.dispose);
    return state;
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

    test('that starts during the register after a 404 sends no other list '
        'call for the old id', () async {
      prefs({DeviceService.prefRegistered: true});
      hold = Completer<void>();
      final state = dedicated(devices(source: () async => null));

      final refreshed = state.refresh();
      await until(() => calls.length == 2);
      expect(calls, ['configs', 'register']);
      state.forgetAccount();
      hold!.complete();
      await refreshed;
      expect(calls, ['configs', 'register']);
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

  // A first run in virtual time. The phone takes [idAfter] to say its id, as
  // Android does while it makes the key of its secure storage. The backend
  // answers the nth register after registerTakes[n], or never for null.
  group('the time a first run takes', () {
    ({
      List<String> log,
      List<Map<String, dynamic>> bodies,
      int? doneAt,
      bool ok,
    })
    firstRun({
      required Duration idAfter,
      List<Duration?> registerTakes = const [Duration(milliseconds: 400)],
      List<Duration> placeTakes = const [Duration.zero],
      Duration? sourceAfter,
      bool knownBefore = false,
      bool offline = false,
      int? secondRegisterFailsAt,
      Duration? sharingOffAfter,
    }) {
      return fakeAsync((time) {
        final log = <String>[];
        final sent = <Map<String, dynamic>>[];
        int now() => time.elapsed.inMilliseconds;
        var device = knownBefore;
        var registers = 0;
        final client = ApiClient.forTest(
          direct: MockClient((request) async {
            final n = registers++;
            log.add('register ${now()}');
            sent.add(jsonDecode(request.body) as Map<String, dynamic>);
            if (offline) throw http.ClientException('no network');
            if (n == 1 && secondRegisterFailsAt != null) {
              await Future<void>.delayed(
                Duration(milliseconds: secondRegisterFailsAt),
              );
              throw http.ClientException('cut');
            }
            final takes = registerTakes[n.clamp(0, registerTakes.length - 1)];
            if (takes == null) await Completer<void>().future;
            await Future<void>.delayed(takes!);
            device = true;
            return http.Response(
              jsonEncode({
                'id': 1,
                'device_id': id,
                'platform': 'android',
                'app_version': '2.9.0',
                'created_at': '2026-12-27T00:00:00Z',
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
          tunnelSocks: () async => null,
        );
        final devices = _SlowId(
          client: client,
          idAfter: idAfter,
          place: _SlowPlace(placeTakes),
          testLab: TestLab(channel: channel, android: false),
          facts: DeviceFacts(isAndroid: false),
          installSource: () async {
            await Future<void>.delayed(sourceAfter!);
            return organic;
          },
        );
        final state = DedicatedState(
          deviceService: devices,
          provision: (_, {bool? viaTunnel, int? pickedServerId}) async {
            log.add('configs ${now()}');
            if (offline) {
              throw ApiException(statusCode: 0, message: 'no network');
            }
            // The backend looks for the device when the call arrives.
            final known = device;
            await Future<void>.delayed(const Duration(milliseconds: 230));
            if (!known) {
              throw ApiException(statusCode: 404, message: 'Device not found');
            }
            await Future<void>.delayed(const Duration(milliseconds: 70));
            return servers;
          },
        );
        if (sourceAfter != null) {
          unawaited(
            devices.registerDevice().then<void>((_) {}, onError: (_) {}),
          );
        }
        if (sharingOffAfter != null) {
          Timer(sharingOffAfter, () => VpnEventReporter.setSharing(false));
        }
        int? doneAt;
        unawaited(state.refresh().then((_) => doneAt = now()));
        time.elapse(const Duration(seconds: 30));
        final ok = !state.lastRefreshErred && state.quota != null;
        state.dispose();
        return (log: log, bodies: sent, doneAt: doneAt, ok: ok);
      });
    }

    test('with an id slower than the wait, the servers are asked for again '
        'as soon as the first register is answered', () {
      final run = firstRun(idAfter: const Duration(seconds: 3));
      expect(run.ok, isTrue);
      // The first call left with the register, not later. Then the 404 came
      // at 3230, the register's answer at 3400, and the servers at 3700.
      expect(run.log, containsAll(['register 3000', 'configs 3000']));
      expect(run.log.last, 'configs 3400');
      expect(run.doneAt, 3700);
    });

    test('nor any second register when the answer came before the 404', () {
      final run = firstRun(
        idAfter: const Duration(seconds: 3),
        registerTakes: const [Duration(milliseconds: 200)],
      );
      expect(run.ok, isTrue);
      expect(run.log, hasLength(3));
      expect(run.log, containsAll(['register 3000', 'configs 3000']));
      expect(run.log.last, 'configs 3230');
    });

    test('the register does not wait for the place after the id, so a slow '
        'read of it makes no 404', () {
      final run = firstRun(
        idAfter: const Duration(milliseconds: 1500),
        placeTakes: const [Duration(milliseconds: 800)],
      );
      expect(run.log, ['register 1500', 'configs 1900']);
      expect(run.bodies.single['place'], {'time_zone': 'Etc/UTC'});
      expect(run.doneAt, 2200);
    });

    test('a phone too busy to say its place at launch still sends it', () {
      final run = firstRun(
        idAfter: const Duration(milliseconds: 1500),
        placeTakes: const [Duration(seconds: 5), Duration(milliseconds: 50)],
      );
      expect(run.log, ['register 1550', 'configs 1950']);
      expect(run.bodies.single['place'], {'time_zone': 'Etc/UTC'});
    });

    test('and one that never says it registers a second after the id, as '
        'before', () {
      final run = firstRun(
        idAfter: const Duration(milliseconds: 500),
        placeTakes: const [Duration(seconds: 5)],
      );
      expect(run.log, ['register 1500', 'configs 1900']);
      expect(run.bodies.single.containsKey('place'), isFalse);
    });

    test('a place read before the user turned sharing off is not sent', () {
      final run = firstRun(
        idAfter: const Duration(seconds: 1),
        sharingOffAfter: const Duration(milliseconds: 500),
      );
      expect(run.bodies.single['share_diagnostics'], isFalse);
      expect(run.bodies.single.containsKey('place'), isFalse);
      expect(run.log, ['register 1000', 'configs 1400']);
    });

    test('a phone the backend knows does not wait for a stuck register', () {
      final fast = firstRun(
        idAfter: const Duration(milliseconds: 100),
        registerTakes: const [null],
        knownBefore: true,
      );
      expect(fast.log, ['register 100', 'configs 2000']);
      expect(fast.doneAt, 2300);

      final slow = firstRun(
        idAfter: const Duration(seconds: 3),
        registerTakes: const [null],
        knownBefore: true,
      );
      expect(slow.log, unorderedEquals(['register 3000', 'configs 3000']));
      expect(slow.doneAt, 3300);
      expect(slow.ok, isTrue);
    });

    test('a new phone whose first register is slow asks after the wait, and '
        'again at the first answer to a register', () {
      final run = firstRun(
        idAfter: const Duration(milliseconds: 100),
        registerTakes: const [
          Duration(milliseconds: 2300),
          Duration(milliseconds: 400),
        ],
      );
      expect(run.log, [
        'register 100',
        'configs 2000',
        'register 2230',
        'configs 2400',
      ]);
      expect(run.doneAt, 2700);
      expect(run.ok, isTrue);
    });

    test('a new phone whose first register is stuck gets in with the one '
        'the 404 sends', () {
      final run = firstRun(
        idAfter: const Duration(milliseconds: 100),
        registerTakes: const [null, Duration(milliseconds: 400)],
      );
      expect(run.log, [
        'register 100',
        'configs 2000',
        'register 2230',
        'configs 2630',
      ]);
      expect(run.doneAt, 2930);
      expect(run.ok, isTrue);
    });

    test('and does not wait for the stuck one when that one fails', () {
      final run = firstRun(
        idAfter: const Duration(milliseconds: 100),
        registerTakes: const [null],
        secondRegisterFailsAt: 300,
      );
      expect(run.log, ['register 100', 'configs 2000', 'register 2230']);
      expect(run.doneAt, 2530);
      expect(run.ok, isFalse);
    });

    test('the launch register counts when the backend answers it first', () {
      final run = firstRun(
        idAfter: const Duration(milliseconds: 100),
        // The one the servers sent is stuck. The launch register follows
        // with the install source, and is answered.
        registerTakes: const [null, Duration(milliseconds: 400)],
        sourceAfter: const Duration(milliseconds: 300),
      );
      expect(run.log, ['register 100', 'register 300', 'configs 700']);
      expect(run.bodies.last['utm_source'], 'google-play');
      expect(run.doneAt, 1000);
    });

    test('with no network nothing waits', () {
      final run = firstRun(
        idAfter: const Duration(milliseconds: 100),
        offline: true,
      );
      expect(run.log, ['register 100', 'configs 100']);
      expect(run.doneAt, 100);
      expect(run.ok, isFalse);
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

/// A device service whose id takes [idAfter] to come, from the first ask.
class _SlowId extends DeviceService {
  _SlowId({
    required super.client,
    required this.idAfter,
    super.place,
    super.testLab,
    super.facts,
    super.installSource,
  }) : super.forTest();

  final Duration idAfter;
  late final Future<String> _id = Future.delayed(
    idAfter,
    () => 'new-phone-under-test',
  );

  @override
  Future<String> getDeviceId() => _id;

  // The real one asks the platform, which virtual time does not reach.
  @override
  Future<String> getAppVersion() async => '2.9.0';
}

/// A place whose nth read takes takes[n]. It brings none after
/// [DevicePlace.timeout] and none while sharing is off, as the real one
/// does.
class _SlowPlace extends DevicePlace {
  _SlowPlace(this.takes);

  final List<Duration> takes;
  int _reads = 0;

  @override
  Future<Map<String, dynamic>?> read() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(VpnEventReporter.sharePrefKey) == false) return null;
    final wait = takes[(_reads++).clamp(0, takes.length - 1)];
    if (wait > DevicePlace.timeout) {
      await Future<void>.delayed(DevicePlace.timeout);
      return null;
    }
    await Future<void>.delayed(wait);
    return {'time_zone': 'Etc/UTC'};
  }
}
