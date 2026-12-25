import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/core/state/dial_server.dart';
import 'package:fortiva_vpn/core/state/server_state.dart';
import 'package:fortiva_vpn/core/state/stand_in_move.dart';
import 'package:fortiva_vpn/data/models/checklist_settings.dart';
import 'package:fortiva_vpn/data/models/psiphon_settings.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/connect_trace.dart';
import 'package:fortiva_vpn/services/door_sweep.dart';
import 'package:fortiva_vpn/services/ipv6_reach.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/path_memory.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/utils/standby_doors.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A tap with no servers of its own waits for them, then dials a shared
/// link. When the servers arrive while that tunnel is up, the tunnel moves
/// to one of them once one passes its check, and goes back to the link
/// when that dial fails (ConnectFlow.moveOffStandIn, StandInMove). Every
/// address and link here is made up.

Server _own(String host, int row) => Server.fromDedicatedPath(
  uri:
      'vless://u@$host:8443?type=tcp&security=reality'
      '&sni=www.samsung.com&pbk=key#Row$row',
  door: 'tcp-reality',
  doorLabel: 'tcp-reality',
  serverId: row,
);

final _ownA = _own('203.0.113.10', 10);
final _ownB = _own('203.0.113.20', 20);

/// Links off the public list, in the order the backend sent them.
final _links = [
  for (var i = 0; i < 2; i++)
    Server.fromConnectionUri(
      'vless://u@h$i.example:443?type=tcp&security=reality'
      '&sni=www.samsung.com&pbk=key#Link$i',
      index: i,
    ),
];

final _link = _links[0];

/// A link off our own official list.
final _official = Server.fromApiJson({
  'id': 5,
  'uri':
      'vless://u@h9.example:443?type=tcp&security=reality'
      '&sni=www.samsung.com&pbk=key#Official',
  'remark': 'Official',
});

final _backupKey = Server.psiphon.pathKey;

const _open = DoorOutcome(ms: 120, tcpMs: 40, phase: 'ok');
const _closed = DoorOutcome(
  ms: -1,
  error: 'tcp timeout; no answer in 3000 ms',
  phase: 'tcp',
);

/// One dial the flow made.
typedef _Dial = ({
  String key,
  List<String> standby,
  bool move,
  LinkSource? source,
});

/// A tunnel that comes up through the doors and links in [works] and
/// fails through everything else. A key in [failNext] fails its next dial
/// once. With [gate] set, a dial waits for it.
class _Vpn extends VpnService {
  _Vpn(this.works)
    : super(
        events: VpnEventReporter(send: (_, _, _) async {}, queues: const []),
      );

  final Set<String> works;
  final failNext = <String>{};
  final dials = <_Dial>[];
  Completer<void>? gate;

  /// Whether the core goes to the last standby door as the tunnel comes
  /// up, as it does when the dialled door fails then.
  bool coreFallsBack = false;

  VpnStatus _fake = VpnStatus.disconnected;
  Server? _on;

  List<String> get dialled => [for (final d in dials) d.key];

  @override
  VpnStatus get status => _fake;

  @override
  bool get isConnected => _fake == VpnStatus.connected;

  @override
  bool get isConnecting => _fake == VpnStatus.connecting;

  @override
  bool get isVerifying => false;

  @override
  Server? get activeDoor => isConnected ? _on : null;

  @override
  Future<void> connect(
    Server server, {
    String? attemptId,
    List<Server> standby = const [],
    LinkSource? source,
  }) async {
    dials.add((
      key: server.pathKey,
      standby: [for (final d in standby) d.pathKey],
      move: moveDial,
      source: source,
    ));
    moveDial = false;
    _fake = VpnStatus.connecting;
    _on = null;
    notifyListeners();
    await gate?.future;
    await Future.delayed(const Duration(milliseconds: 2));
    // Stopped while it came up.
    if (_fake != VpnStatus.connecting) return;
    final ok =
        works.contains(server.pathKey) && !failNext.remove(server.pathKey);
    if (ok) {
      _on = coreFallsBack && standby.isNotEmpty ? standby.last : server;
    }
    _fake = ok ? VpnStatus.connected : VpnStatus.error;
    notifyListeners();
  }

