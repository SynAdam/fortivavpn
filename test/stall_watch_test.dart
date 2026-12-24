import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/data/models/stall_watch_settings.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/door_sweep.dart';
import 'package:fortiva_vpn/services/stall_watch.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The watch that tells a tunnel carrying nothing from an idle one (#289).
void main() {
  late List<TunnelCounts?> readings;
  late List<bool> answers;
  late int probes;
  late List<StallFinding> found;
  late DateTime now;

  StallWatch watch(FakeAsync async) => StallWatch(
    read: () async => readings.isEmpty ? null : readings.removeAt(0),
    probe: () async {
      probes++;
      return answers.isEmpty ? false : answers.removeAt(0);
    },
    onStall: found.add,
    now: () => now.add(async.elapsed),
  );

  setUp(() {
    readings = [];
    answers = [];
    probes = 0;
    found = [];
    now = DateTime.utc(2026, 10, 16, 5);
  });

  test('an idle phone is never checked', () {
    fakeAsync((async) {
      final w = watch(async)..start();
      readings = [(up: 300, down: 0), (up: 0, down: 0)];
      async.elapse(const Duration(minutes: 2));
      expect(probes, 0);
      expect(found, isEmpty);
      w.stop();
    });
  });

  test('a tunnel bringing data down is not checked', () {
    fakeAsync((async) {
      final w = watch(async)..start();
      readings = [(up: 50000, down: 2048)];
      async.elapse(const Duration(minutes: 1));
      expect(probes, 0);
      w.stop();
    });
  });

  test('sent but nothing back is checked, and a passing check ends it', () {
    fakeAsync((async) {
      final w = watch(async)..start();
      readings = [(up: 4000, down: 0)];
      answers = [true];
      async.elapse(const Duration(minutes: 1));
      expect(probes, 1);
      expect(found, isEmpty);
      expect(w.fired, isFalse);
      w.stop();
    });
  });

  test('three failed checks in a row call the tunnel dead, once', () {
    fakeAsync((async) {
      final w = watch(async)..start();
      readings = [(up: 4000, down: 10), (up: 4000, down: 0)];
      answers = [false, false, false];
      async.elapse(const Duration(minutes: 1));
      expect(probes, 1);
      // Checks are spread out, so a core moving to a standby door has time.
      async.elapse(StallWatch.defaultCheckGap);
      expect(probes, 2);
      async.elapse(StallWatch.defaultCheckGap);
      expect(probes, 3);
      expect(found, hasLength(1));
      final f = found.single;
      expect(f.trigger, StallWatch.triggerCounters);
      expect(f.probes, 3);
      expect(f.facts, {
        'stall_trigger': 'counters',
        'stall_probes': 3,
        'stall_quiet_s': 80,
        'stall_up_bytes': 4000,
        'stall_down_bytes': 10,
      });
      // Nothing more for this tunnel, whatever the counters say.
      async.elapse(const Duration(minutes: 5));
      expect(probes, 3);
      expect(found, hasLength(1));
      w.stop();
    });
  });

  test('a check that passes in between starts the count over', () {
    fakeAsync((async) {
      final w = watch(async)..start();
      readings = [(up: 4000, down: 0), (up: 4000, down: 0)];
      answers = [false, true, false, false, false];
      async.elapse(const Duration(minutes: 1, seconds: 10));
      expect(probes, 2);
      expect(found, isEmpty);
      async.elapse(const Duration(minutes: 1, seconds: 30));
      expect(probes, 5);
      expect(found, hasLength(1));
      w.stop();
    });
  });

  test('a tunnel that goes down while it is checked is not reported', () {
    fakeAsync((async) {
      final w = watch(async)..start();
      readings = [(up: 4000, down: 0)];
      async.elapse(const Duration(minutes: 1));
      expect(probes, 1);
      w.stop();
      async.elapse(const Duration(minutes: 1));
      expect(probes, 1);
      expect(found, isEmpty);
    });
  });

  test('no reading, as on iOS, does nothing', () {
    fakeAsync((async) {
      final w = watch(async)..start();
      async.elapse(const Duration(minutes: 3));
      expect(probes, 0);
      w.stop();
    });
  });

  test('opening the app checks at once, at most every two minutes', () {
    fakeAsync((async) {
      final w = watch(async)..start();
      answers = [true];
      w.resumed();
      async.flushMicrotasks();
      expect(probes, 1);
      w.resumed();
      async.flushMicrotasks();
      expect(probes, 1);
      async.elapse(StallWatch.defaultResumeGap);
      answers = [false, false, false];
      w.resumed();
      async.elapse(const Duration(seconds: 25));
      expect(probes, 4);
      expect(found.single.trigger, StallWatch.triggerResume);
      w.stop();
    });
  });

  test('opening the app with data coming down checks nothing', () {
    fakeAsync((async) {
      final w = watch(async)..start();
      readings = [(up: 900, down: 70000)];
      w.resumed();
      async.flushMicrotasks();
      expect(probes, 0);
      w.stop();
    });
  });

  test('a new tunnel is watched afresh', () {
    fakeAsync((async) {
      final w = watch(async)..start();
      readings = [(up: 4000, down: 0)];
      async.elapse(const Duration(minutes: 1, seconds: 25));
      expect(found, hasLength(1));
      w.stop();
      w.start();
      expect(w.fired, isFalse);
      readings = [(up: 4000, down: 0)];
      async.elapse(const Duration(minutes: 1, seconds: 25));
      expect(found, hasLength(2));
      w.stop();
    });
  });

  test('a reading that throws is no reading', () {
    fakeAsync((async) {
      final w = StallWatch(
        read: () async => throw StateError('no core'),
        probe: () async {
          probes++;
          return false;
        },
        onStall: found.add,
      )..start();
      async.elapse(const Duration(minutes: 2));
      expect(probes, 0);
      w.stop();
    });
  });

  group('with the throttle trigger on', () {
    const throttling = StallWatchSettings(
      throttle: true,
      throttleRatio: 0.1,
      throttleReadings: 10,
      throttleMinNormal: 65536,
      throttleCooldown: Duration(minutes: 5),
    );
    late int changes;

    StallWatch throttleWatch(FakeAsync async) => StallWatch(
      read: () async => readings.isEmpty ? null : readings.removeAt(0),
      probe: () async {
        probes++;
        return answers.isEmpty ? false : answers.removeAt(0);
      },
      onStall: found.add,
      onChange: () => changes++,
      settings: () => throttling,
      now: () => now.add(async.elapsed),
    );

    setUp(() => changes = 0);

    // Five minutes of a session that brings 500 KB a minute back.
    List<TunnelCounts> normal() => List.filled(5, (up: 20000, down: 500000));

    test('a trickle far below the session\'s normal is checked', () {
      fakeAsync((async) {
        final w = throttleWatch(async)..start();
        readings = [...normal(), (up: 20000, down: 20000)];
        answers = [true];
        async.elapse(const Duration(minutes: 6));
        expect(probes, 1);
        expect(found, isEmpty);
        w.stop();
      });
    });

    test('a throttled tunnel whose checks all fail is called dead', () {
      fakeAsync((async) {
        final w = throttleWatch(async)..start();
        readings = [...normal(), (up: 20000, down: 20000)];
        async.elapse(const Duration(minutes: 6));
        async.elapse(const Duration(seconds: 25));
        expect(probes, 3);
        expect(found, hasLength(1));
        expect(found.single.trigger, StallWatch.triggerThrottle);
        w.stop();
      });
    });

    test('after a passing check the trigger rests', () {
      fakeAsync((async) {
        final w = throttleWatch(async)..start();
        readings = [
          ...normal(),
          (up: 20000, down: 20000),
          (up: 20000, down: 20000),
          (up: 20000, down: 20000),
        ];
        answers = [true, true];
        async.elapse(const Duration(minutes: 8));
        expect(probes, 1);
        w.stop();
      });
    });

    test('too few readings to know the normal are not judged', () {
      fakeAsync((async) {
        final w = throttleWatch(async)..start();
        readings = [
          (up: 20000, down: 500000),
          (up: 20000, down: 500000),
          (up: 20000, down: 20000),
        ];
        async.elapse(const Duration(minutes: 3));
        expect(probes, 0);
        w.stop();
      });
    });

    test('a session that never brought much back is not judged', () {
      fakeAsync((async) {
        final w = throttleWatch(async)..start();
        readings = [
          ...List.filled(5, (up: 20000, down: 30000)),
          (up: 20000, down: 2000),
        ];
        async.elapse(const Duration(minutes: 6));
        expect(probes, 0);
        w.stop();
      });
    });

    test('a failed try puts the tunnel in doubt until the check ends', () {
      fakeAsync((async) {
        final w = throttleWatch(async)..start();
        readings = [...normal(), (up: 20000, down: 20000)];
        answers = [false, true];
        async.elapse(const Duration(minutes: 6));
        expect(probes, 1);
        expect(w.doubting, isTrue);
        expect(changes, 1);
        async.elapse(StallWatch.defaultCheckGap);
        expect(probes, 2);
        expect(w.doubting, isFalse);
        expect(changes, 2);
        expect(found, isEmpty);
        w.stop();
      });
    });
  });

  test('a check that passes at its first try never shows doubt', () {
    fakeAsync((async) {
      var changes = 0;
      final seen = <bool>[];
      late final StallWatch w;
      w = StallWatch(
        read: () async => readings.isEmpty ? null : readings.removeAt(0),
        probe: () async {
          probes++;
          // What a screen would read while the first try runs.
          seen.add(w.doubting);
          return true;
        },
        onStall: found.add,
        onChange: () => changes++,
        now: () => now.add(async.elapsed),
      )..start();
      readings = [(up: 4000, down: 0)];
      async.elapse(const Duration(minutes: 1));
      expect(probes, 1);
      expect(seen, [false]);
      expect(changes, 0);
      expect(w.doubting, isFalse);
      w.stop();
    });
  });

  test('with the built-in settings a trickle is never checked', () {
    fakeAsync((async) {
      final w = watch(async)..start();
      readings = [
        ...List.filled(5, (up: 20000, down: 500000)),
        (up: 20000, down: 20000),
      ];
      async.elapse(const Duration(minutes: 6));
      expect(probes, 0);
      w.stop();
    });
  });

  test('the number of checks and their gap come from the settings', () {
    fakeAsync((async) {
      final w = StallWatch(
        read: () async => readings.isEmpty ? null : readings.removeAt(0),
        probe: () async {
          probes++;
          return false;
        },
        onStall: found.add,
        settings: () => const StallWatchSettings(
          checks: 2,
          checkGap: Duration(seconds: 3),
          interval: Duration(seconds: 30),
        ),
        now: () => now.add(async.elapsed),
      )..start();
      readings = [(up: 4000, down: 0)];
      async.elapse(const Duration(seconds: 30));
      expect(probes, 1);
      async.elapse(const Duration(seconds: 3));
      expect(probes, 2);
      expect(found, hasLength(1));
      expect(found.single.probes, 2);
      w.stop();
    });
  });

  group('a download check', () {
    test('passes only when every byte came', () {
      expect(
        StallWatch.downloadPassed({'bytes': 65536, 'ms': 900}, 65536),
        isTrue,
      );
      expect(
        StallWatch.downloadPassed({'bytes': 9000, 'ms': 5000}, 65536),
        isFalse,
      );
    });

    test('fails with nothing measured', () {
      expect(StallWatch.downloadPassed(null, 65536), isFalse);
    });

    test('says nothing when the page itself refused', () {
      expect(
        StallWatch.downloadPassed({
          'bytes': 0,
          'ms': 300,
          'status': 403,
        }, 65536),
        isNull,
      );
    });
  });

  group('a look now (VpnService.beatNow)', () {
    test('waits for the check the timer started, and reads nothing more', () {
      fakeAsync((async) {
        final w = watch(async)..start();
        readings = [(up: 4000, down: 0), (up: 4000, down: 0)];
        // The timer's tick, held while the process was frozen, reads and
        // checks.
        async.elapse(const Duration(minutes: 1));
        expect(probes, 1);

        var looked = false;
        unawaited(w.look().then((_) => looked = true));
        async.flushMicrotasks();
        expect(looked, isFalse);

        async.elapse(StallWatch.defaultCheckGap);
        expect(looked, isFalse);
        async.elapse(StallWatch.defaultCheckGap);
        expect(found, hasLength(1));
        expect(looked, isTrue);
        // The look read nothing of its own: the tunnel was checked.
        expect(readings, hasLength(1));
        expect(probes, 3);
        w.stop();
      });
    });

    test('waits for a reading the timer asked for, and the check it calls '
        'for', () {
      fakeAsync((async) {
        final read = Completer<TunnelCounts?>();
        var reads = 0;
        final w = StallWatch(
          read: () {
            reads++;
            return read.future;
          },
          probe: () async {
            probes++;
            return true;
          },
          onStall: found.add,
          now: () => now.add(async.elapsed),
        )..start();
        async.elapse(const Duration(minutes: 1));
        expect(reads, 1);

        var looked = false;
        unawaited(w.look().then((_) => looked = true));
        async.flushMicrotasks();
        expect(looked, isFalse);

        read.complete((up: 4000, down: 0));
        async.flushMicrotasks();
        expect(probes, 1);
        expect(looked, isTrue);
        expect(reads, 1);
        w.stop();
      });
    });

    test('reads nothing when the watch read less than half its interval '
        'ago', () {
      fakeAsync((async) {
        final w = watch(async)..start();
        readings = [(up: 300, down: 0), (up: 300, down: 0)];
        // The timer's held tick reads as the process thaws.
        async.elapse(const Duration(minutes: 1));
        expect(readings, hasLength(1));

        async.elapse(const Duration(seconds: 29));
        unawaited(w.look());
        async.flushMicrotasks();
        expect(readings, hasLength(1));

        async.elapse(const Duration(seconds: 1));
        unawaited(w.look());
        async.flushMicrotasks();
        expect(readings, isEmpty);
        w.stop();
      });
    });

    test('a look\'s own reading counts as the last one', () {
      fakeAsync((async) {
        final w = watch(async)..start();
        readings = [(up: 300, down: 0), (up: 300, down: 0)];
        unawaited(w.look());
        async.flushMicrotasks();
        expect(readings, hasLength(1));
        async.elapse(const Duration(seconds: 10));
        unawaited(w.look());
        async.flushMicrotasks();
        expect(readings, hasLength(1));
        w.stop();
      });
    });

    test('no reading, or a clock set back, does not hold the next look', () {
      fakeAsync((async) {
        var clock = now;
        final w = StallWatch(
          read: () async => readings.isEmpty ? null : readings.removeAt(0),
          probe: () async => true,
          onStall: found.add,
          now: () => clock.add(async.elapsed),
        )..start();
        // No reading: nothing counts as read.
        async.elapse(const Duration(minutes: 1));
        readings = [(up: 300, down: 0), (up: 300, down: 0)];
        unawaited(w.look());
        async.flushMicrotasks();
        expect(readings, hasLength(1));

        clock = clock.subtract(const Duration(hours: 1));
        unawaited(w.look());
        async.flushMicrotasks();
        expect(readings, isEmpty);
        w.stop();
      });
    });

    test('with nothing running reads at once', () {
      fakeAsync((async) {
        final w = watch(async)..start();
        readings = [(up: 4000, down: 0)];
        answers = [true];
        var looked = false;
        unawaited(w.look().then((_) => looked = true));
        async.flushMicrotasks();
        expect(readings, isEmpty);
        expect(probes, 1);
        expect(looked, isTrue);
        w.stop();
      });
    });
  });

  test('the median of an even and an odd list', () {
    expect(StallWatch.median([3, 1, 2]), 2);
    expect(StallWatch.median([4, 1, 3, 2]), 2.5);
  });

  group('on Windows and macOS', () {
    tearDown(() {
      StallWatch.platformForTest = null;
      DoorSweep.checksAroundTunnel = false;
    });

    test('runs only while the service says the checks go around the '
        'tunnel', () {
      for (final (platform, said, runs) in [
        (TargetPlatform.windows, false, false),
        (TargetPlatform.windows, true, true),
        (TargetPlatform.macOS, false, false),
        (TargetPlatform.macOS, true, true),
        // Android and iOS do not wait for it; Linux runs no client.
        (TargetPlatform.android, false, true),
        (TargetPlatform.iOS, false, true),
        (TargetPlatform.linux, true, false),
      ]) {
        StallWatch.platformForTest = platform;
        DoorSweep.checksAroundTunnel = said;
        expect(StallWatch.supported, runs, reason: '$platform, said $said');
      }
    });

    group('the service', () {
      const tunnel = MethodChannel('fortiva/tunnel');
      const statusChannel = EventChannel('fortiva/tunnel/status');
      late Object? Function() around;
      late int asked;

      setUp(() {
        TestWidgetsFlutterBinding.ensureInitialized();
        SharedPreferences.setMockInitialValues({});
        asked = 0;
        around = () => true;
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(tunnel, (call) async {
          if (call.method == 'checksAroundTunnel') {
            asked++;
            return around();
          }
          return call.method == 'getStatus' ? 'disconnected' : null;
        });
        messenger.setMockStreamHandler(
          statusChannel,
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        VpnService.checksAroundOverride = true;
      });

      tearDown(() {
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(tunnel, null);
        messenger.setMockStreamHandler(statusChannel, null);
        VpnService.checksAroundOverride = null;
      });

      for (final platform in [TargetPlatform.windows, TargetPlatform.macOS]) {
        test('on $platform starts the watch once the service said yes, '
            'and stops it with the tunnel', () async {
          StallWatch.platformForTest = platform;
          final service = VpnService(
            events: _Reporter(),
            diagnostics: _NoDiagnostics(),
          );
          addTearDown(service.dispose);

          service.applyNativeStatus('connected');
          expect(
            service.stallWatch.active,
            isFalse,
            reason: 'not before the service answered',
          );
          await pumpEventQueue();
          expect(asked, 1);
          expect(DoorSweep.checksAroundTunnel, isTrue);
          expect(service.stallWatch.active, isTrue);

          service.applyNativeStatus('disconnected');
          await pumpEventQueue();
          expect(DoorSweep.checksAroundTunnel, isFalse);
          expect(service.stallWatch.active, isFalse);
        });

        test('on $platform keeps the watch off with a service that does not '
            'say yes', () async {
          StallWatch.platformForTest = platform;
          final service = VpnService(
            events: _Reporter(),
            diagnostics: _NoDiagnostics(),
          );
          addTearDown(service.dispose);

          // An older service, or the Mac's today: hello has no yes.
          around = () => false;
          service.applyNativeStatus('connected');
          await pumpEventQueue();
          expect(asked, 1);
          expect(service.stallWatch.active, isFalse);
          service.applyNativeStatus('disconnected');
          await pumpEventQueue();

          // No service to ask.
          around = () => throw PlatformException(code: 'SERVICE_UNAVAILABLE');
          service.applyNativeStatus('connected');
          await pumpEventQueue();
          expect(asked, 2);
          expect(DoorSweep.checksAroundTunnel, isFalse);
          expect(service.stallWatch.active, isFalse);
        });
      }

      test('the backend\'s switch turns it off on the desktop too', () async {
        StallWatch.platformForTest = TargetPlatform.windows;
        StallWatch.enabled = false;
        addTearDown(() => StallWatch.enabled = true);
        final service = VpnService(
          events: _Reporter(),
          diagnostics: _NoDiagnostics(),
        );
        addTearDown(service.dispose);
        service.applyNativeStatus('connected');
        await pumpEventQueue();
        expect(DoorSweep.checksAroundTunnel, isTrue);
        expect(service.stallWatch.active, isFalse);
      });
    });
  });
}

class _Reporter extends VpnEventReporter {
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

  @override
  Future<void> flush() async {}
}

class _NoDiagnostics extends ConnectDiagnostics {
  _NoDiagnostics() : super(channel: null);

  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async => {};
}
