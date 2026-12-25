import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/core/state/dial_server.dart';
import 'package:fortiva_vpn/core/state/shared_link_allowance.dart';
import 'package:fortiva_vpn/data/models/connection_data.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/utils/standby_doors.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A tunnel on our door holds a shared link with it: the link it stood on
/// before it moved to our doors, or a community link our doors are held
/// behind. When the allowance runs out, our doors stop carrying and the
/// core goes to the link, which nothing meters. The tunnel runs in a
/// process of its own, so an app opened again over it has no run that
/// follows the core, and SharedLinkAllowance takes the tunnel down there.
/// Every address and link here is made up.

final _ownA = Server.fromDedicatedPath(
  uri:
      'vless://u@203.0.113.10:8443?type=tcp&security=reality'
      '&sni=www.samsung.com&pbk=key#Row10',
  door: 'tcp-reality',
  doorLabel: 'tcp-reality',
  serverId: 10,
);

final _ownB = Server.fromDedicatedPath(
  uri:
      'vless://u@203.0.113.20:8443?type=tcp&security=reality'
      '&sni=www.samsung.com&pbk=key#Row20',
  door: 'tcp-reality',
  doorLabel: 'tcp-reality',
  serverId: 20,
);

/// A link off the public list.
final _community = Server.fromConnectionUri(
  'vless://u@h0.example:443?type=tcp&security=reality'
  '&sni=www.samsung.com&pbk=key#Link0',
  index: 0,
);

/// A link off our own official list.
final _official = Server.fromApiJson({
  'id': 5,
  'uri':
      'vless://u@h9.example:443?type=tcp&security=reality'
      '&sni=www.samsung.com&pbk=key#Official',
  'remark': 'Official',
});

class _Dedicated extends DedicatedState {
  bool blocked = false;

  /// Whether the backend's next answer says the allowance is spent.
  bool spentOnRefresh = false;

  int refreshes = 0;

  @override
  bool get isBlocked => blocked;

  @override
  Future<void> refresh({bool? viaTunnel}) async {
    refreshes++;
    if (spentOnRefresh) blocked = true;
    notifyListeners();
  }

  /// The allowance turns spent on a read the app made by itself, such as
  /// the refresh every 45 minutes.
  void spend() {
    blocked = true;
    notifyListeners();
  }
}

class _Reporter extends VpnEventReporter {
  _Reporter() : super(send: (_, _, _) async {}, queues: const []);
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

class _Diag extends ConnectDiagnostics {
  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async => const {};
  @override
  Future<Map<String, dynamic>> platformReport() async => const {};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fortiva/tunnel');
  final t0 = DateTime.utc(2026, 12, 24, 8).millisecondsSinceEpoch;
  late List<Map<String, Object?>> replies;
  late List<String> stops;
  late _Dedicated dedicated;
  final timers = <Timer>[];
  final made = <VpnService>[];
  final helpers = <SharedLinkAllowance>[];

