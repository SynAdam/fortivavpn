import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/data/models/checklist_settings.dart';
import 'package:fortiva_vpn/data/models/psiphon_settings.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/services/connect_trace.dart';
import 'package:fortiva_vpn/services/failure_verdict.dart';
import 'package:fortiva_vpn/services/ipv6_reach.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/path_memory.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A tap ends once the device could not make the VPN interface twice.
///
/// Some TV boxes throw from Android's VpnService.Builder.establish() on
/// every dial ("failed:interface:establish_error"). Up to now each one
/// read as an ordinary failed start: the search went on to the next door,
/// the shared links and the backup network, tried again after a wait, and
/// marked every door it dialled as failed. In the 14 days to 2026-12-21
/// none of the 175 taps with two or more such failures connected.
///
/// The first one changes nothing. After the second the tap ends at failed
/// with the error on screen. No door is marked failed for this error.
Server own(String host, String door, int row) => Server.fromDedicatedPath(
  uri:
      'vless://u@$host:8443?type=tcp&security=reality'
      '&sni=www.samsung.com&pbk=key#Row$row',
  door: door,
  doorLabel: door,
  serverId: row,
);

final hel1 = own('203.0.113.226', 'tcp-reality', 13);
final hel2 = own('203.0.113.226', 'xhttp-reality', 13);
final fsn1 = own('203.0.113.227', 'tcp-reality', 14);
final paths = [hel1, hel2, fsn1];

final link = Server.fromConnectionUri(
  'vless://u@h1.example:443?type=tcp&security=reality'
  '&sni=www.samsung.com&pbk=key#Link1',
);
final other = Server.fromConnectionUri(
  'vless://u@h2.example:443?type=tcp&security=reality'
  '&sni=www.samsung.com&pbk=key#Link2',
  index: 1,
);

const open = DoorOutcome(ms: 120, tcpMs: 40, phase: 'ok');
const closed = DoorOutcome(
  ms: -1,
  error: 'tcp timeout; no answer in 3000 ms',
  phase: 'tcp',
);

final backupKey = Server.psiphon.pathKey;

/// What Android says when establish() threw (nativeStartFailure).
const _establish = {
  'native_step': 'interface',
  'native_reason': 'establish_error',
};

/// A tunnel that comes up through the paths in [works]. A dial through a
/// path in [noInterface] fails the way those TV boxes fail: the device
/// could not make the VPN interface. Every other dial fails with no words.
class _FakeVpn extends VpnService {
  _FakeVpn(this.works)
    : super(
        events: VpnEventReporter(send: (_, _, _) async {}, queues: const []),
      );

  final Set<String> works;
  Set<String> noInterface = {};
  final dialled = <String>[];

  /// What the flow said before each dial: whether a dial of the tap had
  /// already failed to make the interface (interfaceFailedInTap).
  final before = <bool>[];

  VpnStatus _fakeStatus = VpnStatus.disconnected;
  bool _failedOnInterface = false;
  bool _before = false;
  Map<String, String> _native = const {};
  Server? active;

  /// How many times the flow cleared the service's error.
  int clears = 0;

  @override
  VpnStatus get status => _fakeStatus;

  @override
  bool get isConnected => _fakeStatus == VpnStatus.connected;

  @override
  bool get isConnecting => _fakeStatus == VpnStatus.connecting;

  @override
  bool get isVerifying => false;

  @override
  Server? get activeDoor => active;

  @override
  bool get failedOnInterface => _failedOnInterface;

  /// The verdict the service gives the failure on screen, by its rule.
  @override
  FailureVerdict? get failureVerdict => _fakeStatus == VpnStatus.error
      ? verdictFor(native: _native, interfaceFailedBefore: _before)
      : null;

  @override
  Future<FailureVerdict?> failureSettled({
    Duration wait = const Duration(seconds: 12),
  }) async => failureVerdict;

