import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/local_socks.dart';
import 'package:fortiva_vpn/services/app_keeper_beat.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/core/state/stall_recovery.dart';
import 'package:fortiva_vpn/data/models/stall_watch_settings.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/keeper.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/path_memory.dart';
import 'package:fortiva_vpn/services/stall_watch.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The heartbeat the keeper's job asks the app's own engine for, while an
/// activity shows it and Android has held the app's timers (issue #582):
/// AppKeeperBeat on its channel, and VpnService.beatNow. The job's beat and
/// the app's timer never both send one for the same period, and every byte
/// read goes on exactly one beat.

class _Beat {
  _Beat(
    this.attemptId,
    this.door,
    this.serverHost,
    this.diag,
    this.up,
    this.down,
  );
  final String? attemptId;
  final String? door;
  final String? serverHost;
  final Map<String, dynamic>? diag;
  final int? up;
  final int? down;
}

class _Reporter extends VpnEventReporter {
  _Reporter() : super(send: (_, _, _) async {});

  final beats = <_Beat>[];
  int flushes = 0;

  /// The diag of each drop.
  final drops = <Map<String, dynamic>?>[];

  /// Beats, drops and sends, in order.
  final log = <String>[];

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
    if (type == VpnEventType.dropped) {
      drops.add(diag);
      log.add('dropped');
      return;
    }
    if (type != VpnEventType.heartbeat) return;
    beats.add(_Beat(attemptId, door, serverHost, diag, bytesUp, bytesDown));
    log.add('beat');
  }

  /// What a send does besides being counted, such as our API answering.
  Future<void> Function()? onFlush;

  @override
  Future<void> flush() async {
    flushes++;
    log.add('flush');
    await onFlush?.call();
  }
}

/// The door memory, listing each failure it counts, as `network door`.
class _CountedMemory extends PathMemory {
  final failures = <String>[];

  @override
  Future<void> markFailed(String network, String pathKey) {
    failures.add('$network $pathKey');
    return super.markFailed(network, pathKey);
  }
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

/// A diagnosis that takes as long as the test says: the checks a dead
/// tunnel's drop waits for (VpnService._reportStall).
class _HeldDiagnostics extends _NoDiagnostics {
  final done = Completer<Map<String, dynamic>>();

  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) => done.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const tunnel = MethodChannel('fortiva/tunnel');
  const statusChannel = EventChannel('fortiva/tunnel/status');
  const beatChannel = MethodChannel(AppKeeperBeat.channelName);
  const codec = StandardMethodCodec();

  /// The attempt the app saved for a reopen over its tunnel (made up).
  const attempt = '0b7e4c1a-5d2f-4e8a-9c3b-6a1d2e3f4a5b';
  final saved = <String, Object>{
    'vpn_connected_server_id': 'dedicated-h.example:443',
    'vpn_connected_server_name': 'h.example',
    'vpn_connected_start_time': DateTime.utc(2026, 12, 23, 9).toIso8601String(),
    'vpn_connected_attempt': jsonEncode({
      'attempt_id': attempt,
      'door': 'ws-tls',
      'server_host': 'h.example',
      'door_index': 0,
    }),
  };

  late List<MethodCall> calls;

  /// The answers to reads asked as the heartbeat, and to every other read,
  /// in order. An empty list answers null: no reading. With [nothingRead],
  /// an empty [otherReads] answers a reading of nothing sent and nothing
  /// back, as a running tunnel does.
  late List<Map<String, Object?>> beatReads;
  late List<Map<String, Object?>> otherReads;
  var nothingRead = false;

  /// When set, the next read asked as the heartbeat waits for it.
  Completer<Map<String, Object?>?>? heldBeatRead;

  /// Whether the watch's download check (throughputSample) gets all its
  /// bytes. No sample comes otherwise. [downloadAnswers] answer first, in
  /// order.
  var downloadPasses = false;
  late List<FutureOr<bool>> downloadAnswers;
  late _Reporter reporter;
  late DateTime clock;

  Map<String, Object?> stats(int up, int down) => {
    'bytes_up': up,
    'bytes_down': down,
    'network': 'mobile',
  };

  /// A reading on a phone with no network at all.
  Map<String, Object?> noNetwork(int up, int down) => {
    ...stats(up, down),
    'network': 'none',
  };

  Iterable<MethodCall> reads() => calls.where((c) => c.method == 'tunnelStats');

  Iterable<MethodCall> beatReadCalls() =>
      reads().where((c) => c.arguments is Map && c.arguments['beat'] == true);

  /// How many download checks of the watch ran.
  int downloads() => calls.where((c) => c.method == 'throughputSample').length;

  /// Timers the service starts and dispose does not stop (a status poll
  /// two seconds on), cancelled after each test.
  final timers = <Timer>[];

