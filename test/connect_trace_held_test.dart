import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/app_config_state.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/data/models/app_config.dart';
import 'package:fortiva_vpn/data/models/checklist_settings.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/services/connect_trace.dart';
import 'package:fortiva_vpn/services/ipv6_reach.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/path_memory.dart';
import 'package:fortiva_vpn/services/report_queue.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/utils/standby_doors.dart';
import 'package:fortiva_vpn/utils/tls_fragment.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The trace of a tap made before the first config.
///
/// The trace was off until a config turned it on, so a new phone's first
/// tap, made before /app/config answered, left no trace. Now the trace of
/// such a tap is held on the phone, and the first config sends it when it
/// turns the trace on and drops it otherwise.
Server own(String host, String door) => Server.fromDedicatedPath(
  uri:
      'vless://u@$host:8443?type=tcp&security=reality'
      '&sni=www.samsung.com&pbk=key#Row13',
  door: door,
  doorLabel: door,
  serverId: 13,
);

final closedDoor = own('203.0.113.226', 'tcp-reality');
final openDoor = own('203.0.113.227', 'tcp-reality-b');
final paths = [closedDoor, openDoor];

const open = DoorOutcome(ms: 120, tcpMs: 40, phase: 'ok');
const closed = DoorOutcome(
  ms: -1,
  error: 'tcp timeout; no answer in 3000 ms',
  phase: 'tcp',
);

/// A tunnel that comes up through the doors in [works] and fails through
/// the rest, once [hold] completes. A [hold] that never completes is a
/// dial that never settles.
class _FakeVpn extends VpnService {
  _FakeVpn({this.works = const {}, this.hold})
    : super(
        events: VpnEventReporter(send: (_, _, _) async {}, queues: const []),
      );

  final Set<String> works;
  final Future<void>? hold;

  /// Completes when the first dial starts.
  final firstDial = Completer<void>();

  VpnStatus _fakeStatus = VpnStatus.disconnected;

  @override
  VpnStatus get status => _fakeStatus;

  @override
  bool get isConnected => _fakeStatus == VpnStatus.connected;

  @override
  bool get isConnecting => _fakeStatus == VpnStatus.connecting;

  @override
  bool get isVerifying => false;