  /// The core moves the tunnel to [door] by itself.
  void coreMovesTo(Server door) {
    _on = door;
    notifyListeners();
  }

  @override
  Future<void> disconnect() async {
    _fake = VpnStatus.disconnected;
    _on = null;
    notifyListeners();
  }

  /// Why the tunnel was taken down, each time.
  final stops = <TunnelStop>[];

  @override
  Future<void> stopFor(TunnelStop reason) {
    stops.add(reason);
    return disconnect();
  }

  @override
  void clearError() {
    if (_fake == VpnStatus.error) _fake = VpnStatus.disconnected;
    notifyListeners();
  }
}

/// This device's own servers, which arrive when a test says so.
class _Dedicated extends DedicatedState {
  bool blocked = false;
  List<Server> doors = const [];
  Server? picked;

  /// Whether the backend's next answer says the allowance is spent.
  bool spentOnRefresh = false;

  /// How many times the servers and the allowance were asked for.
  int refreshes = 0;

  /// The servers arrive: the answer brings [arrived].
  void arrive(List<Server> arrived) {
    doors = arrived;
    notifyListeners();
  }

  @override
  bool get isBlocked => blocked;

  @override
  QuotaStatus? get quota => null;

  @override
  List<Server> get paths => doors;

  @override
  List<Server> get servers => doors;

  @override
  bool get hasServers => doors.isNotEmpty;

  @override
  Server? get selectedServer => picked ?? doors.firstOrNull;

  @override
  bool get selectedByUser => false;

  @override
  void select(Server server, {bool byUser = true}) {
    picked = server;
    notifyListeners();
  }

  @override
  Future<void> refresh({bool? viaTunnel}) async {
    refreshes++;
    if (spentOnRefresh) blocked = true;
    notifyListeners();
  }

  @override
  int? pingFor(String serverId) => null;

  @override
  Future<void> pingServer(Server server) async {}
}

/// The shared servers and the public list, as a test sets them.
class _Servers extends ServerState {
  List<Server> community = const [];
  Server? selected;
  bool chosen = false;
  bool byFallback = false;

  @override
  List<Server> get communityServers => community;

  @override
  List<Server> get officialServers => const [];

  @override
  Server? get selectedServer => selected;

  @override
  bool get isChosen => chosen && selected != null;

  @override
  bool get chosenByFallback => isChosen && byFallback;

  @override
  void selectServer(Server server, {bool byFallback = false}) {
    selected = server;
    chosen = true;
    this.byFallback = byFallback;
    notifyListeners();
  }

  @override
  void clearChoice() {
    chosen = false;
    byFallback = false;
    notifyListeners();
  }

  @override
  Future<void> loadServers({bool forceRefresh = false}) async {
    notifyListeners();
  }

  @override
  Future<List<Server>> communityForFallback({
    Duration? wait,
    bool refresh = false,
  }) async => community;

  @override
  int? getPingResult(String serverId) => null;

  @override
  Future<void> pingServer(Server server) async {}
}

/// Keeps every trace a run started, and sends none.
class _Traces extends ConnectTraces {
  _Traces() : super(enabled: () => true);

  final started = <ConnectTrace>[];

  List<TraceTrigger?> get triggers => [for (final t in started) t.trigger];

  List<TraceOutcome?> get outcomes => [for (final t in started) t.outcome];

  @override
  ConnectTrace? start(String attemptId) {
    final trace = ConnectTrace(attemptId: attemptId, startedAt: DateTime.now());
    started.add(trace);
    return trace;
  }

  @override
  Future<void> send(ConnectTrace trace) async {}
}

/// Waits until [ok] holds, failing the test after [within].
Future<void> _until(
  bool Function() ok, {
  Duration within = const Duration(seconds: 5),
}) async {
  final end = DateTime.now().add(within);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('still waiting after $within');
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

/// Lets every listener and scheduled step run.
Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 50));

/// One wait long enough that its timer never runs in a test.
const _longWait = RetrySettings(after: [Duration(seconds: 30)]);

class _Recorded {
  _Recorded(this.type, this.attemptId, {this.strategy, this.diag});
  final VpnEventType type;
  final String? attemptId;
  final Map<String, dynamic>? strategy;
  final Map<String, dynamic>? diag;
}