  VpnService newService({
    ConnectDiagnostics? diagnostics,
    bool Function()? appInFront,
    Future<bool> Function()? tellStalled,
    Future<void> Function()? clearStalled,
    Future<String?> Function()? phoneReach,
    Future<bool> Function()? trafficCheck,
  }) => runZoned(
    () => VpnService(
      events: reporter,
      diagnostics: diagnostics ?? _NoDiagnostics(),
      now: () => clock,
      appInFront: appInFront,
      tellStalled: tellStalled,
      clearStalled: clearStalled ?? () async {},
      // A control site answers, unless a test says otherwise.
      phoneReach: phoneReach ?? () async => 'control',
      // The check through the tunnel before the user is told fails, unless
      // a test says otherwise.
      trafficCheck: trafficCheck ?? () async => false,
    ),
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, duration, callback) {
        final timer = parent.createTimer(zone, duration, callback);
        timers.add(timer);
        return timer;
      },
    ),
  );

  setUp(() {
    SharedPreferences.setMockInitialValues(saved);
    ApiClient.lastAnsweredAt = null;
    calls = [];
    beatReads = [];
    otherReads = [];
    nothingRead = false;
    heldBeatRead = null;
    downloadPasses = false;
    downloadAnswers = [];
    reporter = _Reporter();
    clock = DateTime.utc(2026, 12, 23, 10);
    messenger.setMockMethodCallHandler(tunnel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'tunnelStats':
          final beat = call.arguments is Map && call.arguments['beat'] == true;
          final held = heldBeatRead;
          if (beat && held != null) {
            heldBeatRead = null;
            return held.future;
          }
          final queue = beat ? beatReads : otherReads;
          if (queue.isNotEmpty) return queue.removeAt(0);
          return !beat && nothingRead ? stats(0, 0) : null;
        case 'getStatus':
          return 'connected';
        case 'throughputSample':
          final passes = downloadAnswers.isEmpty
              ? downloadPasses
              : downloadAnswers.removeAt(0);
          if (!await passes) return null;
          return {'bytes': (call.arguments as Map)['bytes'], 'ms': 900};
        default:
          return null;
      }
    });
    messenger.setMockStreamHandler(
      statusChannel,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
  });

  tearDown(() {
    for (final timer in timers) {
      timer.cancel();
    }
    timers.clear();
    ApiClient.lastAnsweredAt = null;
    StallWatch.supportedOverride = null;
    StallWatchSettings.current = StallWatchSettings.builtIn;
    messenger.setMockMethodCallHandler(tunnel, null);
    messenger.setMockMethodCallHandler(beatChannel, null);
    messenger.setMockStreamHandler(statusChannel, null);
    beatChannel.setMethodCallHandler(null);
  });

  /// The app opened over its running tunnel: it puts back the saved
  /// attempt.
  Future<VpnService> reopened({
    ConnectDiagnostics? diagnostics,
    bool Function()? appInFront,
    Future<bool> Function()? tellStalled,
    Future<void> Function()? clearStalled,
    Future<String?> Function()? phoneReach,
    Future<bool> Function()? trafficCheck,
  }) async {
    final service = newService(
      diagnostics: diagnostics,
      appInFront: appInFront,
      tellStalled: tellStalled,
      clearStalled: clearStalled,
      phoneReach: phoneReach,
      trafficCheck: trafficCheck,
    );
    addTearDown(service.dispose);
    service.applyNativeStatus('connected');
    await pumpEventQueue();
    // Nothing the reopen read is owed to a beat.
    calls.clear();
    reporter.log.clear();
    return service;
  }

  /// Waits, in real time and for 2 s at most, until [done].
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  /// Every answer the keeper's job gets to one ask on the app's engine
  /// (AppKeeperBeat), as Android decodes them.
  List<Object?> askJob({String method = 'beatNow'}) {
    final answers = <Object?>[];
    unawaited(
      messenger.handlePlatformMessage(
        AppKeeperBeat.channelName,
        codec.encodeMethodCall(MethodCall(method)),
        (reply) {
          if (reply == null) {
            answers.add('not implemented');
            return;
          }
          try {
            answers.add(codec.decodeEnvelope(reply));
          } on PlatformException catch (e) {
            answers.add('error ${e.code}');
          }
        },
      ),
    );
    return answers;
  }

  group('beatNow', () {
    test('sends one heartbeat with the saved attempt, read as the '
        'heartbeat', () async {
      final service = await reopened();
      final flushesBefore = reporter.flushes;
      beatReads.add(stats(1200, 640000));

      expect(await service.beatNow(), VpnService.beatSent);

      final beat = reporter.beats.single;
      expect(beat.attemptId, attempt);
      expect(beat.door, 'ws-tls');
      expect(beat.serverHost, 'h.example');
      expect(beat.up, 1200);
      expect(beat.down, 640000);
      expect(beat.diag?['woken_by_job'], isTrue);
      expect(beat.diag?['network'], 'mobile');
      expect(reads().single.arguments, {'beat': true});
      // What it queued goes out while the job keeps the process awake.
      expect(reporter.flushes, flushesBefore + 1);
    });

    test('a second ask within 4 minutes sends nothing and reads nothing, '
        'and one after them sends', () async {
      final service = await reopened();
      beatReads.addAll([stats(10, 20), stats(30, 40)]);

      expect(await service.beatNow(), VpnService.beatSent);
      clock = clock.add(const Duration(minutes: 3, seconds: 59));
      expect(await service.beatNow(), VpnService.beatRecent);
      expect(reporter.beats, hasLength(1));
      expect(beatReadCalls(), hasLength(1));

      clock = clock.add(const Duration(seconds: 1));
      expect(await service.beatNow(), VpnService.beatSent);
      expect(reporter.beats, hasLength(2));
      expect(reporter.beats.last.up, 30);
      expect(reporter.beats.last.down, 40);
    });

    test('two asks at once send one beat', () async {
      final service = await reopened();
      beatReads.addAll([stats(10, 20), stats(30, 40)]);

      final answers = await Future.wait([service.beatNow(), service.beatNow()]);

      expect(answers, [VpnService.beatSent, VpnService.beatRecent]);
      expect(reporter.beats, hasLength(1));
      expect(beatReadCalls(), hasLength(1));
    });

    test('with no reading nothing is sent, and the next ask is not held '
        'back', () async {
      final service = await reopened();

      expect(await service.beatNow(), VpnService.beatNoReading);
      expect(reporter.beats, isEmpty);

      beatReads.add(stats(10, 20));
      expect(await service.beatNow(), VpnService.beatSent);
      expect(reporter.beats, hasLength(1));
    });

    test('a clock set back does not hold the beats back', () async {
      final service = await reopened();
      beatReads.addAll([stats(10, 20), stats(30, 40)]);

      expect(await service.beatNow(), VpnService.beatSent);
      clock = clock.subtract(const Duration(hours: 1));
      expect(await service.beatNow(), VpnService.beatSent);
      expect(reporter.beats, hasLength(2));
    });

    test('with no tunnel nothing is read or sent', () async {
      SharedPreferences.setMockInitialValues({});
      final service = newService();
      addTearDown(service.dispose);
      beatReads.add(stats(10, 20));

      expect(await service.beatNow(), VpnService.beatNoTunnel);
      expect(reads(), isEmpty);
      expect(reporter.beats, isEmpty);
    });

    test('a tunnel found dead gets no beat', () async {
      final service = await reopened();
      service.leaveThrottled(
        const StallFinding(
          trigger: StallWatch.triggerThrottle,
          probes: 3,
          quietFor: Duration(minutes: 2),
        ),
      );
      await pumpEventQueue();
      calls.clear();
      beatReads.add(stats(10, 20));

      expect(await service.beatNow(), VpnService.beatNoTunnel);
      expect(beatReadCalls(), isEmpty);
      expect(reporter.beats, isEmpty);
    });
  });

  group('beatNow with the stall watch on', () {
    setUp(() => StallWatch.supportedOverride = true);

    test('the watch reads first and its bytes go on the beat; bytes read '
        'when no beat goes wait for the next one', () async {
      final service = await reopened();
      expect(service.stallWatch.active, isTrue);
      otherReads.addAll([stats(2000, 50000), stats(5, 3000)]);
      beatReads.addAll([stats(10, 20), stats(1, 2)]);

      expect(await service.beatNow(), VpnService.beatSent);
      // The watch's read, then the beat's.
      expect(reads().map((c) => c.arguments).toList(), [
        null,
        {'beat': true},
      ]);
      expect(reporter.beats.single.up, 2010);
      expect(reporter.beats.single.down, 50020);

      // Within 4 minutes the watch still looks, and the beat does not go.
      clock = clock.add(const Duration(minutes: 2));
      expect(await service.beatNow(), VpnService.beatRecent);
      expect(reporter.beats, hasLength(1));

      // The next beat carries what that look read, once.
      clock = clock.add(const Duration(minutes: 2));
      expect(await service.beatNow(), VpnService.beatSent);
      expect(reporter.beats, hasLength(2));
      expect(reporter.beats.last.up, 6);
      expect(reporter.beats.last.down, 3002);
      expect(otherReads, isEmpty);
      expect(beatReads, isEmpty);
    });
  });

  group('what the job\'s look finds while the app is away', () {
    setUp(() {
      StallWatch.supportedOverride = true;
      // One download check, which the platform fails: no sample comes.
      StallWatchSettings.current = const StallWatchSettings(
        checks: 1,
        probeBytes: 65536,
      );
    });

    const throttled = StallFinding(
      trigger: StallWatch.triggerThrottle,
      probes: 3,
      quietFor: Duration.zero,
    );

    test('a dead tunnel\'s drop is recorded and sent before the job is '
        'answered, and the search waits for the app', () async {
      final diagnostics = _HeldDiagnostics();
      var told = 0;
      final service = await reopened(
        diagnostics: diagnostics,
        appInFront: () => false,
        tellStalled: () async {
          told++;
          return true;
        },
      );
      var searches = 0;
      service.onStall = () => searches++;
      // Sent, and nothing came back: the look checks, and the check fails.
      otherReads.add(stats(4000, 10));
      beatReads.add(stats(10, 20));

      String? answer;
      unawaited(service.beatNow().then((a) => answer = a));
      await pumpEventQueue();
      expect(service.stalled, isTrue);
      // The drop waits for its diagnosis, and the answer for the drop.
      expect(answer, isNull);
      expect(reporter.log, ['beat']);

      diagnostics.done.complete({'tcp': 'ok'});
      await pumpEventQueue();
      expect(answer, VpnService.beatStalled);
      expect(reporter.log, ['beat', 'dropped', 'flush']);
      expect(reporter.drops.single?['drop_reason'], 'stalled');
      expect(reporter.drops.single?['tcp'], 'ok');
      // The job ends and the process freezes: no search starts, and the
      // tunnel stays up.
      expect(searches, 0);
      expect(service.isConnected, isTrue);
      expect(
        calls.where((c) => c.method == 'disconnect' || c.method == 'stop'),
        isEmpty,
      );
      // The user is told, once.
      expect(told, 1);
      expect(await service.beatNow(), VpnService.beatStalled);
      expect(told, 1);

      // The app comes to the front.
      await service.checkStall();
      expect(searches, 1);
      await service.checkStall();
      expect(searches, 1);
    });

    test('a notification that could not be posted is tried again at the '
        'next job, and only until it is posted', () async {
      final posts = [false, true];
      var tries = 0;
      final service = await reopened(
        appInFront: () => false,
        tellStalled: () async {
          tries++;
          return posts.removeAt(0);
        },
      );
      otherReads.add(stats(4000, 10));
      beatReads.add(stats(10, 20));

      expect(await service.beatNow(), VpnService.beatStalled);
      expect(tries, 1);
      expect(await service.beatNow(), VpnService.beatStalled);
      expect(tries, 2);
      expect(await service.beatNow(), VpnService.beatStalled);
      expect(tries, 2);
    });

    test('nothing is posted once the app is in front', () async {
      var inFront = false;
      var told = 0;
      final post = Completer<bool>();
      final service = await reopened(
        appInFront: () => inFront,
        tellStalled: () {
          told++;
          return post.future;
        },
      );
      otherReads.add(stats(4000, 10));
      beatReads.add(stats(10, 20));
      // The post fails, and the user opens the app before the next job.
      post.complete(false);
      expect(await service.beatNow(), VpnService.beatStalled);
      expect(told, 1);
      inFront = true;
      await service.beatNow();
      expect(told, 1);
    });

    test('a dead tunnel found by a job that runs out of time is told of '
        'once, and the next job sends its drop', () async {
      final posted = <MethodCall>[];
      messenger.setMockMethodCallHandler(beatChannel, (call) async {
        posted.add(call);
        return true;
      });
      final diagnostics = _HeldDiagnostics();
      final service = await reopened(
        diagnostics: diagnostics,
        appInFront: () => false,
      );
      var searches = 0;
      service.onStall = () => searches++;
      otherReads.add(stats(4000, 10));
      beatReads.add(stats(10, 20));
      AppKeeperBeat(budget: const Duration(milliseconds: 50), android: true)
        ..listen()
        ..beat = service.beatNow;

      // The checks and the drop's diagnosis take longer than the job's
      // budget: the job gets no word of the dead tunnel and ends.
      final first = askJob();
      await until(() => first.isNotEmpty && service.stalled);
      expect(first, [AppKeeperBeat.timeout]);
      expect(service.stalled, isTrue);

      diagnostics.done.complete({'tcp': 'ok'});
      await pumpEventQueue();
      expect(posted.map((c) => c.method), ['showStalled']);

      // The next job, with its full budget: the drop goes out, and nothing
      // is posted again.
      AppKeeperBeat(android: true)
        ..listen()
        ..beat = service.beatNow;
      reporter.log.clear();
      final second = askJob();
      await until(() => second.isNotEmpty);
      expect(second, [VpnService.beatStalled]);
      expect(reporter.log, ['flush']);
      expect(posted, hasLength(1));
      expect(searches, 0);
      expect(service.isConnected, isTrue);
    });

    test('with the app in front the search starts at once', () async {
      final service = await reopened(appInFront: () => true);
      var searches = 0;
      service.onStall = () => searches++;
      otherReads.add(stats(4000, 10));
      beatReads.add(stats(10, 20));

      expect(await service.beatNow(), VpnService.beatSent);
      expect(service.stalled, isTrue);
      expect(searches, 1);
    });

    test(
      'a search held for the app is dropped once the tunnel is down',
      () async {
        final service = await reopened(appInFront: () => false);
        var searches = 0;
        service.onStall = () => searches++;
        otherReads.add(stats(4000, 10));
        beatReads.add(stats(10, 20));

        expect(await service.beatNow(), VpnService.beatStalled);
        service.applyNativeStatus('disconnected');
        await pumpEventQueue();
        await service.checkStall();
        expect(searches, 0);
      },
    );

    test('a throttle finding is sent before the job is answered, and its '
        'door check waits for the app', () async {
      final service = await reopened(appInFront: () => false);
      final checks = <StallFinding>[];
      service.onThrottle = checks.add;
      final read = Completer<Map<String, Object?>?>();
      heldBeatRead = read;

      String? answer;
      unawaited(service.beatNow().then((a) => answer = a));
      await pumpEventQueue();
      // What the watch does once the throttle trigger's checks fail.
      service.debugThrottle(throttled);
      read.complete(stats(10, 20));
      await pumpEventQueue();

      expect(answer, VpnService.beatSent);
      // The finding's own beat, the job's, then the send.
      expect(reporter.log, ['beat', 'beat', 'flush']);
      expect(reporter.beats.first.diag?['stall_trigger'], 'throttle');
      expect(checks, isEmpty);
      expect(service.isConnected, isTrue);

      await service.checkStall();
      expect(checks, [throttled]);
    });
  });

  group('a dead tunnel found while the app is away is judged then', () {
    /// The door of the tunnel the app was reopened over (made up).
    const door = 'made-up-door-key';

    setUp(() {
      StallWatch.supportedOverride = true;
      // One download check, which fails unless a test passes it.
      StallWatchSettings.current = const StallWatchSettings(
        checks: 1,
        probeBytes: 65536,
      );
      // The tunnel runs: every read the test does not answer reads nothing.
      nothingRead = true;
      SharedPreferences.setMockInitialValues({
        ...saved,
        'vpn_connected_attempt': jsonEncode({
          'attempt_id': attempt,
          'door': 'ws-tls',
          'server_host': 'h.example',
          'door_index': 0,
          'door_key': door,
        }),
      });
    });

    /// Whether the checks through the tunnel before the user is told pass.
    /// The look's own check fails.
    var carries = false;
    var tunnelChecks = 0;

    /// The phone as the checks see it: whether it reaches a site abroad,
    /// what Keeper.phoneReach answers, and the network it is on.
    var abroad = false;
    String? reach;
    var network = 'mobile:a';
    var told = 0;
    var cleared = 0;
    var redials = 0;
    late _CountedMemory memory;

    /// How long Keeper.phoneReach takes to answer.
    var reachTakes = Duration.zero;

    setUp(() {
      carries = false;
      tunnelChecks = 0;
      abroad = false;
      reach = null;
      reachTakes = Duration.zero;
      network = 'mobile:a';
      told = 0;
      cleared = 0;
      redials = 0;
      memory = _CountedMemory();
    });

    /// The app reopened over its tunnel, with the door first on both
    /// networks, the app away unless [inFront], and the app's own search
    /// (StallRecovery).
    Future<VpnService> wired({bool inFront = false}) async {
      final service = await reopened(
        appInFront: () => inFront,
        tellStalled: () async {
          told++;
          return true;
        },
        clearStalled: () async => cleared++,
        phoneReach: () async {
          if (reachTakes > Duration.zero) {
            await Future<void>.delayed(reachTakes);
          }
          return reach;
        },
        trafficCheck: () async {
          tunnelChecks++;
          return carries;
        },
      );
      expect(service.activeDoorKey, door);
      await memory.remember('mobile:a', door);
      await memory.remember('wifi:home', door);
      final flow = ConnectFlow(
        vpn: service,
        memory: memory,
        finder: PathFinder(
          probe: (_) async => -1,
          internet: () async => abroad,
        ),
        networkKey: () async => network,
      );
      final recovery = StallRecovery(
        vpn: service,
        flow: flow,
        watchApp: false,
        redial: () async => redials++,
      );
      addTearDown(recovery.dispose);
      return service;
    }

    /// The job's look: sent, and nothing came back, and the check fails.
    Future<String> findDead(VpnService service) {
      otherReads.add(stats(4000, 10));
      beatReads.add(stats(10, 20));
      return service.beatNow();
    }

    test('found while the phone is offline: the door is kept there, and '
        'the search at open, after the check at open failed with the phone '
        'online, forgets it on the network the phone is on then', () async {
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      expect(await memory.failedToday('mobile:a'), isEmpty);
      expect(await memory.recall('mobile:a'), door);
      expect(told, 0);

      // An hour later the phone is online at home, and the user opens the
      // app.
      abroad = true;
      reach = 'control';
      network = 'wifi:home';
      await service.checkStall();
      await pumpEventQueue();
      expect(redials, 1);
      expect(memory.failures, ['wifi:home $door']);
      expect(await memory.recall('wifi:home'), isNull);
      expect(await memory.recall('mobile:a'), door);
    });

    test('found while the phone is offline, and opened on the same network '
        'once it is online: the check at open fails, and the door is '
        'forgotten there', () async {
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      expect(memory.failures, isEmpty);

      // Coverage is back on the same network, and the tunnel still carries
      // nothing. The user opens the app.
      abroad = true;
      reach = 'control';
      await service.checkStall();
      await pumpEventQueue();
      expect(redials, 1);
      expect(memory.failures, ['mobile:a $door']);
      expect(await memory.recall('mobile:a'), isNull);
    });

    test('found while the phone is offline, and still offline at open: the '
        'door is kept', () async {
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);

      await service.checkStall();
      await pumpEventQueue();
      expect(redials, 1);
      expect(memory.failures, isEmpty);
      expect(await memory.recall('mobile:a'), door);
    });

    test('found while the phone is online: the door is forgotten on the '
        'network it was found on, and counted once there when the app opens '
        'on it', () async {
      abroad = true;
      reach = 'control';
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      expect(memory.failures, ['mobile:a $door']);
      expect(told, 1);

      await service.checkStall();
      await pumpEventQueue();
      expect(redials, 1);
      expect(memory.failures, ['mobile:a $door']);
    });

    test('found while the phone is online, and opened on another network '
        'where the check at open fails too: the door is forgotten on '
        'both', () async {
      abroad = true;
      reach = 'control';
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      expect(memory.failures, ['mobile:a $door']);

      network = 'wifi:home';
      await service.checkStall();
      await pumpEventQueue();
      expect(redials, 1);
      expect(memory.failures, ['mobile:a $door', 'wifi:home $door']);
      expect(await memory.recall('wifi:home'), isNull);
    });

    test('with the app in front the door is judged at once, as '
        'before', () async {
      abroad = true;
      final service = await wired(inFront: true);
      expect(await findDead(service), VpnService.beatSent);
      await pumpEventQueue();
      expect(redials, 1);
      expect(await memory.failedToday('mobile:a'), {door});
      expect(told, 0);
    });

    test('nothing is posted while the phone shows it is offline; the job '
        'after it shows it is online posts, once', () async {
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      expect(told, 0);
      expect(await service.beatNow(), VpnService.beatStalled);
      expect(told, 0);

      reach = 'home';
      // The look's own check.
      expect(downloads(), 1);
      expect(await service.beatNow(), VpnService.beatStalled);
      expect(told, 1);
      // One more check through the tunnel failed first: the watch's own.
      expect(downloads(), 2);
      expect(tunnelChecks, 0);
      expect(await service.beatNow(), VpnService.beatStalled);
      expect(told, 1);
      // The door stays as it was judged at the finding.
      expect(await memory.failedToday('mobile:a'), isEmpty);
    });

    test('our API answering the phone on its own network shows it is '
        'online', () async {
      final service = await wired();
      ApiClient.lastAnsweredAt = DateTime.now().add(const Duration(hours: 1));
      expect(await findDead(service), VpnService.beatStalled);
      expect(told, 1);
    });

    test('what the job sends while it asks shows the phone is online, so the '
        'first job after the phone came back posts', () async {
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      expect(told, 0);

      // The phone is back on a network where our API answers and the sites
      // outside the tunnel do not. The drop whose send failed is still
      // held, and our API answers it while the sites are asked.
      reporter.onFlush = () async {
        await Future<void>.delayed(Duration.zero);
        ApiClient.lastAnsweredAt = DateTime.now();
      };
      reachTakes = const Duration(milliseconds: 20);
      reporter.log.clear();
      expect(await service.beatNow(), VpnService.beatStalled);
      expect(told, 1);
      expect(reporter.log, ['flush']);
    });

    test('with no network at all nothing is asked, posted or counted as an '
        'offline skip, as the keeper does', () async {
      StallWatchSettings.current = const StallWatchSettings(
        checks: 1,
        probeBytes: 65536,
        keeperOfflineSkips: 2,
      );
      var asked = 0;
      final service = await reopened(
        appInFront: () => false,
        tellStalled: () async {
          told++;
          return true;
        },
        phoneReach: () async {
          asked++;
          return null;
        },
        trafficCheck: () async {
          tunnelChecks++;
          return false;
        },
      );
      // The look reads bytes sent and nothing back, with no network.
      otherReads.add(noNetwork(4000, 10));
      beatReads.add(stats(10, 20));
      expect(await service.beatNow(), VpnService.beatStalled);
      // Half an hour and more with no network, past the offline skips.
      for (var job = 0; job < 6; job++) {
        otherReads.add(noNetwork(300, 0));
        expect(await service.beatNow(), VpnService.beatStalled);
      }
      expect(told, 0);
      expect(asked, 0);
      // The look's own check, and none after it.
      expect(downloads(), 1);

      // The network is back, and the phone shows no sign it is online: the
      // offline skips count from here, and the job after them posts.
      for (var job = 0; job < 2; job++) {
        otherReads.add(stats(300, 0));
        expect(await service.beatNow(), VpnService.beatStalled);
        expect(told, 0);
      }
      otherReads.add(stats(300, 0));
      expect(await service.beatNow(), VpnService.beatStalled);
      expect(told, 1);
      expect(asked, 3);
    });

    test('after the offline skips, the next job posts anyway', () async {
      StallWatchSettings.current = const StallWatchSettings(
        checks: 1,
        probeBytes: 65536,
        keeperOfflineSkips: 2,
      );
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      expect(await service.beatNow(), VpnService.beatStalled);
      expect(told, 0);
      expect(await service.beatNow(), VpnService.beatStalled);
      expect(told, 1);
    });

    test(
      'the last check is the one that found the tunnel dead: a tunnel '
      'that fails the download and answers a small page is told of',
      () async {
        reach = 'control';
        final service = await wired();
        // Every download fails, and a small page would answer.
        carries = true;
        expect(await findDead(service), VpnService.beatStalled);
        expect(downloads(), 2);
        expect(tunnelChecks, 0);
        expect(told, 1);
        expect(service.stalled, isTrue);
      },
    );

    test('a tunnel that passes that check after the phone shows it is online '
        'carries again: a session again, and nothing is posted', () async {
      reach = 'control';
      final service = await wired();
      // The look's check fails, and the line is back for the one after the
      // phone's way out was asked.
      downloadAnswers = [false, true];
      expect(await findDead(service), VpnService.beatSent);
      expect(downloads(), 2);
      expect(told, 0);
      expect(service.stalled, isFalse);
      expect(service.stallWatch.active, isTrue);

      // The beats go on.
      clock = clock.add(const Duration(minutes: 10));
      otherReads.add(stats(100, 9000));
      beatReads.add(stats(20, 40));
      expect(await service.beatNow(), VpnService.beatSent);
      expect(reporter.beats.last.down, 9040);
      expect(redials, 0);
    });
  });

  group('a dead tunnel found while the app is away that carries again', () {
    setUp(() {
      StallWatch.supportedOverride = true;
      // One download check, which fails unless a test passes it.
      StallWatchSettings.current = const StallWatchSettings(
        checks: 1,
        probeBytes: 65536,
      );
      // The tunnel runs: every read the test does not answer reads nothing.
      nothingRead = true;
    });

    var told = 0;
    var cleared = 0;
    var redials = 0;
    String? reach;

    setUp(() {
      told = 0;
      cleared = 0;
      redials = 0;
      reach = null;
    });

    Iterable<MethodCall> stops() =>
        calls.where((c) => c.method == 'disconnect' || c.method == 'stop');

    /// The app reopened over its tunnel and away, with the app's own search
    /// (StallRecovery).
    Future<VpnService> wired() async {
      final service = await reopened(
        appInFront: () => false,
        tellStalled: () async {
          told++;
          return true;
        },
        clearStalled: () async => cleared++,
        phoneReach: () async => reach,
      );
      final recovery = StallRecovery(
        vpn: service,
        flow: ConnectFlow(
          vpn: service,
          memory: PathMemory(),
          finder: PathFinder(
            probe: (_) async => -1,
            internet: () async => reach != null,
          ),
          networkKey: () async => 'mobile:a',
        ),
        watchApp: false,
        redial: () async => redials++,
      );
      addTearDown(recovery.dispose);
      return service;
    }

    /// The job's look: sent, and nothing came back, and the check fails.
    Future<String> findDead(VpnService service) {
      otherReads.add(stats(4000, 10));
      beatReads.add(stats(10, 20));
      return service.beatNow();
    }

    test('data came back by the time the app opens: no search, and the '
        'watch and the beats go on', () async {
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      expect(told, 0);
      expect(service.stallWatch.active, isFalse);

      // Fifteen minutes later the tunnel carries again, and the user opens
      // the app.
      clock = clock.add(const Duration(minutes: 15));
      calls.clear();
      otherReads.add(stats(300, 5000));
      await service.checkStall();
      await pumpEventQueue();
      expect(redials, 0);
      expect(stops(), isEmpty);
      expect(service.stalled, isFalse);
      expect(service.isConnected, isTrue);
      expect(service.stallWatch.active, isTrue);
      // The download check was not needed.
      expect(calls.where((c) => c.method == 'throughputSample'), isEmpty);

      // The next beat carries what the read at open took.
      final beats = reporter.beats.length;
      beatReads.add(stats(20, 40));
      await service.sendHeartbeat();
      expect(reporter.beats, hasLength(beats + 1));
      expect(reporter.beats.last.up, 320);
      expect(reporter.beats.last.down, 5040);
    });

    test('a check that passes at open: no search', () async {
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);

      // Nothing came back since the finding, and the watch's check passes.
      calls.clear();
      downloadPasses = true;
      await service.checkStall();
      await pumpEventQueue();
      expect(calls.where((c) => c.method == 'throughputSample'), hasLength(1));
      expect(redials, 0);
      expect(stops(), isEmpty);
      expect(service.stalled, isFalse);
      expect(service.stallWatch.active, isTrue);
    });

    test('still dead at open: the search runs, as before', () async {
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      calls.clear();
      await service.checkStall();
      await pumpEventQueue();
      expect(calls.where((c) => c.method == 'throughputSample'), hasLength(1));
      expect(redials, 1);
    });

    test('data came back by a later job, and the check passes: a session '
        'again, with its beat, and the notification is taken away', () async {
      reach = 'control';
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      expect(told, 1);
      final checks = downloads();

      clock = clock.add(const Duration(minutes: 10));
      otherReads.add(stats(800, 3000));
      beatReads.add(stats(20, 40));
      downloadPasses = true;
      expect(await service.beatNow(), VpnService.beatSent);
      expect(downloads() - checks, 1);
      expect(service.stalled, isFalse);
      expect(service.stallWatch.active, isTrue);
      expect(cleared, 1);
      expect(told, 1);
      final beat = reporter.beats.last;
      expect(beat.up, 820);
      expect(beat.down, 3040);
      expect(beat.diag?['woken_by_job'], isTrue);
      expect(redials, 0);
      expect(stops(), isEmpty);
    });

    test('data came back before the user was told: nothing is posted or '
        'taken away', () async {
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      expect(told, 0);

      clock = clock.add(const Duration(minutes: 10));
      reach = 'control';
      otherReads.add(stats(800, 3000));
      beatReads.add(stats(20, 40));
      downloadPasses = true;
      expect(await service.beatNow(), VpnService.beatSent);
      expect(service.stalled, isFalse);
      expect(told, 0);
      expect(cleared, 0);
    });

    test('data came back by a later job, and the check fails: still held, '
        'the notification stays, and no beat', () async {
      reach = 'control';
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      expect(told, 1);
      final beats = reporter.beats.length;
      final checks = downloads();

      clock = clock.add(const Duration(minutes: 10));
      otherReads.add(stats(800, 3000));
      expect(await service.beatNow(), VpnService.beatStalled);
      expect(downloads() - checks, 1);
      expect(service.stalled, isTrue);
      expect(cleared, 0);
      expect(told, 1);
      expect(reporter.beats, hasLength(beats));
      expect(reporter.drops, hasLength(1));
      expect(redials, 0);
      expect(stops(), isEmpty);
    });

    test('the last check of a job that ran out of time passes: the next job '
        'sends the beat', () async {
      reach = 'control';
      final service = await wired();
      final last = Completer<bool>();
      // The look's check fails, and the one before the notice waits.
      downloadAnswers = [false, last.future];
      AppKeeperBeat(budget: const Duration(milliseconds: 50), android: true)
        ..listen()
        ..beat = service.beatNow;
      otherReads.add(stats(4000, 10));
      beatReads.add(stats(10, 20));
      final first = askJob();
      await until(() => first.isNotEmpty && service.stalled);
      expect(first, [AppKeeperBeat.timeout]);
      expect(service.stalled, isTrue);

      // The next job, with its full budget, waits for that check, which
      // passes.
      AppKeeperBeat(android: true)
        ..listen()
        ..beat = service.beatNow;
      clock = clock.add(const Duration(minutes: 10));
      beatReads.add(stats(30, 2000));
      final second = askJob();
      await pumpEventQueue();
      expect(second, isEmpty);
      last.complete(true);
      await until(() => second.isNotEmpty);
      expect(second, [VpnService.beatSent]);
      expect(service.stalled, isFalse);
      expect(reporter.beats.last.down, 2000);
      expect(told, 0);
    });

    test('nothing came back by a later job: still held, and no beat', () async {
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      final beats = reporter.beats.length;

      clock = clock.add(const Duration(minutes: 10));
      otherReads.add(stats(800, 10));
      expect(await service.beatNow(), VpnService.beatStalled);
      expect(service.stalled, isTrue);
      expect(reporter.beats, hasLength(beats));
    });
  });

  group('what the app itself pulls through a dead tunnel is not data coming '
      'back', () {
    var told = 0;
    var cleared = 0;
    var redials = 0;
    var inFront = false;
    String? reach;

    /// What the core's proxy outbound counted since the last read. Every
    /// read takes it and starts again from nothing, as the core's does.
    var pendingUp = 0;
    var pendingDown = 0;

    /// What one failed download check brings back before it gives up: its
    /// handshake and the first few KB of the page.
    var checkDown = 0;

    /// Download checks that wait for the test before they fail, in order.
    late List<Completer<void>> heldChecks;

    /// Whether the line is back: a download check gets all its bytes.
    var lineBack = false;

    setUp(() {
      told = 0;
      cleared = 0;
      redials = 0;
      inFront = false;
      reach = 'control';
      pendingUp = 0;
      pendingDown = 0;
      checkDown = 3000;
      heldChecks = [];
      lineBack = false;
      StallWatch.supportedOverride = true;
      StallWatchSettings.current = const StallWatchSettings(
        checks: 3,
        checkGap: Duration(milliseconds: 1),
        probeBytes: 65536,
      );
      messenger.setMockMethodCallHandler(tunnel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'tunnelStats':
            final read = stats(pendingUp, pendingDown);
            pendingUp = 0;
            pendingDown = 0;
            return read;
          case 'getStatus':
            return 'connected';
          case 'throughputSample':
            // The download goes through the core's own port and out of the
            // proxy outbound, so the next read counts what it brought. It
            // gets the first few KB, then nothing in time, unless the line
            // is back.
            pendingUp += 600;
            if (lineBack) {
              final bytes = (call.arguments as Map)['bytes'] as int;
              pendingDown += bytes;
              return {'bytes': bytes, 'ms': 900};
            }
            pendingDown += checkDown;
            if (heldChecks.isNotEmpty) await heldChecks.removeAt(0).future;
            return null;
          default:
            return null;
        }
      });
    });

    Future<VpnService> wired() async {
      final service = await reopened(
        appInFront: () => inFront,
        tellStalled: () async {
          told++;
          return true;
        },
        clearStalled: () async => cleared++,
        phoneReach: () async => reach,
      );
      final recovery = StallRecovery(
        vpn: service,
        flow: ConnectFlow(
          vpn: service,
          memory: PathMemory(),
          finder: PathFinder(
            probe: (_) async => -1,
            internet: () async => reach != null,
          ),
          networkKey: () async => 'mobile:a',
        ),
        watchApp: false,
        redial: () async => redials++,
      );
      addTearDown(recovery.dispose);
      return service;
    }

    /// The user's apps sent and got nothing back for ten minutes.
    void tenQuietMinutes() {
      clock = clock.add(const Duration(minutes: 10));
      pendingUp += 4000;
      pendingDown += 10;
    }

    /// One keeper job after ten quiet minutes.
    Future<String> job(VpnService service) {
      tenQuietMinutes();
      return service.beatNow();
    }

    test('failed checks that bring the first few KB back: the tunnel stays '
        'dead, with one notice and one drop', () async {
      final service = await wired();
      expect(await job(service), VpnService.beatStalled);
      expect(told, 1);
      // The look's three checks, and the last one before the notice.
      expect(downloads(), 4);
      final beats = reporter.beats.length;

      for (var i = 0; i < 7; i++) {
        expect(await job(service), VpnService.beatStalled);
      }
      expect(service.stalled, isTrue);
      expect(told, 1);
      expect(cleared, 0);
      expect(reporter.drops, hasLength(1));
      expect(reporter.beats, hasLength(beats));
      expect(downloads(), 4);
    });

    test('at open after the notice, the bytes of the failed checks do not '
        'count: the check at open runs, and then the search', () async {
      final service = await wired();
      expect(await job(service), VpnService.beatStalled);
      expect(told, 1);
      final before = downloads();

      // The user taps the notice: their apps sent a little since.
      inFront = true;
      pendingUp += 300;
      await service.checkStall();
      await pumpEventQueue();
      expect(downloads() - before, 1);
      expect(redials, 1);
    });

    test('a check still on its way when the app opens: what it brought does '
        'not count', () async {
      // Offline at the finding: no notice, and no check after the look's.
      reach = null;
      final service = await wired();
      expect(await job(service), VpnService.beatStalled);
      expect(told, 0);
      expect(downloads(), 3);

      // The next job finds the phone online. The last check before the
      // notice brings its first few KB, then hangs, and the job runs out
      // of time.
      reach = 'control';
      final last = Completer<void>();
      heldChecks = [last];
      AppKeeperBeat(budget: const Duration(milliseconds: 50), android: true)
        ..listen()
        ..beat = service.beatNow;
      tenQuietMinutes();
      final answers = askJob();
      await until(() => answers.isNotEmpty);
      expect(answers, [AppKeeperBeat.timeout]);
      expect(downloads(), 4);

      // The user opens the app while that check still runs.
      inFront = true;
      await service.checkStall();
      await pumpEventQueue();
      expect(downloads(), 5);
      expect(redials, 1);

      last.complete();
      await pumpEventQueue();
      expect(told, 0);
    });

    test('the throughput sample is the app\'s own too: a read while it runs '
        'does not count', () async {
      reach = null;
      final service = await wired();
      expect(await job(service), VpnService.beatStalled);
      expect(downloads(), 3);

      // The session's one speed reading starts late, and hangs after the
      // first few KB.
      final sample = Completer<void>();
      heldChecks = [sample];
      unawaited(service.sampleThroughput());
      await until(() => downloads() == 4);

      inFront = true;
      await service.checkStall();
      await pumpEventQueue();
      expect(downloads(), 5);
      expect(redials, 1);
      sample.complete();
    });

    test('what the job sends goes through the tunnel and brings bytes back: '
        'the next jobs keep the tunnel dead', () async {
      // The checks bring nothing. Our API answers what the job sends
      // through the tunnel, because the phone's own route refuses it.
      checkDown = 0;
      reporter.onFlush = () async => pendingDown += 5000;
      final service = await wired();
      expect(await job(service), VpnService.beatStalled);
      expect(told, 1);

      for (var i = 0; i < 3; i++) {
        expect(await job(service), VpnService.beatStalled);
      }
      expect(service.stalled, isTrue);
      expect(cleared, 0);
      expect(reporter.drops, hasLength(1));
    });

    test('a last check that outlives its job: what came back after it counts '
        'at the next job', () async {
      reach = null;
      final service = await wired();
      expect(await job(service), VpnService.beatStalled);

      // The phone is online. The last check before the notice hangs, and
      // the job runs out of time. Android thaws the app later, and the
      // check fails then: the user is told.
      reach = 'control';
      final last = Completer<void>();
      heldChecks = [last];
      AppKeeperBeat(budget: const Duration(milliseconds: 50), android: true)
        ..listen()
        ..beat = service.beatNow;
      tenQuietMinutes();
      final answers = askJob();
      await until(() => answers.isNotEmpty);
      expect(answers, [AppKeeperBeat.timeout]);
      last.complete();
      await until(() => told == 1);
      expect(told, 1);

      // The line is back by the next job.
      clock = clock.add(const Duration(minutes: 10));
      lineBack = true;
      pendingUp += 4000;
      pendingDown += 90000;
      expect(await service.beatNow(), VpnService.beatSent);
      expect(service.stalled, isFalse);
      expect(cleared, 1);
    });

    test('data that came back after the checks still counts: the next job '
        'takes the tunnel as live', () async {
      final service = await wired();
      expect(await job(service), VpnService.beatStalled);
      expect(told, 1);

      // The line is back, and the user's apps got their pages.
      clock = clock.add(const Duration(minutes: 10));
      lineBack = true;
      pendingUp += 4000;
      pendingDown += 90000;
      expect(await service.beatNow(), VpnService.beatSent);
      expect(service.stalled, isFalse);
      expect(cleared, 1);
      expect(reporter.beats.last.diag?['woken_by_job'], isTrue);
    });

    test('a call to our API that goes through the tunnel outside the job\'s '
        'reads, such as DoorRefresh\'s: the next jobs keep the tunnel dead, '
        'with one notice and one drop', () async {
      final service = await wired();
      expect(await job(service), VpnService.beatStalled);
      expect(told, 1);
      final readsBefore = reads().length;

      // The next job thaws the app, and a timer Android held fires: a call
      // to our API, which goes the way every call does. The phone's own
      // network refuses it, but only after the job has ended.
      final directRefused = Completer<void>();
      var throughTunnel = 0;
      final api = ApiClient.forTest(
        direct: MockClient((_) async {
          await directRefused.future;
          throw http.ClientException('refused on the phone\'s own network');
        }),
        // As VpnService sets ApiClient.tunnelSocks on Android: the core's
        // port while the tunnel is up, and one found dead is up.
        tunnelSocks: () async =>
            service.isConnected ? const LocalSocks.noAuth(10808) : null,
        tunnel: (_) => MockClient((_) async {
          throughTunnel++;
          // The TLS handshake comes back through the proxy outbound, then
          // the line stalls.
          pendingUp += 700;
          pendingDown += 4500;
          throw TimeoutException('stalled after the handshake');
        }),
      );
      final call = api
          .post('/api/v1/configs/dedicated', body: const {})
          .then<void>((_) {}, onError: (_) {});

      expect(await job(service), VpnService.beatStalled);
      // A job that leaves the tunnel held reads at its start and its end.
      expect(reads().length - readsBefore, 2);
      directRefused.complete();
      await call;
      expect(throughTunnel, 1);
      final checks = downloads();

      // The next job reads the call's bytes. They are not marked as the
      // app's own, so the check decides, and it fails.
      expect(await job(service), VpnService.beatStalled);
      expect(downloads() - checks, 1);
      expect(await job(service), VpnService.beatStalled);
      expect(downloads() - checks, 1);
      expect(service.stalled, isTrue);
      expect(cleared, 0);
      expect(told, 1);
      expect(reporter.drops, hasLength(1));
      expect(redials, 0);
    });
  });

  group('the keeper\'s own engine after the app found the tunnel dead', () {
    setUp(() {
      StallWatch.supportedOverride = true;
      // One download check, which fails.
      StallWatchSettings.current = const StallWatchSettings(
        checks: 1,
        probeBytes: 65536,
      );
      // The tunnel runs: every read the test does not answer reads nothing.
      nothingRead = true;
    });

    var told = 0;
    var cleared = 0;
    var redials = 0;
    var inFront = false;
    String? reach;

    setUp(() {
      told = 0;
      cleared = 0;
      redials = 0;
      inFront = false;
      reach = 'control';
    });

    /// The tunnel as the app's reads and the keeper's name it (made up).
    const tunnelId = '101';

    Map<String, Object?> named(int up, int down) => {
      ...stats(up, down),
      'tunnel': tunnelId,
    };

    Future<VpnService> wired() async {
      final service = await reopened(
        appInFront: () => inFront,
        tellStalled: () async {
          told++;
          return true;
        },
        clearStalled: () async => cleared++,
        phoneReach: () async => reach,
      );
      final recovery = StallRecovery(
        vpn: service,
        flow: ConnectFlow(
          vpn: service,
          memory: PathMemory(),
          finder: PathFinder(
            probe: (_) async => -1,
            internet: () async => reach != null,
          ),
          networkKey: () async => 'mobile:a',
        ),
        watchApp: false,
        redial: () async => redials++,
      );
      addTearDown(recovery.dispose);
      return service;
    }

    /// The job's look: sent, and nothing came back, and the check fails.
    Future<String> findDead(VpnService service) {
      otherReads.add(named(4000, 10));
      beatReads.add(stats(10, 20));
      return service.beatNow();
    }

    /// One run of the keeper in its own engine, after Android ended the
    /// app's process, with the tunnel still carrying nothing: what it sent,
    /// in order, and how many notices it posted.
    Future<({List<String> log, int notices})> keeperRun({
      String tunnel = tunnelId,
    }) async {
      final sent = _Reporter();
      var notices = 0;
      await Keeper(
        reporter: sent,
        stats: () async => {
          'bytes_up': 3000,
          'bytes_down': 0,
          'network': 'mobile',
          'tunnel': tunnel,
        },
        probe: () async => false,
        reach: () async => 'control',
        answeredSince: (_) => false,
        tunnelUp: () async => true,
        appRunning: () async => false,
        notify: (_) async => notices++,
        clear: () async {},
        wait: (_) async {},
      ).run();
      return (log: sent.log, notices: notices);
    }

    Future<String?> mark() async =>
        (await SharedPreferences.getInstance()).getString(Keeper.stalledKey);

    test('told by the app: the keeper sends no beat, files no second drop '
        'and posts no second notice', () async {
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      expect(told, 1);
      expect(reporter.drops, hasLength(1));
      expect(await mark(), attempt);

      final run = await keeperRun();
      expect(run.log, ['flush']);
      expect(run.notices, 0);
    });

    test('the tunnel started again from the quick settings tile, with the '
        'same attempt, is checked on its own', () async {
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      expect(told, 1);

      final run = await keeperRun(tunnel: '102');
      expect(run.log, ['beat', 'dropped', 'flush']);
      expect(run.notices, 1);
    });

    test('not told, because the phone looked offline: no mark, and the '
        'keeper still tells the user', () async {
      reach = null;
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      expect(told, 0);
      expect(await mark(), isNull);

      final run = await keeperRun();
      expect(run.notices, 1);
    });

    test('a session again: the mark is gone', () async {
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      expect(await mark(), attempt);

      clock = clock.add(const Duration(minutes: 10));
      otherReads.add(named(800, 3000));
      beatReads.add(stats(20, 40));
      downloadPasses = true;
      expect(await service.beatNow(), VpnService.beatSent);
      expect(cleared, 1);
      expect(await mark(), isNull);
    });

    test('at open the mark is gone before the look: data came back, and no '
        'second check runs', () async {
      final service = await wired();
      expect(await findDead(service), VpnService.beatStalled);
      expect(await mark(), attempt);

      calls.clear();
      inFront = true;
      otherReads.add(named(300, 5000));
      await service.checkStall();
      await pumpEventQueue();
      expect(service.stalled, isFalse);
      expect(calls.where((c) => c.method == 'throughputSample'), isEmpty);
      expect(redials, 0);
      expect(await mark(), isNull);
    });

    test(
      'at open, still dead: the mark is gone, and the search runs',
      () async {
        final service = await wired();
        expect(await findDead(service), VpnService.beatStalled);
        expect(await mark(), attempt);

        inFront = true;
        await service.checkStall();
        await pumpEventQueue();
        expect(redials, 1);
        expect(await mark(), isNull);
      },
    );
  });

  group('the timer and the job', () {
    /// The app opened over its tunnel, in fake time: its timer beats every
    /// 5 minutes from now.
    VpnService openedIn(FakeAsync async) {
      final start = clock;
      final service = VpnService(
        events: reporter,
        diagnostics: _NoDiagnostics(),
        now: () => start.add(async.elapsed),
      );
      service.applyNativeStatus('connected');
      async.flushMicrotasks();
      calls.clear();
      reporter.log.clear();
      return service;
    }

    String? ask(VpnService service, FakeAsync async) {
      String? answer;
      unawaited(service.beatNow().then((a) => answer = a));
      async.flushMicrotasks();
      return answer;
    }

    test('the timer\'s beat within 4 minutes of the job\'s sends nothing', () {
      fakeAsync((async) {
        final service = openedIn(async);
        beatReads.addAll([stats(10, 20), stats(30, 40)]);

        async.elapse(const Duration(minutes: 2));
        expect(ask(service, async), VpnService.beatSent);
        expect(reporter.beats, hasLength(1));

        // The timer's first beat, 3 minutes after the job's.
        async.elapse(const Duration(minutes: 3));
        expect(reporter.beats, hasLength(1));
        expect(beatReadCalls(), hasLength(1));

        // Its next, 8 minutes after.
        async.elapse(const Duration(minutes: 5));
        expect(reporter.beats, hasLength(2));
        expect(reporter.beats.last.diag, isNot(contains('woken_by_job')));
        expect(reporter.beats.last.up, 30);
        service.dispose();
        async.elapse(const Duration(seconds: 5));
      });
    });

    test('the job\'s look reads nothing when the watch read a moment '
        'ago', () {
      StallWatch.supportedOverride = true;
      fakeAsync((async) {
        final service = openedIn(async);
        expect(service.stallWatch.active, isTrue);
        otherReads.addAll(List.filled(6, stats(300, 2000)));
        beatReads.add(stats(10, 20));
        Iterable<MethodCall> watchReads() =>
            reads().where((c) => !beatReadCalls().contains(c));

        // The watch's held tick reads as the job thaws the app.
        async.elapse(const Duration(minutes: 2));
        final before = watchReads().length;

        async.elapse(const Duration(seconds: 10));
        expect(ask(service, async), VpnService.beatSent);
        expect(beatReadCalls(), hasLength(1));
        expect(watchReads(), hasLength(before));

        // Half the watch's interval after its last reading, a look reads.
        async.elapse(const Duration(seconds: 20));
        expect(ask(service, async), VpnService.beatRecent);
        expect(watchReads(), hasLength(before + 1));
        service.dispose();
        async.elapse(const Duration(seconds: 5));
      });
    });

    test('the job\'s ask within 4 minutes of the timer\'s beat sends '
        'nothing', () {
      fakeAsync((async) {
        final service = openedIn(async);
        beatReads.addAll([stats(10, 20), stats(30, 40)]);

        // A held timer catches up as the job thaws the app, before the
        // job's ask comes.
        async.elapse(const Duration(minutes: 5));
        expect(reporter.beats, hasLength(1));
        async.elapse(const Duration(minutes: 2));
        expect(ask(service, async), VpnService.beatRecent);
        expect(reporter.beats, hasLength(1));
        expect(beatReadCalls(), hasLength(1));
        service.dispose();
        async.elapse(const Duration(seconds: 5));
      });
    });
  });

  group('a beat the timer has on its way', () {
    test('is queued before the job\'s ask sends and ends', () {
      fakeAsync((async) {
        final start = clock;
        final service = VpnService(
          events: reporter,
          diagnostics: _NoDiagnostics(),
          now: () => start.add(async.elapsed),
        );
        service.applyNativeStatus('connected');
        async.flushMicrotasks();
        reporter.log.clear();
        final read = Completer<Map<String, Object?>?>();
        heldBeatRead = read;

        // The job thawed the app: its held timer fires and asks for the
        // counters, and the job's ask comes while that read is out.
        async.elapse(const Duration(minutes: 5));
        String? answer;
        unawaited(service.beatNow().then((a) => answer = a));
        async.flushMicrotasks();
        expect(answer, isNull);
        expect(reporter.log, isEmpty);

        read.complete(stats(10, 20));
        async.flushMicrotasks();
        expect(answer, VpnService.beatRecent);
        // One beat, the timer's, then the send.
        expect(reporter.log, ['beat', 'flush']);
        expect(reporter.beats.single.diag, isNot(contains('woken_by_job')));
        expect(beatReadCalls(), hasLength(1));
        service.dispose();
        async.elapse(const Duration(seconds: 5));
      });
    });
  });

  group('AppKeeperBeat', () {
    List<Object?> ask({String method = 'beatNow'}) => askJob(method: method);

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 20));

    test('answers once with what the beat answered', () async {
      var beats = 0;
      AppKeeperBeat(android: true)
        ..listen()
        ..beat = () async {
          beats++;
          return VpnService.beatSent;
        };
      final answers = ask();
      await settle();
      expect(answers, [VpnService.beatSent]);
      expect(beats, 1);
    });

    test('the job\'s ask reaches the app\'s tunnel service and sends one '
        'beat', () async {
      final service = await reopened();
      beatReads.add(stats(10, 20));
      AppKeeperBeat(android: true)
        ..listen()
        ..beat = service.beatNow;
      final answers = ask();
      await pumpEventQueue();
      expect(answers, [VpnService.beatSent]);
      expect(reporter.beats.single.attemptId, attempt);
    });

    test('before the app\'s tunnel service exists, it says the app is '
        'starting', () async {
      AppKeeperBeat(android: true).listen();
      final answers = ask();
      await settle();
      // An answer, so the job ends and builds no second engine.
      expect(answers, [AppKeeperBeat.starting]);
    });

    test('tellStalled posts the keeper\'s notification in the saved '
        'language', () async {
      SharedPreferences.setMockInitialValues({LocaleState.prefKey: 'de'});
      final posted = <MethodCall>[];
      messenger.setMockMethodCallHandler(beatChannel, (call) async {
        posted.add(call);
        return true;
      });

      expect(await AppKeeperBeat(android: true).tellStalled(), isTrue);

      final words = Keeper.stalledWords('de');
      expect(words, isNot(Keeper.stalledWords('en')));
      expect(posted.single.method, 'showStalled');
      expect(posted.single.arguments, words);
    });

    test('tellStalled says when nothing was posted', () async {
      messenger.setMockMethodCallHandler(beatChannel, (call) async {
        throw PlatformException(code: 'broken');
      });
      expect(await AppKeeperBeat(android: true).tellStalled(), isFalse);

      // Nothing answers on the channel.
      messenger.setMockMethodCallHandler(beatChannel, null);
      expect(await AppKeeperBeat(android: true).tellStalled(), isFalse);
    });

    test('clearStalled asks the app\'s engine to take the notification '
        'away, and never throws', () async {
      final asked = <MethodCall>[];
      messenger.setMockMethodCallHandler(beatChannel, (call) async {
        asked.add(call);
        return null;
      });
      await AppKeeperBeat(android: true).clearStalled();
      expect(asked.single.method, 'clearStalled');

      messenger.setMockMethodCallHandler(beatChannel, (call) async {
        throw PlatformException(code: 'broken');
      });
      await AppKeeperBeat(android: true).clearStalled();
      messenger.setMockMethodCallHandler(beatChannel, null);
      await AppKeeperBeat(android: true).clearStalled();
    });

    test('an answer alone posts nothing: the tunnel service tells the user '
        'as part of its finding', () async {
      final posted = <MethodCall>[];
      messenger.setMockMethodCallHandler(beatChannel, (call) async {
        posted.add(call);
        return true;
      });
      for (final answer in [VpnService.beatStalled, VpnService.beatSent]) {
        AppKeeperBeat(android: true)
          ..listen()
          ..beat = () async => answer;
        final answers = ask();
        await settle();
        expect(answers, [answer]);
      }
      expect(posted, isEmpty);
    });

    test('answers once when the beat throws', () async {
      AppKeeperBeat(android: true)
        ..listen()
        ..beat = () async => throw StateError('broken');
      final answers = ask();
      await settle();
      expect(answers, [AppKeeperBeat.failed]);
    });

    test('answers once when the beat runs out of time', () async {
      final hung = Completer<String>();
      AppKeeperBeat(budget: const Duration(milliseconds: 5), android: true)
        ..listen()
        ..beat = () => hung.future;
      final answers = ask();
      await settle();
      expect(answers, [AppKeeperBeat.timeout]);
      hung.complete(VpnService.beatSent);
      await settle();
      expect(answers, [AppKeeperBeat.timeout]);
    });

    test('any other method is not implemented', () async {
      AppKeeperBeat(android: true)
        ..listen()
        ..beat = () async => VpnService.beatSent;
      final answers = ask(method: 'beatLater');
      await settle();
      expect(answers, ['not implemented']);
    });

    test('listens only on Android', () async {
      AppKeeperBeat(android: false)
        ..listen()
        ..beat = () async => VpnService.beatSent;
      final answers = ask();
      await settle();
      // Nothing listens, so the job falls back to an engine of its own.
      expect(answers, ['not implemented']);
    });
  });
}