  VpnService newService() {
    final s = runZoned(
      () => VpnService(events: _Reporter(), diagnostics: _Diag()),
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

  /// What main.dart builds over [vpn]: [ask] is refreshAllowance.
  SharedLinkAllowance watch(VpnService vpn) {
    final h = SharedLinkAllowance(
      vpn: vpn,
      dedicated: dedicated,
      ask: () => refreshAllowance(vpn: vpn, dedicated: dedicated),
    );
    helpers.add(h);
    return h;
  }

  /// What the core says: on door [index], after one move to it.
  Map<String, Object?> on(int index, {int? from, int ms = 60000}) => {
    'bytes_up': 1,
    'bytes_down': 1,
    'door_index': index,
    'door_status': jsonEncode({
      'state': 'ok',
      'switches': [
        if (from != null)
          {'from': from, 'to': index, 'reason': 'failover', 'at': t0 + ms},
      ],
      'doors': [],
    }),
  };

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StandbyDoors.enabled = true;
    replies = [];
    stops = [];
    dedicated = _Dedicated();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'tunnelStats':
              if (replies.isEmpty) return null;
              return replies.length > 1 ? replies.removeAt(0) : replies.first;
            case 'getStatus':
              return 'disconnected';
            case 'disconnect':
              final args = call.arguments;
              stops.add(args is Map ? '${args['reason']}' : '?');
              return null;
            default:
              return null;
          }
        });
  });

  tearDown(() {
    for (final h in helpers) {
      h.dispose();
    }
    helpers.clear();
    for (final s in made) {
      s.dispose();
    }
    made.clear();
    for (final t in timers) {
      t.cancel();
    }
    timers.clear();
    StandbyDoors.enabled = false;
    ConnectionData.current = ConnectionData.off;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  /// The kept attempt, as an app opened again reads it.
  Future<Map<String, dynamic>> kept() async {
    final prefs = await SharedPreferences.getInstance();
    return jsonDecode(prefs.getString(VpnService.attemptKey)!)
        as Map<String, dynamic>;
  }

  /// The app's process ends with the tunnel on our door, and a new one
  /// opens over it. The core reports [index].
  Future<VpnService> reopen(int index) async {
    replies.add(on(index));
    final vpn = newService();
    watch(vpn);
    vpn.applyNativeStatus('connected');
    await pumpEventQueue();
    expect(vpn.knowsDoors, isFalse);
    return vpn;
  }

  for (final (kind, link) in [
    ('a community link', _community),
    ('an official link', _official),
  ]) {
    group('a tunnel moved to our doors off $kind', () {
      /// The move: our doors with [link] in the last slot, as
      /// ConnectFlow.moveOffStandIn dials them. The core is on our door.
      Future<VpnService> moved() async {
        final vpn = newService();
        watch(vpn);
        final standby = StandbyDoors.withStandIn(
          _ownA,
          [_ownB],
          link,
          android: true,
        );
        expect(standby.last.pathKey, link.pathKey);
        await vpn.connect(_ownA, standby: standby, attemptId: 'a' * 32);
        vpn.applyNativeStatus('connected');
        vpn.debugVerifying = false;
        vpn.followDoor(on(1, from: 0));
        await pumpEventQueue();
        expect(vpn.knowsDoors, isTrue);
        expect(vpn.onSharedHeldWithOwn, isFalse);
        expect((await kept())['shared_doors'], [2]);
        return vpn;
      }

      group('in an app opened again over it', () {
        test('the core going to the link asks about the allowance, and a '
            'spent one takes the tunnel down', () async {
          await moved();
          final vpn = await reopen(1);
          expect(vpn.isConnected, isTrue);
          expect(vpn.onSharedHeldWithOwn, isFalse);
          dedicated.spentOnRefresh = true;

          vpn.followDoor(on(2, from: 1, ms: 120000));
          await pumpEventQueue();

          expect(vpn.onSharedHeldWithOwn, isTrue);
          expect(dedicated.refreshes, 1);
          expect(stops, [TunnelStop.allowance.word]);
        });

        test('known spent, the tunnel comes down without asking', () async {
          await moved();
          final vpn = await reopen(1);
          dedicated.blocked = true;

          vpn.followDoor(on(2, from: 1, ms: 120000));
          await pumpEventQueue();

          expect(dedicated.refreshes, 0);
          expect(stops, [TunnelStop.allowance.word]);
        });

        test('not spent, the tunnel stays on the link until the allowance '
            'turns spent', () async {
          await moved();
          final vpn = await reopen(1);

          vpn.followDoor(on(2, from: 1, ms: 120000));
          await pumpEventQueue();
          expect(dedicated.refreshes, 1);
          expect(stops, isEmpty);
          expect(vpn.isConnected, isTrue);

          // The refresh every 45 minutes finds the allowance spent.
          dedicated.spend();
          await pumpEventQueue();
          expect(stops, [TunnelStop.allowance.word]);
        });

        test('a move the core made while the app was closed is asked about '
            'when it opens', () async {
          await moved();
          dedicated.spentOnRefresh = true;
          final vpn = await reopen(2);
          expect(vpn.onSharedHeldWithOwn, isTrue);
          expect(dedicated.refreshes, 1);
          expect(stops, [TunnelStop.allowance.word]);
        });

        test('on our door, nothing is asked', () async {
          await moved();
          final vpn = await reopen(1);
          vpn.followDoor(on(0, from: 1, ms: 120000));
          await pumpEventQueue();
          expect(dedicated.refreshes, 0);
          expect(stops, isEmpty);
        });
      });

      test('in the app that made the move, the allowance turning spent while '
          'the core is on the link takes the tunnel down', () async {
        final vpn = await moved();
        vpn.followDoor(on(2, from: 1, ms: 120000));
        await pumpEventQueue();
        expect(vpn.onSharedHeldWithOwn, isTrue);
        // The run's own question follows the core there
        // (ConnectFlow._endOnSharedIfSpent), not this.
        expect(dedicated.refreshes, 0);
        expect(stops, isEmpty);

        dedicated.spend();
        await pumpEventQueue();
        expect(stops, [TunnelStop.allowance.word]);
      });
    });
  }

  test('a community link our doors are held behind: back on it in an app '
      'opened again, a spent allowance takes the tunnel down', () async {
    final first = newService();
    await first.connect(
      _community,
      standby: [_ownA],
      attemptId: 'b' * 32,
      source: LinkSource.communityFallback,
    );
    first.applyNativeStatus('connected');
    first.debugVerifying = false;
    first.followDoor(on(1, from: 0));
    await pumpEventQueue();
    expect((await kept())['shared_doors'], [0]);

    final vpn = await reopen(1);
    dedicated.spentOnRefresh = true;
    vpn.followDoor(on(0, from: 1, ms: 120000));
    await pumpEventQueue();
    expect(stops, [TunnelStop.allowance.word]);
  });

  test(
    'a tunnel with no door of ours is left to the rest of the app',
    () async {
      final first = newService();
      watch(first);
      await first.connect(
        _community,
        standby: [_official],
        attemptId: 'c' * 32,
        source: LinkSource.communityPick,
      );
      first.applyNativeStatus('connected');
      first.debugVerifying = false;
      first.followDoor(on(0));
      await pumpEventQueue();
      expect((await kept()).containsKey('shared_doors'), isFalse);
      expect(first.onSharedHeldWithOwn, isFalse);

      dedicated.spend();
      await pumpEventQueue();
      expect(stops, isEmpty);
    },
  );
}
