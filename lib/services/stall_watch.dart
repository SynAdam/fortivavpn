import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/desktop_core.dart';
import '../data/models/stall_watch_settings.dart';
import 'door_sweep.dart';

/// What the tunnel carried since its counters were last read.
typedef TunnelCounts = ({int up, int down});

/// Why a [StallWatch] looked, and what it saw before it called the tunnel
/// dead.
class StallFinding {
  const StallFinding({
    required this.trigger,
    required this.probes,
    required this.quietFor,
    this.up,
    this.down,
    this.online,
  });

  /// What started the checks: [StallWatch.triggerCounters],
  /// [StallWatch.triggerThrottle], [StallWatch.triggerResume],
  /// [StallWatch.triggerQuiet] or [StallWatch.triggerSample].
  final String trigger;

  /// How many checks through the tunnel failed in a row.
  final int probes;

  /// How long since the tunnel last brought anything down, as far as this
  /// watch saw.
  final Duration quietFor;

  /// The bytes of the reading that started the checks, when one did. For
  /// [StallWatch.triggerSample], the readings taken before the checks and
  /// when every check failed, added up, when the second gave a reading. A
  /// tick's up also holds the bytes sent that the sample's checks carried
  /// into it, if any (see [StallWatch]).
  final int? up;
  final int? down;

  /// How the device showed it is online outside the tunnel before a quiet
  /// tunnel was called dead ([StallWatch.online]): `control` or `home`.
  /// Null for the other triggers, which do not ask.
  final String? online;

  /// For the report. Counts and seconds only.
  Map<String, dynamic> get facts => {
    'stall_trigger': trigger,
    'stall_probes': probes,
    'stall_quiet_s': quietFor.inSeconds,
    'stall_up_bytes': ?up,
    'stall_down_bytes': ?down,
    'stall_online': ?online,
  };
}

