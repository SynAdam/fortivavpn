import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/data/models/checklist_settings.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/services/connect_trace.dart';
import 'package:fortiva_vpn/services/failure_verdict.dart';
import 'package:fortiva_vpn/services/ipv6_reach.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/path_memory.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// After the tunnel through an IPv4 REALITY door came up and carried
/// nothing, the app tries IPv6 and Cloudflare doors first, in the same tap
/// and for a few hours on that network (clients #591). In Iran, from the
/// afternoon to early morning, IPv4 REALITY and gRPC doors pass the door
/// check and then carry nothing on 19.3% of dials, against 4.1% for IPv6
/// doors and 10.8% for Cloudflare doors. After one such failure another
/// IPv4 door connected 48% of the time. No door is ever left out: many of
/// these phones reach no other kind of our doors.
class _Doors {
  _Doors(this.id, {required this.v4, required this.b, required this.v6});

  final int id;
  final String v4, b, v6;

  /// Every Cloudflare door is dialled at one address.
  static const cdnAddress = '203.0.113.50';

  static const _reality =
      'security=reality&sni=www.example.org&pbk=KEYKEYKEYKEY&fp=chrome#Row';

  Server _door(String door, String uri) => Server.fromDedicatedPath(
    uri: uri,
    door: door,
    doorLabel: door,
    serverId: id,
  );

  Server get direct =>
      _door('xhttp-reality', 'vless://u@$v4:8443?type=xhttp&$_reality');
  Server get grpc =>
      _door('grpc-reality', 'vless://u@$v4:2053?type=grpc&$_reality');
  Server get second =>
      _door('xhttp-reality-b', 'vless://u@$b:8443?type=xhttp&$_reality');
  Server get cdn => _door(
    'ws-tls',
    'vless://u@$cdnAddress:443?type=ws&security=tls'
        '&sni=server$id.example.com&host=server$id.example.com'
        '&path=%2Fws#Row',
  );
  Server get ipv6 =>
      _door('xhttp-reality-v6', 'vless://u@[$v6]:8443?type=xhttp&$_reality');

  /// In a backend order with the IPv4 REALITY doors first.
  List<Server> get all => [direct, grpc, second, cdn, ipv6];
}

final seven = _Doors(7, v4: '192.0.2.10', b: '192.0.2.20', v6: '2001:db8:7::1');
final eight = _Doors(
  8,
  v4: '198.51.100.10',
  b: '198.51.100.20',
  v6: '2001:db8:8::1',
);

const network = 'mobile:Carrier';

List<String> keys(Iterable<Server> doors) => [for (final d in doors) d.pathKey];

/// A tunnel that comes up, verified, through the doors in [works]. Through
/// the doors in [starve] it comes up and carries nothing; through every
/// other door it never comes up.
class _FakeVpn extends VpnService {
  _FakeVpn(this.works)
    : super(events: VpnEventReporter(send: (_, _, _) async {}));

  final Set<String> works;
  final Set<String> starve = {};
  final dialled = <String>[];
  VpnStatus _fakeStatus = VpnStatus.disconnected;
  bool _starved = false;

  /// What the diagnosis of every failure finds.
  FailureVerdict? verdict = FailureVerdict.throttled;

  @override
  VpnStatus get status => _fakeStatus;

  @override
  bool get isConnected => _fakeStatus == VpnStatus.connected;

  @override
  bool get isConnecting => _fakeStatus == VpnStatus.connecting;

  @override
  bool get isVerifying => false;

  @override
  bool get failedAfterUp => _starved;

  @override
  Future<FailureVerdict?> failureSettled({
    Duration wait = const Duration(seconds: 12),
  }) async => verdict;

  @override
  Server? get activeDoor =>
      _fakeStatus == VpnStatus.error ? null : super.activeDoor;

