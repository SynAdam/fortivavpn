import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/account_service.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/keeper.dart';
import 'package:fortiva_vpn/services/saved_tunnel.dart';
import 'package:fortiva_vpn/services/tunnel_ends.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// On Android a tunnel can start without the app: from the quick settings
/// tile, the widget or always-on. It saves no session, so the session the
/// app saved is an earlier tunnel's. The app saves which tunnel its session
/// is for (when it began, TunnelEnds.runId), and an app opened over another
/// tunnel puts back neither its start nor its attempt (clients #801).

const hel = Server(
  id: 'dedicated-198.51.100.7:443',
  name: 'hel',
  country: '',
  city: 'hel',
  connectionUri: 'vless://u@198.51.100.7:443?type=tcp#hel',
  flagEmoji: '',
  isDedicated: true,
  door: 'xhttp-reality',
  doorLabel: 'xhttp-reality',
  serverId: 7,
);

const fsn = Server(
  id: 'dedicated-203.0.113.8:443',
  name: 'fsn',
  country: '',
  city: 'fsn',
  connectionUri: 'vless://u@203.0.113.8:443?type=tcp#fsn',
  flagEmoji: '',
  isDedicated: true,
  door: 'ws-tls',
  doorLabel: 'ws-tls',
  serverId: 8,
);

/// When the app's tunnel began, and when the tile started the next one.
const first = '1797400000000';
const second = '1797530000000';

class _Beat {
  _Beat(this.type, this.attemptId, this.duration, this.diag);
  final VpnEventType type;
  final String? attemptId;
  final Duration? duration;
  final Map<String, dynamic>? diag;
}

class _Reporter extends VpnEventReporter {
  _Reporter() : super(send: (_, _, _) async {});

  final events = <_Beat>[];

  Iterable<_Beat> get beats =>
      events.where((e) => e.type == VpnEventType.heartbeat);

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
    events.add(_Beat(type, attemptId, duration, diag));
  }
}

class _Diag extends ConnectDiagnostics {
  _Diag() : super(channel: null);

  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async => const {};

  @override
  Future<Map<String, dynamic>> platformReport() async => const {};
}

class _NoEnds implements TunnelEndStore {
  @override
  Future<List<TunnelEnd>?> unfiled() async => const [];

  @override
  Future<bool> filed(List<String> ids) async => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fortiva/tunnel');

  late _Reporter reporter;
  late List<String> asked;

  /// What the platform answers for the tunnel up now.
  late String? run;

  /// The ask for the run fails, as when the channel errs or gives no
  /// answer in 5 s.
  late bool runFails;

  /// Holds the answer to the next ask for the run, when set.
  Completer<void>? holdRun;
  final timers = <Timer>[];
  final made = <VpnService>[];

