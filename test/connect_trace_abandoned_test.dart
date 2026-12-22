import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/app_config_state.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/data/models/app_config.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/services/connect_trace.dart';
import 'package:fortiva_vpn/services/ipv6_reach.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/path_memory.dart';
import 'package:fortiva_vpn/services/report_queue.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The trace of a run the app was closed in.
///
/// A trace went from the run's finally block, so a tap the user swiped the
/// app away in, or one the system ended, left no record, and we could not
/// tell how long people wait before they give up. Now a copy of the
/// running trace is kept on the phone, and the next launch files it with
/// the outcome "abandoned" and the time its last step ended.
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

/// A trace that is on, which calls [onClear] each time a run's copy is
/// cleared.
class _Watched extends ConnectTraces {
  _Watched({required super.queue, required this.onClear})
    : super(
        enabled: () => true,
        networkType: () async => 'wifi',
        linkFacts: () async => const {'transport': 'wifi'},
        saveEvery: Duration.zero,
      );

  final void Function() onClear;

  @override
  Future<void> clearOpen(ConnectTrace trace) {
    onClear();
    return super.clearOpen(trace);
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

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    ReportQueue.resetForTest();
    ConnectTraces.enabled = false;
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

  tearDown(() => ConnectTraces.enabled = false);

  ConnectTraces traces({
    bool Function()? on,
    Duration saveEvery = Duration.zero,
  }) => ConnectTraces(
    queue: queue,
    enabled: on ?? () => true,
    networkType: () async => 'wifi',
    linkFacts: () async => const {'transport': 'wifi'},
    saveEvery: saveEvery,
  );

  /// Every door check takes a moment, so the steps have a time.
  ConnectFlow flow(_FakeVpn vpn, ConnectTraces traces) => ConnectFlow(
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
    traces: traces,
    attemptTimeout: const Duration(hours: 1),
  );

  /// The copy kept on the phone now, or null.
  Map<String, dynamic>? copy() {
    final raw = prefs.getString(ConnectTraces.openKey);
    return raw == null ? null : (jsonDecode(raw) as Map).cast();
  }

  int stepsKept() => (copy()?['steps'] as List?)?.length ?? 0;

  /// Every item sent, in the order sent.
  List<Map<String, dynamic>> sent() => [
    for (final body in posts)
      for (final item in body['items'] as List) (item as Map).cast(),
  ];

  /// Stops [f] after the test and waits for its run to end, so nothing
  /// it still does lands in the next test.
  void endAfter(ConnectFlow f, Future<void> tap) => addTearDown(() async {
    f.cancel();
    await tap;
    await pumpEventQueue();
  });

  test('a run the app was closed in mid-search: the next launch queues its '
      'trace once, as abandoned, with its steps and when the last one '
      'ended', () async {
    final vpn = _FakeVpn(hold: Completer<void>().future);
    final f = flow(vpn, traces());
    final tap = f.connect(paths);
    endAfter(f, tap);
    await vpn.firstDial.future;
    // Two steps landed, and the dial of the open door never settles: the
    // app is closed here, and the run never ends.
    await until(() => stepsKept() == 2);
    final kept = copy()!;
    expect(f.stage, ConnectStage.connecting);
    expect(posts, isEmpty);

    // The next launch reads the same phone storage.
    await traces().fileAbandoned();

    final items = sent();
    expect(items, hasLength(1));
    final item = items.single;
    expect(item['attempt_id'], kept['attempt_id']);
    expect(item['part'], 0);
    expect(item['outcome'], 'abandoned');
    expect(item['chosen'], isNull);
    expect(item['trigger'], 'tap');
    expect(item['network_type'], 'wifi');
    expect(item['transport'], 'wifi');
    expect(shape(item['steps'] as List), [
      ('13:tcp-reality', 'fail', 'tcp'),
      ('13:tcp-reality-b', 'ok', null),
    ]);
    final ends = [
      for (final s in (item['steps'] as List).cast<Map>())
        (s['at'] as int) + (s['ms'] as int),
    ];
    expect(item['last_ms'], ends.reduce((a, b) => a > b ? a : b));
    expect(item['last_ms'], greaterThanOrEqualTo(120));
    expect(prefs.containsKey(ConnectTraces.openKey), isFalse);
    expect(await queue.pending(), isEmpty);

    // Filed once: another read finds nothing.
    await traces().fileAbandoned();
    expect(sent(), hasLength(1));
  });

  test('a run that ends leaves no copy, and its trace goes as it '
      'ended', () async {
    final dial = Completer<void>();
    final vpn = _FakeVpn(works: {openDoor.pathKey}, hold: dial.future);
    final f = flow(vpn, traces());
    final tap = f.connect(paths);
    endAfter(f, tap);
    await vpn.firstDial.future;
    // The copy is kept while the run goes.
    await until(() => stepsKept() == 2);

    dial.complete();
    await tap;
    await until(() => posts.isNotEmpty);
    await pumpEventQueue();

    expect(f.stage, ConnectStage.done);
    expect(prefs.containsKey(ConnectTraces.openKey), isFalse);
    final item = sent().single;
    expect(item['outcome'], 'connected');
    // The wire of a trace that ended is as it was.
    expect(item.containsKey('last_ms'), isFalse);

    await traces().fileAbandoned();
    expect(sent(), hasLength(1));
  });

  test('a stop the user pressed stays stopped: the copy goes at the stop, '
      'before the run gets to its end, and the next launch files '
      'nothing', () async {
    late ConnectFlow f;
    // For each clear, whether the run had ended by then.
    final endedAtClear = <bool>[];
    final t = _Watched(
      queue: queue,
      onClear: () => endedAtClear.add(
        f.recentTaps.toContext().first.containsKey('outcome'),
      ),
    );
    final vpn = _FakeVpn(hold: Completer<void>().future);
    f = flow(vpn, t);
    final tap = f.connect(paths);
    await vpn.firstDial.future;
    await until(() => stepsKept() == 2);

    f.stop();
    // Had the app been closed now, nothing would be filed as abandoned.
    expect(endedAtClear, [false]);
    await pumpEventQueue();
    expect(prefs.containsKey(ConnectTraces.openKey), isFalse);
    await tap;
    await until(() => posts.isNotEmpty);
    await pumpEventQueue();

    expect(sent().single['outcome'], 'stopped');
    expect(prefs.containsKey(ConnectTraces.openKey), isFalse);
    await traces().fileAbandoned();
    expect(sent(), hasLength(1));
  });

  test('a run with the trace off keeps only its outcome and leaves no '
      'copy', () async {
    final vpn = _FakeVpn(hold: Completer<void>().future);
    final f = flow(vpn, traces(on: () => false));
    final tap = f.connect(paths);
    await vpn.firstDial.future;
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(prefs.containsKey(ConnectTraces.openKey), isFalse);

    f.cancel();
    await tap;
    await pumpEventQueue();
    expect(prefs.containsKey(ConnectTraces.openKey), isFalse);
    expect(f.recentTaps.toContext().single['outcome'], 'stopped');
    expect(posts, isEmpty);
  });

  test('the end of a run that kept only its outcome leaves the copy of a '
      'run still going, which goes when that run ends', () async {
    var on = true;
    final t = traces(on: () => on);
    final earlier = t.start('earlier-run')!;
    await until(() => copy() != null);
    // The earlier run never got to its end, and the backend turned the
    // trace off meanwhile.
    on = false;
    await t.clearOpen(
      ConnectTrace.outcomeOnly(attemptId: 'later', startedAt: DateTime.now()),
    );
    expect(copy(), isNotNull, reason: 'the earlier run still keeps it');

    await t.clearOpen(earlier);
    expect(prefs.containsKey(ConnectTraces.openKey), isFalse);
  });

  group('at the next launch', () {
    /// A copy a run of the last launch left.
    Future<void> leftOpen() async {
      final t = traces();
      t
          .start('left-open')!
          .add(
            closedDoor,
            TraceStage.checklist,
            TraceResult.fail,
            reason: TraceReason.tcp,
            ms: 3004,
            began: DateTime.now(),
          );
      await until(() => stepsKept() == 1);
    }

    AppConfigState config() => AppConfigState(
      fetch: unreachable,
      retryGaps: const [],
      connectTraces: () => ConnectTraces(queue: queue),
    );

    test('with the trace on as the last config left it, the copy goes as '
        'abandoned, once the trace is put back on', () async {
      await leftOpen();
      await prefs.setBool(AppConfigState.connectTraceKey, true);

      await config().load();
      await until(() => posts.isNotEmpty);

      expect(ConnectTraces.enabled, isTrue);
      final item = sent().single;
      expect(item['attempt_id'], 'left-open');
      expect(item['outcome'], 'abandoned');
      expect(item['last_ms'], greaterThanOrEqualTo(3004));
      expect(prefs.containsKey(ConnectTraces.openKey), isFalse);
    });

    test('with the trace off, the copy is removed and nothing is '
        'sent', () async {
      await leftOpen();

      await config().load();
      await pumpEventQueue();

      expect(ConnectTraces.enabled, isFalse);
      expect(prefs.containsKey(ConnectTraces.openKey), isFalse);
      expect(posts, isEmpty);
      expect(await queue.pending(), isEmpty);
    });

    test('with sharing off, the copy is removed and nothing is '
        'sent', () async {
      await leftOpen();
      await prefs.setBool(AppConfigState.connectTraceKey, true);
      await prefs.setBool(VpnEventReporter.sharePrefKey, false);

      await config().load();
      await pumpEventQueue();

      expect(prefs.containsKey(ConnectTraces.openKey), isFalse);
      expect(posts, isEmpty);
    });

    test('a later load of the same launch leaves the copy of a run of '
        'this launch alone', () async {
      await prefs.setBool(AppConfigState.connectTraceKey, true);
      final state = config();
      await state.load();
      await pumpEventQueue();

      // A run of this launch keeps its copy, and the app comes back to
      // the foreground with a stale config.
      await leftOpen();
      await state.load();
      await pumpEventQueue();

      expect(copy()?['attempt_id'], 'left-open');
      expect(posts, isEmpty);
    });

    test('a copy of a tap that began longer ago than a trace waits in the '
        'queue is removed and not sent', () async {
      Future<void> leftAt(DateTime began) async {
        final t = ConnectTraces(
          queue: queue,
          enabled: () => true,
          networkType: () async => 'wifi',
          linkFacts: () async => const {'transport': 'wifi'},
          clock: () => began,
          saveEvery: Duration.zero,
        );
        t.start('began-${began.millisecondsSinceEpoch}');
        await until(() => copy() != null);
      }

      final now = DateTime.now();
      await leftAt(now.subtract(const Duration(hours: 13)));
      await traces().fileAbandoned();
      expect(prefs.containsKey(ConnectTraces.openKey), isFalse);
      expect(posts, isEmpty);

      await leftAt(now.subtract(const Duration(hours: 11)));
      await traces().fileAbandoned();
      expect(prefs.containsKey(ConnectTraces.openKey), isFalse);
      expect(sent().single['outcome'], 'abandoned');
    });

    test('a copy that cannot be read is removed and nothing is '
        'sent', () async {
      await prefs.setString(ConnectTraces.openKey, '{not json');
      await traces().fileAbandoned();
      expect(prefs.containsKey(ConnectTraces.openKey), isFalse);
      expect(posts, isEmpty);
    });
  });

  group('the copy', () {
    test('is written at most once every saveEvery, and a change is in it '
        'by the end of that time', () async {
      final t = traces(saveEvery: const Duration(seconds: 1));
      final trace = t.start('throttled')!;
      await until(() => copy() != null);
      final first = DateTime.now();
      expect(stepsKept(), 0);

      for (var i = 0; i < 3; i++) {
        trace.add(
          closedDoor,
          TraceStage.checklist,
          TraceResult.fail,
          reason: TraceReason.tcp,
          ms: 100,
          began: DateTime.now(),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(stepsKept(), 0);

      await until(() => stepsKept() == 3);
      expect(
        DateTime.now().difference(first),
        greaterThanOrEqualTo(const Duration(milliseconds: 900)),
      );
      await t.clearOpen(trace);
    });

    test('is not written while the user has sharing off', () async {
      await prefs.setBool(VpnEventReporter.sharePrefKey, false);
      final t = traces();
      final trace = t.start('no-sharing')!;
      trace.add(closedDoor, TraceStage.checklist, TraceResult.fail, ms: 10);
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(prefs.containsKey(ConnectTraces.openKey), isFalse);
      await t.clearOpen(trace);
    });

    /// [count] steps, the ones [skippedAt] says skipped and the rest
    /// failed checks 10 ms apart, door "13:d<i>" for step i.
    Future<(List<dynamic>, String)> manySteps(
      int count,
      bool Function(int i) skippedAt,
    ) async {
      final t = traces();
      final trace = t.start('many')!;
      final from = DateTime.now();
      for (var i = 0; i < count; i++) {
        final door = own('203.0.113.10', 'd$i');
        if (skippedAt(i)) {
          trace.add(
            door,
            TraceStage.lastPass,
            TraceResult.skipped,
            reason: TraceReason.budget,
          );
        } else {
          trace.add(
            door,
            TraceStage.checklist,
            TraceResult.fail,
            reason: TraceReason.tcp,
            ms: 100,
            began: from.add(Duration(milliseconds: 10 * i)),
          );
        }
      }
      await until(() => copy() != null);
      final raw = prefs.getString(ConnectTraces.openKey)!;
      await t.clearOpen(trace);
      return (jsonDecode(raw)['steps'] as List, raw);
    }

    List<int> numbers(List<dynamic> steps) => [
      for (final s in steps.cast<Map>())
        int.parse((s['door'] as String).split(':d').last),
    ];

    void fitsFourUploads(String raw) {
      final items = ConnectTraces.abandonedItems(raw);
      expect(items.length, lessThanOrEqualTo(ConnectTraces.openParts));
      for (final item in items) {
        expect(
          ReportQueue.uploadBytes([item]),
          lessThanOrEqualTo(VpnEventReporter.probeUploadBytes),
        );
      }
    }

    test('of 500 steps holds four uploads: the skipped steps go first, '
        'then the oldest', () async {
      final (steps, raw) = await manySteps(500, (i) => i.isEven);

      fitsFourUploads(raw);
      final kept = numbers(steps);
      // Every skipped step went, and the newest failed checks stayed, in
      // order.
      expect(kept.every((i) => i.isOdd), isTrue);
      expect(kept.last, 499);
      expect(kept, [
        for (var i = 499 - 2 * (kept.length - 1); i < 500; i += 2) i,
      ]);
      expect(kept.length, greaterThan(10));
      // last_ms is the run's, not the copy's: 499 checks 10 ms apart, the
      // last one 100 ms long.
      expect(jsonDecode(raw)['last_ms'], 4990 + 100);
    });

    test('keeps every failed check when leaving out the oldest skipped '
        'steps is enough', () async {
      // 20 failed checks first, then 480 skipped steps.
      final (steps, raw) = await manySteps(500, (i) => i >= 20);

      fitsFourUploads(raw);
      final kept = numbers(steps);
      expect(kept.take(20), [for (var i = 0; i < 20; i++) i]);
      final skipped = kept.skip(20).toList();
      expect(skipped, isNotEmpty);
      // The newest skipped steps, in order.
      expect(skipped, [for (var i = 500 - skipped.length; i < 500; i++) i]);
      // One more would not fit.
      final head = (jsonDecode(raw) as Map).cast<String, dynamic>();
      final items = ConnectTraces.abandonedItems(
        jsonEncode({
          ...head,
          'steps': [
            {
              'door': '13:d${skipped.first - 1}',
              'kind': 'a',
              'stage': 'last_pass',
              'result': 'skipped',
              'reason': 'budget',
              'ms': null,
            },
            ...head['steps'] as List,
          ],
        }),
      );
      expect(items.length, greaterThan(ConnectTraces.openParts));
    });

    test('a run of a few steps keeps them all', () async {
      final (steps, raw) = await manySteps(6, (i) => i == 2);
      expect(numbers(steps), [0, 1, 2, 3, 4, 5]);
      expect(ConnectTraces.abandonedItems(raw), hasLength(1));
    });
  });

  test('the trace of a run that ended has no last_ms on the wire, and an '
      'abandoned one says abandoned', () async {
    final trace = ConnectTrace(attemptId: 'a', startedAt: DateTime.now())
      ..add(closedDoor, TraceStage.checklist, TraceResult.fail, ms: 5)
      ..end(TraceOutcome.allClosed);
    final items = await trace.items();
    expect(items.single.containsKey('last_ms'), isFalse);
    expect(TraceOutcome.abandoned.wire, 'abandoned');
  });
}
