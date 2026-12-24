import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/data/models/stall_watch_settings.dart';
import 'package:fortiva_vpn/services/stall_watch.dart';

/// The stall watch's quiet check on Windows and macOS, while the window is
/// closed and the app runs on in the tray (clients #583).
///
/// A tunnel whose doors take no new connection reads 0 sent and 0 back, as
/// an idle computer does (#506), so the watch never checked it. While the
/// window is closed, the watch now checks such a quiet tunnel the way the
/// Android keeper does (#771): after one keeper run of quiet, then every
/// keeperQuietEvery runs, and it calls the tunnel dead only when the
/// computer shows it is online and one more check fails. 0, the backend's
/// default, is off.
void main() {
  late List<TunnelCounts?> readings;
  late List<bool> answers;
  late int probes;
  late List<StallFinding> found;
  late bool closed;
  late List<String?> onlineAnswers;
  late int onlineAsks;
  late StallWatchSettings settings;
  late Duration onlineTakes;

  StallWatch watch({
    Duration interval = StallWatch.keeperRun,
    bool phone = false,
    bool withOnline = true,
  }) => StallWatch(
    read: () async => readings.isEmpty ? null : readings.removeAt(0),
    probe: () async {
      probes++;
      return answers.isEmpty ? false : answers.removeAt(0);
    },
    onStall: found.add,
    interval: interval,
    checkGap: const Duration(seconds: 10),
    settings: () => settings,
    quietWatch: phone ? null : () => closed,
    online: withOnline
        ? () async {
            onlineAsks++;
            await Future<void>.delayed(onlineTakes);
            return onlineAnswers.isEmpty
                ? 'control'
                : onlineAnswers.removeAt(0);
          }
        : null,
  );

  const quiet = (up: 0, down: 0);

  setUp(() {
    readings = [];
    answers = [];
    probes = 0;
    found = [];
    closed = true;
    onlineAnswers = [];
    onlineAsks = 0;
    settings = const StallWatchSettings(keeperQuietEvery: 3);
    onlineTakes = Duration.zero;
  });

  /// Runs one reading, and all of its checks.
  void tick(FakeAsync async, StallWatch w, TunnelCounts counts) {
    readings.add(counts);
    w.tick();
    async.elapse(const Duration(minutes: 1));
  }

  test('a quiet tunnel is checked on runs 1, 4 and 7', () {
    fakeAsync((async) {
      final w = watch();
      w.start();
      final checkedOn = <int>[];
      for (var run = 1; run <= 8; run++) {
        final before = probes;
        answers = [true];
        tick(async, w, quiet);
        if (probes > before) checkedOn.add(run);
      }
      expect(checkedOn, [1, 4, 7]);
      expect(found, isEmpty);
      w.stop();
    });
  });

  test('with a reading a minute, the first check waits for a run', () {
    fakeAsync((async) {
      final w = watch(interval: const Duration(minutes: 1));
      w.start();
      final checkedOn = <int>[];
      for (var reading = 1; reading <= 21; reading++) {
        final before = probes;
        answers = [true];
        tick(async, w, quiet);
        if (probes > before) checkedOn.add(reading);
      }
      expect(checkedOn, [5, 20]);
      w.stop();
    });
  });

  test('a dead quiet tunnel on a computer that is online is called dead', () {
    fakeAsync((async) {
      final w = watch();
      w.start();
      tick(async, w, quiet);
      expect(probes, 4);
      expect(onlineAsks, 1);
      expect(found, hasLength(1));
      final finding = found.single;
      expect(finding.trigger, StallWatch.triggerQuiet);
      expect(finding.probes, 4);
      expect(finding.facts, {
        'stall_trigger': 'quiet',
        'stall_probes': 4,
        'stall_quiet_s': finding.quietFor.inSeconds,
        'stall_up_bytes': 0,
        'stall_down_bytes': 0,
        'stall_online': 'control',
      });
      expect(w.fired, isTrue);
      w.stop();
    });
  });

  test('a computer that cannot show it is online is never told', () {
    fakeAsync((async) {
      final w = watch();
      w.start();
      onlineAnswers = [null, 'error', null];
      for (var run = 1; run <= 7; run++) {
        tick(async, w, quiet);
      }
      expect(onlineAsks, 3);
      expect(probes, 9);
      expect(found, isEmpty);
      w.stop();
    });
  });

  test('a site at home counts as online', () {
    fakeAsync((async) {
      final w = watch();
      w.start();
      onlineAnswers = ['home'];
      tick(async, w, quiet);
      expect(found.single.online, 'home');
      w.stop();
    });
  });

  test('the line back during the checks is not a dead tunnel', () {
    fakeAsync((async) {
      final w = watch();
      w.start();
      answers = [false, false, false, true];
      tick(async, w, quiet);
      expect(probes, 4);
      expect(found, isEmpty);
      w.stop();
    });
  });

  test('off by default: 0 never checks', () {
    fakeAsync((async) {
      settings = StallWatchSettings.builtIn;
      expect(settings.keeperQuietEvery, 0);
      final w = watch();
      w.start();
      for (var run = 1; run <= 7; run++) {
        tick(async, w, quiet);
      }
      expect(probes, 0);
      w.stop();
    });
  });

  test('with the window open, nothing is checked', () {
    fakeAsync((async) {
      closed = false;
      final w = watch();
      w.start();
      for (var run = 1; run <= 7; run++) {
        tick(async, w, quiet);
      }
      expect(probes, 0);
      w.stop();
    });
  });

  test('a phone never checks a quiet tunnel here: its keeper does', () {
    fakeAsync((async) {
      final w = watch(phone: true);
      w.start();
      for (var run = 1; run <= 7; run++) {
        tick(async, w, quiet);
      }
      expect(probes, 0);
      w.stop();
    });
  });

  test('without a way to ask whether the computer is online, no check', () {
    fakeAsync((async) {
      final w = watch(withOnline: false);
      w.start();
      for (var run = 1; run <= 7; run++) {
        tick(async, w, quiet);
      }
      expect(probes, 0);
      w.stop();
    });
  });

  test('a carrying reading, or the window shown, starts the count again', () {
    fakeAsync((async) {
      final w = watch();
      w.start();
      final checkedOn = <int>[];
      final runs = <TunnelCounts>[
        quiet, // 1: checked
        quiet, // 2
        (up: 5000, down: 90000), // 3: carries
        quiet, // 4: the 1st quiet run again, checked
        quiet, // 5
      ];
      for (var i = 0; i < runs.length; i++) {
        final before = probes;
        answers = [true];
        tick(async, w, runs[i]);
        if (probes > before) checkedOn.add(i + 1);
      }
      closed = false;
      tick(async, w, quiet); // 6: window open
      closed = true;
      final before = probes;
      answers = [true];
      tick(async, w, quiet); // 7: the 1st quiet run again
      if (probes > before) checkedOn.add(7);
      expect(checkedOn, [1, 4, 7]);
      w.stop();
    });
  });

  test('sent and nothing back is still the counters trigger', () {
    fakeAsync((async) {
      final w = watch();
      w.start();
      tick(async, w, (up: 4000, down: 0));
      expect(found.single.trigger, StallWatch.triggerCounters);
      expect(found.single.probes, 3);
      expect(found.single.online, isNull);
      expect(onlineAsks, 0);
      expect(found.single.facts.containsKey('stall_online'), isFalse);
      w.stop();
    });
  });

  test('a tunnel replaced during the online question is not reported', () {
    fakeAsync((async) {
      onlineTakes = const Duration(seconds: 8);
      final w = watch();
      w.start();
      readings.add(quiet);
      w.tick();
      // The three checks, ten seconds apart, then the question.
      async.elapse(const Duration(seconds: 25));
      expect(onlineAsks, 1);
      expect(found, isEmpty);
      w.stop();
      w.start();
      async.elapse(const Duration(minutes: 1));
      expect(found, isEmpty);
      w.stop();
    });
  });
}
