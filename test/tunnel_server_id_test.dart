import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/data/models/connection_info.dart';
import 'package:fortiva_vpn/data/models/psiphon_settings.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/main.dart' as app;
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/door_sweep.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/path_memory.dart';
import 'package:fortiva_vpn/services/test_point.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Each door check says which of this device's servers the tunnel was on
/// while it ran (`tunnel_server_id`), and says nothing when there was none.

Server _door(String name, int row) => Server(
  id: name,
  name: name,
  country: 'Germany',
  city: 'Nuremberg',
  connectionUri: 'vless://u@$name.example:443?type=tcp#$name',
  flagEmoji: '',
  isDedicated: true,
  door: 'xhttp-reality',
  serverId: row,
);

final _a = _door('edge-a', 7);
final _a2 = _door('edge-a2', 7);
final _b = _door('edge-b', 8);

const _community = Server(
  id: '${Server.communityIdPrefix}0',
  name: 'Community 1',
  country: '',
  city: '',
  connectionUri: 'vless://u@203.0.113.10:443?type=tcp&security=tls#c',
  flagEmoji: '',
);

class _Quiet extends VpnEventReporter {
  _Quiet() : super(send: (_, _, _) async {}, sendProbes: (_, _, _) async {});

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
  }) async {}
}

class _NoDiagnostics extends ConnectDiagnostics {
  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async => const {};

  @override
  Future<Map<String, dynamic>> platformReport() async => const {};
}

/// A tunnel that is up on [active] until the flow dials another door, which
/// always comes up.
class _Up extends VpnService {
  _Up(this.active) : super(events: _Quiet(), diagnostics: _NoDiagnostics());

  Server? active;
  VpnStatus now = VpnStatus.connected;

  /// The tunnel is up and carries nothing.
  bool dead = false;

  @override
  bool get stalled => dead && isConnected;

  @override
  VpnStatus get status => now;

  @override
  bool get isConnected => now == VpnStatus.connected;

  @override
  bool get isConnecting => now == VpnStatus.connecting;

  @override
  bool get isVerifying => false;

  @override
  ConnectionInfo? get currentConnection => null;

  @override
  Server? get activeDoor => active;