/// Tells a tunnel that is up but carries nothing from one that is idle.
///
/// A tunnel can stay "connected" for a long time after its server stops
/// answering (clients #289). A phone on home Wi-Fi
/// showed Connected for about 45 minutes with nothing coming back, until
/// the user disconnected by hand. The app had the counters that said so,
/// sent them in a heartbeat, and did nothing with them.
///
/// Every [interval] this reads the counters ([read]). A tunnel whose apps
/// sent something ([minUp] or more) and got almost nothing back (under
/// [minDown]) is checked through the tunnel itself ([probe]), up to
/// [checks] times [checkGap] apart. Only when every check fails
/// is it called dead, once, through [onStall]. A reading with nothing sent
/// is an idle phone and costs nothing: no check runs. A reading with data
/// coming back is a live tunnel, whatever the checks would say.
///
/// The checks are what decide, and the counters only say when one is worth
/// making. An upload with no answer yet reads like a stall on the counters
/// and passes the first check.
///
/// [resumed] runs the same checks when the app comes to the front while a
/// tunnel is up. Someone opening the app with a tunnel up is often someone
/// whose internet stopped, and on a phone that froze the app in the
/// background, the periodic reading never ran.
///
/// A tunnel can also be throttled rather than dead: it brings back a
/// trickle, enough for a 204 page and over [minDown], too little to load
/// anything. On 2026-10-21, over 48 hours, the watch caught 29 of 49 dead
/// stretches and 4 of 161 throttled ones. With the throttle trigger on
/// (StallWatchSettings.throttle), a reading that sent something and got
/// back far less than the session's own normal is checked too, and with a
/// download check (StallWatchSettings.probeBytes) a check passes only when
/// a real download arrives in time.
///
/// A throttle finding does not end the session where [onThrottle] is
/// given. On 2026-10-23 the throttle trigger ended 106 sessions on 72
/// phones, and the next session carried about half as much whether it
/// moved to another door or not. The finding goes to [onThrottle], which
/// reports it, and leaves the tunnel only for a door a check finds faster,
/// or when a check does not find its door open (StallRecovery). The watch
/// keeps watching, and the throttle trigger rests for its cooldown, as
/// after a check that passed.
///
/// [sampleFailed] runs the same checks at once when the throughput sample,
/// 30 s after the connect (VpnService.throughputDelay), got no rate
/// through one of this device's own doors. Without it the counters are
/// first read a minute after the connect, so a dead tunnel is found about
/// 80 s in at the earliest, and about 95 s in when each check waits out
/// its 5 s limit. A tunnel that answers small pages but stalls larger
/// downloads brings back enough to keep the counters trigger off, and the
/// throttle trigger judges it only once half its window of readings is
/// known. Users often leave before then. The sample alone decides nothing,
/// because the sample page can fail on its own: the checks decide.
///
/// The counters are read before the first of those checks, and again at
/// once when every one of them fails, because the checks can cover the
/// watch's first reading, which then never runs. The two readings are
/// judged together, as the one reading they replace. A reading that sent
/// something and got almost nothing back is a dead tunnel, as for the
/// counters trigger, and goes to [onStall]. When the sample and each check
/// wait out their limits, that is about 75 s after the connect. When the
/// app came to the front during the checks, [resumed] makes no look of its
/// own, and a reading with almost nothing back is enough, as for its look.
/// Any other finding goes where a throttle finding goes ([onThrottle]) and
/// never ends the session by itself, and the trigger shares the throttle
/// trigger's rest.
///
/// Those reads take the counters, as every reading does. When they do not
/// call the tunnel dead and the checks got almost nothing back, the bytes
/// sent go into the next tick's reading: those sent during the checks,
/// and those sent before them when that time got almost nothing back too.
/// Without this, that tick would cover a shorter time than with no
/// sample, and a phone that sends slowly on a dead tunnel would need one
/// more tick to send enough to be checked. The bytes sent during the
/// checks hold the checks' own requests, and those before them the
/// sample's. When the checks got data back, nothing is carried: on a
/// phone that sends nothing else, those requests alone would start the
/// next tick's check, and a tunnel that answers small requests and cuts
/// each download after some KB would fail it and be called dead. When
/// only the sample's own download came back, before the checks, the
/// bytes sent during the checks are still carried. The bytes back are
/// never carried. Added to the next tick's, they could make a dead tunnel
/// look live.
///
/// When one of those checks passes, the counters are read at once too, and
/// that reading is dropped, with the one taken before the checks. The check
/// can end after the watch's first reading, which then never runs, and its
/// own download comes back through the tunnel's counters. Without this, the
/// next reading would hold that download and could not show a tunnel that
/// died just after the check, which would be found about a minute later
/// than with no sample at all.
///
/// Every number comes from the app config's `stall_watch` block
/// (StallWatchSettings), with the numbers the app was built with when there
/// is none. The constants below are those built-in numbers, which the
/// background Keeper still uses.
///
/// A reading with nothing sent and nothing back is not checked, with one
/// exception. On Windows and macOS the app runs on in the tray while its
/// window is closed (DesktopTray), which is the time Android's keeper
/// watches the tunnel on a phone (Keeper). A tunnel whose doors take no new
/// connection counts nothing at all, so it reads like an idle computer
/// (#506). While [quietWatch] says the window is closed, and the backend's
/// StallWatchSettings.keeperQuietEvery is above 0, such a quiet tunnel is
/// checked the way the keeper checks one: once it has been quiet for one
/// keeper run ([keeperRun]), then every keeperQuietEvery runs while it
/// stays quiet. A computer whose own network is down reads quiet too, so a
/// quiet tunnel is called dead only when [online] shows the computer
/// reaches a site outside the tunnel, and one more check through the
/// tunnel fails after that ([triggerQuiet]).
///
/// Counters come from the Android core, from the iOS extension's core and
/// from the desktop's tunnel service (tunnelStats). With no reading ([read]
/// returns null), the watch does nothing.
class StallWatch {
  StallWatch({
    required this.read,
    required this.probe,
    required this.onStall,
    this.onChange,
    this.onThrottle,
    this.quietWatch,
    this.online,
    Duration? interval,
    Duration? checkGap,
    int? checks,
    Duration? resumeGap,
    StallWatchSettings Function()? settings,
    DateTime Function()? now,
  }) : _interval = interval,
       _checkGap = checkGap,
       _checks = checks,
       _resumeGap = resumeGap,
       _settingsOf = settings ?? (() => StallWatchSettings.current),
       _now = now ?? DateTime.now;

