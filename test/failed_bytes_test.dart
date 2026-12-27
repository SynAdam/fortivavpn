import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/data/models/connection_data.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How many bytes a failed connection brought back (#591): `verify_bytes`
/// and `verify_door` on a verify_failed event, and `sample_bytes` on the
/// heartbeat of a data test that failed.
///
/// They leave the device only while the backend's failed_bytes switch is
/// on. The privacy policy and the store forms must say so before it goes
/// on, so a missing or unreadable switch is off, and off, every row and
/// every call to the platform is what it was without them.
class _Row {
  _Row(this.type, this.door, this.host, this.diag);
  final VpnEventType type;
  final String? door;
  final String? host;
  final Map<String, dynamic>? diag;
}

class _Reporter extends VpnEventReporter {
  _Reporter() : super(send: (_, _, _) async {});

  final rows = <_Row>[];

  Iterable<_Row> of(VpnEventType type) => rows.where((r) => r.type == type);

  @override
  Future<void> record(
    VpnEventType type, {
    String? serverHost,
    String? door,
    String? attemptId,
    Map<String, dynamic>? strategy,
    Duration? duration,
    String? error,
    Map<String, dynamic>? diag,
    int? bytesUp,
    int? bytesDown,
    DateTime? at,
  }) async {
    rows.add(_Row(type, door, serverHost, diag));
  }
}

class _Diagnostics extends ConnectDiagnostics {
  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async => const {'control': 'ok', 'tcp': 'ok'};

  @override
  Future<Map<String, dynamic>> platformReport() async => const {};
}

Server _door(String host, String kind, int serverId) =>
    Server.fromDedicatedPath(
      uri: 'vless://u@$host:443?type=tcp#$host',
      door: kind,
      doorLabel: kind,
      serverId: serverId,
    );

final _a = _door('a.example', 'xhttp-reality-b', 7);
final _b = _door('b.example', 'ws-tls', 8);

const _community = Server(
  id: 'telegram-3',
  name: 'AD',
  country: 'Andorra',
  city: '',
  connectionUri: 'vless://u@203.0.113.225:443?security=reality#AD',
  flagEmoji: '',
);

const _shared = Server(
  id: 'official-9',
  name: 'Fortiva DE',
  country: 'Germany',
  city: 'Nuremberg',
  connectionUri: 'vless://s@198.51.100.215:443?security=tls&type=ws#cdn',
  flagEmoji: '',
);

/// A link that is not this device's own and yet names a door.
final _sharedWithDoor = _shared.copyWith(door: 'ws-tls');

/// What Android answers a read of the counters before a first byte was
/// counted: 0 to a verify that gave up, and nothing to any other read.
Object? _nothingCounted(Object? asked) =>
    asked is Map && asked['verify'] == true
    ? {'bytes_up': 0, 'bytes_down': 0, 'door_index': 1}
    : null;

/// Blocks of `connection_data` that leave the switch off.
const _offBlocks = <Object?>[
  null,
  'on',
  {'timed_checks': true},
  {'failed_bytes': false},
  {'failed_bytes': 'true'},
  {'failed_bytes': 1},
  {'failed_bytes': null},
];

const _on = {'failed_bytes': true};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('fortiva/tunnel');

  late _Reporter reporter;
  late List<String> calls;

  /// What each read of the counters was asked with, oldest first.
  late List<Object?> asked;

  /// The answer to a read, or a function of what it was asked with.
  late Object? stats;
  late Object? sample;

  /// When set, a read of the counters answers only once it completes.
  Completer<void>? statsHeld;
  final services = <VpnService>[];

  void turn(Object? block) =>
      ConnectionData.current = ConnectionData.fromJson(block);

  /// Up on the first of [doors], with the verify still running: its check
  /// never answers, and the test says when the verify gives up.
  Future<VpnService> verifying({List<Server>? doors, bool move = false}) async {
    final service = VpnService(
      events: reporter,
      diagnostics: _Diagnostics(),
      sampler: true,
      android: false,
      ios: false,
      trafficCheck: () => Completer<bool>().future,
    );
    services.add(service);
    if (move) service.moveDial = true;
    final [first, ...others] = doors ?? [_a];
    await service.connect(first, standby: others, attemptId: 'a' * 32);
    service.applyNativeStatus('connected');
    calls.clear();
    return service;
  }

  /// Runs the verify the app runs after a connect, whose check fails until
  /// its deadline, and gives the row it filed.
  Future<_Row> verifyRanOut() async {
    final service = VpnService(
      events: reporter,
      diagnostics: _Diagnostics(),
      sampler: true,
      android: false,
      ios: false,
      trafficCheck: () async => false,
      verifySettleDelay: Duration.zero,
      verifyDeadline: Duration.zero,
    );
    services.add(service);
    await service.connect(_a, attemptId: 'a' * 32);
    calls.clear();
    service.applyNativeStatus('connected');
    final waited = Stopwatch()..start();
    while (reporter.of(VpnEventType.verifyFailed).isEmpty &&
        waited.elapsed.inSeconds < 10) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    return reporter.of(VpnEventType.verifyFailed).single;
  }

  /// The verify gives up, and its report is filed.
  Future<_Row> gaveUp(VpnService service) async {
    await service.debugVerifyGaveUp();
    await service.failureSettled();
    await pumpEventQueue();
    return reporter.of(VpnEventType.verifyFailed).single;
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    reporter = _Reporter();
    calls = [];
    asked = [];
    stats = {'bytes_up': 5200, 'bytes_down': 310, 'network': 'mobile'};
    sample = null;
    statsHeld = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'tunnelStats':
              asked.add(call.arguments);
              final answer = stats;
              await statsHeld?.future;
              return answer is Function ? answer(call.arguments) : answer;
            case 'throughputSample':
              return sample;
            case 'getStatus':
              return calls.contains('disconnect')
                  ? 'disconnected'
                  : 'connected';
          }
          return null;
        });
  });

  tearDown(() {
    for (final service in services) {
      service.dispose();
    }
    services.clear();
    ConnectionData.current = ConnectionData.off;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('a failed verify, while the switch is off', () {
    test('is the row and the calls it always was', () async {
      for (final block in _offBlocks) {
        reporter.rows.clear();
        turn(block);
        final service = await verifying(doors: [_a, _b]);
        final row = await gaveUp(service);

        expect(row.diag?.keys, {
          'control',
          'tcp',
          'timeline',
        }, reason: '$block');
        expect(calls.first, 'disconnect', reason: '$block');
        expect(calls, isNot(contains('tunnelStats')), reason: '$block');
      }
    });

    test('is that row after the real deadline too', () async {
      final row = await verifyRanOut();
      expect(row.diag?.keys, {'control', 'tcp', 'timeline'});
      expect(calls, isNot(contains('tunnelStats')));
    });

    test('is told at once, with no wait before it', () async {
      final service = await verifying();
      unawaited(service.debugVerifyGaveUp());
      expect(service.status, VpnStatus.error);
      await service.failureSettled();
      await pumpEventQueue();
    });
  });

  group('a failed verify, while the switch is on', () {
    setUp(() => turn(_on));

    test('says what came back and through which door, read before the '
        'teardown', () async {
      final row = await gaveUp(await verifying());
      expect(row.diag, containsPair('verify_bytes', 310));
      expect(row.diag, containsPair('verify_door', 'xhttp-reality-b'));
      expect(row.diag, containsPair('control', 'ok'));
      expect(row.diag, contains('timeline'));
      expect(calls.take(2), ['tunnelStats', 'disconnect']);
      expect(calls.where((c) => c == 'tunnelStats'), hasLength(1));
    });

    test('the verify that ran out of time says so by itself', () async {
      final row = await verifyRanOut();
      expect(row.diag, containsPair('verify_bytes', 310));
      expect(row.diag, containsPair('verify_door', 'xhttp-reality-b'));
      expect(calls.take(2), ['tunnelStats', 'disconnect']);
    });

    test('nothing counted yet is 0 on Android, which answers only this '
        'read then', () async {
      stats = _nothingCounted;
      final service = await verifying(doors: [_a, _b]);
      expect(await service.tunnelBytesDown(), isNull);
      await service.sendHeartbeat();
      final row = await gaveUp(service);
      expect(row.diag, containsPair('verify_bytes', 0));
      expect(row.diag, containsPair('verify_door', 'ws-tls'));
      expect(asked, [
        null,
        {'beat': true},
        {'verify': true},
      ]);
    });

    test('nothing back is 0, and no reading is left out', () async {
      stats = {'bytes_up': 5200, 'bytes_down': 0};
      final none = await gaveUp(await verifying());
      expect(none.diag, containsPair('verify_bytes', 0));

      for (final unread in <Object?>[
        null,
        {'bytes_up': null, 'bytes_down': null},
      ]) {
        reporter.rows.clear();
        stats = unread;
        final row = await gaveUp(await verifying());
        expect(row.diag?.containsKey('verify_bytes'), isFalse);
        // One door needs no reading to be known.
        expect(row.diag, containsPair('verify_door', 'xhttp-reality-b'));
      }
    });

    test('counts what was read during the verify too', () async {
      final service = await verifying();
      expect(await service.tunnelBytesDown(), 310);
      // A heartbeat takes the bytes it sends, and they still count.
      stats = {'bytes_up': 0, 'bytes_down': 50};
      await service.sendHeartbeat();
      stats = {'bytes_up': 0, 'bytes_down': 7};
      final row = await gaveUp(service);
      expect(row.diag, containsPair('verify_bytes', 310 + 50 + 7));
    });

    test('counts nothing of the attempt before it', () async {
      final service = await verifying();
      expect(await service.tunnelBytesDown(), 310);
      await service.connect(_b, attemptId: 'b' * 32);
      service.applyNativeStatus('connected');
      stats = {'bytes_up': 0, 'bytes_down': 7};
      final row = await gaveUp(service);
      expect(row.diag, containsPair('verify_bytes', 7));
      expect(row.diag, containsPair('verify_door', 'ws-tls'));
    });

    test('takes off what the core carried before the tunnel was up', () async {
      stats = {'bytes_up': 900, 'bytes_down': 310, 'down_before_up': 260};
      final row = await gaveUp(await verifying());
      expect(row.diag, containsPair('verify_bytes', 50));
      expect(row.diag?.containsKey('down_before_up'), isFalse);
    });

    test('names the standby door the core had moved to, and the event keeps '
        'the door dialled', () async {
      stats = {'bytes_up': 1, 'bytes_down': 2, 'door_index': 1};
      final row = await gaveUp(await verifying(doors: [_a, _b]));
      expect(row.diag, containsPair('verify_door', 'ws-tls'));
      expect(row.door, 'xhttp-reality-b');
      expect(row.host, 'a.example');
    });

    test('names no door when the core does not say which', () async {
      for (final index in [null, 5, -1]) {
        reporter.rows.clear();
        stats = {'bytes_up': 1, 'bytes_down': 2, 'door_index': index};
        final row = await gaveUp(await verifying(doors: [_a, _b]));
        expect(row.diag, containsPair('verify_bytes', 2), reason: '$index');
        expect(row.diag?.containsKey('verify_door'), isFalse, reason: '$index');
      }
    });

    test('names no community link, shared link or backup network', () async {
      for (final link in [_community, _shared, _sharedWithDoor]) {
        reporter.rows.clear();
        final row = await gaveUp(await verifying(doors: [link]));
        expect(row.diag, containsPair('verify_bytes', 310));
        expect(row.diag?.containsKey('verify_door'), isFalse);
      }
      reporter.rows.clear();
      final service = await verifying(doors: [_community]);
      service.debugDoors = [Server.psiphon];
      final row = await gaveUp(service);
      expect(row.diag?.containsKey('verify_door'), isFalse);

      // Behind a community link, the own door the core moved to is named.
      reporter.rows.clear();
      stats = {'bytes_up': 1, 'bytes_down': 2, 'door_index': 1};
      final moved = await gaveUp(await verifying(doors: [_community, _b]));
      expect(moved.diag, containsPair('verify_door', 'ws-tls'));
    });

    test('a platform that does not answer holds the failure for the limit '
        'at most', () async {
      statsHeld = Completer<void>();
      final service = await verifying(doors: [_a, _b]);
      final took = Stopwatch()..start();
      unawaited(service.debugVerifyGaveUp());
      expect(service.status, VpnStatus.connected);
      while (service.status != VpnStatus.error && took.elapsed.inSeconds < 5) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(service.status, VpnStatus.error);
      expect(took.elapsed, greaterThanOrEqualTo(VpnService.verifyReadTimeout));
      expect(took.elapsed, lessThan(const Duration(seconds: 2)));
      await service.failureSettled();
      await pumpEventQueue();
      final row = reporter.of(VpnEventType.verifyFailed).single;
      expect(row.diag?.keys, {'control', 'tcp', 'timeline'});
      statsHeld!.complete();
    });

    test('a reading that gave up waiting never asks the next tunnel', () async {
      // An earlier read holds the queue, so this one's turn comes only once
      // the next tunnel is up. It would take that tunnel's bytes.
      statsHeld = Completer<void>();
      final service = await verifying();
      unawaited(service.tunnelBytesDown());
      await pumpEventQueue();
      await service.debugVerifyGaveUp();
      expect(service.status, VpnStatus.error);
      await service.connect(_b, attemptId: 'b' * 32);
      service.applyNativeStatus('connected');
      statsHeld!.complete();
      await pumpEventQueue();
      expect(calls.where((c) => c == 'tunnelStats'), hasLength(1));
    });

    test('a stop while the counters are read files no failure', () async {
      statsHeld = Completer<void>();
      final service = await verifying();
      final end = service.debugVerifyGaveUp();
      await service.disconnect();
      statsHeld!.complete();
      await end;
      await pumpEventQueue();
      expect(reporter.of(VpnEventType.verifyFailed), isEmpty);
      expect(service.status, isNot(VpnStatus.error));
    });

    test('a dial that files no row reads nothing', () async {
      final service = await verifying(move: true);
      await service.debugVerifyGaveUp();
      await pumpEventQueue();
      expect(service.status, VpnStatus.error);
      expect(calls, isNot(contains('tunnelStats')));
      expect(reporter.of(VpnEventType.verifyFailed), isEmpty);
    });
  });

  group('a failed data test', () {
    /// The heartbeat of a data test the platform answers with [answer].
    Future<_Row> tested(Object? answer) async {
      reporter.rows.clear();
      sample = answer;
      final service = await verifying();
      service.debugVerifying = false;
      await service.sampleThroughput();
      return reporter.of(VpnEventType.heartbeat).single;
    }

    test('sends the row it always sent while the switch is off, whatever '
        'the platform counted', () async {
      for (final block in _offBlocks) {
        turn(block);
        final before = await tested(null);
        expect(before.diag, containsPair('sample', 'failed'));
        for (final answer in [
          {'failed_bytes': 16384},
          {'failed_bytes': 0},
          {'bytes': 0, 'ms': 4000, 'status': 200},
        ]) {
          final row = await tested(answer);
          expect(row.diag, before.diag, reason: '$block $answer');
        }
      }
    });

    test('says what the test had received while the switch is on', () async {
      turn(_on);
      for (final (answer, received) in [
        ({'failed_bytes': 16384}, 16384),
        ({'failed_bytes': 0}, 0),
        // iOS, for a 200 page that ended with nothing in it.
        ({'bytes': 0, 'ms': 4000, 'status': 200}, 0),
      ]) {
        final row = await tested(answer);
        expect(row.diag, containsPair('sample', 'failed'));
        expect(row.diag, containsPair('sample_bytes', received));
        expect(row.diag?.containsKey('failed_bytes'), isFalse);
      }
    });

    test('leaves the count out when the platform did not say', () async {
      turn(_on);
      for (final answer in <Object?>[
        null,
        {'failed_bytes': null},
        {'failed_bytes': -1},
        <String, Object?>{},
      ]) {
        final row = await tested(answer);
        expect(row.diag, containsPair('sample', 'failed'));
        expect(row.diag?.containsKey('sample_bytes'), isFalse);
      }
    });

    test('a page that refused, or a test that passed, has no count', () async {
      turn(_on);
      final refused = await tested({'bytes': 1200, 'ms': 300, 'status': 403});
      expect(refused.diag, containsPair('sample', 'refused'));
      expect(refused.diag?.containsKey('sample_bytes'), isFalse);
      final passed = await tested({'bytes': 256000, 'ms': 2000});
      expect(passed.diag, contains('throughput_kbps'));
      expect(passed.diag?.containsKey('sample_bytes'), isFalse);
    });
  });
}
