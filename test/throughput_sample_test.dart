import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/data/models/stall_watch_settings.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/stall_watch.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A shaped tunnel looks connected and passes a trickle. "Connected" on
/// its own therefore says nothing on day one of a shaping campaign, and
/// these tests pin the reading that tells the difference.
const _server = Server(
  id: 'dedicated-0',
  name: 'Fortiva DE',
  country: 'Germany',
  city: 'Falkenstein',
  connectionUri: 'vless://u@edge.fortivavpn.com:8443?security=reality&sni=x#DE',
  flagEmoji: '\u{1F1E9}\u{1F1EA}',
  isDedicated: true,
);

class _Recorded {
  _Recorded(this.type, this.diag, this.bytesDown);
  final VpnEventType type;
  final Map<String, dynamic>? diag;
  final int? bytesDown;
}

class _CapturingReporter extends VpnEventReporter {
  _CapturingReporter()
    : super(
        send: (_, _, _) async {},
        deviceId: () async => 'DEV-1',
        appVersion: () async => '1.4.0',
        platform: 'android',
        osVersion: '14',
        networkType: () async => 'mobile',
      );

  final events = <_Recorded>[];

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
    events.add(_Recorded(type, diag, bytesDown));
  }
}

class _FakeDiagnostics extends ConnectDiagnostics {
  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async => const {};

  @override
  Future<Map<String, dynamic>> platformReport() async => const {};
}

/// A verified tunnel on one door, for the stall watch, which runs only
/// while one is up. [psiphon] says the tunnel goes through the backup
/// network.
class _UpVpn extends VpnService {
  _UpVpn(VpnEventReporter events)
    : super(events: events, diagnostics: _FakeDiagnostics());

  VpnStatus _fakeStatus = VpnStatus.disconnected;
  bool psiphon = false;

  @override
  VpnStatus get status => _fakeStatus;

  @override
  bool get isConnected => _fakeStatus == VpnStatus.connected;

  @override
  bool get isVerifying => false;

  @override
  bool get onPsiphon => psiphon;

  void up(Server door) {
    debugDoors = [door];
    _fakeStatus = VpnStatus.connected;
    notifyListeners();
  }
}