  /// From remote config (`feature_flags.stall_watch`), on unless the
  /// backend sends false. See AppConfigState.
  static bool enabled = true;

  /// Stands in for the platform check in tests, which run on a desktop.
  @visibleForTesting
  static bool? supportedOverride;

  /// Stands in for the platform in tests, under [supportedOverride].
  @visibleForTesting
  static TargetPlatform? platformForTest;

  /// Whether the watch can run here: where the core gives counters, and
  /// the search that follows a stall reaches the doors around the dead
  /// tunnel. Android leaves the app out of its own tunnel. On iOS the app's
  /// door checks are bound to the phone's own interface while the tunnel
  /// is up (ios/Runner/TunnelChannel.swift, bindChecks). On Windows and
  /// macOS the tunnel service gives counters and makes the checks, and the
  /// watch runs only while the service says the checks go around its
  /// tunnel (DoorSweep.checksAroundTunnel). An older service says nothing,
  /// and the watch stays off there.
  static bool get supported {
    final fixed = supportedOverride;
    if (fixed != null) return fixed;
    final platform = platformForTest;
    if (platform != null) {
      return platform == TargetPlatform.android ||
          platform == TargetPlatform.iOS ||
          ((platform == TargetPlatform.windows ||
                  platform == TargetPlatform.macOS) &&
              DoorSweep.checksAroundTunnel);
    }
    return Platform.isAndroid ||
        Platform.isIOS ||
        (DesktopCore.active && DoorSweep.checksAroundTunnel);
  }

  static const defaultInterval = Duration(minutes: 1);
  static const defaultCheckGap = Duration(seconds: 10);
  static const defaultChecks = 3;

  /// The least time between two looks started by [resumed]: switching
  /// between apps should not send a check each time.
  static const defaultResumeGap = Duration(minutes: 2);

  /// Bytes sent in one reading before a reading with nothing back is worth
  /// a check. Below it the phone is idle.
  static const minUp = 1024;

  /// Bytes back in one reading that say the tunnel lives.
  static const minDown = 1024;

  static const triggerCounters = 'counters';
  static const triggerThrottle = 'throttle';
  static const triggerResume = 'resume';
  static const triggerQuiet = 'quiet';

  /// How often Android's keeper reads the tunnel while the app is away. The
  /// quiet check counts its quiet readings in runs of this length, so
  /// keeperQuietEvery means the same on every platform.
  static const keeperRun = Duration(minutes: 5);

  /// The throughput sample got no rate through one of this device's own
  /// doors ([sampleFailed]).
  static const triggerSample = 'sample';

  /// The counters since the last read, or null when there is no reading.
  final Future<TunnelCounts?> Function() read;

  /// One check through the tunnel: true as soon as anything answers.
  final Future<bool> Function() probe;

  /// Told once per [start] that the tunnel is dead.
  final void Function(StallFinding finding) onStall;

  /// Told that the throttle trigger's checks all failed on a tunnel that
  /// still brings data back, or that the checks after a failed throughput
  /// sample all failed ([triggerSample]) and the reading taken then did
  /// not show a dead tunnel. Null calls [onStall] instead for the throttle
  /// trigger, as builds up to 2.2.0 do, and nothing for a failed sample.
  /// Unlike [onStall], the watch goes on: it can be told again, once each
  /// throttle cooldown at most, and still finds a tunnel that dies.
  final void Function(StallFinding finding)? onThrottle;

  /// Told when [doubting] changes, so a screen can say the connection is
  /// being checked.
  final void Function()? onChange;

  /// Whether a quiet reading is checked now: on Windows and macOS, while
  /// the window is closed and the app runs on in the tray. Null never
  /// checks one, as on phones, where the keeper does it while the app is
  /// away.
  final bool Function()? quietWatch;

  /// Where the device reached a site outside the tunnel: `control` for a
  /// control site abroad, `home` for a site at home, null for none, and
  /// `error` when the check could not run (Keeper.phoneReach). Asked only
  /// after the checks of a quiet tunnel failed. Without it, no quiet
  /// tunnel is checked.
  final Future<String?> Function()? online;

  final Duration? _interval;
  final Duration? _checkGap;
  final int? _checks;
  final Duration? _resumeGap;
  final StallWatchSettings Function() _settingsOf;
  final DateTime Function() _now;

