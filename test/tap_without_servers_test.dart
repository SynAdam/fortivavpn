import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/core/state/dial_server.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/core/state/server_state.dart';
import 'package:fortiva_vpn/data/models/checklist_settings.dart';
import 'package:fortiva_vpn/data/models/psiphon_settings.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/home_screen.dart';
import 'package:fortiva_vpn/services/connect_trace.dart';
import 'package:fortiva_vpn/services/ipv6_reach.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/path_memory.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/widgets/power_button.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A tap on Connect with nothing on the card: no server of this device's
/// own, no shared server and no link from the public list or the fallback
/// file selected.
///
/// Up to 2.4.2 connectFromButton asked for the servers again and returned.
/// No run started, so there was no search, no trace and no event, and the
/// screen went back to "Setting up your server". It happened on a phone
/// whose saved public list was newer than the fallback file, so nothing
/// selected it, before the fetch of that list failed, and on a build with
/// no fallback file built in. Those are phones on networks that cut our
/// calls: the ones that most need a result. Now the tap waits for the
/// servers as a stand-in link's tap does, dials what arrives, and searches
/// when nothing does. Every address and link here is made up.

Server _own(String host, int row) => Server.fromDedicatedPath(
  uri:
      'vless://u@$host:8443?type=tcp&security=reality'
      '&sni=www.samsung.com&pbk=key#Row$row',
  door: 'tcp-reality',
  doorLabel: 'tcp-reality',
  serverId: row,
);

final _hel = _own('203.0.113.226', 13);

/// Links off the public list, in the order the backend sent them.
final _links = [
  for (var i = 0; i < 3; i++)
    Server.fromConnectionUri(
      'vless://u@h$i.example:443?type=tcp&security=reality'
      '&sni=www.samsung.com&pbk=key#Link$i',
      index: i,
    ),
];

final _backupKey = Server.psiphon.pathKey;

const _open = DoorOutcome(ms: 120, tcpMs: 40, phase: 'ok');
const _closed = DoorOutcome(
  ms: -1,
  error: 'tcp timeout; no answer in 3000 ms',
  phase: 'tcp',
);

/// A tunnel that comes up through the links in [works] and fails through
/// everything else.
class _Vpn extends VpnService {
  _Vpn(this.works)
    : super(
        events: VpnEventReporter(send: (_, _, _) async {}, queues: const []),
      );

  final Set<String> works;
  final dialled = <String>[];
  VpnStatus _fake = VpnStatus.disconnected;

  @override
  VpnStatus get status => _fake;

  @override
  bool get isConnected => _fake == VpnStatus.connected;

  @override
  bool get isConnecting => _fake == VpnStatus.connecting;

  @override
  bool get isVerifying => false;

  @override
  Future<void> connect(
    Server server, {
    String? attemptId,
    List<Server> standby = const [],
    LinkSource? source,
  }) async {
    dialled.add(server.pathKey);
    _fake = VpnStatus.connecting;
    notifyListeners();
    await Future.delayed(const Duration(milliseconds: 2));
    _fake = works.contains(server.pathKey)
        ? VpnStatus.connected
        : VpnStatus.error;
    notifyListeners();
  }

  @override
  Future<void> disconnect() async {
    _fake = VpnStatus.disconnected;
    notifyListeners();
  }

  @override
  void clearError() {
    if (_fake == VpnStatus.error) _fake = VpnStatus.disconnected;
    notifyListeners();
  }
}

/// This device's own servers, which have not loaded. Each ask for them
/// counts in [refreshes], waits on [hold] when a test sets it, and then
/// runs [onRefresh], which can bring doors or spend the allowance.
class _Dedicated extends DedicatedState {
  bool blocked = false;
  List<Server> doors = const [];
  int refreshes = 0;
  Completer<void>? hold;
  void Function(int refresh)? onRefresh;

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
  Server? get selectedServer => doors.firstOrNull;

  @override
  bool get selectedByUser => false;

  @override
  void select(Server server, {bool byUser = true}) {}

  @override
  Future<void> refresh({bool? viaTunnel}) async {
    final n = ++refreshes;
    await hold?.future;
    onRefresh?.call(n);
    notifyListeners();
  }

  @override
  int? pingFor(String serverId) => null;

  @override
  Future<void> pingServer(Server server) async {}
}