class _CapturingReporter extends VpnEventReporter {
  _CapturingReporter() : super(send: (_, _, _) async {}, queues: const []);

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
    events.add(_Recorded(type, attemptId, strategy: strategy, diag: diag));
  }
}

class _FakeDiagnostics extends ConnectDiagnostics {
  int collectCalls = 0;

  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async {
    collectCalls++;
    return const {'control': 'ok'};
  }

  @override
  Future<Map<String, dynamic>> platformReport() async => const {};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Set<String> openHere;
  late List<String> checked;
  late _Traces traces;
  late _Dedicated dedicated;
  late _Servers servers;
  late int moves;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StandbyDoors.enabled = true;
    StandbyDoors.androidOverride = true;
    openHere = {};
    checked = [];
    traces = _Traces();
    dedicated = _Dedicated();
    servers = _Servers()..community = _links;
    moves = 0;
  });

  tearDown(() {
    StandbyDoors.enabled = false;
    StandbyDoors.androidOverride = null;
    StandInMove.enabled = true;
  });

  Future<DoorOutcome> read(Server p) async {
    checked.add(p.pathKey);
    return openHere.contains(p.pathKey) ? _open : _closed;
  }

  ConnectFlow flow(
    VpnService vpn, {
    bool checksAroundTunnel = true,
    PsiphonSettings? backup,
    PsiphonDevice? device,
  }) {
    final reporter = VpnEventReporter(
      send: (_, _, _) async {},
      sendProbes: (_, _, _) async {},
      deviceId: () async => '00000000-0000-4000-8000-000000000001',
      appVersion: () async => '2.9.0',
      platform: 'android',
      networkType: () async => 'mobile',
      queues: const [],
    );
    final f = ConnectFlow(
      vpn: vpn,
      memory: PathMemory(),
      finder: PathFinder(
        read: read,
        internet: () async => true,
        home: () async => true,
        budget: const Duration(milliseconds: 300),
      ),
      sweep: DoorSweep(
        read: read,
        reporter: reporter,
        appBypassesTunnel: checksAroundTunnel,
      ),
      reporter: reporter,
      ipv6: Ipv6Reach(route: () async => null),
      networkKey: () async => 'mobile',
      carrier: () async => null,
      checklist: () => const ChecklistSettings(retry: _longWait),
      traces: traces,
      random: () => 0.5,
      networkSettle: const Duration(milliseconds: 10),
      attemptTimeout: const Duration(seconds: 2),
      answeredSince: (_) => false,
      psiphon: () => backup,
      psiphonDevice: () => device,
      android: () => true,
      tv: () => false,
      moveChecksFor: const Duration(seconds: 2),
    );
    addTearDown(f.cancel);
    return f;
  }

  /// Watches for the servers, as main.dart does, and counts the moves.
  StandInMove watch(_Vpn vpn, ConnectFlow f) {
    final mover = StandInMove(
      vpn: vpn,
      flow: f,
      dedicated: dedicated,
      move: () async {
        await moveToOwnServers(
          vpn: vpn,
          flow: f,
          dedicated: dedicated,
          servers: servers,
        );
        moves++;
      },
    );
    addTearDown(mover.dispose);
    return mover;
  }

  /// A tap with no servers of its own that ends on [link].
  Future<void> tapOnto(_Vpn vpn, ConnectFlow f, Server link) async {
    await dialServer(
      link,
      vpn: vpn,
      flow: f,
      dedicated: dedicated,
      servers: servers,
    );
    expect(f.stage, ConnectStage.done);
    expect(f.chosen?.pathKey, link.pathKey);
  }

  // An official link and a community link stand in the same way. Only
  // the core's move back from an official one tells them apart in the
  // flow (_followCore).
  for (final (kind, link) in [
    ('a community link', _link),
    ('an official link', _official),
  ]) {
    group('a tunnel on $kind that stood in for the servers', () {
      test('moves to a door of ours once the servers arrive and one passes '
          'its check', () async {
        openHere = {link.pathKey, _ownB.pathKey};
        final vpn = _Vpn({link.pathKey, _ownB.pathKey});
        final f = flow(vpn);
        watch(vpn, f);
        // On the card from the public list, not picked.
        servers.selected = link;

        await tapOnto(vpn, f, link);
        expect(f.standIn?.pathKey, link.pathKey);
        // The card names the link that carries the tunnel.
        expect(servers.chosenByFallback, isTrue);

        dedicated.arrive([_ownA, _ownB]);
        await _until(() => moves == 1);

        // Both doors checked beside the tunnel, and the open one dialled.
        expect(checked, containsAll([_ownA.pathKey, _ownB.pathKey]));
        expect(vpn.dialled, [link.pathKey, _ownB.pathKey]);
        final dial = vpn.dials.last;
        expect(dial.move, isTrue);
        // The link stands by in the last slot.
        expect(dial.standby.last, link.pathKey);
        // A run of its own, with its own trace.
        expect(traces.triggers, [TraceTrigger.tap, TraceTrigger.move]);
        expect(traces.outcomes.last, TraceOutcome.connected);
        expect(traces.started[0].attemptId, isNot(traces.started[1].attemptId));
        expect(f.stage, ConnectStage.done);
        expect(f.chosen?.pathKey, _ownB.pathKey);
        // The card names our server, and the link is no longer the pick.
        expect(servers.isChosen, isFalse);
        expect(dedicated.picked?.pathKey, _ownB.pathKey);
        expect(f.standIn, isNull);
      });

      test('moves from a link the fallback chose before too', () async {
        openHere = {link.pathKey, _ownA.pathKey};
        final vpn = _Vpn({link.pathKey, _ownA.pathKey});
        final f = flow(vpn);
        watch(vpn, f);
        servers.selectServer(link, byFallback: true);

        await tapOnto(vpn, f, link);
        expect(f.standIn?.pathKey, link.pathKey);

        dedicated.arrive([_ownA]);
        await _until(() => moves == 1);

        expect(vpn.dialled, [link.pathKey, _ownA.pathKey]);
        expect(traces.triggers, [TraceTrigger.tap, TraceTrigger.move]);
        expect(f.chosen?.pathKey, _ownA.pathKey);
        expect(servers.isChosen, isFalse);
      });

      test('moves when the servers were here before the tunnel was', () async {
        // They arrived while the link was dialled: no later change of the
        // servers, so the flow's own word starts the move.
        openHere = {link.pathKey, _ownA.pathKey};
        final vpn = _Vpn({link.pathKey, _ownA.pathKey});
        final f = flow(vpn);
        servers.selected = link;
        vpn.gate = Completer<void>();
        final tap = tapOnto(vpn, f, link);
        await _until(() => vpn.dials.isNotEmpty);
        dedicated.doors = [_ownA];
        watch(vpn, f);
        vpn.gate!.complete();
        vpn.gate = null;
        await tap;

        await _until(() => moves == 1);

        expect(vpn.dialled, [link.pathKey, _ownA.pathKey]);
        expect(f.chosen?.pathKey, _ownA.pathKey);
      });

      test('goes back to the link at once when the dial of our door '
          'fails', () async {
        // The door passes its check, and its tunnel does not come up.
        openHere = {link.pathKey, _ownB.pathKey};
        final vpn = _Vpn({link.pathKey});
        final f = flow(vpn);
        watch(vpn, f);
        servers.selected = link;
        await tapOnto(vpn, f, link);

        dedicated.arrive([_ownA, _ownB]);
        await _until(() => moves == 1);

        expect(vpn.dialled, [link.pathKey, _ownB.pathKey, link.pathKey]);
        expect([for (final d in vpn.dials) d.move], [false, true, true]);
        // The link alone, as the community link it is.
        expect(vpn.dials.last.standby, isEmpty);
        expect(
          vpn.dials.last.source,
          link.isCommunity ? LinkSource.communityFallback : null,
        );
        expect(traces.triggers, [
          TraceTrigger.tap,
          TraceTrigger.move,
          TraceTrigger.move,
        ]);
        expect(traces.outcomes, [
          TraceOutcome.connected,
          TraceOutcome.failed,
          TraceOutcome.connected,
        ]);
        expect(f.stage, ConnectStage.done);
        expect(f.chosen?.pathKey, link.pathKey);
        expect(vpn.isConnected, isTrue);
        // The card still names the link.
        expect(servers.chosenByFallback, isTrue);
        expect(servers.selected?.pathKey, link.pathKey);
      });

      test('runs the search after a dead tunnel when the link fails '
          'too', () async {
        openHere = {link.pathKey, _ownB.pathKey};
        final vpn = _Vpn({link.pathKey, _ownB.pathKey});
        final f = flow(vpn);
        watch(vpn, f);
        servers.selected = link;
        await tapOnto(vpn, f, link);
        // The move's two dials fail, once each.
        vpn.failNext.addAll({_ownB.pathKey, link.pathKey});

        dedicated.arrive([_ownA, _ownB]);
        await _until(() => moves == 1, within: const Duration(seconds: 10));

        expect(traces.triggers, [
          TraceTrigger.tap,
          TraceTrigger.move,
          TraceTrigger.move,
          TraceTrigger.stall,
        ]);
        expect(traces.outcomes.take(3), [
          TraceOutcome.connected,
          TraceOutcome.failed,
          TraceOutcome.failed,
        ]);
        // The search's dials are a tap's again.
        expect(vpn.dials.last.move, isFalse);
        expect(vpn.dials.last.key, _ownB.pathKey);
        expect(f.stage, ConnectStage.done);
        expect(f.chosen?.pathKey, _ownB.pathKey);
      });

      test('ends on the link when the core goes back to it as the tunnel '
          'comes up', () async {
        openHere = {link.pathKey, _ownA.pathKey};
        final vpn = _Vpn({link.pathKey, _ownA.pathKey});
        final f = flow(vpn);
        watch(vpn, f);
        servers.selected = link;
        await tapOnto(vpn, f, link);
        vpn.coreFallsBack = true;

        dedicated.arrive([_ownA]);
        await _until(() => moves == 1);

        expect(vpn.dialled, [link.pathKey, _ownA.pathKey]);
        expect(traces.triggers, [TraceTrigger.tap, TraceTrigger.move]);
        expect(f.stage, ConnectStage.done);
        expect(f.chosen?.pathKey, link.pathKey);
        expect(servers.chosenByFallback, isTrue);
      });

      test('after a move, the card follows the core onto the link and back '
          'to our door', () async {
        openHere = {link.pathKey, _ownA.pathKey};
        final vpn = _Vpn({link.pathKey, _ownA.pathKey});
        final f = flow(vpn);
        watch(vpn, f);
        servers.selected = link;
        await tapOnto(vpn, f, link);
        dedicated.arrive([_ownA]);
        await _until(() => moves == 1);
        expect(servers.isChosen, isFalse);

        vpn.coreMovesTo(link);
        expect(servers.chosenByFallback, isTrue);
        expect(servers.selected?.pathKey, link.pathKey);

        vpn.coreMovesTo(_ownA);
        expect(servers.isChosen, isFalse);
        expect(f.chosen?.pathKey, _ownA.pathKey);
      });
    });
  }

  group('after a move, when the core goes back to the link', () {
    /// A tunnel moved from [_link] to [_ownA], with the link behind it.
    Future<_Vpn> moved() async {
      openHere = {_link.pathKey, _ownA.pathKey};
      final vpn = _Vpn({_link.pathKey, _ownA.pathKey});
      final f = flow(vpn);
      watch(vpn, f);
      servers.selected = _link;
      await tapOnto(vpn, f, _link);
      dedicated.arrive([_ownA]);
      await _until(() => moves == 1);
      expect(vpn.activeDoor?.pathKey, _ownA.pathKey);
      expect(vpn.dials.last.standby.last, _link.pathKey);
      return vpn;
    }

    test('the tunnel comes down at once when the allowance is known to be '
        'spent', () async {
      final vpn = await moved();
      final dials = vpn.dials.length;
      final asked = dedicated.refreshes;
      // The answer that says the allowance is spent came first.
      dedicated.blocked = true;

      vpn.coreMovesTo(_link);
      await _settle();

      expect(vpn.isConnected, isFalse);
      expect(vpn.stops, [TunnelStop.allowance]);
      expect(vpn.dials, hasLength(dials));
      expect(dedicated.refreshes, asked);
      // The card does not name the link.
      expect(servers.isChosen, isFalse);
    });

    test('the tunnel comes down once the backend says the allowance is '
        'spent', () async {
      final vpn = await moved();
      final dials = vpn.dials.length;
      final asked = dedicated.refreshes;
      // Our doors stopped carrying because the allowance ran out, and the
      // app has not heard yet.
      dedicated.spentOnRefresh = true;

      vpn.coreMovesTo(_link);
      await _until(() => !vpn.isConnected);

      expect(dedicated.refreshes, asked + 1);
      expect(vpn.stops, [TunnelStop.allowance]);
      expect(vpn.dials, hasLength(dials));
    });

    test('the tunnel stays on the link while the allowance is not '
        'spent', () async {
      final vpn = await moved();
      final asked = dedicated.refreshes;

      vpn.coreMovesTo(_link);
      await _until(() => dedicated.refreshes == asked + 1);
      await _settle();

      expect(vpn.isConnected, isTrue);
      expect(vpn.activeDoor?.pathKey, _link.pathKey);
      expect(vpn.stops, isEmpty);
      expect(servers.chosenByFallback, isTrue);
    });
  });

  group('no move', () {
    test('when no door of ours passes its check, and only one try per '
        'tunnel', () async {
      openHere = {_link.pathKey};
      final vpn = _Vpn({_link.pathKey, _ownA.pathKey, _ownB.pathKey});
      final f = flow(vpn);
      watch(vpn, f);
      servers.selected = _link;
      await tapOnto(vpn, f, _link);

      dedicated.arrive([_ownA, _ownB]);
      await _until(() => moves == 1);

      expect(checked, containsAll([_ownA.pathKey, _ownB.pathKey]));
      expect(vpn.dialled, [_link.pathKey]);
      expect(traces.triggers, [TraceTrigger.tap]);
      expect(f.stage, ConnectStage.done);
      expect(f.standIn, isNull);

      // The doors open later, and the servers change again: the tunnel
      // had its move.
      openHere = {_link.pathKey, _ownA.pathKey};
      final before = checked.length;
      dedicated.arrive([_ownA, _ownB]);
      await _settle();
      expect(moves, 1);
      expect(checked.length, before);
      expect(vpn.dialled, [_link.pathKey]);
    });

    test('after a move that went back to the link', () async {
      openHere = {_link.pathKey, _ownA.pathKey};
      final vpn = _Vpn({_link.pathKey});
      final f = flow(vpn);
      watch(vpn, f);
      servers.selected = _link;
      await tapOnto(vpn, f, _link);
      dedicated.arrive([_ownA]);
      await _until(() => moves == 1);
      expect(vpn.dialled, hasLength(3));

      vpn.works.add(_ownA.pathKey);
      dedicated.arrive([_ownA, _ownB]);
      await _settle();

      expect(moves, 1);
      expect(vpn.dialled, hasLength(3));
      expect(f.chosen?.pathKey, _link.pathKey);
    });

    test('from a link the user picked', () async {
      openHere = {_link.pathKey, _ownA.pathKey};
      final vpn = _Vpn({_link.pathKey, _ownA.pathKey});
      final f = flow(vpn);
      watch(vpn, f);
      servers.selectServer(_link);

      await tapOnto(vpn, f, _link);
      expect(f.standIn, isNull);

      dedicated.arrive([_ownA]);
      await _settle();

      expect(moves, 0);
      expect(vpn.dialled, [_link.pathKey]);
      expect(traces.triggers, [TraceTrigger.tap]);
    });

    test('from the backup network', () async {
      final vpn = _Vpn({_backupKey});
      final f = flow(
        vpn,
        backup: const PsiphonSettings(
          network: {'PropagationChannelId': '0123456789ABCDEF'},
          enabled: true,
          establishTimeout: Duration(seconds: 1),
        ),
        device: const PsiphonDevice(allowed: true),
      );
      watch(vpn, f);
      servers.community = const [];

      await connectFromButton(
        null,
        vpn: vpn,
        flow: f,
        dedicated: dedicated,
        servers: servers,
      );
      expect(f.chosen, Server.psiphon);
      expect(f.standIn, isNull);

      openHere = {_ownA.pathKey};
      dedicated.arrive([_ownA]);
      await _settle();

      expect(moves, 0);
      expect(vpn.dialled, [_backupKey]);
    });

    test('while the allowance is spent', () async {
      openHere = {_link.pathKey, _ownA.pathKey};
      final vpn = _Vpn({_link.pathKey, _ownA.pathKey});
      final f = flow(vpn);
      watch(vpn, f);
      servers.selected = _link;
      await tapOnto(vpn, f, _link);

      dedicated.blocked = true;
      dedicated.arrive([_ownA]);
      await _settle();

      expect(moves, 0);
      expect(checked, isNot(contains(_ownA.pathKey)));
      expect(vpn.dialled, [_link.pathKey]);
    });

    test('while the backend has the move off, until it turns it on '
        'again', () async {
      openHere = {_link.pathKey, _ownA.pathKey};
      final vpn = _Vpn({_link.pathKey, _ownA.pathKey});
      final f = flow(vpn);
      watch(vpn, f);
      servers.selected = _link;
      await tapOnto(vpn, f, _link);
      StandInMove.enabled = false;

      dedicated.arrive([_ownA]);
      await _settle();

      expect(moves, 0);
      expect(checked, isNot(contains(_ownA.pathKey)));
      expect(vpn.dialled, [_link.pathKey]);
      expect(f.standIn?.pathKey, _link.pathKey);

      // On again: the next change of the servers starts the move.
      StandInMove.enabled = true;
      dedicated.arrive([_ownA]);
      await _until(() => moves == 1);
      expect(vpn.dialled, [_link.pathKey, _ownA.pathKey]);
    });

    test('where a check would go through our own tunnel', () async {
      openHere = {_link.pathKey, _ownA.pathKey};
      final vpn = _Vpn({_link.pathKey, _ownA.pathKey});
      final f = flow(vpn, checksAroundTunnel: false);
      watch(vpn, f);
      servers.selected = _link;
      await tapOnto(vpn, f, _link);
      expect(f.standIn, isNull);

      dedicated.arrive([_ownA]);
      await _settle();

      expect(moves, 0);
      expect(vpn.dialled, [_link.pathKey]);
    });
  });

  test('a stop during the move ends it, and the link is not dialled '
      'again', () async {
    openHere = {_link.pathKey, _ownA.pathKey};
    final vpn = _Vpn({_link.pathKey});
    final f = flow(vpn);
    watch(vpn, f);
    servers.selected = _link;
    await tapOnto(vpn, f, _link);
    vpn.gate = Completer<void>();

    dedicated.arrive([_ownA]);
    await _until(() => vpn.dials.length == 2);
    expect(f.stage, ConnectStage.connecting);
    await stopConnecting(vpn: vpn, flow: f);
    vpn.gate!.complete();
    await _until(() => moves == 1);
    await _settle();

    expect(vpn.dialled, [_link.pathKey, _ownA.pathKey]);
    expect(traces.triggers, [TraceTrigger.tap, TraceTrigger.move]);
    expect(traces.outcomes.last, isNot(TraceOutcome.failed));
    expect(vpn.isConnected, isFalse);
  });

  group('a failed dial of the move', () {
    const channel = MethodChannel('fortiva/tunnel');
    late _CapturingReporter reporter;
    late _FakeDiagnostics diagnostics;
    late VpnService service;
    late List<VpnEventType> told;

    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => null);
      reporter = _CapturingReporter();
      diagnostics = _FakeDiagnostics();
      service = VpnService(events: reporter, diagnostics: diagnostics);
      told = [];
      service.onOutcome = told.add;
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    bool failure(_Recorded e) =>
        e.type == VpnEventType.connectFailed ||
        e.type == VpnEventType.verifyFailed;

    test('files no failure, runs no diagnosis and tells no one', () async {
      service.moveDial = true;
      await service.connect(_ownA, attemptId: 'a' * 32);
      await service.reportConnectFailure(
        '203.0.113.10',
        _ownA.connectionUri,
        'TIMEOUT',
      );
      await service.reportVerifyFailure(
        '203.0.113.10',
        _ownA.connectionUri,
        'Server not working, try another',
      );

      expect(reporter.events.where(failure), isEmpty);
      expect(diagnostics.collectCalls, 0);
      expect(told, isEmpty);
    });

    test('the next dial is a tap\'s again', () async {
      service.moveDial = true;
      await service.connect(_ownA, attemptId: 'a' * 32);
      await service.connect(_ownB, attemptId: 'b' * 32);
      await service.reportConnectFailure(
        '203.0.113.20',
        _ownB.connectionUri,
        'TIMEOUT',
      );

      final failed = reporter.events.where(failure).single;
      expect(failed.type, VpnEventType.connectFailed);
      expect(failed.attemptId, 'b' * 32);
      expect(told, [VpnEventType.connectFailed]);
    });
  });
  group('the rows while the core is on the link held behind our door', () {
    const channel = MethodChannel('fortiva/tunnel');
    final t0 = DateTime.utc(2026, 12, 23, 10).millisecondsSinceEpoch;
    late List<Map<String, Object?>> replies;
    late _CapturingReporter reporter;
    late VpnService service;
    final timers = <Timer>[];

    /// What the core says: on door [index], after [moves].
    Map<String, Object?> stats(int index, List<Map<String, Object?>> moves) => {
      'bytes_up': 1,
      'bytes_down': 1,
      'door_index': index,
      'door_status': jsonEncode({
        'state': 'ok',
        'switch_count': moves.length,
        'switches': moves,
        'doors': [],
      }),
    };

    Map<String, Object?> move(int? from, int to, int ms, String reason) => {
      'from': from,
      'to': to,
      'reason': reason,
      'at': t0 + ms,
    };

    setUp(() {
      VpnService.doorSettleGap = const Duration(milliseconds: 10);
      replies = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'tunnelStats':
                if (replies.isEmpty) return null;
                return replies.length > 1 ? replies.removeAt(0) : replies.first;
              case 'getStatus':
                return 'connected';
              default:
                return null;
            }
          });
      reporter = _CapturingReporter();
      // The service's own timers, cancelled after each test.
      service = runZoned(
        () => VpnService(events: reporter, diagnostics: _FakeDiagnostics()),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            final t = parent.createTimer(zone, duration, callback);
            timers.add(t);
            return t;
          },
        ),
      );
    });

    tearDown(() {
      service.dispose();
      for (final t in timers) {
        t.cancel();
      }
      timers.clear();
      VpnService.doorSettleGap = const Duration(seconds: 1);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    /// Dials [_ownA] as the move does, with [_link] in the last slot.
    Future<void> dialMove() async {
      final standby = StandbyDoors.withStandIn(_ownA, [_ownB], _link);
      expect(standby.last.pathKey, _link.pathKey);
      await service.connect(_ownA, standby: standby, attemptId: 'a' * 32);
      service.applyNativeStatus('connected');
      service.debugVerifying = false;
      await pumpEventQueue();
    }

    test('name the link the fallback\'s, and the way back is no move back '
        'from a community link', () async {
      await dialMove();
      service.followDoor(stats(0, [move(null, 0, 0, 'startup')]));
      await service.reportConnected('203.0.113.10', null);
      service.followDoor(
        stats(2, [move(null, 0, 0, 'startup'), move(0, 2, 60000, 'failover')]),
      );
      await pumpEventQueue();
      service.followDoor(
        stats(0, [
          move(null, 0, 0, 'startup'),
          move(0, 2, 60000, 'failover'),
          move(2, 0, 120000, 'recovered'),
        ]),
      );
      await pumpEventQueue();

      final switched = reporter.events
          .where((e) => e.type == VpnEventType.doorSwitched)
          .toList();
      expect(switched, hasLength(2));
      expect(switched[0].strategy?['src'], LinkSource.communityFallback.wire);
      expect(switched[0].diag, isNot(contains('move_back')));
      expect(switched[1].strategy?['src'], LinkSource.own.wire);
      expect(switched[1].diag, isNot(contains('move_back')));
      expect(switched[1].diag?['stand_in_back'], isTrue);
      expect(switched[1].diag?['from_src'], LinkSource.communityFallback.wire);
    });

    test('name the link the fallback\'s when the core goes to it as the '
        'tunnel comes up', () async {
      await dialMove();
      service.followDoor(
        stats(2, [move(null, 0, 0, 'startup'), move(0, 2, 3000, 'failover')]),
      );
      await service.reportConnected('203.0.113.10', null);

      final connected = reporter.events.singleWhere(
        (e) => e.type == VpnEventType.connected,
      );
      expect(connected.strategy?['src'], LinkSource.communityFallback.wire);
      expect(connected.diag ?? const {}, isNot(contains('move_back')));
    });
  });
}