  StallWatchSettings get _settings => _settingsOf();
  Duration get interval => _interval ?? _settings.interval;
  Duration get checkGap => _checkGap ?? _settings.checkGap;
  int get checks => _checks ?? _settings.checks;
  Duration get resumeGap => _resumeGap ?? _settings.resumeGap;

  Timer? _timer;

  /// Bumped by [start] and [stop], so checks that outlive their tunnel
  /// report nothing.
  int _session = 0;
  bool _checking = false;

  /// What started the check that runs now.
  String? _checkingFor;

  /// Whether [resumed] came while the checks after a failed sample ran.
  /// The reading taken as they end is then judged as its look would be.
  bool _resumedDuringSample = false;
  bool _fired = false;
  DateTime? _lastData;
  DateTime? _lastResumeLook;

  /// Bytes back in this session's last readings that sent something, oldest
  /// first, for the throttle trigger's normal.
  final List<int> _downs = [];

  /// Until when the throttle trigger and [sampleFailed] rest after one of
  /// their checks passed, or after their finding was told.
  DateTime? _throttleRest;

  /// Bytes sent before and during a failed sample's checks that did not
  /// call the tunnel dead, added to the next tick's reading
  /// ([_sentToCarry]).
  int _carriedUp = 0;

  /// Failed checks in the check that runs now.
  int _failedNow = 0;

  /// The reading, and the check it calls for, that runs now, from the
  /// timer, [resumed] or [look], if one does. [look] waits for it.
  Future<void>? _busy;

  /// When the watch last got a reading of this tunnel's counters, on
  /// [_now]. Null before the first.
  DateTime? _lastRead;

  /// Quiet readings in a row while [quietWatch] held, for [_quietDue].
  int _quietReadings = 0;

  /// Whether a tunnel is up and being watched.
  bool get active => _timer != null;

  /// Whether this tunnel was called dead.
  bool get fired => _fired;

  /// Whether a check runs now and one of its tries has failed already: the
  /// tunnel may be dead or throttled. A check that passes at its first try
  /// is never shown, so a healthy tunnel never looks in doubt.
  bool get doubting => _checking && _failedNow > 0;

  /// A tunnel is up and carries traffic, as far as the app knows.
  void start() {
    if (_timer != null) return;
    _session++;
    _fired = false;
    _checking = false;
    _resumedDuringSample = false;
    _failedNow = 0;
    _lastData = _now();
    _lastResumeLook = null;
    _lastRead = null;
    _downs.clear();
    _throttleRest = null;
    _quietReadings = 0;
    _carriedUp = 0;
    _timer = Timer.periodic(interval, (_) => unawaited(_tick()));
  }

  /// The tunnel went down, or is being verified again.
  void stop() {
    _timer?.cancel();
    _timer = null;
    _session++;
    _checking = false;
    _busy = null;
  }

  void dispose() => stop();

  /// The app came to the front.
  ///
  /// While a check runs this makes no look of its own. The checks after a
  /// failed sample read the counters when they all fail, and that reading
  /// is then judged as this look would judge its own ([sampleFailed]).
  /// The same holds when those checks start while this look reads.
  Future<void> resumed() async {
    if (!active || _fired) return;
    final last = _lastResumeLook;
    final now = _now();
    if (last != null && now.difference(last) < resumeGap) return;
    if (_checking) {
      if (_checkingFor == triggerSample) {
        _lastResumeLook = now;
        _resumedDuringSample = true;
      }
      return;
    }
    _lastResumeLook = now;
    await _asBusy(() async {
      final session = _session;
      final counts = await _read();
      if (session != _session) return;
      // Data came back since the last reading: the tunnel lives.
      if (counts != null && counts.down >= _settings.minDown) {
        _lastData = _now();
        return;
      }
      // The checks after a failed sample started while this read, and a
      // check of its own would not run. Their reading is judged as this
      // look would judge its own.
      if (_checking && _checkingFor == triggerSample) {
        _resumedDuringSample = true;
        return;
      }
      await _check(triggerResume, counts, session);
    });
  }

