import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/data/models/stall_watch_settings.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/stall_watch.dart';
import 'package:fortiva_vpn/services/tunnel_ends.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the app says about the data test it runs 30 s after a connect
/// (clients #812): one heartbeat with `sample` when the test brought nothing
/// back or its page refused, and `sample` on the row that ends the session.
/// Before it, a test that brought nothing back sent nothing at all.
class _Row {
  _Row(
    this.type,
    this.door,
    this.attemptId,
    this.host,
    this.diag,
    this.up,
    this.down,
  );
  final VpnEventType type;
  final String? door;
  final String? attemptId;
  final String? host;
  final Map<String, dynamic>? diag;
  final int? up;
  final int? down;

  Object? get sample => diag?['sample'];
}

class _Reporter extends VpnEventReporter {
  _Reporter() : super(send: (_, _, _) async {});

  final rows = <_Row>[];

  Iterable<_Row> of(VpnEventType type) => rows.where((r) => r.type == type);
  List<_Row> get beats => of(VpnEventType.heartbeat).toList();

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
    rows.add(_Row(type, door, attemptId, serverHost, diag, bytesUp, bytesDown));
  }
}

class _NoDiagnostics extends ConnectDiagnostics {
  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async => const {'tcp': 'ok'};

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

final _a = _door('a.example', 'xhttp-reality', 7);
final _b = _door('b.example', 'ws-tls', 8);

const _finding = StallFinding(
  trigger: StallWatch.triggerCounters,
  probes: 3,
  quietFor: Duration(minutes: 3),
  up: 5200,
  down: 0,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('fortiva/tunnel');
  final tapA = 'a' * 32;
  final tapB = 'b' * 32;

  late _Reporter reporter;
  late Map<String, Object?>? stats;
  late Future<Object?> Function() sample;
  late String status;
  late DateTime now;
  final services = <VpnService>[];

  VpnService make({
    bool? sampler = true,
    bool android = false,
    bool ios = false,
    VpnEventReporter? events,
  }) {
    final service = VpnService(
      events: events ?? reporter,
      diagnostics: _NoDiagnostics(),
      sampler: sampler,
      android: android,
      ios: ios,
      trafficCheck: () async => true,
      now: () => now,
    );
    services.add(service);
    return service;
  }

  /// Up and verified on the first of [doors], as the tunnel is once traffic
  /// has flowed.
  Future<VpnService> connected({
    VpnService? on,
    List<Server>? doors,
    String? attemptId,
  }) async {
    final service = on ?? make();
    final [first, ...others] = doors ?? [_a];
    await service.connect(first, standby: others, attemptId: attemptId ?? tapA);
    service.applyNativeStatus('connected');
    service.debugVerifying = false;
    return service;
  }

  /// The person stops the tunnel in the app, and the platform confirms it.
  Future<_Row> stopped(VpnService service) async {
    await service.disconnect();
    service.applyNativeStatus('disconnected');
    await pumpEventQueue();
    return reporter.of(VpnEventType.disconnected).last;
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    reporter = _Reporter();
    stats = {'bytes_up': 5200, 'bytes_down': 310, 'network': 'mobile'};
    sample = () async => null;
    status = 'connected';
    now = DateTime.utc(2026, 12, 26, 8);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (call) async => switch (call.method) {
            'tunnelStats' => stats,
            'throughputSample' => await sample(),
            'getStatus' => status,
            _ => null,
          },
        );
  });

  tearDown(() {
    for (final service in services) {
      service.dispose();
    }
    services.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('the row of each result', () {
    test('a test that brought nothing back sends one heartbeat, with the '
        'door it ran on and the bytes owed', () async {
      final service = await connected();
      await service.sampleThroughput();

      final beat = reporter.beats.single;
      expect(beat.sample, 'failed');
      expect(beat.door, 'xhttp-reality');
      expect(beat.host, 'a.example');
      expect(beat.attemptId, tapA);
      expect(beat.up, 5200);
      expect(beat.down, 310);
      expect(beat.diag, containsPair('network', 'mobile'));
      expect(beat.diag?.containsKey('throughput_kbps'), isFalse);
      expect(beat.diag?.containsKey('stall_trigger'), isFalse);

      // The bytes went on that row, so the next beat holds only its own.
      stats = {'bytes_up': 10, 'bytes_down': 20};
      await service.sendHeartbeat();
      expect(reporter.beats.last.up, 10);
      expect(reporter.beats.last.sample, isNull);

      expect((await stopped(service)).sample, 'failed');
    });

    test('so does a 200 with nothing in it', () async {
      sample = () async => {'bytes': 0, 'ms': 4000, 'status': 200};
      final service = await connected();
      await service.sampleThroughput();
      expect(reporter.beats.single.sample, 'failed');
    });

    test('a page that answers another status is refused, with the bytes of '
        'its answer (iOS) or without (Android)', () async {
      for (final answer in [
        {'bytes': 0, 'ms': 300, 'status': 503},
        {'bytes': 1200, 'ms': 300, 'status': 403},
      ]) {
        reporter.rows.clear();
        sample = () async => answer;
        final told = <bool>[];
        final service = make()
          ..onDoorSampled = (_, {required carried}) => told.add(carried);
        await connected(on: service);
        await service.sampleThroughput();

        final beat = reporter.beats.single;
        expect(beat.sample, 'refused');
        expect(beat.door, 'xhttp-reality');
        expect(beat.diag?.containsKey('throughput_kbps'), isFalse);
        expect(told, isEmpty, reason: 'it says nothing about the door');
        expect((await stopped(service)).sample, 'refused');
      }
    });

    test('a test that got data sends the speed as before and nothing '
        'new', () async {
      sample = () async => {'bytes': 256000, 'ms': 2000};
      final service = await connected();
      await service.sampleThroughput();

      final beat = reporter.beats.single;
      expect(beat.diag, containsPair('throughput_kbps', 1024));
      expect(beat.diag?.containsKey('sample'), isFalse);
      expect((await stopped(service)).sample, 'passed');
    });

    test('nothing is sent while sharing is off', () async {
      SharedPreferences.setMockInitialValues({
        VpnEventReporter.sharePrefKey: false,
      });
      final sent = <Map<String, dynamic>>[];
      final service = make(
        events: VpnEventReporter(
          send: (_, events, _) async => sent.addAll(events),
          deviceId: () async => 'DEV-1',
          appVersion: () async => '2.9.0',
          networkType: () async => 'mobile',
        ),
      );
      await connected(on: service);
      await service.sampleThroughput();
      await service.disconnect();
      service.applyNativeStatus('disconnected');
      await pumpEventQueue();
      expect(sent, isEmpty);

      // The same rows with sharing on, so the test above can fail.
      await (await SharedPreferences.getInstance()).setBool(
        VpnEventReporter.sharePrefKey,
        true,
      );
      await connected(on: service);
      await service.sampleThroughput();
      await service.disconnect();
      service.applyNativeStatus('disconnected');
      await pumpEventQueue();
      expect(
        [
          for (final e in sent)
            if (e['type'] == 'heartbeat' || e['type'] == 'disconnected')
              (e['type'], (e['diag'] as Map?)?['sample']),
        ],
        [('heartbeat', 'failed'), ('disconnected', 'failed')],
      );
    });
  });

  group('a tunnel that ends or moves during the test sends no row', () {
    /// Starts the test and leaves its answer to the caller.
    Future<(Completer<Object?>, Future<void>)> started(VpnService on) async {
      final answer = Completer<Object?>();
      sample = () => answer.future;
      final run = on.sampleThroughput();
      await pumpEventQueue();
      return (answer, run);
    }

    test('stopped in the app', () async {
      final service = await connected();
      final (answer, run) = await started(service);
      final end = await stopped(service);
      answer.complete(null);
      await run;

      expect(reporter.beats, isEmpty);
      expect(end.sample, 'not_run');
    });

    test('stopped outside the app, which hears of it after the test\'s '
        'answer', () async {
      final service = await connected();
      final (answer, run) = await started(service);
      status = 'disconnected';
      answer.complete(null);
      await run;
      expect(service.isConnected, isTrue);
      expect(reporter.beats, isEmpty);

      service.applyNativeStatus('disconnected:$stopReasonUser');
      await pumpEventQueue();
      expect(reporter.of(VpnEventType.disconnected).single.sample, 'not_run');
    });

    test('replaced by another server, whose session keeps its own '
        'result', () async {
      final service = await connected();
      final (answer, run) = await started(service);
      await connected(on: service, doors: [_b], attemptId: tapB);
      answer.complete(null);
      await run;

      expect(reporter.beats, isEmpty);
      final first = reporter.of(VpnEventType.disconnected).single;
      expect(first.attemptId, tapA);
      expect(first.sample, 'not_run');
      final second = await stopped(service);
      expect(second.attemptId, tapB);
      expect(second.sample, 'not_run');
    });

    test('replaced by a tunnel started outside the app', () async {
      final service = await connected();
      final (answer, run) = await started(service);
      service.applyNativeStatus('disconnected:$stopReasonUser');
      service.applyNativeStatus('connected');
      answer.complete(null);
      await run;
      expect(reporter.beats, isEmpty);

      // The app did not start that tunnel and never tested it.
      expect((await stopped(service)).diag?.containsKey('sample'), isNot(true));
    });

    test('moved to another door, which the test says nothing about', () async {
      final told = <(String?, bool)>[];
      final service = make()
        ..onDoorSampled = (door, {required carried}) =>
            told.add((door.door, carried));
      await connected(on: service, doors: [_a, _b]);
      final (answer, run) = await started(service);
      service.followDoor({'door_index': 1});
      answer.complete(null);
      await run;

      expect(reporter.beats, isEmpty);
      expect(told, [('xhttp-reality', false)]);
      final end = await stopped(service);
      expect(end.door, 'ws-tls');
      expect(end.sample, 'not_run');
    });

    test('found dead', () async {
      final service = await connected();
      final (answer, run) = await started(service);
      service.debugStall(_finding);
      await pumpEventQueue();
      answer.complete(null);
      await run;

      expect(reporter.beats, isEmpty);
      final drop = reporter.of(VpnEventType.dropped).single;
      expect(drop.sample, 'not_run');
      expect(drop.diag, containsPair('stall_trigger', 'counters'));
    });
  });

  group('a tunnel iOS ended and started again by itself', () {
    // The lines of StatusFlow (ios/Runner/TunnelManager.swift): the end, then
    // the new start. RunnerTests.swift holds their order.
    void startedAgain(VpnService service) {
      service.applyNativeStatus('disconnected:killed');
      service.applyNativeStatus('connecting');
      service.applyNativeStatus('connected');
      service.debugVerifying = false;
    }

    List<Object?> drops() => [
      for (final row in reporter.of(VpnEventType.dropped)) row.sample,
    ];

    test('does not carry the result of the one before', () async {
      for (final (answer, word) in [
        ({'bytes': 256000, 'ms': 2000}, 'passed'),
        (null, 'failed'),
      ]) {
        reporter.rows.clear();
        sample = () async => answer;
        final service = await connected(on: make(ios: true));
        await service.sampleThroughput();
        startedAgain(service);
        await pumpEventQueue();
        expect(service.isConnected, isTrue);

        service.applyNativeStatus('disconnected:killed');
        await pumpEventQueue();
        expect(drops(), [word, null]);
      }
    });

    test('sends no row for a test the restart cut', () async {
      final answer = Completer<Object?>();
      sample = () => answer.future;
      final service = await connected(on: make(ios: true));
      final run = service.sampleThroughput();
      await pumpEventQueue();
      startedAgain(service);
      answer.complete(null);
      await run;
      expect(service.isConnected, isTrue);
      expect(reporter.beats, isEmpty);

      service.applyNativeStatus('disconnected:killed');
      await pumpEventQueue();
      expect(drops(), ['not_run', null]);
    });

    test('while the app was closed: the next runs do not take the saved '
        'result for it', () async {
      sample = () async => {'bytes': 256000, 'ms': 2000};
      final before = await connected(on: make(ios: true));
      await before.sampleThroughput();
      await pumpEventQueue();
      reporter.rows.clear();
      sample = () async => null;

      // Closed again before the test ran.
      make(ios: true)
        ..applyNativeStatus('disconnected:killed')
        ..applyNativeStatus('connected');
      await pumpEventQueue();

      // The end was told once, at the launch before.
      final after = make(ios: true)..applyNativeStatus('connected');
      await pumpEventQueue();
      await after.sampleThroughput();
      expect(reporter.beats.single.sample, 'failed');
      expect((await stopped(after)).sample, 'failed');
    });
  });

  test('a tunnel started outside the app is tested once by each run of the '
      'app, because nothing is saved for it', () async {
    for (var run = 1; run <= 2; run++) {
      final service = make(android: true)..applyNativeStatus('connected');
      await pumpEventQueue();
      expect(service.attemptId, isNull);
      await service.sampleThroughput();
      await service.sampleThroughput();
      expect(reporter.beats, hasLength(run));
      expect(reporter.beats.last.sample, 'failed');
      expect(reporter.beats.last.attemptId, isNull);
    }
    expect((await stopped(services.last)).sample, 'failed');
  });

  group('not_run', () {
    test('on a session that ends before the test, however it ends', () async {
      expect((await stopped(await connected())).sample, 'not_run');

      final dropped = await connected();
      dropped.applyNativeStatus('disconnected:network_lost');
      await pumpEventQueue();
      expect(reporter.of(VpnEventType.dropped).last.sample, 'not_run');

      final stalled = await connected();
      stalled.debugStall(_finding);
      await pumpEventQueue();
      expect(reporter.of(VpnEventType.dropped), hasLength(2));
      expect(reporter.of(VpnEventType.dropped).last.sample, 'not_run');
    });

    test('when the user\'s own speed test ran, or the counters did not '
        'answer', () async {
      final busy = make()..speedTestRunning = () => true;
      await connected(on: busy);
      await busy.sampleThroughput();
      expect((await stopped(busy)).sample, 'not_run');

      stats = null;
      final silent = await connected();
      await silent.sampleThroughput();
      expect((await stopped(silent)).sample, 'not_run');
      expect(reporter.beats, isEmpty);
    });

    test('when the platform\'s sampler itself failed', () async {
      sample = () async => throw PlatformException(code: 'x');
      final service = await connected();
      await service.sampleThroughput();
      expect(reporter.beats, isEmpty);
      expect((await stopped(service)).sample, 'not_run');
    });

    test('when the phone held the app during the test', () async {
      sample = () async {
        now = now.add(const Duration(minutes: 4));
        return null;
      };
      final service = await connected();
      await service.sampleThroughput();
      expect(reporter.beats, isEmpty);
      expect((await stopped(service)).sample, 'not_run');
    });
  });

  test('Android and iOS have a sampler, this test\'s own computer '
      'none', () async {
    for (final (android, ios) in [(true, false), (false, true)]) {
      final service = make(sampler: null, android: android, ios: ios);
      expect((await stopped(await connected(on: service))).sample, 'not_run');
    }
    final service = await connected(on: make(sampler: null));
    expect((await stopped(service)).diag?.containsKey('sample'), isNot(true));
  });

  test('a platform with no sampler sends no sample at all', () async {
    for (final missing in [false, true]) {
      reporter.rows.clear();
      // Known not to have one, or found out when it is asked.
      if (missing) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'throughputSample') {
                throw MissingPluginException();
              }
              return call.method == 'tunnelStats' ? stats : null;
            });
      }
      final service = make(sampler: missing);
      await connected(on: service);
      await service.sampleThroughput();
      await stopped(service);

      await connected(on: service);
      service.applyNativeStatus('disconnected:network_lost');
      await pumpEventQueue();

      expect(reporter.beats, isEmpty);
      expect(reporter.of(VpnEventType.disconnected), hasLength(1));
      expect(reporter.of(VpnEventType.dropped), hasLength(1));
      for (final row in reporter.rows) {
        expect(row.diag?.containsKey('sample') ?? false, isFalse);
      }
    }
  });

  group('one row per session', () {
    test('with the checks after a failed test, whose finding has a row of '
        'its own', () async {
      StallWatch.supportedOverride = true;
      StallWatchSettings.current = const StallWatchSettings(
        probeBytes: 65536,
        checks: 1,
      );
      addTearDown(() {
        StallWatch.supportedOverride = null;
        StallWatchSettings.current = StallWatchSettings.builtIn;
      });
      // Enough came back for the tunnel not to be called dead.
      stats = {'bytes_up': 5200, 'bytes_down': 900000};
      final service = await connected();
      service.onThrottle = (_) {};
      service.clearError(); // Tells the listeners, so the watch starts.
      expect(service.stallWatch.active, isTrue);
      await service.sampleThroughput();
      await pumpEventQueue();

      final [failed, finding] = reporter.beats;
      expect(failed.sample, 'failed');
      expect(failed.diag?.containsKey('stall_trigger'), isFalse);
      expect(finding.diag, containsPair('stall_trigger', 'sample'));
      expect(finding.diag?.containsKey('sample'), isFalse);
    });

    test('and one drop when those checks find the tunnel dead', () async {
      StallWatch.supportedOverride = true;
      StallWatchSettings.current = const StallWatchSettings(
        probeBytes: 65536,
        checks: 1,
      );
      addTearDown(() {
        StallWatch.supportedOverride = null;
        StallWatchSettings.current = StallWatchSettings.builtIn;
      });
      stats = {'bytes_up': 5200, 'bytes_down': 0};
      final service = await connected();
      service.clearError();
      await service.sampleThroughput();
      await pumpEventQueue();

      expect(reporter.beats.single.sample, 'failed');
      final drop = reporter.of(VpnEventType.dropped).single;
      expect(drop.diag, containsPair('stall_trigger', 'sample'));
      expect(drop.sample, 'failed');
    });

    test('also when the app is opened again over the tunnel', () async {
      for (final (first, word) in [
        (null, 'failed'),
        ({'bytes': 256000, 'ms': 2000}, 'passed'),
      ]) {
        SharedPreferences.setMockInitialValues({});
        reporter.rows.clear();
        sample = () async => first;
        final before = await connected();
        await before.sampleThroughput();
        await pumpEventQueue();
        final prefs = await SharedPreferences.getInstance();
        expect(
          jsonDecode(prefs.getString(VpnService.attemptKey)!),
          containsPair('sample', word),
        );
        expect(reporter.beats, hasLength(1));

        // The app was closed, and its next run tests the tunnel again.
        sample = () async => null;
        final after = make()..applyNativeStatus('connected');
        await pumpEventQueue();
        expect(after.attemptId, tapA);
        await after.sampleThroughput();
        expect(reporter.beats, hasLength(1));
        expect((await stopped(after)).sample, word);
      }
    });

    test('an app opened again before the test ran says so, and one that '
        'cannot tell says nothing', () async {
      await connected();
      await pumpEventQueue();
      final after = make()..applyNativeStatus('connected');
      await pumpEventQueue();
      expect((await stopped(after)).sample, 'not_run');

      // Saved by a build from before this.
      await connected();
      await pumpEventQueue();
      final prefs = await SharedPreferences.getInstance();
      final saved = jsonDecode(prefs.getString(VpnService.attemptKey)!) as Map
        ..remove('sample');
      await prefs.setString(VpnService.attemptKey, jsonEncode(saved));
      final older = make()..applyNativeStatus('connected');
      await pumpEventQueue();
      expect((await stopped(older)).diag?.containsKey('sample'), isNot(true));
    });
  });
}
