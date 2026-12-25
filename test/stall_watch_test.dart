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

  // The throughput sample, 30 s after the connect, got no rate through one
  // of this device's own doors (clients #590). The checks start at once
  // rather than at the counters' first reading, a minute in, and they are
  // what decide: a failed sample alone never ends the session.
  group('after a failed throughput sample', () {
    const resting = StallWatchSettings(throttleCooldown: Duration(minutes: 5));
    late List<StallFinding> told;

    StallWatch sampleWatch(FakeAsync async, {bool listens = true}) =>
        StallWatch(
          read: () async => readings.isEmpty ? null : readings.removeAt(0),
          probe: () async {
            probes++;
            return answers.isEmpty ? false : answers.removeAt(0);
          },
          onStall: found.add,
          onThrottle: listens ? told.add : null,
          settings: () => resting,
          now: () => now.add(async.elapsed),
        );

    setUp(() => told = []);

    test('the tunnel is checked at once', () {
      fakeAsync((async) {
        final w = sampleWatch(async)..start();
        async.elapse(const Duration(seconds: 30));
        answers = [true];
        w.sampleFailed();
        async.flushMicrotasks();
        expect(probes, 1);
        expect(told, isEmpty);
        expect(found, isEmpty);
        w.stop();
      });
    });

    test('with no reading, every check failing is told as a throttle '
        'finding is, and the watch goes on', () {
      fakeAsync((async) {
        final w = sampleWatch(async)..start();
        async.elapse(const Duration(seconds: 30));
        w.sampleFailed();
        async.flushMicrotasks();
        expect(probes, 1);
        expect(w.doubting, isTrue);
        async.elapse(const Duration(seconds: 20));
        expect(probes, 3);

        final f = told.single;
        expect(f.trigger, StallWatch.triggerSample);
        expect(f.facts, {
          'stall_trigger': 'sample',
          'stall_probes': 3,
          'stall_quiet_s': 50,
        });
        expect(found, isEmpty);
        expect(w.fired, isFalse);
        expect(w.active, isTrue);
        expect(w.doubting, isFalse);

        // The watch goes on, and still finds a tunnel that dies.
        readings = [(up: 4000, down: 0)];
        async.elapse(const Duration(seconds: 30));
        async.elapse(const Duration(seconds: 20));
        expect(probes, 6);
        expect(found.single.trigger, StallWatch.triggerCounters);
        expect(told, hasLength(1));
        w.stop();
      });
    });

    test('with no one to tell, it ends nothing', () {
      fakeAsync((async) {
        final w = sampleWatch(async, listens: false)..start();
        w.sampleFailed();
        async.elapse(const Duration(seconds: 25));
        expect(probes, 3);
        expect(found, isEmpty);
        expect(w.fired, isFalse);
        expect(w.active, isTrue);
        // And it rests as after a finding it told.
        w.sampleFailed();
        async.flushMicrotasks();
        expect(probes, 3);
        w.stop();
      });
    });

    test('a check that passes starts the rest', () {
      fakeAsync((async) {
        final w = sampleWatch(async)..start();
        answers = [true, true];
        w.sampleFailed();
        async.flushMicrotasks();
        expect(probes, 1);
        async.elapse(const Duration(minutes: 4, seconds: 59));
        w.sampleFailed();
        async.flushMicrotasks();
        expect(probes, 1);
        async.elapse(const Duration(seconds: 1));
        w.sampleFailed();
        async.flushMicrotasks();
        expect(probes, 2);
        w.stop();
      });
    });

    test('a finding told starts the rest too', () {
      fakeAsync((async) {
        final w = sampleWatch(async)..start();
        w.sampleFailed();
        async.elapse(const Duration(seconds: 20));
        expect(told, hasLength(1));
        w.sampleFailed();
        async.flushMicrotasks();
        expect(probes, 3);
        async.elapse(const Duration(minutes: 5));
        w.sampleFailed();
        async.elapse(const Duration(seconds: 20));
        expect(probes, 6);
        expect(told, hasLength(2));
        w.stop();
      });
    });

    test('nothing while a check runs', () {
      fakeAsync((async) {
        final w = sampleWatch(async)..start();
        answers = [false, true];
        w.sampleFailed();
        async.flushMicrotasks();
        expect(probes, 1);
        w.sampleFailed();
        async.flushMicrotasks();
        expect(probes, 1);
        async.elapse(StallWatch.defaultCheckGap);
        expect(probes, 2);
        expect(told, isEmpty);
        w.stop();
      });
    });

    test('nothing while the counters\' check runs', () {
      fakeAsync((async) {
        final w = sampleWatch(async)..start();
        readings = [(up: 4000, down: 0)];
        answers = [false, true];
        async.elapse(const Duration(minutes: 1));
        expect(probes, 1);
        w.sampleFailed();
        async.flushMicrotasks();
        expect(probes, 1);
        async.elapse(StallWatch.defaultCheckGap);
        expect(probes, 2);
        expect(told, isEmpty);
        expect(found, isEmpty);
        w.stop();
      });
    });

    test('nothing once the tunnel was called dead', () {
      fakeAsync((async) {
        final w = sampleWatch(async)..start();
        readings = [(up: 4000, down: 0)];
        async.elapse(const Duration(minutes: 1, seconds: 20));
        expect(found, hasLength(1));
        expect(w.fired, isTrue);
        w.sampleFailed();
        async.elapse(const Duration(seconds: 25));
        expect(probes, 3);
        expect(told, isEmpty);
        w.stop();
      });
    });

    test('nothing while no tunnel is watched', () {
      fakeAsync((async) {
        final w = sampleWatch(async);
        w.sampleFailed();
        async.elapse(const Duration(seconds: 25));
        expect(probes, 0);
        w.start();
        w.stop();
        w.sampleFailed();
        async.elapse(const Duration(seconds: 25));
        expect(probes, 0);
        expect(told, isEmpty);
        expect(found, isEmpty);
      });
    });

    test('a tunnel that goes down while it is checked is not reported', () {
      fakeAsync((async) {
        final w = sampleWatch(async)..start();
        w.sampleFailed();
        async.flushMicrotasks();
        expect(probes, 1);
        w.stop();
        async.elapse(const Duration(seconds: 25));
        expect(probes, 1);
        expect(told, isEmpty);
        expect(found, isEmpty);
      });
    });

    // The checks can cover the watch's first reading, a minute in, which
    // then never runs: a tick that finds a check running reads nothing.
    // So the counters are read as the last check fails, and judged as the
    // counters trigger judges them (clients #781, review round 1).
    group('the reading taken when every check failed', () {
      late int reads;
      Duration? stalledAt;

      /// Each check waits out a 5 s limit and fails, as one through a dead
      /// path does.
      StallWatch slowWatch(FakeAsync async, {bool listens = true}) =>
          StallWatch(
            read: () async {
              reads++;
              return readings.isEmpty ? null : readings.removeAt(0);
            },
            probe: () async {
              probes++;
              await Future<void>.delayed(const Duration(seconds: 5));
              return answers.isEmpty ? false : answers.removeAt(0);
            },
            onStall: (f) {
              found.add(f);
              stalledAt = async.elapsed;
            },
            onThrottle: listens ? told.add : null,
            settings: () => resting,
            now: () => now.add(async.elapsed),
          );

      /// Every reading of a dead tunnel: apps sent, nothing came back.
      List<TunnelCounts?> dead() => [
        for (var i = 0; i < 10; i++) (up: 4000, down: 0),
      ];

      setUp(() {
        reads = 0;
        stalledAt = null;
      });

      test('without a failed sample, the counters call a dead tunnel dead '
          '95 s in', () {
        fakeAsync((async) {
          final w = slowWatch(async)..start();
          readings = dead();
          async.elapse(const Duration(minutes: 2));
          expect(stalledAt, const Duration(seconds: 95));
          expect(found.single.trigger, StallWatch.triggerCounters);
          w.stop();
        });
      });

      test('sent something and got nothing back: the tunnel is called dead '
          'as the checks end, sooner than the counters would', () {
        fakeAsync((async) {
          final w = slowWatch(async)..start();
          // Read as the checks start, and as they end.
          readings = [(up: 1000, down: 0), (up: 3000, down: 0)];
          // The sample waits out its own 10 s limit, 30 s after the
          // connect, so it fails 40 s in.
          async.elapse(const Duration(seconds: 40));
          w.sampleFailed();
          // Its checks run 40 to 45, 55 to 60 and 70 to 75 s in, over the
          // watch's first tick at 60 s.
          async.elapse(const Duration(seconds: 34));
          expect(found, isEmpty);
          expect(reads, 1);
          async.elapse(const Duration(seconds: 1));
          expect(reads, 2);
          expect(probes, 3);
          expect(stalledAt, const Duration(seconds: 75));
          final f = found.single;
          expect(f.trigger, StallWatch.triggerSample);
          expect(f.facts, {
            'stall_trigger': 'sample',
            'stall_probes': 3,
            'stall_quiet_s': 75,
            'stall_up_bytes': 4000,
            'stall_down_bytes': 0,
          });
          expect(told, isEmpty);
          expect(w.fired, isTrue);
          async.elapse(const Duration(minutes: 3));
          expect(found, hasLength(1));
          w.stop();
        });
      });

      test('with no one to tell, a dead reading still calls it dead', () {
        fakeAsync((async) {
          final w = slowWatch(async, listens: false)..start();
          readings = dead();
          async.elapse(const Duration(seconds: 40));
          w.sampleFailed();
          async.elapse(const Duration(seconds: 35));
          expect(stalledAt, const Duration(seconds: 75));
          expect(found.single.trigger, StallWatch.triggerSample);
          w.stop();
        });
      });

      test('data came back: the finding is told with the reading, and the '
          'watch goes on', () {
        fakeAsync((async) {
          final w = slowWatch(async)..start();
          readings = [(up: 1000, down: 10000), (up: 3000, down: 20000)];
          async.elapse(const Duration(seconds: 40));
          w.sampleFailed();
          async.elapse(const Duration(seconds: 35));
          expect(found, isEmpty);
          // The two readings added up. Data last came back by the reading
          // as the checks started, 35 s before the finding.
          expect(told.single.facts, {
            'stall_trigger': 'sample',
            'stall_probes': 3,
            'stall_quiet_s': 35,
            'stall_up_bytes': 4000,
            'stall_down_bytes': 30000,
          });
          expect(w.fired, isFalse);
          expect(w.active, isTrue);
          w.stop();
        });
      });

      test('nothing sent and nothing back is an idle phone: the finding is '
          'told, and nothing ends', () {
        fakeAsync((async) {
          final w = slowWatch(async)..start();
          readings = [(up: 300, down: 0)];
          async.elapse(const Duration(seconds: 40));
          w.sampleFailed();
          async.elapse(const Duration(seconds: 35));
          expect(found, isEmpty);
          expect(told.single.trigger, StallWatch.triggerSample);
          expect(w.fired, isFalse);
          w.stop();
        });
      });

      test('a check that passed reads the counters once more, and neither '
          'reading decides anything', () {
        fakeAsync((async) {
          final w = slowWatch(async)..start();
          readings = dead();
          answers = [false, true];
          async.elapse(const Duration(seconds: 40));
          w.sampleFailed();
          // The counters are read as the checks start. Check 2 runs 55 to
          // 60 s in. The tick at 60 s finds it running and reads nothing,
          // and then it passes.
          async.elapse(const Duration(seconds: 19));
          expect(probes, 2);
          expect(reads, 1);
          async.elapse(const Duration(seconds: 2));
          expect(probes, 2);
          expect(reads, 2);
          expect(found, isEmpty);
          expect(told, isEmpty);
          expect(w.doubting, isFalse);
          w.stop();
        });
      });

      // The app came to the front while the checks ran. A look of its own
      // would find nothing new, so it makes none, and the reading taken
      // as the checks end is judged as that look would judge it.
      test('the app opened while the checks ran: nothing back calls the '
          'tunnel dead, as its own look would', () {
        fakeAsync((async) {
          final w = slowWatch(async)..start();
          // Little sent and nothing back: alone, that is an idle phone.
          readings = [(up: 100, down: 0), (up: 200, down: 0)];
          async.elapse(const Duration(seconds: 40));
          w.sampleFailed();
          async.elapse(const Duration(seconds: 10));
          w.resumed();
          async.flushMicrotasks();
          expect(reads, 1);
          expect(probes, 1);
          async.elapse(const Duration(seconds: 25));
          expect(reads, 2);
          expect(probes, 3);
          expect(stalledAt, const Duration(seconds: 75));
          expect(found.single.trigger, StallWatch.triggerSample);
          expect(told, isEmpty);
          w.stop();
        });
      });

      // The app came to the front just before the checks started, and its
      // look was still waiting for its reading when they did (clients
      // #781, review round 3).
      test('the app opened while the checks started: nothing back calls '
          'the tunnel dead, as its own look would', () {
        fakeAsync((async) {
          // A read takes 300 ms, as a call to the platform can.
          final w = StallWatch(
            read: () async {
              reads++;
              await Future<void>.delayed(const Duration(milliseconds: 300));
              return (up: 0, down: 0);
            },
            probe: () async {
              probes++;
              await Future<void>.delayed(const Duration(seconds: 5));
              return false;
            },
            onStall: (f) {
              found.add(f);
              stalledAt = async.elapsed;
            },
            onThrottle: told.add,
            settings: () => resting,
            now: () => now.add(async.elapsed),
          )..start();
          async.elapse(const Duration(seconds: 40));
          w.resumed();
          async.elapse(const Duration(milliseconds: 100));
          w.sampleFailed();
          // The reading as the checks start answers 40.4 s in. The checks
          // run 40.4 to 45.4, 55.4 to 60.4 and 70.4 to 75.4 s in, and the
          // reading taken then answers 75.7 s in.
          async.elapse(const Duration(seconds: 40));
          expect(probes, 3);
          expect(reads, 3);
          expect(stalledAt, const Duration(seconds: 75, milliseconds: 700));
          expect(found.single.trigger, StallWatch.triggerSample);
          expect(told, isEmpty);
          w.stop();
        });
      });

      test('the app opened while the checks ran, with no reading: the '
          'tunnel is called dead, as its own look calls it', () {
        fakeAsync((async) {
          final w = slowWatch(async)..start();
          async.elapse(const Duration(seconds: 40));
          w.sampleFailed();
          async.elapse(const Duration(seconds: 10));
          w.resumed();
          async.elapse(const Duration(seconds: 25));
          expect(reads, 2);
          expect(stalledAt, const Duration(seconds: 75));
          expect(found.single.facts, {
            'stall_trigger': 'sample',
            'stall_probes': 3,
            'stall_quiet_s': 75,
          });
          w.stop();
        });
      });

      test('the app opened while the checks ran, and one passed: nothing '
          'ends, and the look counts as made', () {
        fakeAsync((async) {
          final w = slowWatch(async)..start();
          readings = [(up: 300, down: 0)];
          answers = [false, true];
          async.elapse(const Duration(seconds: 40));
          w.sampleFailed();
          async.elapse(const Duration(seconds: 10));
          w.resumed();
          async.elapse(const Duration(seconds: 11));
          expect(probes, 2);
          expect(found, isEmpty);
          expect(told, isEmpty);
          // Within the resume gap, the app coming to the front again
          // makes no look.
          final before = reads;
          w.resumed();
          async.flushMicrotasks();
          expect(reads, before);
          expect(probes, 2);
          w.stop();
        });
      });

      test('a tunnel that goes down during the reading is not reported', () {
        fakeAsync((async) {
          final w = StallWatch(
            read: () async {
              reads++;
              await Future<void>.delayed(const Duration(seconds: 2));
              return (up: 4000, down: 0);
            },
            probe: () async => false,
            onStall: found.add,
            onThrottle: told.add,
            settings: () => resting,
            now: () => now.add(async.elapsed),
          )..start();
          w.sampleFailed();
          // Read 0 to 2 s in as the checks start, checked 2, 12 and 22 s
          // in, and read from 22 s in as they end.
          async.elapse(const Duration(seconds: 23));
          expect(reads, 2);
          w.stop();
          async.elapse(const Duration(seconds: 5));
          expect(found, isEmpty);
          expect(told, isEmpty);
        });
      });
    });

    // A check that passes can end after the watch's first reading, a minute
    // in, which then never runs, and the check's own download comes back
    // through the tunnel's counters. So the counters are read as it passes,
    // and that reading decides nothing: the next one covers only the time
    // after the check (clients #781, review round 2).
    group('a check that passes', () {
      /// The core's counters. Every read takes them and starts them at 0,
      /// as on Android and in the iOS extension's core.
      late int up;
      late int down;
      Duration? stalledAt;

      /// A tunnel that dies [diesAt] after the connect. Each second, apps
      /// send and get back [live] while it lives, and send [deadUp] with
      /// nothing back once it died. The throughput sample takes the
      /// counters 30 s in and fails 40 s in. Each check takes the time
      /// [checks] gives it, 5 s and failing once the list ends, and one
      /// that passes on a live tunnel brings 64 KiB down through it.
      void run(
        FakeAsync async, {
        required Duration diesAt,
        required List<(Duration, bool)> checks,
        required TunnelCounts live,
        required int deadUp,
      }) {
        bool alive() => async.elapsed < diesAt;
        final clock = Timer.periodic(const Duration(seconds: 1), (_) {
          if (alive()) {
            up += live.up;
            down += live.down;
          } else {
            up += deadUp;
          }
        });
        TunnelCounts take() {
          final counts = (up: up, down: down);
          up = 0;
          down = 0;
          return counts;
        }

        final w = StallWatch(
          read: () async => take(),
          probe: () async {
            final (took, passes) = checks.isEmpty
                ? (const Duration(seconds: 5), false)
                : checks.removeAt(0);
            await Future<void>.delayed(took);
            if (!passes || !alive()) return false;
            down += 65536;
            return true;
          },
          onStall: (f) {
            found.add(f);
            stalledAt = async.elapsed;
          },
          onThrottle: told.add,
          settings: () => resting,
          now: () => now.add(async.elapsed),
        )..start();
        async.elapse(const Duration(seconds: 30));
        take();
        async.elapse(const Duration(seconds: 10));
        w.sampleFailed();
        async.elapse(const Duration(minutes: 5));
        w.stop();
        clock.cancel();
      }

      setUp(() {
        up = 0;
        down = 0;
        stalledAt = null;
      });

      test('after the first tick: a tunnel that dies just after is called '
          'dead at the next tick\'s checks', () {
        fakeAsync((async) {
          // Check 1 fails 45 s in. Check 2 runs from 55 s and passes 61 s
          // in, after the tick at 60 s, which read nothing. The tunnel
          // dies 63 s in.
          run(
            async,
            diesAt: const Duration(seconds: 63),
            checks: [
              (const Duration(seconds: 5), false),
              (const Duration(seconds: 6), true),
            ],
            live: (up: 100, down: 100),
            deadUp: 100,
          );
          // The reading at 120 s covers 61 to 120 s, with almost nothing
          // back, and its checks fail 125, 140 and 155 s in. A reading
          // from 30 s would hold the check's 64 KiB, and the tunnel would
          // be called dead only at 215 s.
          expect(stalledAt, const Duration(seconds: 155));
          expect(found.single.trigger, StallWatch.triggerCounters);
          expect(told, isEmpty);
        });
      });

      test('before the first tick: its download is not in that tick\'s '
          'reading', () {
        fakeAsync((async) {
          // Check 1 passes 45 s in. The phone is idle until the tunnel
          // dies 50 s in, and then sends with nothing back.
          run(
            async,
            diesAt: const Duration(seconds: 50),
            checks: [(const Duration(seconds: 5), true)],
            live: (up: 0, down: 0),
            deadUp: 200,
          );
          // The reading at 60 s covers 45 to 60 s, and its checks fail 65,
          // 80 and 95 s in, as on a tunnel the sample never looked at.
          expect(stalledAt, const Duration(seconds: 95));
          expect(found.single.trigger, StallWatch.triggerCounters);
          expect(told, isEmpty);
        });
      });

      test('a tunnel that stays alive is never called dead', () {
        fakeAsync((async) {
          run(
            async,
            diesAt: const Duration(hours: 1),
            checks: [
              (const Duration(seconds: 5), false),
              (const Duration(seconds: 6), true),
            ],
            live: (up: 100, down: 100),
            deadUp: 100,
          );
          expect(found, isEmpty);
          expect(told, isEmpty);
        });
      });
    });

    // The readings taken as the checks start and when every check failed
    // take the counters, as every reading does. When they do not call the
    // tunnel dead and the checks got almost nothing back, the bytes sent
    // go into the next tick's reading. Without that, the tick would cover
    // a shorter time than with no sample, and a phone that sends slowly on
    // a dead tunnel would need one more tick to send enough to be checked
    // (clients #781, review rounds 3, 4 and 5).
    group('a reading that decided nothing', () {
      Duration? stalledAt;

      /// Apps send [rate] bytes a second from the connect on, with
      /// nothing back. [sentBy] and [backBy], when given, are the bytes
      /// sent and back from the connect to a time in ms instead. Every
      /// read takes the counters and starts them at 0. The throughput
      /// sample takes them 30 s after the connect and fails [failsAt]. It
      /// is told to the watch only when [report] is true. Each check fails
      /// after [probeTakes]. The watch's own readings get [extra] added,
      /// one by one.
      void run(
        FakeAsync async, {
        int rate = 0,
        int Function(int ms)? sentBy,
        int Function(int ms)? backBy,
        required Duration failsAt,
        required Duration probeTakes,
        bool report = true,
        List<TunnelCounts> extra = const [],
      }) {
        final sent = sentBy ?? (ms) => rate * ms ~/ 1000;
        final back = backBy ?? (_) => 0;
        var last = 0;
        final more = [...extra];
        TunnelCounts take({bool watch = true}) {
          final from = last;
          final to = async.elapsed.inMilliseconds;
          last = to;
          final counts = (
            up: sent(to) - sent(from),
            down: back(to) - back(from),
          );
          if (!watch || more.isEmpty) return counts;
          final add = more.removeAt(0);
          return (up: counts.up + add.up, down: counts.down + add.down);
        }

        final w = StallWatch(
          read: () async => take(),
          probe: () async {
            probes++;
            await Future<void>.delayed(probeTakes);
            return false;
          },
          onStall: (f) {
            found.add(f);
            stalledAt = async.elapsed;
          },
          onThrottle: told.add,
          settings: () => resting,
          now: () => now.add(async.elapsed),
        )..start();
        async.elapse(const Duration(seconds: 30));
        take(watch: false);
        async.elapse(failsAt - const Duration(seconds: 30));
        if (report) w.sampleFailed();
        async.elapse(const Duration(minutes: 5));
        w.stop();
      }

      setUp(() => stalledAt = null);

      test('a slow sender is called dead when it would be with no sample', () {
        fakeAsync((async) {
          // With no sample, the tick at 60 s reads 600 B, and the one at
          // 120 s reads 1200 B and starts checks that fail 125, 140 and
          // 155 s in.
          run(
            async,
            rate: 20,
            failsAt: const Duration(seconds: 40),
            probeTakes: const Duration(seconds: 5),
            report: false,
          );
          expect(stalledAt, const Duration(seconds: 155));
          expect(found.single.trigger, StallWatch.triggerCounters);
        });
        found.clear();
        probes = 0;
        fakeAsync((async) {
          // The sample's checks fail 45, 60 and 75 s in, and the reading
          // then holds 900 B sent, too little to say anything. The tick at
          // 120 s reads 900 B more and judges 1800 B.
          run(
            async,
            rate: 20,
            failsAt: const Duration(seconds: 40),
            probeTakes: const Duration(seconds: 5),
          );
          expect(told.single.trigger, StallWatch.triggerSample);
          expect(told.single.up, 900);
          expect(stalledAt, const Duration(seconds: 155));
          expect(found.single.trigger, StallWatch.triggerCounters);
          expect(found.single.up, 1800);
        });
      });

      test('with checks that fail at once, a slow sender is called dead '
          'when it would be with no sample', () {
        const quick = Duration(milliseconds: 200);
        fakeAsync((async) {
          // With no sample, the tick at 60 s reads 1200 B and starts
          // checks that fail 60.2, 70.4 and 80.6 s in.
          run(
            async,
            rate: 40,
            failsAt: const Duration(seconds: 31),
            probeTakes: quick,
            report: false,
          );
          expect(stalledAt, const Duration(seconds: 80, milliseconds: 600));
        });
        found.clear();
        probes = 0;
        fakeAsync((async) {
          // The sample's checks end 51.6 s in, with 864 B sent. The tick at
          // 60 s reads 336 B more and judges 1200 B.
          run(
            async,
            rate: 40,
            failsAt: const Duration(seconds: 31),
            probeTakes: quick,
          );
          expect(told.single.up, 864);
          expect(stalledAt, const Duration(seconds: 80, milliseconds: 600));
          expect(found.single.up, 1200);
        });
      });

      // Only the bytes sent are carried. Bytes back carried into the next
      // tick could make it look live, and a reading with data back that
      // carried nothing would leave the next tick a shorter time to send
      // in than with no sample (clients #781, review round 4).
      test('a slow sender with a trickle back is called dead when it would '
          'be with no sample', () {
        int sentBy(int ms) => 20 * ms ~/ 1000;
        int backBy(int ms) => 12 * ms ~/ 1000;
        fakeAsync((async) {
          // With no sample, the tick at 60 s reads 600 B sent and 360 B
          // back. The one at 120 s reads 1200 B sent and 720 B back, and
          // starts checks that fail 125, 140 and 155 s in.
          run(
            async,
            sentBy: sentBy,
            backBy: backBy,
            failsAt: const Duration(seconds: 40),
            probeTakes: const Duration(seconds: 5),
            report: false,
          );
          expect(stalledAt, const Duration(seconds: 155));
          expect(found.single.quietFor, const Duration(seconds: 155));
        });
        found.clear();
        probes = 0;
        fakeAsync((async) {
          // The reading as the sample's checks end holds 900 B sent and
          // 540 B back. The tick at 120 s judges 1800 B sent and only its
          // own 540 B back. With the 540 B back carried too, it would
          // judge 1080 B back and call the tunnel live, and the tunnel
          // would be called dead only at 215 s.
          run(
            async,
            sentBy: sentBy,
            backBy: backBy,
            failsAt: const Duration(seconds: 40),
            probeTakes: const Duration(seconds: 5),
          );
          expect(told.single.up, 900);
          expect(told.single.down, 540);
          expect(stalledAt, const Duration(seconds: 155));
          expect(found.single.trigger, StallWatch.triggerCounters);
          expect(found.single.up, 1800);
          expect(found.single.down, 540);
          expect(found.single.quietFor, const Duration(seconds: 155));
        });
      });

      test('a sender that speeds up with a trickle back is called dead when '
          'it would be with no sample', () {
        // 10 B/s until 75 s, then 40 B/s, with 13 B/s back.
        int sentBy(int ms) =>
            ms <= 75000 ? 10 * ms ~/ 1000 : 750 + 40 * (ms - 75000) ~/ 1000;
        int backBy(int ms) => 13 * ms ~/ 1000;
        fakeAsync((async) {
          // With no sample, the tick at 60 s reads 300 B sent, and the one
          // at 120 s reads 1950 B sent and 780 B back and starts checks
          // that fail 125, 140 and 155 s in.
          run(
            async,
            sentBy: sentBy,
            backBy: backBy,
            failsAt: const Duration(seconds: 40),
            probeTakes: const Duration(seconds: 5),
            report: false,
          );
          expect(stalledAt, const Duration(seconds: 155));
        });
        found.clear();
        probes = 0;
        fakeAsync((async) {
          // The reading as the sample's checks end holds 450 B sent and
          // 585 B back. The tick at 120 s judges 2250 B sent and its own
          // 585 B back. With the 585 B back carried too, it would judge
          // 1170 B back and call the tunnel live.
          run(
            async,
            sentBy: sentBy,
            backBy: backBy,
            failsAt: const Duration(seconds: 40),
            probeTakes: const Duration(seconds: 5),
          );
          expect(told.single.up, 450);
          expect(told.single.down, 585);
          expect(stalledAt, const Duration(seconds: 155));
          expect(found.single.up, 2250);
          expect(found.single.down, 585);
        });
      });

      test('a slow sender is called dead when it would be with no sample, '
          'after the sample\'s own download came back', () {
        int sentBy(int ms) => 20 * ms ~/ 1000;
        // The sample's download brings 2000 B back from 30 to 40 s. Then
        // nothing comes back.
        int backBy(int ms) => (ms - 30000).clamp(0, 10000) ~/ 5;
        fakeAsync((async) {
          // With no sample, the tick at 60 s reads 600 B sent and 2000 B
          // back. The one at 120 s reads 1200 B sent and nothing back, and
          // starts checks that fail 125, 140 and 155 s in.
          run(
            async,
            sentBy: sentBy,
            backBy: backBy,
            failsAt: const Duration(seconds: 40),
            probeTakes: const Duration(seconds: 5),
            report: false,
          );
          expect(stalledAt, const Duration(seconds: 155));
        });
        found.clear();
        probes = 0;
        fakeAsync((async) {
          // The reading as the sample's checks start holds 200 B sent and
          // the sample's 2000 B back, and the one as they end 700 B sent
          // and nothing back. The 700 B sent during the checks are
          // carried, so the tick at 120 s judges 1600 B sent. Without them
          // it would read 900 B, call the phone idle, and the tunnel would
          // be called dead only at 215 s.
          run(
            async,
            sentBy: sentBy,
            backBy: backBy,
            failsAt: const Duration(seconds: 40),
            probeTakes: const Duration(seconds: 5),
          );
          expect(told.single.up, 900);
          expect(told.single.down, 2000);
          expect(stalledAt, const Duration(seconds: 155));
          expect(found.single.up, 1600);
          expect(found.single.down, 0);
        });
      });

      // The bytes sent during the checks hold the checks' own requests,
      // and those before them the sample's. When the checks got data back,
      // nothing is carried (clients #781, review round 5).
      test('only the bytes sent in a time with almost nothing back are '
          'carried, and nothing when the checks got data back', () {
        // The readings as the checks start and as they end, then the tick
        // at 120 s, which reads 4000 B sent and nothing back.
        for (final (before, during, judged) in [
          // Nothing back before or during the checks: both are carried.
          ((up: 500, down: 0), (up: 300, down: 0), 4800),
          // Only the sample's own download came back, before the checks.
          ((up: 500, down: 2000), (up: 300, down: 0), 4300),
          // The checks got data back: nothing is carried.
          ((up: 500, down: 0), (up: 300, down: 2000), 4000),
          ((up: 500, down: 2000), (up: 300, down: 2000), 4000),
        ]) {
          found.clear();
          told.clear();
          stalledAt = null;
          fakeAsync((async) {
            run(
              async,
              failsAt: const Duration(seconds: 40),
              probeTakes: const Duration(seconds: 5),
              extra: [before, during, (up: 4000, down: 0)],
            );
            expect(told.single.up, 800);
            expect(told.single.down, before.down + during.down);
            expect(stalledAt, const Duration(seconds: 155));
            expect(found.single.up, judged, reason: '$before $during');
            expect(found.single.down, 0);
          });
        }
      });

      // A tunnel that answers small requests and cuts each download after
      // 16 KiB, on a phone that sends 2 B/s and nothing else. Every
      // connection through it, the sample's and each check's, sends its
      // request and gets 16 KiB back, then nothing, so each 64 KiB check
      // fails after its 5 s limit. Until the fix for review round 5, the
      // bytes sent as the checks ended, nearly all the checks' own
      // requests, were carried: the tick at 120 s judged them with nothing
      // back, its own check failed, and the drop was filed 155 s in. With
      // no sample, the watch never checks this tunnel (clients #781).
      test('the checks\' own requests never start the next tick\'s check on '
          'a tunnel that cuts each download', () {
        for (final request in [400, 800]) {
          found.clear();
          told.clear();
          stalledAt = null;
          fakeAsync((async) {
            var up = 0;
            var down = 0;
            var last = 0;
            void phone() {
              final ms = async.elapsed.inMilliseconds;
              up += 2 * (ms - last) ~/ 1000;
              last = ms;
            }

            void connection() {
              phone();
              up += request;
              down += 16384;
            }

            TunnelCounts take() {
              phone();
              final counts = (up: up, down: down);
              up = 0;
              down = 0;
              return counts;
            }

            final w = StallWatch(
              read: () async => take(),
              probe: () async {
                probes++;
                connection();
                await Future<void>.delayed(const Duration(seconds: 5));
                return false;
              },
              onStall: (f) {
                found.add(f);
                stalledAt = async.elapsed;
              },
              onThrottle: told.add,
              settings: () => resting,
              now: () => now.add(async.elapsed),
            )..start();
            async.elapse(const Duration(seconds: 30));
            take();
            connection();
            async.elapse(const Duration(seconds: 10));
            w.sampleFailed();
            async.elapse(const Duration(minutes: 15));
            // The checks fail 45, 60 and 75 s in. Before them the counters
            // hold the sample's request and its 16 KiB, and as they end the
            // checks' 3 requests and 48 KiB.
            expect(told.single.trigger, StallWatch.triggerSample);
            expect(told.single.up, 4 * request + 90, reason: '$request');
            expect(told.single.down, 4 * 16384);
            expect(found, isEmpty, reason: '$request');
            expect(stalledAt, isNull);
            expect(w.fired, isFalse);
            expect(w.active, isTrue);
            expect(probes, 3);
            w.stop();
          });
          probes = 0;
        }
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