  @override
  Future<void> connect(
    Server server, {
    String? attemptId,
    List<Server> standby = const [],
    LinkSource? source,
  }) async {
    dialled.add(server.pathKey);
    _starved = false;
    _fakeStatus = VpnStatus.connecting;
    notifyListeners();
    await Future.delayed(const Duration(milliseconds: 5));
    _starved = starve.contains(server.pathKey);
    _fakeStatus = works.contains(server.pathKey) && !_starved
        ? VpnStatus.connected
        : VpnStatus.error;
    notifyListeners();
  }

  @override
  Future<void> disconnect() async {
    _fakeStatus = VpnStatus.disconnected;
    notifyListeners();
  }

  @override
  void clearError() {
    if (_fakeStatus == VpnStatus.error) _fakeStatus = VpnStatus.disconnected;
    notifyListeners();
  }
}

/// Keeps every trace the flow starts, and sends none.
class _Traces extends ConnectTraces {
  _Traces() : super(enabled: () => true);

  final started = <ConnectTrace>[];

  @override
  ConnectTrace? start(String attemptId) {
    final trace = ConnectTrace(attemptId: attemptId, startedAt: DateTime.now());
    started.add(trace);
    return trace;
  }

  @override
  Future<void> send(ConnectTrace trace) async {}
}