  @override
  Future<void> connect(
    Server server, {
    String? attemptId,
    List<Server> standby = const [],
    LinkSource? source,
  }) async {
    _fakeStatus = VpnStatus.connecting;
    notifyListeners();
    if (!firstDial.isCompleted) firstDial.complete();
    await hold;
    await Future.delayed(const Duration(milliseconds: 2));
    _fakeStatus = works.contains(server.pathKey)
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

Future<AppConfig> unreachable() async => throw Exception('no route');

/// A config whose `connect_trace` block is [connectTrace], or that has none.
AppConfig configWith(Map<String, dynamic>? connectTrace) => AppConfig.fromJson({
  'privacy_policy_url': 'https://example.com/privacy',
  'terms_of_service_url': 'https://example.com/terms',
  'eula_url': 'https://example.com/eula',
  'support_email': 'support@example.com',
  'force_update': {
    for (final os in ['ios', 'android'])
      os: {
        'latest_version': '1.0.0',
        'minimum_version': '1.0.0',
        'update_url': 'https://example.com/update',
      },
  },
  'feature_flags': {'tls_fragment': ''},
  'connect_trace': ?connectTrace,
});

/// A step as (door, result, reason), for comparing.
typedef Step = (String, String, String?);

List<Step> shape(List<dynamic> steps) => [
  for (final s in steps.cast<Map>())
    (s['door'] as String, s['result'] as String, s['reason'] as String?),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late List<Map<String, dynamic>> posts;
  late ReportQueue queue;
  late DateTime now;

  void resetStatics() {
    ConnectTraces.enabled = null;
    TlsFragment.spec = TlsFragment.builtIn;
    ChecklistSettings.current = null;
    StandbyDoors.enabled = false;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    ReportQueue.resetForTest();
    resetStatics();
    now = DateTime.now();
    posts = [];
    queue = ReportQueue.connectTraces(
      post: (path, body) async {
        expect(path, '/api/v1/devices/DEV-1/connect-traces');
        posts.add((jsonDecode(jsonEncode(body)) as Map).cast());
      },
      deviceId: () async => 'DEV-1',
      register: () async {},
    );
  });

  tearDown(resetStatics);

  /// Traces that follow ConnectTraces.enabled, as the app's do, on the
  /// clock [now].
  ConnectTraces traces() => ConnectTraces(
    queue: queue,
    networkType: () async => 'wifi',
    linkFacts: () async => const {'transport': 'wifi'},
    clock: () => now,
    saveEvery: Duration.zero,
  );

  ConnectFlow flow(_FakeVpn vpn) => ConnectFlow(
    vpn: vpn,
    memory: PathMemory(),
    finder: PathFinder(
      read: (p) async {
        await Future.delayed(const Duration(milliseconds: 20));
        return p == openDoor ? open : closed;
      },
      internet: () async => true,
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
    ipv6: Ipv6Reach(route: () async => false),
    networkKey: () async => 'wifi',
    carrier: () async => null,
    traces: traces(),
    attemptTimeout: const Duration(hours: 1),
  );

  /// A launch whose fetch answers [fetch].
  AppConfigState config(Future<AppConfig> Function() fetch) =>
      AppConfigState(fetch: fetch, retryGaps: const [], connectTraces: traces);

  /// The traces held now, each the list of its parts.
  List<List<Map<String, dynamic>>> held() =>
      ConnectTraces.heldTraces(prefs.get(ConnectTraces.heldKey), now: now);

  List<String> heldIds() => [
    for (final t in held()) t.first['attempt_id'] as String,
  ];

  /// Every item sent, in the order sent.
  List<Map<String, dynamic>> sent() => [
    for (final body in posts)
      for (final item in body['items'] as List) (item as Map).cast(),
  ];

  /// A tap of the connect button that connects through [openDoor] after a
  /// failed check of [closedDoor], and its attempt id.
  Future<String> tap() async {
    final f = flow(_FakeVpn(works: {openDoor.pathKey}));
    await f.connect(paths);
    expect(f.stage, ConnectStage.done);
    await until(() => held().isNotEmpty);
    await pumpEventQueue();
    return held().last.first['attempt_id'] as String;
  }

  /// A traced tap with the attempt id [id], held at once.
  Future<void> heldTap(String id) async {
    final t = traces();
    final trace = t.start(id)!
      ..add(
        closedDoor,
        TraceStage.checklist,
        TraceResult.fail,
        reason: TraceReason.tcp,
        ms: 3004,
        began: DateTime.now(),
      )
      ..end(TraceOutcome.allClosed);
    await t.clearOpen(trace);
    await t.send(trace);
  }

  /// The next launch: the phone storage as it was written, read afresh.
  Future<void> restart() async {
    final kept = {for (final key in prefs.getKeys()) key: prefs.get(key)!};
    SharedPreferences.setMockInitialValues(kept);
    prefs = await SharedPreferences.getInstance();
    ReportQueue.resetForTest();
    ConnectTraces.enabled = null;
  }

  test('a tap before any config, then a config with the trace on: one trace '
      'goes, with its steps', () async {
    final id = await tap();
    expect(posts, isEmpty);
    expect(heldIds(), [id]);

    await config(() async => configWith({'enabled': true})).load();
    await until(() => posts.isNotEmpty);
    await pumpEventQueue();

    expect(ConnectTraces.enabled, isTrue);
    final item = sent().single;
    expect(item['attempt_id'], id);
    expect(item['part'], 0);
    expect(item['outcome'], 'connected');
    expect(item['chosen'], '13:tcp-reality-b');
    expect(item['trigger'], 'tap');
    expect(item['network_type'], 'wifi');
    expect(shape(item['steps'] as List), [
      ('13:tcp-reality', 'fail', 'tcp'),
      ('13:tcp-reality-b', 'ok', null),
      ('13:tcp-reality-b', 'ok', null),
    ]);
    expect(prefs.containsKey(ConnectTraces.heldKey), isFalse);
    expect(await queue.pending(), isEmpty);
  });

  test('a tap before any config, then a config with the trace off: nothing '
      'goes, and nothing is held', () async {
    for (final off in [
      null,
      const {'enabled': false},
    ]) {
      await tap();
      expect(held(), hasLength(1));

      await config(() async => configWith(off)).load();
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(ConnectTraces.enabled, isFalse);
      expect(prefs.containsKey(ConnectTraces.heldKey), isFalse);
      expect(posts, isEmpty);
      expect(await queue.pending(), isEmpty);
      ConnectTraces.enabled = null;
    }
  });

  test('with sharing off nothing is held, and turning it off drops what '
      'is held', () async {
    await prefs.setBool(VpnEventReporter.sharePrefKey, false);
    await heldTap('no-sharing');
    expect(prefs.containsKey(ConnectTraces.heldKey), isFalse);

    await VpnEventReporter.setSharing(true);
    await heldTap('held-then-sharing-off');
    expect(heldIds(), ['held-then-sharing-off']);
    await VpnEventReporter.setSharing(false);
    expect(prefs.containsKey(ConnectTraces.heldKey), isFalse);

    await config(() async => configWith({'enabled': true})).load();
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(posts, isEmpty);
  });

  test('a config with the trace on drops what is held while sharing is '
      'off', () async {
    await heldTap('held');
    // Set straight, the way an older build left it, without the drop.
    await prefs.setBool(VpnEventReporter.sharePrefKey, false);

    await config(() async => configWith({'enabled': true})).load();
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(prefs.containsKey(ConnectTraces.heldKey), isFalse);
    expect(posts, isEmpty);
  });

  test('a fourth held trace drops the oldest, and the three left go oldest '
      'first', () async {
    for (final id in ['tap-1', 'tap-2', 'tap-3', 'tap-4']) {
      await heldTap(id);
    }
    expect(heldIds(), ['tap-2', 'tap-3', 'tap-4']);

    ConnectTraces.enabled = true;
    await traces().releaseHeld();

    expect(
      [for (final i in sent()) i['attempt_id']],
      ['tap-2', 'tap-3', 'tap-4'],
    );
    expect(prefs.containsKey(ConnectTraces.heldKey), isFalse);
  });

  test(
    'a held trace whose tap began more than 24 hours ago is dropped',
    () async {
      final began = now;
      await heldTap('old');
      now = began.add(const Duration(hours: 23));
      await heldTap('newer');
      expect(heldIds(), ['old', 'newer']);

      now = began.add(const Duration(hours: 24, minutes: 1));
      expect(heldIds(), ['newer']);
      ConnectTraces.enabled = true;
      await traces().releaseHeld();

      expect([for (final i in sent()) i['attempt_id']], ['newer']);
      expect(prefs.containsKey(ConnectTraces.heldKey), isFalse);
    },
  );

  test('an app restart between the tap and the config keeps the held '
      'trace, and a launch whose fetch fails sends nothing', () async {
    final id = await tap();
    expect(heldIds(), [id]);

    await restart();
    await config(unreachable).load();
    await pumpEventQueue();
    expect(ConnectTraces.enabled, isNull);
    expect(heldIds(), [id]);
    expect(posts, isEmpty);

    await restart();
    await config(() async => configWith({'enabled': true})).load();
    await until(() => posts.isNotEmpty);
    await pumpEventQueue();
    expect(sent().single['attempt_id'], id);
    expect(prefs.containsKey(ConnectTraces.heldKey), isFalse);
  });

  test('a run the app was closed in before any config is held at the next '
      'launch, not queued, and goes as abandoned once a config turns the '
      'trace on', () async {
    final vpn = _FakeVpn(hold: Completer<void>().future);
    final f = flow(vpn);
    final run = f.connect(paths);
    await vpn.firstDial.future;
    await until(() {
      final raw = prefs.getString(ConnectTraces.openKey);
      return raw != null && (jsonDecode(raw)['steps'] as List).length == 2;
    });
    final id = jsonDecode(
      prefs.getString(ConnectTraces.openKey)!,
    )['attempt_id'];
    // The app is closed here, and the run never ends.
    addTearDown(() async {
      f.cancel();
      await run;
    });

    await restart();
    await config(unreachable).load();
    await until(() => held().isNotEmpty);
    await pumpEventQueue();
    expect(prefs.containsKey(ConnectTraces.openKey), isFalse);
    expect(await queue.pending(), isEmpty);
    expect(posts, isEmpty);
    expect(heldIds(), [id]);

    await config(() async => configWith({'enabled': true})).load();
    await until(() => posts.isNotEmpty);
    final item = sent().single;
    expect(item['attempt_id'], id);
    expect(item['outcome'], 'abandoned');
    expect(shape(item['steps'] as List), [
      ('13:tcp-reality', 'fail', 'tcp'),
      ('13:tcp-reality-b', 'ok', null),
    ]);
  });

  test('a config that turns the trace on while a tap runs: its trace goes '
      'at once, the usual way', () async {
    final t = traces();
    final trace = t.start('during')!..end(TraceOutcome.allClosed);
    ConnectTraces.enabled = true;
    await t.clearOpen(trace);
    await t.send(trace);

    expect(sent().single['attempt_id'], 'during');
    expect(prefs.containsKey(ConnectTraces.heldKey), isFalse);
  });

  test('a held trace keeps at most four uploads of steps, the newest '
      'checks kept', () async {
    final t = traces();
    final trace = t.start('long')!;
    final from = DateTime.now();
    for (var i = 0; i < 300; i++) {
      trace.add(
        own('203.0.113.10', 'd$i'),
        TraceStage.checklist,
        TraceResult.fail,
        reason: TraceReason.tcp,
        ms: 100,
        began: from.add(Duration(milliseconds: 10 * i)),
      );
    }
    trace.end(TraceOutcome.allClosed);
    await t.clearOpen(trace);
    await t.send(trace);

    final parts = held().single;
    expect(parts.length, lessThanOrEqualTo(ConnectTraces.openParts));
    expect(parts.length, greaterThan(1));
    for (final part in parts) {
      expect(part['attempt_id'], 'long');
      expect(part['outcome'], 'all_closed');
      expect(
        ReportQueue.uploadBytes([part]),
        lessThanOrEqualTo(VpnEventReporter.probeUploadBytes),
      );
    }
    expect(parts.map((p) => p['part']), [
      for (var i = 0; i < parts.length; i++) i,
    ]);
    final steps = [for (final p in parts) ...p['steps'] as List];
    expect((steps.last as Map)['door'], '13:d299');
    expect(steps.length, lessThan(300));
  });

  test('a held list that cannot be read is dropped at the next hold', () async {
    await prefs.setString(ConnectTraces.heldKey, '{not json');
    expect(held(), isEmpty);
    await heldTap('after');
    expect(heldIds(), ['after']);
  });
}