  /// The throughput sample got no rate through one of this device's own
  /// doors (VpnService.sampleThroughput): check the tunnel now.
  ///
  /// Nothing while no tunnel is watched, while a check runs, once the
  /// tunnel was called dead, or while the throttle trigger rests. The
  /// counters are read before the first check. A check that passes starts
  /// that rest, and the counters are read and both readings dropped, so the
  /// next reading starts after the check and leaves out its download. When
  /// every check fails, the counters are read again, and the two readings
  /// are judged together: a reading that sent something and got almost
  /// nothing back goes to [onStall], as the counters trigger's would, and
  /// so does one with almost nothing back when the app came to the front
  /// during the checks, as [resumed]'s look would. Otherwise [onThrottle]
  /// is told, the rest starts, and the watch goes on.
  Future<void> sampleFailed() async {
    if (!active || _checking || _fired) return;
    final rest = _throttleRest;
    if (rest != null && _now().isBefore(rest)) return;
    await _check(triggerSample, null, _session);
  }

  @visibleForTesting
  Future<void> tick() => _tick();

  /// One reading, and the checks it calls for, now: what the timer's next
  /// tick would run. For an app whose timers Android held while it froze
  /// the app's process (VpnService.beatNow). Nothing while no tunnel is
  /// watched. The reading is asked for before this returns its future.
  ///
  /// When a reading or a check runs already, this waits for it to end and
  /// reads nothing more. The process Android thaws runs the timer's held
  /// tick first, and its check, three tries ten seconds apart, is the one
  /// whose finding the caller waits for.
  ///
  /// Nothing either when the watch got a reading less than half its
  /// [interval] ago, as when the timer's held tick has just read: a
  /// reading now would cover only the time since, too short to tell a
  /// dead tunnel from an idle one, and it would count in the throttle
  /// trigger's normal as one of the timer's. A clock set back makes the
  /// last reading look later than now, which counts as long ago.
  Future<void> look() async {
    if (!active) return;
    final busy = _busy;
    if (busy != null) return busy;
    final last = _lastRead;
    if (last != null) {
      final since = _now().difference(last);
      if (!since.isNegative && since < interval ~/ 2) return;
    }
    await _tick();
  }

  Future<void> _tick() => _asBusy(_tickNow);

  /// Runs [work] as what the watch is busy with ([_busy]). Work started
  /// while it is busy runs as part of what runs already.
  Future<void> _asBusy(Future<void> Function() work) async {
    if (_busy != null) return work();
    final done = Completer<void>();
    final busy = done.future;
    _busy = busy;
    try {
      await work();
    } finally {
      if (identical(_busy, busy)) _busy = null;
      done.complete();
    }
  }

  Future<void> _tickNow() async {
    if (_checking || _fired) return;
    final session = _session;
    final read = await _read();
    if (session != _session || read == null) return;
    final carried = _carriedUp;
    _carriedUp = 0;
    final counts = (up: read.up + carried, down: read.down);
    final settings = _settings;
    if (counts.down >= settings.minDown) {
      _quietReadings = 0;
      _lastData = _now();
      final throttled = _throttled(counts, settings);
      _remember(counts, settings);
      if (throttled) await _check(triggerThrottle, counts, session);
      return;
    }
    // Nothing sent, nothing back: an idle phone, not a dead tunnel, unless
    // the quiet check is on and due.
    if (counts.up < settings.minUp) {
      if (_quietDue(settings)) await _check(triggerQuiet, counts, session);
      return;
    }
    _quietReadings = 0;
    _remember(counts, settings);
    await _check(triggerCounters, counts, session);
  }

  /// Whether this quiet reading is checked: the reading that completes the
  /// first keeper run ([keeperRun]) of quiet in a row, then one every
  /// keeperQuietEvery runs while the tunnel stays quiet. With the check
  /// off, the window open, or no way to ask whether the device is online,
  /// the count starts again.
  bool _quietDue(StallWatchSettings settings) {
    final every = settings.keeperQuietEvery;
    if (every <= 0 || online == null || quietWatch?.call() != true) {
      _quietReadings = 0;
      return false;
    }
    _quietReadings++;
    final perRun = max(
      1,
      keeperRun.inMilliseconds ~/ max(1, interval.inMilliseconds),
    );
    return _quietReadings >= perRun &&
        (_quietReadings - perRun) % (every * perRun) == 0;
  }