/// One of this device's own doors.
final _ownDoor = Server.fromDedicatedPath(
  uri: 'vless://u@192.0.2.30:443?type=ws&security=tls&sni=h.example#own',
  door: 'ws-tls',
  doorLabel: 'ws-tls',
  serverId: 7,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('fortiva/tunnel');

  late _CapturingReporter reporter;
  late VpnService service;
  late List<MethodCall> calls;
  late Map<String, Object?>? stats;
  late Map<String, Object?>? sample;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls = [];
    stats = {
      'bytes_up': 1000,
      'bytes_down': 900000,
      'carrier': 'Irancell',
      'network': 'mobile',
      'metered': true,
    };
    sample = {'bytes': 256000, 'ms': 2000};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'tunnelStats' => stats,
            'throughputSample' => sample,
            _ => null,
          };
        });
    reporter = _CapturingReporter();
    service = VpnService(events: reporter, diagnostics: _FakeDiagnostics());
    // The tunnel is up and already verified, which is the state the
    // sampler is armed in: this is the path a relaunch over a running
    // tunnel takes.
    service.applyNativeStatus('connected');
  });

  tearDown(() {
    // Leaves no armed sampler or heartbeat behind for the next test.
    service.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('a metered network is measured with a smaller object', () async {
    await service.sampleThroughput();

    final ask = calls.firstWhere((c) => c.method == 'throughputSample');
    expect((ask.arguments as Map)['bytes'], VpnService.throughputBytesMetered);
  });

  test('an unmetered network is measured with the full object', () async {
    stats = {...stats!, 'metered': false, 'network': 'wifi'};
    await service.sampleThroughput();

    final ask = calls.firstWhere((c) => c.method == 'throughputSample');
    expect((ask.arguments as Map)['bytes'], VpnService.throughputBytes);
  });

  test('the reading rides on a heartbeat, with the carrier', () async {
    await service.sampleThroughput();

    final beat = reporter.events.single;
    expect(beat.type, VpnEventType.heartbeat);
    expect(beat.diag, containsPair('throughput_kbps', 1024));
    expect(beat.diag, containsPair('carrier', 'Irancell'));
    expect(beat.bytesDown, 900000);
  });

  test('with standby doors, the beat carries what the core measured', () async {
    service.debugDoors = [
      Server.fromDedicatedPath(
        uri: 'vless://u@hel:443?type=tcp#hel',
        door: 'xhttp-reality',
        doorLabel: 'xhttp-reality',
        serverId: 7,
      ),
    ];
    stats = {
      ...stats!,
      'door_index': 0,
      'door_status': jsonEncode({
        'switch_count': 2,
        'switches': [],
        'doors': [
          {'index': 0, 'state': 'alive', 'delay_ms': 310, 'fail_ratio': 0.25},
        ],
      }),
    };
    await service.sampleThroughput();

    final beat = reporter.events.single;
    expect(beat.diag, containsPair('switch_count', 2));
    expect(beat.diag?['door_states'], [
      {
        'index': 0,
        'state': 'alive',
        'delay_ms': 310,
        'fail_ratio': 0.25,
        'door': 'xhttp-reality',
        'server_id': 7,
      },
    ]);
  });

  test('it is taken once, however often the tunnel settles', () async {
    await service.sampleThroughput();
    await service.sampleThroughput();

    expect(calls.where((c) => c.method == 'throughputSample'), hasLength(1));
    expect(reporter.events, hasLength(1));
  });

  test('a new attempt is a new session', () async {
    await service.sampleThroughput();
    await service.connect(_server);
    service.applyNativeStatus('connected');
    await service.sampleThroughput();

    expect(calls.where((c) => c.method == 'throughputSample'), hasLength(2));
  });

  test("it steps aside for the user's own speed test", () async {
    service.speedTestRunning = () => true;
    await service.sampleThroughput();

    expect(calls.any((c) => c.method == 'throughputSample'), isFalse);
    expect(reporter.events, isEmpty);
  });

  test('a platform that cannot measure sends nothing', () async {
    sample = null;
    await service.sampleThroughput();

    expect(reporter.events, isEmpty);
  });

  test('a reading of zero bytes is not reported as zero speed', () async {
    // A stalled download and a slow one are different facts, and only one
    // of them is a measurement.
    sample = {'bytes': 0, 'ms': 4000};
    await service.sampleThroughput();

    expect(reporter.events, isEmpty);
  });

  test('no counters means no beat to hang the reading on', () async {
    stats = null;
    await service.sampleThroughput();

    expect(calls.any((c) => c.method == 'throughputSample'), isFalse);
    expect(reporter.events, isEmpty);
  });

  // A sample with no rate through one of this device's own doors starts
  // the stall watch's checks at once (clients #590). The checks decide, so
  // a failed sample alone never ends the session.
  group('a failed sample and the stall watch', () {
    // The watch's download check, told apart from the sample by its size.
    const probeBytes = 65536;
    late _UpVpn vpn;
    late List<StallFinding> told;
    late int stalls;
    late int watchChecks;
    late Map<String, Object?>? check;

    setUp(() {
      StallWatch.supportedOverride = true;
      StallWatchSettings.current = const StallWatchSettings(
        probeBytes: probeBytes,
        checks: 1,
      );
      sample = null;
      check = {'bytes': probeBytes, 'ms': 300};
      watchChecks = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'tunnelStats') return stats;
            if (call.method != 'throughputSample') return null;
            if ((call.arguments as Map)['bytes'] == probeBytes) {
              watchChecks++;
              return check;
            }
            return sample;
          });
      vpn = _UpVpn(reporter);
      told = [];
      stalls = 0;
      vpn.onThrottle = told.add;
      vpn.onStall = () => stalls++;
    });

    tearDown(() {
      vpn.dispose();
      StallWatch.supportedOverride = null;
      StallWatchSettings.current = StallWatchSettings.builtIn;
    });

    Future<void> sampleOn(Server door) async {
      vpn.up(door);
      expect(vpn.stallWatch.active, isTrue);
      await vpn.sampleThroughput();
      await pumpEventQueue();
    }

    test('one through an own door checks the tunnel at once', () async {
      await sampleOn(_ownDoor);

      expect(watchChecks, 1);
      expect(told, isEmpty);
      expect(stalls, 0);
    });

    test('when the check fails too, the finding rides on a heartbeat and '
        'the tunnel stays', () async {
      check = {'bytes': 9000, 'ms': 5000};
      await sampleOn(_ownDoor);

      expect(watchChecks, 1);
      expect(told.single.trigger, StallWatch.triggerSample);
      final beat = reporter.events.single;
      expect(beat.type, VpnEventType.heartbeat);
      expect(beat.diag, containsPair('stall_trigger', 'sample'));
      expect(beat.diag, containsPair('stall_probes', 1));
      expect(stalls, 0);
      expect(vpn.stalled, isFalse);
      expect(vpn.stallWatch.fired, isFalse);
      expect(vpn.stallWatch.active, isTrue);
    });

    test('one that got a rate checks nothing', () async {
      sample = {'bytes': 256000, 'ms': 2000};
      await sampleOn(_ownDoor);

      expect(watchChecks, 0);
    });

    test('nothing through a shared link', () async {
      await sampleOn(
        const Server(
          id: 'shared-1',
          name: 'friend',
          country: '',
          city: '',
          connectionUri: 'vless://u@192.0.2.40:443?type=ws&security=tls#x',
          flagEmoji: '🌍',
        ),
      );

      expect(watchChecks, 0);
    });

    test('nothing through a community link', () async {
      await sampleOn(
        const Server(
          id: '${Server.communityIdPrefix}3',
          name: 'Community 4',
          country: '',
          city: '',
          connectionUri: 'vless://u@192.0.2.41:443?type=ws&security=tls#y',
          flagEmoji: '🌍',
        ),
      );

      expect(watchChecks, 0);
    });

    test('nothing on the backup network', () async {
      vpn.psiphon = true;
      await sampleOn(_ownDoor);

      expect(watchChecks, 0);
    });

    test('nothing when the sample page answered with another status', () async {
      sample = {'bytes': 0, 'ms': 300, 'status': 503};
      await sampleOn(_ownDoor);

      expect(watchChecks, 0);
    });
  });

  // The checks after a failed sample can cover the watch's first reading,
  // a minute in, which then never runs. A dead tunnel is still called dead
  // as soon as they end, sooner than the counters alone would find it, 95 s
  // in with these limits (clients #781, review round 1).
  test('a dead tunnel through an own door is called dead as the checks '
      'after a failed sample end', () {
    StallWatch.supportedOverride = true;
    StallWatchSettings.current = const StallWatchSettings(probeBytes: 65536);
    addTearDown(() {
      StallWatch.supportedOverride = null;
      StallWatchSettings.current = StallWatchSettings.builtIn;
    });
    // Apps keep sending, and nothing comes back. Each read of the counters
    // gives 4000 B sent.
    stats = {'bytes_up': 4000, 'bytes_down': 0, 'network': 'mobile'};
    fakeAsync((async) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'tunnelStats') return stats;
            if (call.method != 'throughputSample') return null;
            // The sample and every check wait out their limit, as a
            // connection through a dead path does, and bring nothing.
            final cap = (call.arguments as Map)['capMs'] as int;
            await Future<void>.delayed(Duration(milliseconds: cap));
            return null;
          });
      final vpn = _UpVpn(reporter);
      final told = <StallFinding>[];
      Duration? stalledAt;
      vpn.onThrottle = told.add;
      vpn.onStall = () => stalledAt = async.elapsed;
      vpn.up(_ownDoor);
      async.elapse(const Duration(seconds: 95));

      // The sample fails 40 s in, and its checks end 75 s in.
      expect(stalledAt, const Duration(seconds: 75));
      expect(told, isEmpty);
      expect(vpn.stalled, isTrue);
      final drop = reporter.events.single;
      expect(drop.type, VpnEventType.dropped);
      expect(drop.diag, containsPair('stall_trigger', 'sample'));
      // The reads as the checks start and as they end, added up.
      expect(drop.diag, containsPair('stall_up_bytes', 8000));
      expect(drop.diag, containsPair('stall_down_bytes', 0));
      vpn.dispose();
      async.flushMicrotasks();
    });
  });

  // A tunnel that answers small requests and cuts each download after
  // 16 KiB, on a phone that sends 2 B/s and nothing else. With no sample,
  // the watch never checks it, and the tunnel stays up. The checks' own
  // requests must not start the next tick's check, whose download would
  // fail too and file the drop (clients #781, review round 5).
  test('on an idle phone, a tunnel that cuts each download stays up after '
      'the checks of a failed sample', () {
    StallWatch.supportedOverride = true;
    StallWatchSettings.current = const StallWatchSettings(probeBytes: 65536);
    addTearDown(() {
      StallWatch.supportedOverride = null;
      StallWatchSettings.current = StallWatchSettings.builtIn;
    });
    for (final request in [400, 800]) {
      reporter.events.clear();
      fakeAsync((async) {
        var up = 0;
        var down = 0;
        var last = 0;
        void phone() {
          final ms = async.elapsed.inMilliseconds;
          up += 2 * (ms - last) ~/ 1000;
          last = ms;
        }

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'tunnelStats') {
                phone();
                final counts = {
                  'bytes_up': up,
                  'bytes_down': down,
                  'network': 'mobile',
                };
                up = 0;
                down = 0;
                return counts;
              }
              if (call.method != 'throughputSample') return null;
              // The sample's connection and each check's send the request
              // and get 16 KiB back, then nothing: the read times out at
              // capMs and the platform answers null.
              phone();
              up += request;
              down += 16384;
              final cap = (call.arguments as Map)['capMs'] as int;
              await Future<void>.delayed(Duration(milliseconds: cap));
              return null;
            });
        final vpn = _UpVpn(reporter);
        final told = <StallFinding>[];
        Duration? stalledAt;
        vpn.onThrottle = told.add;
        vpn.onStall = () => stalledAt = async.elapsed;
        vpn.up(_ownDoor);
        async.elapse(const Duration(minutes: 4));

        expect(told.single.trigger, StallWatch.triggerSample);
        expect(stalledAt, isNull, reason: '$request');
        expect(vpn.stalled, isFalse);
        expect(vpn.stallWatch.fired, isFalse);
        expect(vpn.stallWatch.active, isTrue);
        final stallBeats = [
          for (final e in reporter.events)
            if (e.diag?['stall_trigger'] != null) e,
        ];
        expect(stallBeats.single.type, VpnEventType.heartbeat);
        expect(stallBeats.single.diag, containsPair('stall_trigger', 'sample'));
        expect(
          reporter.events.where((e) => e.type == VpnEventType.dropped),
          isEmpty,
        );
        vpn.dispose();
        async.flushMicrotasks();
      });
    }
  });
}