/// One door at a time, so the order of the checks is the order given.
const oneAtATime = ChecklistSettings(doors: DoorCheckSettings.oneAtATime);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> probed;
  // The doors whose check passes.
  late Set<String> open;
  late _Traces traces;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    probed = [];
    open = {};
    traces = _Traces();
  });

  ConnectFlow flow(
    _FakeVpn vpn, {
    ChecklistSettings checklist = oneAtATime,
    bool ipv6 = true,
    Future<int> Function(Server door)? probe,
    Duration budget = const Duration(seconds: 20),
    Duration probeTimeout = const Duration(seconds: 4),
  }) {
    final f = ConnectFlow(
      vpn: vpn,
      memory: PathMemory(),
      ipv6: Ipv6Reach(route: () async => ipv6),
      finder: PathFinder(
        probe:
            probe ??
            (p) async {
              probed.add(p.pathKey);
              return open.contains(p.pathKey) ? 120 : -1;
            },
        internet: () async => true,
        budget: budget,
        probeTimeout: probeTimeout,
      ),
      reporter: VpnEventReporter(
        send: (_, _, _) async {},
        sendProbes: (_, _, _) async {},
        deviceId: () async => 'DEV-1',
        appVersion: () async => '2.9.0',
        platform: 'android',
        networkType: () async => 'mobile',
      ),
      networkKey: () async => network,
      carrier: () async => 'Carrier',
      checklist: () => checklist,
      traces: traces,
      attemptTimeout: const Duration(seconds: 2),
    );
    addTearDown(f.cancel);
    return f;
  }

  Future<bool> marked() => PathMemory().reality4Weak(network);

  /// The head key of the last tap's trace, as every part sends it.
  Future<Object?> headKey() async {
    final items = await traces.started.last.items();
    final values = {for (final i in items) i['reality4_weak']};
    expect(values, hasLength(1));
    return values.single;
  }

  group('in the tap, after an IPv4 REALITY tunnel carried nothing', () {
    test('a Cloudflare door not checked yet is checked and dialled before '
        'the other IPv4 REALITY doors', () async {
      final vpn = _FakeVpn(keys(seven.all).toSet())
        ..starve.add(seven.direct.pathKey);
      open = keys(seven.all).toSet();
      final f = flow(vpn);

      await f.connect(seven.all);

      expect(vpn.dialled, keys([seven.direct, seven.cdn]));
      expect(probed, keys([seven.direct, seven.cdn]));
      expect(f.stage, ConnectStage.done);
      expect(f.chosen?.pathKey, seven.cdn.pathKey);
      expect(await marked(), isTrue);
      expect(traces.started.last.reality4Weak, isTrue);
      expect(await headKey(), isTrue);
    });

    test('an open IPv6 row goes before an open IPv4 REALITY row', () async {
      // The search's time runs out on the first door, which is closed, and
      // the last pass checks the rest all at once, so every row it checked
      // is open by the dial. It dials the door at the address no row has
      // been checked at first: the "-b" copy.
      final vpn = _FakeVpn(keys(seven.all).toSet())
        ..starve.add(seven.second.pathKey);
      final f = flow(
        vpn,
        checklist: const ChecklistSettings(
          doors: DoorCheckSettings.oneAtATime,
          lastPass: LastPassSettings(
            doors: 10,
            parallel: 10,
            timeout: Duration(seconds: 1),
          ),
        ),
        budget: const Duration(milliseconds: 30),
        probe: (p) async {
          probed.add(p.pathKey);
          if (p.pathKey != seven.direct.pathKey) return 120;
          await Future<void>.delayed(const Duration(milliseconds: 60));
          return -1;
        },
      );
      // No Cloudflare door, so the IPv6 door is the one that goes ahead.
      final doors = [seven.direct, seven.grpc, seven.second, seven.ipv6];

      await f.connect(doors);

      expect(vpn.dialled, keys([seven.second, seven.ipv6]));
      // Taken as it was found: no door was checked after the dial.
      expect(probed, hasLength(doors.length));
      expect(probed.toSet(), keys(doors).toSet());
      expect(f.chosen?.pathKey, seven.ipv6.pathKey);
      expect(await marked(), isTrue);
      expect(await headKey(), isTrue);
    });

    test('after an IPv6 tunnel that carried nothing the order stays as it '
        'was, and nothing is marked', () async {
      final vpn = _FakeVpn(keys(seven.all).toSet())
        ..starve.add(seven.ipv6.pathKey);
      open = keys(seven.all).toSet();
      final f = flow(vpn);
      final doors = [seven.ipv6, seven.direct, seven.grpc, seven.cdn];

      await f.connect(doors);

      expect(vpn.dialled, keys([seven.ipv6, seven.direct]));
      expect(probed, keys([seven.ipv6, seven.direct]));
      expect(f.stage, ConnectStage.done);
      expect(await marked(), isFalse);
      expect(traces.started.last.reality4Weak, isFalse);
      expect(await headKey(), isNull);
    });

    test('the picked server keeps its place', () async {
      final vpn = _FakeVpn({...keys(seven.all), ...keys(eight.all)})
        ..starve.add(seven.direct.pathKey);
      open = {...keys(seven.all), ...keys(eight.all)};
      final f = flow(vpn);

      // Seven has only IPv4 REALITY doors here.
      await f.connect([
        seven.direct,
        seven.second,
        ...eight.all,
      ], preferred: seven.direct);

      expect(vpn.dialled, keys([seven.direct, seven.second]));
    });
  });

  group('the mark on the network', () {
    test('is written for a dial that carried nothing on a phone that was '
        'online, when no other door was open', () async {
      final vpn = _FakeVpn({})..starve.add(seven.direct.pathKey);
      open = {seven.direct.pathKey};
      final f = flow(vpn);

      await f.connect([seven.direct, seven.cdn]);

      expect(vpn.dialled, keys([seven.direct]));
      expect(f.stage, ConnectStage.failed);
      expect(await marked(), isTrue);
    });

    for (final verdict in [FailureVerdict.noInternet, FailureVerdict.cutOff]) {
      test('is not written when the phone was offline ($verdict)', () async {
        final vpn = _FakeVpn({})
          ..starve.add(seven.direct.pathKey)
          ..verdict = verdict;
        open = {seven.direct.pathKey};
        final f = flow(vpn);

        await f.connect([seven.direct, seven.cdn]);

        expect(vpn.dialled, keys([seven.direct]));
        expect(f.stage, isNot(ConnectStage.failed));
        expect(await marked(), isFalse);
      });
    }

    test('is not written for a dial that failed before its tunnel came '
        'up', () async {
      final vpn = _FakeVpn({});
      open = {seven.direct.pathKey};
      final f = flow(vpn);

      await f.connect([seven.direct, seven.cdn]);

      expect(vpn.dialled, keys([seven.direct]));
      expect(f.stage, ConnectStage.failed);
      expect(
        await PathMemory().failedToday(network),
        contains(seven.direct.pathKey),
      );
      expect(await marked(), isFalse);
    });

    test('is written when the second dial of the tap, an IPv4 REALITY '
        'door, carried nothing', () async {
      final vpn = _FakeVpn({})
        ..starve.addAll([seven.ipv6.pathKey, seven.direct.pathKey]);
      open = keys(seven.all).toSet();
      final f = flow(vpn);

      await f.connect([seven.ipv6, seven.direct, seven.cdn]);

      expect(vpn.dialled, keys([seven.ipv6, seven.direct]));
      expect(await marked(), isTrue);
    });

    test('is not written when the second dial never came up', () async {
      final vpn = _FakeVpn({})..starve.add(seven.ipv6.pathKey);
      open = keys(seven.all).toSet();
      final f = flow(vpn);

      await f.connect([seven.ipv6, seven.direct, seven.cdn]);

      expect(vpn.dialled, keys([seven.ipv6, seven.direct]));
      expect(await marked(), isFalse);
    });

    test(
      'is not written for a Cloudflare tunnel that carried nothing',
      () async {
        final vpn = _FakeVpn({})..starve.add(seven.cdn.pathKey);
        open = {seven.cdn.pathKey};
        final f = flow(vpn);

        await f.connect([seven.cdn, seven.direct]);

        expect(vpn.dialled, keys([seven.cdn]));
        expect(await marked(), isFalse);
      },
    );

    test('ends with a verified IPv4 REALITY dial there', () async {
      await PathMemory().markReality4Weak(network);
      final vpn = _FakeVpn({seven.direct.pathKey});
      open = {seven.direct.pathKey};
      final f = flow(vpn);

      await f.connect([seven.direct, seven.cdn]);

      // The Cloudflare door was checked first, and the IPv4 REALITY door
      // was still there after it.
      expect(probed, keys([seven.cdn, seven.direct]));
      expect(f.chosen?.pathKey, seven.direct.pathKey);
      expect(await marked(), isFalse);
    });

    test('ends with a verified dial of the remembered IPv4 REALITY door, '
        'which the mark does not move', () async {
      await PathMemory().remember(network, seven.second.pathKey);
      await PathMemory().markReality4Weak(network);
      final vpn = _FakeVpn({seven.second.pathKey});
      final f = flow(vpn);

      await f.connect([seven.cdn, seven.second]);

      expect(vpn.dialled, keys([seven.second]));
      expect(probed, isEmpty);
      expect(await marked(), isFalse);
    });

    test('stays after a verified dial of another kind', () async {
      await PathMemory().markReality4Weak(network);
      final vpn = _FakeVpn({seven.cdn.pathKey});
      open = {seven.cdn.pathKey};
      final f = flow(vpn);

      await f.connect([seven.direct, seven.cdn]);

      expect(f.chosen?.pathKey, seven.cdn.pathKey);
      expect(await marked(), isTrue);
    });

    test('is not read after 4 hours', () async {
      await PathMemory(
        now: () => DateTime.now().subtract(const Duration(hours: 4)),
      ).markReality4Weak(network);
      final vpn = _FakeVpn({});
      final f = flow(vpn);

      await f.connect(seven.all);

      expect(probed, keys(seven.all));
      expect(await headKey(), isNull);
    });
  });

  group('with the mark live the checklist', () {
    setUp(() async {
      await PathMemory().markReality4Weak(network);
    });

    // A check with no answer ends after 100 ms here, so the 8 seconds the
    // own doors surely have reach every door of these tests
    // (PathFinder.checksWithin), and the mark orders all of them.
    const reachesAll = Duration(milliseconds: 100);

    test('checks IPv4 REALITY doors last, server by server, and leaves '
        'none out', () async {
      final vpn = _FakeVpn({});
      final f = flow(vpn, probeTimeout: reachesAll);

      await f.connect([...seven.all, ...eight.all], preferred: seven.direct);

      expect(probed, [
        ...keys([seven.cdn, seven.ipv6, seven.direct, seven.grpc]),
        ...keys([seven.second, eight.cdn, eight.ipv6, eight.direct]),
        ...keys([eight.grpc, eight.second]),
      ]);
      expect(await headKey(), isTrue);
    });

    test('connects through an IPv4 REALITY door when nothing else is '
        'open', () async {
      final vpn = _FakeVpn({eight.grpc.pathKey});
      open = {eight.grpc.pathKey};
      final f = flow(vpn);

      await f.connect([...seven.all, ...eight.all]);

      expect(probed.last, eight.grpc.pathKey);
      expect(probed.toSet(), containsAll(keys([...seven.all, eight.direct])));
      expect(f.stage, ConnectStage.done);
      expect(f.chosen?.pathKey, eight.grpc.pathKey);
    });

    test('keeps the remembered door last, after a failed fast path', () async {
      await PathMemory().remember(network, seven.cdn.pathKey);
      final vpn = _FakeVpn({});
      final f = flow(vpn, probeTimeout: reachesAll);

      await f.connect(seven.all);

      expect(vpn.dialled.first, seven.cdn.pathKey);
      expect(
        probed,
        keys([seven.ipv6, seven.direct, seven.grpc, seven.second, seven.cdn]),
      );
    });

    test('puts IPv6 doors behind too on a network with no IPv6', () async {
      final vpn = _FakeVpn({});
      final f = flow(vpn, ipv6: false, probeTimeout: reachesAll);

      await f.connect(seven.all);

      expect(
        probed,
        keys([seven.cdn, seven.direct, seven.grpc, seven.second, seven.ipv6]),
      );
    });

    test('with the Cloudflare mark live too, puts only IPv6 doors first, '
        'and keeps the backend order for the rest', () async {
      await PathMemory().markCdnWeak(network);
      final vpn = _FakeVpn({});
      final f = flow(vpn, probeTimeout: reachesAll);

      await f.connect(seven.all);

      expect(
        probed,
        keys([seven.ipv6, seven.direct, seven.grpc, seven.second, seven.cdn]),
      );
      expect(await headKey(), isTrue);
    });

    test('leaves the trace alone when the order does not change', () async {
      final vpn = _FakeVpn({});
      final f = flow(vpn);
      final doors = [seven.direct, seven.grpc, seven.second];

      await f.connect(doors);

      expect(probed, keys(doors));
      expect(traces.started.last.reality4Weak, isFalse);
      expect(await headKey(), isNull);
    });
  });

  group('with the mark live, the doors the head start reaches', () {
    setUp(() async {
      await PathMemory().markReality4Weak(network);
    });

    test('stay in it, with the other kinds first among them and among the '
        'rest', () async {
      // One check at a time and 4 seconds for each: the 8 seconds the own
      // doors surely have reach 2 checks (PathFinder.checksWithin), so the
      // first two doors of the backend's order.
      final vpn = _FakeVpn({});
      final f = flow(vpn);

      await f.connect([
        seven.direct,
        seven.cdn,
        seven.grpc,
        seven.ipv6,
        eight.direct,
        eight.cdn,
      ]);

      expect(
        probed,
        keys([
          seven.cdn,
          seven.direct,
          seven.ipv6,
          eight.cdn,
          seven.grpc,
          eight.direct,
        ]),
      );
      expect(await headKey(), isTrue);
    });

    test('are counted without the doors skipped for the day', () async {
      for (var i = 0; i < PathMemory.maxFailsPerDay; i++) {
        await PathMemory().markFailed(network, seven.direct.pathKey);
      }
      final vpn = _FakeVpn({});
      final f = flow(vpn);

      await f.connect([seven.direct, seven.grpc, seven.second, seven.cdn]);

      // The skipped door takes no check, so the 2 checks reach the two
      // doors after it.
      expect(probed, keys([seven.grpc, seven.second, seven.cdn]));
    });

    test('connect through an IPv4 REALITY door, not a community link, '
        'where only those doors work', () async {
      // At a tenth of real time: 4 checks at once 100 ms apart, 400 ms for
      // a check, and a head start of 800 ms before the shared links. Six
      // servers, whose Cloudflare and IPv6 doors get no answer here. 8
      // checks start in the head start for sure: the 5 doors of the first
      // server and 3 of the second. Found in review on 2026-12-23: with
      // every IPv4 REALITY door after every Cloudflare and IPv6 door, all 8
      // checks went to those 12 doors, the tap ended on the community link,
      // and the mark stayed for the next tap.
      final servers = [
        for (var i = 1; i <= 6; i++)
          _Doors(
            i,
            v4: '192.0.2.${100 + i}',
            b: '198.51.100.${100 + i}',
            v6: '2001:db8:10$i::1',
          ),
      ];
      final reality = {
        for (final s in servers) ...keys([s.direct, s.grpc, s.second]),
      };
      final link = Server.fromConnectionUri(
        'vless://u@h0.example:443?type=tcp&security=reality'
        '&sni=www.example.org&pbk=key#Link0',
        index: 0,
      );
      final vpn = _FakeVpn({...reality, link.pathKey});
      final f = flow(
        vpn,
        checklist: const ChecklistSettings(
          doors: DoorCheckSettings(
            parallel: 4,
            stagger: Duration(milliseconds: 100),
          ),
          fallback: FallbackSettings(
            links: 8,
            parallel: 4,
            after: Duration(milliseconds: 800),
          ),
        ),
        probeTimeout: const Duration(milliseconds: 400),
        probe: (p) {
          probed.add(p.pathKey);
          if (reality.contains(p.pathKey) || p.pathKey == link.pathKey) {
            return Future.value(120);
          }
          // No answer: the check ends at its timeout.
          return Completer<int>().future;
        },
      );

      await f.connect([
        for (final s in servers) ...s.all,
      ], shared: () async => [link]);

      expect(f.stage, ConnectStage.done);
      expect(f.chosen?.pathKey, servers.first.direct.pathKey);
      expect(probed, isNot(contains(link.pathKey)));
      // The Cloudflare door still went first.
      expect(probed.first, servers.first.cdn.pathKey);
      expect(await marked(), isFalse);
    });
  });

  test('the head key goes in every part, in a trace held until the first '
      'config, and in the copy of a tap the app was closed in', () async {
    final trace = ConnectTrace(
      attemptId: 'a' * 32,
      startedAt: DateTime.utc(2026, 12, 22, 17),
    )..reality4Reordered();
    for (var i = 0; i < 60; i++) {
      trace.add(seven.direct, TraceStage.checklist, TraceResult.fail);
    }
    final items = await trace.items();
    expect(items.length, greaterThan(1));
    for (final item in items) {
      expect(item['reality4_weak'], isTrue);
    }
    final held = await trace.heldItems();
    expect(held, isNotEmpty);
    for (final item in held) {
      expect(item['reality4_weak'], isTrue);
    }

    final copy = ConnectTraces.openCopy(trace);
    final abandoned = ConnectTraces.abandonedItems(
      '{"attempt_id": "${'b' * 32}", "client_ts": "2026-12-22T17:00:00Z", '
      '"reality4_weak": ${copy['reality4_weak']}, "steps": []}',
    );
    expect(abandoned.single['reality4_weak'], isTrue);

    final plain = ConnectTrace(
      attemptId: 'c' * 32,
      startedAt: DateTime.utc(2026, 12, 22, 17),
    );
    expect((await plain.items()).single.containsKey('reality4_weak'), isFalse);
    expect(
      ConnectTraces.abandonedItems(
        '{"attempt_id": "${'d' * 32}", "client_ts": "2026-12-22T17:00:00Z", '
        '"steps": []}',
      ).single.containsKey('reality4_weak'),
      isFalse,
    );
  });
}