  /// Whether [counts] brought back far less than this session's normal
  /// while the phone was sending. Judged only once half the window of
  /// readings is known and the normal is big enough to say anything.
  bool _throttled(TunnelCounts counts, StallWatchSettings settings) {
    if (!settings.throttle || counts.up < settings.minUp) return false;
    final rest = _throttleRest;
    if (rest != null && _now().isBefore(rest)) return false;
    if (_downs.length < (settings.throttleReadings + 1) ~/ 2) return false;
    final normal = median(_downs);
    if (normal < settings.throttleMinNormal) return false;
    return counts.down < normal * settings.throttleRatio;
  }

  void _remember(TunnelCounts counts, StallWatchSettings settings) {
    if (counts.up < settings.minUp) return;
    _downs.add(counts.down);
    while (_downs.length > settings.throttleReadings) {
      _downs.removeAt(0);
    }
  }

  @visibleForTesting
  static double median(List<int> values) {
    final sorted = [...values]..sort();
    final mid = sorted.length ~/ 2;
    return sorted.length.isOdd
        ? sorted[mid].toDouble()
        : (sorted[mid - 1] + sorted[mid]) / 2;
  }

  /// What one download check says, from the platform's sample (bytes and
  /// ms, and status when the page answered with something other than 200):
  /// true when all [want] bytes came, false when they did not, and null
  /// when the check page itself refused, which says nothing about the
  /// tunnel, so the caller falls back to the older check.
  static bool? downloadPassed(Map<Object?, Object?>? sample, int want) {
    if (sample == null) return false;
    final status = (sample['status'] as num?)?.toInt();
    if (status != null && status != 200) return null;
    final bytes = (sample['bytes'] as num?)?.toInt() ?? 0;
    return bytes >= want;
  }

  Future<TunnelCounts?> _read() async {
    try {
      final counts = await read();
      if (counts != null) _lastRead = _now();
      return counts;
    } catch (e) {
      debugPrint('StallWatch: could not read the counters ($e)');
      return null;
    }
  }

  Future<String?> _online() async {
    try {
      return await online?.call();
    } catch (e) {
      debugPrint(
        'StallWatch: could not tell whether the device is online ($e)',
      );
      return 'error';
    }
  }