  VpnService newService({
    bool android = true,
    Future<bool> Function()? trafficCheck,
    Duration? runRetryAfter,
  }) {
    final s = runZoned(
      () => VpnService(
        events: reporter,
        diagnostics: _Diag(),
        android: android,
        ios: false,
        tunnelEnds: _NoEnds(),
        trafficCheck: trafficCheck,
        runRetryAfter: runRetryAfter,
      ),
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

  void disposeAll() {
    for (final s in made) {
      s.dispose();
    }
    made.clear();
    for (final t in timers) {
      t.cancel();
    }
    timers.clear();
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    reporter = _Reporter();
    asked = [];
    run = first;
    runFails = false;
    holdRun = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          asked.add(call.method);
          switch (call.method) {
            case 'tunnelRun':
              final hold = holdRun;
              if (hold != null) await hold.future;
              if (runFails) throw PlatformException(code: 'error');
              return run;
            case 'tunnelStats':
              return {'bytes_up': 10, 'bytes_down': 20, 'network': 'mobile'};
            case 'getStatus':
              return 'disconnected';
            default:
              return null;
          }
        });
  });

  tearDown(() {
    disposeAll();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  /// This app connects and its tunnel comes up and is verified.
  Future<VpnService> connected() async {
    final service = newService();
    await service.connect(hel, attemptId: 'attempt-1');
    service.applyNativeStatus('connected');
    service.debugVerifying = false;
    await pumpEventQueue();
    return service;
  }

  Future<void> until(bool Function() done) async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!done()) {
      if (DateTime.now().isAfter(deadline)) fail('timed out waiting');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// A beat of the keeper, the app gone, over the tunnel [tunnelRun].
  Future<_Beat> keeperBeat(String tunnelRun) async {
    disposeAll();
    reporter.events.clear();
    await Keeper(
      reporter: reporter,
      stats: () async => {
        'bytes_up': 50000,
        'bytes_down': 900000,
        'network': 'mobile',
        'tunnel_run': tunnelRun,
      },
      probe: () async => true,
      reach: () async => null,
      answeredSince: (_) => true,
      tunnelUp: () async => true,
      appRunning: () async => false,
      notify: (_) async {},
      clear: () async {},
      wait: (_) async {},
    ).run();
    return reporter.beats.single;
  }

  /// The app opened again over the tunnel up now.
  Future<VpnService> reopen() async {
    disposeAll();
    final service = newService();
    service.applyNativeStatus('connected');
    await pumpEventQueue();
    return service;
  }

  test('the session saved at connect names its tunnel', () async {
    await connected();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('vpn_connected_run'), first);
    expect(prefs.getString('vpn_connected_attempt'), isNotNull);
  });

  test('an app opened over a tunnel the tile started puts back neither the '
      'earlier start nor its attempt', () async {
    await connected();
    // Stopped from the notification with the app gone, started from the
    // tile a day and a half later.
    run = second;
    final reopened = await reopen();

    expect(reopened.isConnected, isTrue);
    // The Home screen reads the start here: none, so no time counted from
    // the earlier tunnel's start.
    expect(reopened.currentConnection, isNull);
    expect(reopened.connectionDuration, isNull);
    expect(reopened.attemptId, isNull);

    await reopened.sendHeartbeat();
    final beat = reporter.beats.single;
    expect(beat.attemptId, isNull);
    expect(beat.duration, isNull);
    expect(beat.diag, isNot(contains('verified_s')));
  });

  test('an app opened over its own tunnel puts the session back', () async {
    final before = await connected();
    final start = before.currentConnection!.startTime;
    final reopened = await reopen();

    expect(reopened.currentConnection?.startTime, start);
    expect(reopened.attemptId, 'attempt-1');
    await reopened.sendHeartbeat();
    final beat = reporter.beats.single;
    expect(beat.attemptId, 'attempt-1');
    expect(beat.duration, isNotNull);
  });

  test('an app opened over its own tunnel keeps the run through a door '
      'move, and the keeper keeps the attempt', () async {
    await connected();
    final reopened = await reopen();
    expect(reopened.attemptId, 'attempt-1');
    // The core moves to another door while the app is open again: the
    // record is saved again, still for the tunnel it was made for.
    reopened.followDoor({
      'door_index': 1,
      'door_status': jsonEncode({
        'state': 'ok',
        'switches': [
          {
            'from': 0,
            'to': 1,
            'reason': 'failover',
            'at': DateTime.utc(2026, 12, 24, 8).millisecondsSinceEpoch,
          },
        ],
        'doors': [],
      }),
    });
    await pumpEventQueue();
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('vpn_connected_attempt')!) as Map;
    // Saved again: the door the core is on now, which the app cannot name.
    expect(saved['door_index'], 1);
    expect(saved['attempt_id'], 'attempt-1');
    expect(prefs.getString('vpn_connected_run'), first);

    final beat = await keeperBeat(first);
    expect(beat.attemptId, 'attempt-1');
    expect(beat.duration, isNotNull);
  });

  test('a session an earlier build saved, which names no tunnel, is not put '
      'back over a tunnel that names one', () async {
    await connected();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('vpn_connected_run');
    run = second;
    final reopened = await reopen();

    expect(reopened.currentConnection, isNull);
    expect(reopened.attemptId, isNull);
  });

  test('an app opened while the next tunnel has not kept its run puts back '
      'neither the earlier start nor its attempt', () async {
    await connected();
    // Stopped from the notification with the app gone, which ends the run,
    // then started from the tile. The app is opened once Android has made
    // the tunnel and before the tunnel's process keeps its run. The same
    // answer comes for a run kept before a restart (TunnelEnds.liveRunId).
    run = null;
    final reopened = await reopen();
    expect(reopened.isConnected, isTrue);
    expect(reopened.currentConnection, isNull);
    expect(reopened.attemptId, isNull);

    // The run is kept, and the tunnel says it is up.
    run = second;
    reopened.applyNativeStatus('connected');
    await pumpEventQueue();
    expect(reopened.currentConnection, isNull);
    expect(reopened.connectionDuration, isNull);
    await reopened.sendHeartbeat();
    final beat = reporter.beats.single;
    expect(beat.attemptId, isNull);
    expect(beat.duration, isNull);
  });

  test('when the run cannot be read, the session is put back as '
      'before', () async {
    await connected();
    runFails = true;
    final reopened = await reopen();

    expect(reopened.currentConnection, isNotNull);
    expect(reopened.attemptId, 'attempt-1');
  });

  test('saved again in the session, the record keeps its tunnel', () async {
    final service = newService();
    await service.connect(hel, standby: [fsn], attemptId: 'attempt-1');
    service.applyNativeStatus('connected');
    service.debugVerifying = false;
    await pumpEventQueue();
    run = second;
    // The core moves to the standby door: the record is saved again.
    service.followDoor({
      'door_index': 1,
      'door_status': jsonEncode({
        'state': 'ok',
        'switches': [
          {
            'from': 0,
            'to': 1,
            'reason': 'failover',
            'at': DateTime.utc(2026, 12, 24, 8).millisecondsSinceEpoch,
          },
        ],
        'doors': [],
      }),
    });
    await pumpEventQueue();
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('vpn_connected_attempt')!) as Map;
    expect(saved['door'], 'ws-tls');
    expect(prefs.getString('vpn_connected_run'), first);
  });

  /// This app connects, and when its tunnel says "connected" the run is
  /// not there to read ([noRun]). Then the run is kept and the traffic is
  /// verified, as on a phone. Gives the saved record's run.
  Future<String?> runOnceVerified(void Function() noRun) async {
    final service = newService(trafficCheck: () async => true);
    await service.connect(hel, attemptId: 'attempt-1');
    noRun();
    service.applyNativeStatus('connected');
    await pumpEventQueue();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('vpn_connected_attempt'), isNotNull);
    expect(prefs.getString('vpn_connected_run'), isNull);
    run = first;
    runFails = false;
    await until(() => !service.isVerifying);
    await pumpEventQueue();
    return prefs.getString('vpn_connected_run');
  }

  test('a run read before the tunnel kept it is read again once the traffic '
      'is verified, and the session stays the app\'s', () async {
    expect(await runOnceVerified(() => run = null), first);

    final reopened = await reopen();
    expect(reopened.currentConnection, isNotNull);
    expect(reopened.attemptId, 'attempt-1');
    final beat = await keeperBeat(first);
    expect(beat.attemptId, 'attempt-1');
    expect(beat.duration, isNotNull);
  });

  test('a run read that fails when the connect comes up is read again once '
      'the traffic is verified', () async {
    expect(await runOnceVerified(() => runFails = true), first);

    final beat = await keeperBeat(first);
    expect(beat.attemptId, 'attempt-1');
    expect(beat.duration, isNotNull);
  });

  test('the tunnel\'s own "connected", which comes once the run is kept, '
      'gives a record made with no run its run', () async {
    final service = newService();
    await service.connect(hel, attemptId: 'attempt-1');
    // The quick settings tile asked how the tunnel is during the connect:
    // "connected" before the tunnel's process kept the run.
    run = null;
    service.applyNativeStatus('connected');
    service.debugVerifying = false;
    await pumpEventQueue();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('vpn_connected_run'), isNull);
    // The run is kept, then the tunnel says it is up.
    run = first;
    service.applyNativeStatus('connected');
    await pumpEventQueue();
    expect(prefs.getString('vpn_connected_run'), first);
    expect(service.currentConnection, isNotNull);
  });

  /// This app connects to a server with one door, and the tunnel's side
  /// holds its reads: the read of the run fails at "connected" and at the
  /// save once the traffic is verified, as two 5 s timeouts do. Nothing
  /// else saves the record in such a session. The record is saved again
  /// [runRetryAfter] after a save that left the run unknown.
  Future<VpnService> runReadsFailUntilVerified(Duration runRetryAfter) async {
    final service = newService(
      trafficCheck: () async => true,
      runRetryAfter: runRetryAfter,
    );
    await service.connect(hel, attemptId: 'attempt-1');
    runFails = true;
    service.applyNativeStatus('connected');
    await pumpEventQueue();
    await until(() => !service.isVerifying);
    await pumpEventQueue();
    return service;
  }

  int runReads() => asked.where((m) => m == 'tunnelRun').length;

  test('a run no read found by the time the traffic is verified is read '
      'again a little later, on a server with one door', () async {
    await runReadsFailUntilVerified(const Duration(seconds: 1));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('vpn_connected_attempt'), isNotNull);
    expect(prefs.getString('vpn_connected_run'), isNull);

    // The tunnel's side answers again.
    runFails = false;
    await until(() => prefs.getString('vpn_connected_run') != null);
    expect(prefs.getString('vpn_connected_run'), first);
    // Known now: no more reads.
    final reads = runReads();
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(runReads(), reads);

    final beat = await keeperBeat(first);
    expect(beat.attemptId, 'attempt-1');
    expect(beat.duration, isNotNull);
    final reopened = await reopen();
    expect(reopened.currentConnection, isNotNull);
    expect(reopened.attemptId, 'attempt-1');
  });

  test('a run no read finds is read again a few times, then no '
      'more', () async {
    await runReadsFailUntilVerified(const Duration(milliseconds: 50));
    // The read at "connected", the one once the traffic is verified, and
    // the saves after them.
    const reads = 2 + VpnService.runRetries;
    await until(() => runReads() == reads);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(runReads(), reads);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('vpn_connected_attempt'), isNotNull);
    expect(prefs.getString('vpn_connected_run'), isNull);
  });

  test('a tunnel that goes down stops the reads of its run', () async {
    final service = newService(
      runRetryAfter: const Duration(milliseconds: 200),
    );
    await service.connect(hel, attemptId: 'attempt-1');
    runFails = true;
    service.applyNativeStatus('connected');
    service.debugVerifying = false;
    await pumpEventQueue();
    expect(runReads(), 1);
    service.applyNativeStatus('disconnected');
    await pumpEventQueue();
    runFails = false;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(runReads(), 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('vpn_connected_attempt'), isNull);
    expect(prefs.getString('vpn_connected_run'), isNull);
  });

  test('a run found is kept when a later read has none', () async {
    final service = newService();
    await service.connect(hel, standby: [fsn], attemptId: 'attempt-1');
    run = null;
    service.applyNativeStatus('connected');
    service.debugVerifying = false;
    await pumpEventQueue();
    run = first;
    service.applyNativeStatus('connected');
    await pumpEventQueue();
    // Known now: a door move saves the record again without a read.
    runFails = true;
    final reads = asked.where((m) => m == 'tunnelRun').length;
    service.followDoor({
      'door_index': 1,
      'door_status': jsonEncode({
        'state': 'ok',
        'switches': [
          {
            'from': 0,
            'to': 1,
            'reason': 'failover',
            'at': DateTime.utc(2026, 12, 24, 8).millisecondsSinceEpoch,
          },
        ],
        'doors': [],
      }),
    });
    await pumpEventQueue();
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('vpn_connected_attempt')!) as Map;
    expect(saved['door'], 'ws-tls');
    expect(prefs.getString('vpn_connected_run'), first);
    expect(asked.where((m) => m == 'tunnelRun').length, reads);
  });

  test('a tunnel that goes down while its run is read leaves no '
      'record', () async {
    final service = newService();
    await service.connect(hel, attemptId: 'attempt-1');
    holdRun = Completer<void>();
    service.applyNativeStatus('connected');
    service.debugVerifying = false;
    await pumpEventQueue();
    service.applyNativeStatus('disconnected');
    await pumpEventQueue();
    holdRun!.complete();
    await pumpEventQueue();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('vpn_connected_start_time'), isNull);
    expect(prefs.getString('vpn_connected_attempt'), isNull);
    expect(prefs.getString('vpn_connected_run'), isNull);
  });

  test('an app still open when the tile starts the next tunnel forgets the '
      'attempt of the one that went down', () async {
    final service = await connected();
    expect(service.attemptId, 'attempt-1');
    // Stopped from the notification while the app's process lives on.
    service.applyNativeStatus('disconnected');
    await pumpEventQueue();
    run = second;
    service.applyNativeStatus('connected');
    await pumpEventQueue();

    expect(service.currentConnection, isNull);
    expect(service.attemptId, isNull);
    reporter.events.clear();
    await service.sendHeartbeat();
    final beat = reporter.beats.single;
    expect(beat.attemptId, isNull);
    expect(beat.duration, isNull);
    expect(beat.diag, isNot(contains('verified_s')));
    expect(beat.diag?['moves'], 0);
  });

  test('other platforms do not ask for the tunnel and keep the session as '
      'before', () async {
    final service = newService(android: false);
    await service.connect(hel, attemptId: 'attempt-1');
    service.applyNativeStatus('connected');
    service.debugVerifying = false;
    await pumpEventQueue();
    disposeAll();
    run = second;
    final reopened = newService(android: false);
    reopened.applyNativeStatus('connected');
    await pumpEventQueue();

    expect(asked, isNot(contains('tunnelRun')));
    expect(reopened.currentConnection, isNotNull);
    expect(reopened.attemptId, 'attempt-1');
  });

  test('the keeper reads the key the app writes, and a deleted account takes '
      'it too', () {
    expect(Keeper.runKey, VpnService.runKey);
    expect(VpnService.runKey, 'vpn_connected_run');
    expect(AccountService.accountPrefKeys, contains(VpnService.runKey));
  });

  test('the rule: the saved session is the tunnel\'s unless the tunnel names '
      'another', () {
    expect(SavedTunnel.isFor(saved: first, current: first), isTrue);
    expect(SavedTunnel.isFor(saved: first, current: second), isFalse);
    expect(SavedTunnel.isFor(saved: null, current: second), isFalse);
    expect(SavedTunnel.isFor(saved: first, current: null), isTrue);
    expect(SavedTunnel.isFor(saved: null, current: null), isTrue);
  });
}