/// The shared servers and the public list, as a test sets them. A load
/// counts in [loads] and runs [onLoad].
class _Servers extends ServerState {
  List<Server> community = const [];
  Server? selected;
  bool chosen = false;
  bool byFallback = false;
  int loads = 0;
  void Function()? onLoad;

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
    loads++;
    onLoad?.call();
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
  Duration within = const Duration(seconds: 3),
}) async {
  final end = DateTime.now().add(within);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('still waiting after $within');
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

/// One wait long enough that its timer never runs in a test.
const _longWait = RetrySettings(after: [Duration(seconds: 30)]);

/// One short wait, and no try after it.
const _oneRetry = RetrySettings(after: [Duration(milliseconds: 10)]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Set<String> openHere;
  late bool abroad;
  late bool home;
  late List<String> probed;
  late _Traces traces;
  late _Dedicated dedicated;
  late _Servers servers;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    openHere = {};
    abroad = true;
    home = true;
    probed = [];
    traces = _Traces();
    dedicated = _Dedicated();
    servers = _Servers();
  });

  ConnectFlow flow(
    VpnService vpn, {
    RetrySettings? retry = _longWait,
    PsiphonSettings? backup,
    PsiphonDevice? device,
  }) {
    final f = ConnectFlow(
      vpn: vpn,
      memory: PathMemory(),
      finder: PathFinder(
        read: (p) async {
          probed.add(p.pathKey);
          return openHere.contains(p.pathKey) ? _open : _closed;
        },
        internet: () async => abroad,
        home: () async => home,
        budget: const Duration(milliseconds: 300),
      ),
      reporter: VpnEventReporter(
        send: (_, _, _) async {},
        sendProbes: (_, _, _) async {},
        deviceId: () async => 'DEV-1',
        appVersion: () async => '2.4.2',
        platform: 'android',
        networkType: () async => 'mobile',
        queues: const [],
      ),
      ipv6: Ipv6Reach(route: () async => null),
      networkKey: () async => 'mobile',
      carrier: () async => null,
      checklist: () => ChecklistSettings(retry: retry),
      traces: traces,
      random: () => 0.5,
      networkSettle: const Duration(milliseconds: 10),
      attemptTimeout: const Duration(seconds: 2),
      answeredSince: (_) => false,
      psiphon: () => backup,
      psiphonDevice: () => device,
      android: () => true,
      tv: () => false,
    );
    addTearDown(f.cancel);
    return f;
  }

  Future<void> tap(
    _Vpn vpn,
    ConnectFlow f, {
    void Function(bool waiting)? onWaitingForOwn,
    bool Function()? stillWanted,
  }) => connectFromButton(
    activeServer(dedicated, servers),
    vpn: vpn,
    flow: f,
    dedicated: dedicated,
    servers: servers,
    onWaitingForOwn: onWaitingForOwn,
    stillWanted: stillWanted,
  );

  group('a tap with nothing on the card', () {
    test('asks for the servers, then searches, writes its trace and keeps '
        'trying', () async {
      final vpn = _Vpn({});
      final f = flow(vpn);
      final waits = <bool>[];
      expect(activeServer(dedicated, servers), isNull);

      await tap(vpn, f, onWaitingForOwn: waits.add);

      // The button showed busy while the servers were asked for.
      expect(waits, [true, false]);
      expect(dedicated.refreshes, 1);
      expect(servers.loads, 1);
      // A run of its own, which the backend gets as a tap.
      expect(traces.triggers, [TraceTrigger.tap]);
      expect(traces.started.single.outcome, TraceOutcome.allClosed);
      // Nothing to dial, and the tap waits to try again, as one whose
      // every door was closed does.
      expect(vpn.dialled, isEmpty);
      expect(f.stage, ConnectStage.waiting);
      expect(f.waitingAfter, ConnectStage.nothingOpen);
    });

    test('on a network whose way abroad is cut it says so and keeps '
        'trying', () async {
      abroad = false;
      final vpn = _Vpn({});
      final f = flow(vpn);

      await tap(vpn, f);

      expect(traces.started.single.outcome, TraceOutcome.cutOff);
      expect(f.stage, ConnectStage.waiting);
      expect(f.waitingAfter, ConnectStage.cutOff);
    });

    test('with no internet at all it says so and keeps trying', () async {
      abroad = false;
      home = false;
      final vpn = _Vpn({});
      final f = flow(vpn);

      await tap(vpn, f);

      expect(traces.started.single.outcome, TraceOutcome.noInternet);
      expect(f.stage, ConnectStage.waiting);
      expect(f.waitingAfter, ConnectStage.noInternet);
    });

    test('dials the servers of its own that arrive while it waits', () async {
      dedicated.onRefresh = (_) => dedicated.doors = [_hel];
      openHere = {_hel.pathKey};
      final vpn = _Vpn({_hel.pathKey});
      final f = flow(vpn);

      await tap(vpn, f);

      expect(vpn.dialled, [_hel.pathKey]);
      expect(f.stage, ConnectStage.done);
      expect(traces.triggers, [TraceTrigger.tap]);
    });

    test('dials a link the load puts on the card, after one wait', () async {
      servers.onLoad = () {
        servers.community = _links;
        servers.selected = _links[0];
      };
      openHere = {_links[0].pathKey};
      final vpn = _Vpn({_links[0].pathKey});
      final f = flow(vpn);

      await tap(vpn, f);

      expect(vpn.dialled, [_links[0].pathKey]);
      expect(f.stage, ConnectStage.done);
      // The wait for the servers ran once, not again for the link.
      expect(dedicated.refreshes, 1);
    });

    // The saved public list goes on screen at launch without selecting
    // anything (ServerState._readSavedCommunity). Until the fetch of the
    // list fails, which on a network that cuts our calls is every route's
    // timeout, the card was empty and the tap did nothing.
    test('checks a public list that is on screen with nothing selected, '
        'and the open link carries the tunnel', () async {
      servers.community = _links;
      openHere = {_links[1].pathKey};
      final vpn = _Vpn({_links[1].pathKey});
      final f = flow(vpn);
      expect(activeServer(dedicated, servers), isNull);

      await tap(vpn, f);

      expect(probed.take(2), [_links[0].pathKey, _links[1].pathKey]);
      expect(vpn.dialled, [_links[1].pathKey]);
      expect(f.stage, ConnectStage.done);
      // The card names the link, as a link the fallback found.
      expect(servers.selected, _links[1]);
      expect(servers.chosenByFallback, isTrue);
    });

    test('dials the backup network where the backend offers it after every '
        'door was closed', () async {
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

      await tap(vpn, f);

      expect(vpn.dialled, [_backupKey]);
      expect(f.stage, ConnectStage.done);
      expect(f.chosen, Server.psiphon);
      expect(traces.started.single.outcome, TraceOutcome.psiphon);
    });

    test('asks for the servers again before its next try, and dials them '
        'once they arrive', () async {
      // The first ask, during the tap's wait, brings nothing. The one
      // before the next try brings a door.
      dedicated.onRefresh = (n) {
        if (n >= 2) dedicated.doors = [_hel];
      };
      openHere = {_hel.pathKey};
      final vpn = _Vpn({_hel.pathKey});
      final f = flow(vpn, retry: _oneRetry);

      await tap(vpn, f);
      expect(f.stage, ConnectStage.waiting);

      await _until(() => f.stage == ConnectStage.done);
      expect(vpn.dialled, [_hel.pathKey]);
      expect(traces.triggers, [TraceTrigger.tap, TraceTrigger.retry]);
    });

    test('over the allowance asks whether it has refilled and searches '
        'nothing', () async {
      dedicated.blocked = true;
      final vpn = _Vpn({});
      final f = flow(vpn);

      await tap(vpn, f);
      await pumpEventQueue();

      expect(dedicated.refreshes, 1);
      expect(servers.loads, 0);
      expect(traces.started, isEmpty);
      expect(f.stage, ConnectStage.idle);
    });

    test('an allowance found spent during the wait ends the tap with no '
        'search', () async {
      dedicated.onRefresh = (_) => dedicated.blocked = true;
      final vpn = _Vpn({});
      final f = flow(vpn);

      await tap(vpn, f);

      expect(traces.started, isEmpty);
      expect(vpn.dialled, isEmpty);
      expect(f.stage, ConnectStage.idle);
    });

    test('a screen that went away during the wait starts no search', () async {
      final vpn = _Vpn({});
      final f = flow(vpn);

      await tap(vpn, f, stillWanted: () => false);

      expect(traces.started, isEmpty);
      expect(f.stage, ConnectStage.idle);
    });
  });

  group('on the home screen', () {
    const tunnel = MethodChannel('com.vpn.fortivavpn/tunnel');
    const statusChannel = EventChannel('com.vpn.fortivavpn/tunnel/status');

    setUp(() {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(tunnel, (call) async {
        return call.method == 'getStatus' ? 'disconnected' : null;
      });
      messenger.setMockStreamHandler(
        statusChannel,
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
    });

    tearDown(() {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(tunnel, null);
      messenger.setMockStreamHandler(statusChannel, null);
    });

    testWidgets('a tap with nothing on the card shows the wait, then the '
        'search, then says it keeps trying', (tester) async {
      final vpn = _Vpn({});
      late ConnectFlow f;
      dedicated.hold = Completer<void>();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<DedicatedState>.value(value: dedicated),
            ChangeNotifierProvider<ServerState>.value(value: servers),
            ChangeNotifierProvider<VpnService>.value(value: vpn),
            ChangeNotifierProvider<ConnectFlow>(create: (_) => f = flow(vpn)),
            ChangeNotifierProvider<LocaleState>(create: (_) => LocaleState()),
          ],
          child: MaterialApp(
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            locale: const Locale('en'),
            home: const HomeScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      // The status line and the server card.
      expect(find.text('Setting up your server'), findsNWidgets(2));

      await tester.tap(find.byType(PowerButton));
      await tester.pump();

      // Up to 2.4.2 the line went straight back to "Setting up your
      // server", and nothing else happened.
      expect(find.text('Getting your servers'), findsOneWidget);
      // Only the card still says it.
      expect(find.text('Setting up your server'), findsOneWidget);

      // The servers do not come: the search runs once the wait is over.
      await tester.pump(ownServersWait);
      for (var i = 0; i < 20 && f.stage != ConnectStage.waiting; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(f.stage, ConnectStage.waiting);
      expect(traces.triggers, [TraceTrigger.tap]);
      expect(
        find.text('Every path is blocked right now. Trying again soon.'),
        findsOneWidget,
      );
      expect(find.text('Setting up your server'), findsOneWidget);

      // A tap stops the wait for the next try.
      await tester.tap(find.byType(PowerButton));
      await tester.pump();
      expect(f.isBusy, isFalse);

      dedicated.hold!.complete();
      f.cancel();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  });
}