  Future<void> _check(String trigger, TunnelCounts? counts, int session) async {
    if (_checking) return;
    _checking = true;
    _checkingFor = trigger;
    _failedNow = 0;
    final tries = checks;
    // A tunnel that may still carry something: these rest after a check,
    // and their finding goes to onThrottle.
    final rests = trigger == triggerThrottle || trigger == triggerSample;
    try {
      // The sample's checks: the counters are read before the first one,
      // so the reading as they end holds only the time of the checks. The
      // sample's own download is in this one.
      TunnelCounts? beforeChecks;
      if (trigger == triggerSample) {
        beforeChecks = await _read();
        if (session != _session) return;
        if (beforeChecks != null && beforeChecks.down >= _settings.minDown) {
          _lastData = _now();
        }
      }
      for (var i = 0; i < tries; i++) {
        if (i > 0) await Future<void>.delayed(checkGap);
        if (session != _session) return;
        var flows = false;
        try {
          flows = await probe();
        } catch (e) {
          debugPrint('StallWatch: check failed to run ($e)');
        }
        if (session != _session) return;
        if (flows) {
          _lastData = _now();
          if (rests) _throttleRest = _now().add(_settings.throttleCooldown);
          // The sample's checks can cover the watch's next reading, which
          // then never runs, and a check that passed brought its own
          // download through the tunnel's counters. So the counters are
          // read now and the reading is dropped, as is the one taken
          // before the checks: the next reading covers only the time after
          // the check. VpnService still carries their bytes into the next
          // heartbeat.
          if (trigger == triggerSample) await _read();
          return;
        }
        _failedNow++;
        if (_failedNow == 1) _changed();
      }
      String? reached;
      var probes = tries;
      if (trigger == triggerQuiet) {
        // A computer whose own network is down reads quiet too: it must
        // show that it is online before its tunnel is called dead.
        reached = await _online();
        if (session != _session) return;
        if (reached == null || reached == 'error') return;
        // The line can come back during the checks: the tunnel must fail
        // once more.
        var flows = false;
        try {
          flows = await probe();
        } catch (e) {
          debugPrint('StallWatch: check failed to run ($e)');
        }
        if (session != _session) return;
        if (flows) {
          _lastData = _now();
          return;
        }
        probes++;
      }
      var reading = counts;
      TunnelCounts? duringChecks;
      // The sample's checks can cover the watch's next reading, which then
      // never runs: _tick reads nothing while a check runs. So the
      // counters are read now, and with the reading taken before the
      // checks they are judged as that reading would have been.
      if (trigger == triggerSample) {
        duringChecks = await _read();
        if (session != _session) return;
        reading = duringChecks == null
            ? null
            : (
                up: (beforeChecks?.up ?? 0) + duringChecks.up,
                down: (beforeChecks?.down ?? 0) + duringChecks.down,
              );
      }
      final since = _lastData;
      final finding = StallFinding(
        trigger: trigger,
        probes: probes,
        quietFor: since == null ? Duration.zero : _now().difference(since),
        up: reading?.up,
        down: reading?.down,
        online: reached,
      );
      if (trigger == triggerSample) {
        final settings = _settings;
        if (_deadAfterSample(reading, settings)) {
          _fired = true;
          onStall(finding);
          return;
        }
        if (reading != null && reading.down >= settings.minDown) {
          _remember(reading, settings);
        }
        if (duringChecks != null && duringChecks.down >= settings.minDown) {
          _lastData = _now();
        }
        // These reads set the counters to 0, so the next tick judges the
        // bytes sent here too ([_sentToCarry]), but only when the checks
        // got almost nothing back. The bytes sent during the checks hold
        // the checks' own requests, and those before them the sample's.
        // When the checks got data back, on a phone that sends nothing
        // else, those requests alone would start the next tick's check,
        // which fails on a tunnel that answers small requests and cuts
        // each download after some KB, and the drop would be filed. The
        // bytes back are never carried, because they could make that
        // tick look live.
        _carriedUp = _sentToCarry(beforeChecks, duringChecks, settings);
      }
      final throttled = onThrottle;
      if (rests && throttled != null) {
        _throttleRest = _now().add(_settings.throttleCooldown);
        throttled(finding);
        return;
      }
      // With no one to tell, a sample finding that did not show a dead
      // tunnel ends nothing: the counters trigger still finds one that
      // dies.
      if (trigger == triggerSample) {
        _throttleRest = _now().add(_settings.throttleCooldown);
        return;
      }
      _fired = true;
      onStall(finding);
    } finally {
      final wasDoubting = _failedNow > 0;
      if (session == _session) {
        _checking = false;
        _checkingFor = null;
        _resumedDuringSample = false;
        _failedNow = 0;
        if (wasDoubting) _changed();
      }
    }
  }

  /// Whether the reading taken when every check after a failed sample
  /// failed shows a dead tunnel: almost nothing came back, and the phone
  /// sent something, as the counters trigger asks, or the app came to the
  /// front during the checks, as [resumed] asks. With no reading, only
  /// that look's own rule calls it dead.
  bool _deadAfterSample(TunnelCounts? reading, StallWatchSettings settings) {
    final looked = _resumedDuringSample;
    if (reading == null) return looked;
    if (reading.down >= settings.minDown) return false;
    return looked || reading.up >= settings.minUp;
  }

  /// The bytes sent that go into the next tick's reading after the
  /// sample's checks all failed and their reading did not call the tunnel
  /// dead: those sent during the checks when the checks got almost nothing
  /// back, and with them those sent before the checks when that time got
  /// almost nothing back too. Nothing when the checks got data back, or
  /// when the read as they ended gave no reading.
  static int _sentToCarry(
    TunnelCounts? beforeChecks,
    TunnelCounts? duringChecks,
    StallWatchSettings settings,
  ) {
    if (duringChecks == null || duringChecks.down >= settings.minDown) {
      return 0;
    }
    if (beforeChecks == null || beforeChecks.down >= settings.minDown) {
      return duringChecks.up;
    }
    return beforeChecks.up + duringChecks.up;
  }

  void _changed() {
    try {
      onChange?.call();
    } catch (e) {
      debugPrint('StallWatch: change listener failed ($e)');
    }
  }
}