  @override
  Future<void> connect(
    Server server, {
    String? attemptId,
    List<Server> standby = const [],
    LinkSource? source,
  }) async {
    now = VpnStatus.connecting;
    notifyListeners();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    active = server;
    now = VpnStatus.connected;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fortiva/tunnel');
  const statusChannel = EventChannel('fortiva/tunnel/status');
  late Map<String, Object?>? stats;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    stats = null;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'getStatus' => 'disconnected',
        'tunnelStats' => stats,
        _ => null,
      },
    );
    messenger.setMockStreamHandler(
      statusChannel,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
  });

  tearDown(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockStreamHandler(statusChannel, null);
  });

  VpnEventReporter reporter(List<Map<String, dynamic>> rows) =>
      VpnEventReporter(
        send: (_, _, _) async {},
        sendProbes: (_, probes, _) async => rows.addAll(probes),
        deviceId: () async => 'DEV-1',
        appVersion: () async => '2.9.0',
        platform: 'android',
        networkType: () async => 'mobile',
      );

  test('a row names the server, and leaves out what the backend could not '
      'read', () async {
    final rows = <Map<String, dynamic>>[];
    await reporter(rows).recordProbes([
      for (final id in [7, null, 0, -1, 1 << 31, 0x7fffffff])
        ProbeResult(door: 'ws-tls', ok: true, tunnelServerId: id),
    ]);
    expect(rows, hasLength(6));
    expect(
      [for (final r in rows) r['tunnel_server_id']],
      [7, null, null, null, null, 0x7fffffff],
    );
    expect(rows[1], isNot(contains('tunnel_server_id')));
  });

  test('a sweep reads the server as each check begins', () async {
    int? tunnel = 7;
    final sweep = DoorSweep(
      appBypassesTunnel: true,
      reporter: _Quiet(),
      probe: (path) async {
        // The tunnel moves while the check runs.
        tunnel = 8;
        return 90;
      },
    )..tunnelServerId = () => tunnel;

    expect((await sweep.probeOne(_a)).tunnelServerId, 7);
    expect((await sweep.probeOne(_b)).tunnelServerId, 8);
    tunnel = null;
    expect((await sweep.probeAll([_a])).single.tunnelServerId, isNull);
  });

  test('a test point gives its sweep the server of the tunnel', () {
    final sweep = DoorSweep(reporter: _Quiet(), probe: (_) async => 90);
    final dedicated = DedicatedState();
    addTearDown(dedicated.dispose);
    final runner = TestPointRunner(
      dedicated,
      sweep: sweep,
      reporter: _Quiet(),
      android: true,
      tunnelServerId: () => 7,
    );
    addTearDown(runner.dispose);
    expect(sweep.tunnelServerId?.call(), 7);
  });

  group('the checklist', () {
    PathFinder finder(bool Function(Server) open) => PathFinder(
      probe: (p) async => open(p) ? 90 : -1,
      internet: () async => true,
    )..tunnelServerId = () => 7;

    test('reads it one check at a time', () async {
      final f = finder((_) => false);
      final found = await f.find([_a, _b]);
      expect([for (final c in found.checks) c.tunnelServerId], [7, 7]);
    });

    test('reads it with several at once', () async {
      final f = finder((p) => p == _b);
      final found = await f.find(
        [_a, _b, _a2],
        parallel: 2,
        stagger: Duration.zero,
      );
      expect(found.open, _b);
      expect(found.checks[0].tunnelServerId, 7);
      expect(found.checks[1].tunnelServerId, 7);
      // A row without a result says nothing.
      expect(found.checks[2].tunnelServerId, isNull);
    });

    test('reads it for the rows checked after the first ones', () async {
      final f = finder((_) => false);
      final found = await f.race([_a, _b], parallel: 2);
      expect([for (final c in found.checks) c.tunnelServerId], [7, 7]);
      found.checks.first.forget();
      expect(found.checks.first.tunnelServerId, isNull);
    });
  });

  /// The `tunnel_server_id` of each reported check by where it was made, of
  /// a connect beside the tunnel [vpn].
  Future<List<Object?> Function(String source)> search(_Up vpn) async {
    final rows = <Map<String, dynamic>>[];
    addTearDown(vpn.dispose);
    final events = reporter(rows);
    final flow = ConnectFlow(
      vpn: vpn,
      memory: PathMemory(),
      finder: PathFinder(
        probe: (p) async => p == _b ? 90 : -1,
        internet: () async => true,
      ),
      reporter: events,
      sweep: DoorSweep(
        appBypassesTunnel: true,
        probe: (p) async => 90,
        internet: () async => true,
        reporter: events,
      ),
      networkKey: () async => 'mobile:Irancell',
      carrier: () async => 'Irancell',
      attemptTimeout: const Duration(seconds: 2),
      android: () => true,
      tv: () => false,
    );
    addTearDown(flow.dispose);

    await flow.connect([_a2, _b]);
    expect(flow.stage, ConnectStage.done);
    await pumpEventQueue(times: 200);

    return (source) => [
      for (final r in rows)
        if (r['source'] == source) r['tunnel_server_id'],
    ];
  }

  test('a search beside a tunnel, and the sweep after it, each name the '
      'server the tunnel was on then', () async {
    final of = await search(_Up(_a));
    expect(of('diagnosis'), [7, 7]);
    expect(of('sweep'), [8, 8]);
  });

  test('a search while the tunnel is dead names no server, so the backend '
      'counts its checks of the server that failed', () async {
    final of = await search(_Up(_a)..dead = true);
    expect(of('diagnosis'), [null, null]);
  });

  group('the service', () {
    final timers = <Timer>[];
    final made = <VpnService>[];

    tearDown(() {
      for (final s in made) {
        s.dispose();
      }
      made.clear();
      for (final t in timers) {
        t.cancel();
      }
      timers.clear();
    });

    /// [make], with its timers kept, so none is left when the test ends.
    VpnService inZone(VpnService Function() make) {
      final s = runZoned(
        make,
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            final t = parent.createTimer(zone, duration, callback);
            timers.add(t);
            return t;
          },
        ),
      );
      made.add(s);
      return s;
    }

    VpnService service() => inZone(
      () => VpnService(
        events: _Quiet(),
        diagnostics: _NoDiagnostics(),
        psiphon: () => PsiphonSettings(
          network: const {'SponsorId': '0123456789ABCDEF'},
          enabled: true,
        ),
        psiphonEntries: (_) async => null,
      ),
    );

    Future<VpnService> up(Server first, List<Server> standby) async {
      final s = service();
      await s.connect(first, standby: standby, attemptId: 'a' * 32);
      expect(s.tunnelServerId, isNull, reason: 'not up yet');
      s.applyNativeStatus('connected');
      s.debugVerifying = false;
      await pumpEventQueue();
      return s;
    }

    test('follows the core from one server to another', () async {
      final s = await up(_a, [_b]);
      expect(s.tunnelServerId, 7);
      s.followDoor({'door_index': 1});
      expect(s.tunnelServerId, 8);
      s.applyNativeStatus('disconnected');
      expect(s.tunnelServerId, isNull);
    });

    test('names none on a community link', () async {
      final s = await up(_community, [_a]);
      expect(s.tunnelServerId, isNull);
      s.followDoor({'door_index': 1});
      expect(s.tunnelServerId, 7);
    });

    test('names none on the backup network', () async {
      final s = await up(Server.psiphon, const []);
      expect(s.onPsiphon, isTrue);
      expect(s.isConnected, isTrue);
      expect(s.tunnelServerId, isNull);
    });

    test('an app opened again over the tunnel still knows it', () async {
      await up(_a, [_b]);
      final prefs = await SharedPreferences.getInstance();
      final kept = jsonDecode(prefs.getString(VpnService.attemptKey)!) as Map;
      expect(kept['server_id'], 7);

      stats = {'bytes_up': 1, 'bytes_down': 1, 'door_index': 0};
      final again = service()..applyNativeStatus('connected');
      await pumpEventQueue();
      expect(again.activeDoor, isNull);
      expect(again.tunnelServerId, 7);
    });

    test('and the app hands it to the servers screen and to the checks of a '
        'test point', () async {
      await up(_a, [_b]);
      stats = {'bytes_up': 1, 'bytes_down': 1, 'door_index': 0};
      final dedicated = DedicatedState();
      addTearDown(dedicated.dispose);
      final vpn = inZone(() => app.vpnFor(dedicated));
      final sweep = DoorSweep(reporter: _Quiet(), probe: (_) async => 90);
      final runner = app.testPointFor(dedicated, vpn, sweep: sweep);
      addTearDown(runner.dispose);
      expect(dedicated.tunnelServerId?.call(), isNull);
      expect(sweep.tunnelServerId?.call(), isNull);

      vpn.applyNativeStatus('connected');
      await pumpEventQueue();
      expect(dedicated.tunnelServerId?.call(), 7);
      expect(sweep.tunnelServerId?.call(), 7);
    });

    test('a new connect forgets it', () async {
      await up(_a, [_b]);
      stats = {'bytes_up': 1, 'bytes_down': 1, 'door_index': 0};
      final again = service()..applyNativeStatus('connected');
      await pumpEventQueue();
      expect(again.tunnelServerId, 7);

      // Onto a link that is no server of ours.
      stats = null;
      await again.connect(_community, attemptId: 'b' * 32);
      again.applyNativeStatus('connected');
      again.debugVerifying = false;
      await pumpEventQueue();
      expect(again.activeDoor, _community);
      expect(again.tunnelServerId, isNull);
    });

    test('and names none once the core left that door', () async {
      await up(_a, [_b]);
      stats = {'bytes_up': 1, 'bytes_down': 1, 'door_index': 1};
      final again = service()..applyNativeStatus('connected');
      await pumpEventQueue();
      expect(again.tunnelServerId, isNull);
    });
  });
}