  @override
  Future<void> connect(
    Server server, {
    String? attemptId,
    List<Server> standby = const [],
    LinkSource? source,
  }) async {
    dialled.add(server.pathKey);
    // Taken and cleared, as the service does.
    before.add(interfaceFailedInTap);
    _before = interfaceFailedInTap;
    interfaceFailedInTap = false;
    _failedOnInterface = false;
    _native = const {};
    active = server;
    _fakeStatus = VpnStatus.connecting;
    notifyListeners();
    await Future.delayed(const Duration(milliseconds: 2));
    if (works.contains(server.pathKey)) {
      _fakeStatus = VpnStatus.connected;
    } else {
      if (noInterface.contains(server.pathKey)) _native = _establish;
      _failedOnInterface = noInterface.contains(server.pathKey);
      _fakeStatus = VpnStatus.error;
    }
    notifyListeners();
  }

  @override
  Future<void> disconnect() async {
    _fakeStatus = VpnStatus.disconnected;
    notifyListeners();
  }

  @override
  void clearError() {
    clears++;
    _native = const {};
    if (_fakeStatus == VpnStatus.error) _fakeStatus = VpnStatus.disconnected;
    notifyListeners();
  }

  int get backupDials => dialled.where((k) => k == backupKey).length;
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

/// Waits until [ok] holds, failing the test after [within].
Future<void> until(
  bool Function() ok, {
  Duration within = const Duration(seconds: 3),
}) async {
  final end = DateTime.now().add(within);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('still waiting after $within');
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

const network = 'mobile';

const fresh = QuotaStatus(
  unlimited: false,
  limitBytes: 100,
  usedBytes: 10,
  remainingBytes: 90,
  blocked: false,
);

/// The backup network, on for this device. Every value is made up.
const backup = PsiphonSettings(
  network: {
    'PropagationChannelId': '0123456789ABCDEF',
    'SponsorId': '0123456789ABCDEF',
  },
  enabled: true,
  establishTimeout: Duration(seconds: 1),
);

/// Three more tries, each 30 ms after the one before.
final retrying = ChecklistSettings(
  retry: const RetrySettings(
    after: [
      Duration(milliseconds: 30),
      Duration(milliseconds: 30),
      Duration(milliseconds: 30),
    ],
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Set<String> openHere;
  late List<String> probed;
  late PsiphonSettings? settings;
  late _Traces traces;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    openHere = {};
    probed = [];
    settings = backup;
    traces = _Traces();
  });

  ConnectFlow flow(_FakeVpn vpn, {ChecklistSettings? checklist}) {
    final f = ConnectFlow(
      vpn: vpn,
      memory: PathMemory(),
      finder: PathFinder(
        read: (p) async {
          probed.add(p.pathKey);
          return openHere.contains(p.pathKey) ? open : closed;
        },
        internet: () async => true,
        home: () async => true,
        budget: const Duration(milliseconds: 300),
      ),
      reporter: VpnEventReporter(
        send: (_, _, _) async {},
        sendProbes: (_, _, _) async {},
        deviceId: () async => 'DEV-1',
        appVersion: () async => '2.9.0',
        platform: 'android',
        networkType: () async => 'wifi',
        queues: const [],
      ),
      ipv6: Ipv6Reach(route: () async => null),
      networkKey: () async => network,
      carrier: () async => null,
      checklist: () => checklist,
      traces: traces,
      random: () => 0.5,
      networkSettle: const Duration(milliseconds: 10),
      attemptTimeout: const Duration(seconds: 2),
      psiphon: () => settings,
      psiphonDevice: () =>
          const PsiphonDevice(allowed: true, quota: fresh, quotaFresh: true),
      android: () => true,
      tv: () => false,
    );
    addTearDown(f.cancel);
    return f;
  }

  /// The doors marked failed on the network today.
  Future<Set<String>> marked() => PathMemory().failedToday(network);

  group('the second failure to make the VPN interface', () {
    test('ends the search: no other door, no shared link, no backup network '
        'and no try later', () async {
      await PathMemory().remember(network, hel2.pathKey);
      openHere = {hel1.pathKey, fsn1.pathKey, link.pathKey};
      final vpn = _FakeVpn({})
        ..noInterface = {
          hel1.pathKey,
          hel2.pathKey,
          fsn1.pathKey,
          link.pathKey,
          backupKey,
        };
      final f = flow(vpn, checklist: retrying);

      await f.connect(paths, shared: () async => [link]);

      // The remembered door, then the first door found open. fsn1 and the
      // link were open too, and the backup network was on.
      expect(vpn.dialled, [hel2.pathKey, hel1.pathKey]);
      expect(vpn.before, [false, true]);
      expect(f.stage, ConnectStage.failed);
      expect(f.chosen, hel1);
      expect(vpn.backupDials, 0);
      // The error stays on screen, with its own verdict.
      expect(vpn.status, VpnStatus.error);
      expect(vpn.failureVerdict, FailureVerdict.noInterface);
      // The trace says failed, as for any failed dial.
      expect(traces.started.single.outcome, TraceOutcome.failed);

      // No try later: the wait would have ended by now.
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(f.stage, ConnectStage.failed);
      expect(vpn.dialled, hasLength(2));
      expect(traces.started, hasLength(1));

      // Neither door is at fault, and the remembered one stays first.
      expect(await marked(), isEmpty);
      expect(await PathMemory().recall(network), hel2.pathKey);
    });

    test('after an own door, at the shared link it falls back on', () async {
      openHere = {hel1.pathKey, link.pathKey, other.pathKey};
      final vpn = _FakeVpn({other.pathKey})
        ..noInterface = {hel1.pathKey, link.pathKey};
      final f = flow(vpn, checklist: retrying);

      await f.connect(paths, shared: () async => [link, other]);

      expect(vpn.dialled, [hel1.pathKey, link.pathKey]);
      expect(vpn.before, [false, true]);
      expect(f.stage, ConnectStage.failed);
      expect(f.chosen, link);
      expect(vpn.backupDials, 0);
      expect(vpn.failureVerdict, FailureVerdict.noInterface);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(vpn.dialled, hasLength(2));
      expect(await marked(), isEmpty);
    });

    test('on a phone with no servers of its own: its pick, then a shared '
        'link', () async {
      openHere = {link.pathKey, other.pathKey};
      final vpn = _FakeVpn({})..noInterface = {link.pathKey, other.pathKey};
      final f = flow(vpn, checklist: retrying);

      await f.connectShared(
        link,
        pickIsChoice: true,
        shared: () async => [other],
      );

      expect(vpn.dialled, [link.pathKey, other.pathKey]);
      expect(f.stage, ConnectStage.failed);
      expect(f.chosen, other);
      expect(vpn.backupDials, 0);
      expect(vpn.failureVerdict, FailureVerdict.noInterface);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(vpn.dialled, hasLength(2));
      expect(await marked(), isEmpty);
    });

    test('in the try after a wait, when each try dials one door', () async {
      settings = null;
      openHere = {hel1.pathKey};
      final vpn = _FakeVpn({})..noInterface = {hel1.pathKey};
      final f = flow(vpn, checklist: retrying);

      await f.connect(paths);

      // The first changes nothing: the try ends as before, and the tap
      // waits to try again. The door is not marked failed.
      expect(vpn.dialled, [hel1.pathKey]);
      expect(f.stage, ConnectStage.waiting);
      expect(await marked(), isEmpty);

      await until(() => vpn.dialled.length == 2 && !f.isBusy);
      expect(vpn.before, [false, true]);
      expect(f.stage, ConnectStage.failed);
      expect(vpn.failureVerdict, FailureVerdict.noInterface);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(vpn.dialled, hasLength(2));
      expect(await marked(), isEmpty);
    });

    test('in the try after a wait, at the door it remembers', () async {
      settings = null;
      await PathMemory().remember(network, hel2.pathKey);
      openHere = {hel1.pathKey};
      final vpn = _FakeVpn({})..noInterface = {hel2.pathKey};
      final f = flow(vpn, checklist: retrying);

      await f.connect(paths);

      // The remembered door could not make the interface, then the open
      // door failed another way. The next try dials the remembered door
      // first, and that is the second.
      await until(() => vpn.dialled.length >= 3 && !f.isBusy);
      expect(vpn.dialled, [hel2.pathKey, hel1.pathKey, hel2.pathKey]);
      expect(vpn.before, [false, true, true]);
      expect(f.stage, ConnectStage.failed);
      expect(vpn.failureVerdict, FailureVerdict.noInterface);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(vpn.dialled, hasLength(3));
    });

    test('in the try after a wait, at the shared link picked', () async {
      settings = null;
      openHere = {link.pathKey, hel1.pathKey};
      final vpn = _FakeVpn({})..noInterface = {link.pathKey};
      final f = flow(vpn, checklist: retrying);

      await f.connect(paths, picked: link);

      await until(() => vpn.dialled.length >= 3 && !f.isBusy);
      expect(vpn.dialled, [link.pathKey, hel1.pathKey, link.pathKey]);
      expect(f.stage, ConnectStage.failed);
      expect(vpn.failureVerdict, FailureVerdict.noInterface);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(vpn.dialled, hasLength(3));
    });
  });

  group('one failure to make the VPN interface', () {
    test('changes nothing: the search goes on and connects', () async {
      await PathMemory().remember(network, hel2.pathKey);
      openHere = {hel1.pathKey};
      final vpn = _FakeVpn({hel1.pathKey})..noInterface = {hel2.pathKey};
      final f = flow(vpn);

      await f.connect(paths);

      expect(vpn.dialled, [hel2.pathKey, hel1.pathKey]);
      expect(vpn.before, [false, true]);
      expect(f.stage, ConnectStage.done);
      expect(f.chosen, hel1);
      // The remembered door was not at fault.
      expect(await marked(), isEmpty);
      expect(await PathMemory().recall(network), hel1.pathKey);
    });

    test('a new tap starts its count again', () async {
      openHere = {hel1.pathKey};
      settings = null;
      final vpn = _FakeVpn({})..noInterface = {hel1.pathKey};
      final f = flow(vpn);

      await f.connect(paths);
      expect(f.stage, ConnectStage.failed);
      await f.connect(paths);

      expect(vpn.before, [false, false]);
      expect(vpn.failureVerdict, isNot(FailureVerdict.noInterface));
    });

    test('a new tap on a shared link starts its count again', () async {
      settings = null;
      await PathMemory().remember(network, hel2.pathKey);
      openHere = {hel1.pathKey, other.pathKey};
      final vpn = _FakeVpn({other.pathKey})
        ..noInterface = {hel1.pathKey, hel2.pathKey};
      final f = flow(vpn);

      await f.connect(paths);
      expect(vpn.dialled, [hel2.pathKey, hel1.pathKey]);
      expect(f.stage, ConnectStage.failed);

      // The next tap is on a shared link that its check finds closed. The
      // tap before ended on two failures, and this one must not start
      // with them: it goes on to the other link, which connects.
      await f.connectShared(
        link,
        pickIsChoice: true,
        shared: () async => [other],
      );

      expect(vpn.dialled.last, other.pathKey);
      expect(f.stage, ConnectStage.done);
    });
  });

  group('other failed starts', () {
    test('go on as before: every route, the backup network, a try later, '
        'and the doors marked failed', () async {
      await PathMemory().remember(network, hel2.pathKey);
      openHere = {hel1.pathKey, fsn1.pathKey, link.pathKey};
      final vpn = _FakeVpn({});
      final f = flow(vpn, checklist: retrying);

      await f.connect(paths, shared: () async => [link]);

      expect(vpn.dialled, [
        hel2.pathKey,
        hel1.pathKey,
        link.pathKey,
        backupKey,
      ]);
      expect(vpn.before, [false, false, false, false]);
      expect(f.stage, ConnectStage.waiting);
      expect(await marked(), {hel2.pathKey, hel1.pathKey, link.pathKey});
    });
  });
}
