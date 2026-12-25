import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/models/server.dart';
import '../utils/link_id.dart';
import '../utils/standby_doors.dart';
import '../utils/vless_link.dart';
import 'delivery_log.dart';
import 'link_facts.dart';
import 'path_finder.dart';
import 'report_queue.dart';
import 'vpn_event_reporter.dart';

/// Which part of a tap a step of the trace belongs to.
enum TraceStage {
  /// A door the background sweep found open recently, which put it first
  /// in the last pass. Not a check this tap ran.
  sweepHint('sweep_hint'),

  /// The checklist's checks of the own doors, and the shared-link fallback
  /// that carries on in the same list.
  checklist('checklist'),

  /// The last pass of a checklist that found no door open.
  lastPass('last_pass'),

  /// A tunnel attempt through one door.
  dial('dial'),

  /// The tap stopped looking for doors and links because it had run the
  /// backend's PsiphonSettings.startAfter without a tunnel. One step, for
  /// the backup network, with [TraceResult.cut], just before the backup
  /// network's dial. Its ms is how long the tap had run when the search
  /// stopped.
  cut('cut');

  const TraceStage(this.wire);
  final String wire;
}

/// What one step found.
enum TraceResult {
  ok('ok'),
  fail('fail'),

  /// Not tried. The step's reason says why.
  skipped('skipped'),

  /// The search was stopped at the backend's time ([TraceStage.cut]).
  cut('cut');

  const TraceResult(this.wire);
  final String wire;
}

/// Why a step failed, or why a door was not tried.
enum TraceReason {
  /// The checklist's time ran out before it reached this door, or the
  /// last pass already had as many doors as the backend allows.
  budget('budget'),

  /// The door failed on this network often enough to be skipped
  /// (PathMemory.skippable).
  skippedToday('skipped_today'),

  /// The door is dialled at an IPv6 address and this network has none, so
  /// the last pass left it out.
  noIpv6('no_ipv6'),

  /// The user stopped the tap first.
  stopped('stopped'),

  /// The backend said this device's allowance is spent.
  allowance('allowance'),
  timeout('timeout'),

  /// The door's address took no TCP connection.
  tcp('tcp'),

  /// The core said the TLS handshake failed.
  tls('tls'),

  /// TCP and the handshake passed, and the request sent through the door
  /// got no answer (the check's phase "proxy"). Until this such a check
  /// was traced as [timeout] or [other], which said nothing about how far
  /// it got.
  proxy('proxy'),
  refused('refused'),
  other('other');

  const TraceReason(this.wire);
  final String wire;
}

/// What started one run of the connect flow: a person, or the app by
/// itself. Every run gets its own attempt id and its own trace, the tries
/// the app makes by itself included, so the trace says which it was.
enum TraceTrigger {
  /// The user tapped Connect: the home screen's button, or Connect or
  /// Reconnect on the forced update dialog.
  tap('tap'),

  /// The user chose a server or a link (on a servers list, or the error
  /// bar's offer of another server), and that started the run.
  pick('pick'),

  /// The app tried again by itself when a wait ran out (RetrySettings).
  retry('retry'),

  /// The app tried again by itself because the phone moved to another
  /// network during the wait.
  network('network'),

  /// The app tried again by itself because a site abroad answered again
  /// during the wait (RetrySettings.recheck).
  recheck('recheck'),

  /// The app searched by itself because the tunnel stopped carrying data
  /// (StallRecovery).
  stall('stall'),

  /// The app moved a tunnel off a shared link that only stood in for this
  /// device's own servers, once they arrived: the dial of one of its own
  /// doors, and the dial of that link again when the first one failed
  /// (ConnectFlow.moveOffStandIn).
  move('move');

  const TraceTrigger(this.wire);
  final String wire;
}

/// How a tap ended.
enum TraceOutcome {
  connected('connected'),
  allClosed('all_closed'),
  stopped('stopped'),

  /// A door was open on the check and the tunnel still failed through it.
  failed('failed'),
  noInternet('no_internet'),

  /// No site abroad answered and one inside the country did, and nothing
  /// was open (ConnectStage.cutOff). A backend that does not know the word
  /// yet stores the outcome as unknown and keeps the rest of the trace.
  cutOff('cut_off'),
  allowance('allowance'),

  /// The VPN permission was refused, or another app holds it.
  permission('permission'),

  /// Nothing else connected, and the backup network did
  /// (Server.psiphon).
  psiphon('psiphon'),

  /// The app's process ended before the run did: the user swiped the app
  /// away, or the system ended it. The trace was filed at the next launch,
  /// from the copy kept while the run went (ConnectTraces.saveOpen). A
  /// backend that does not know the word yet stores the outcome as unknown
  /// and keeps the rest of the trace.
  abandoned('abandoned');

  const TraceOutcome(this.wire);
  final String wire;
}

/// One door the connect flow considered, and what came of it.
@immutable
class TraceStep {
  const TraceStep({
    required this.door,
    required this.kind,
    required this.stage,
    required this.result,
    this.reason,
    this.ms,
    this.at,
  });

  /// See [ConnectTrace.doorKey].
  final String door;

  /// See [ConnectTrace.kindOf].
  final String kind;
  final TraceStage stage;
  final TraceResult result;
  final TraceReason? reason;

  /// How long the check or the dial took. Null for a door not tried.
  final int? ms;

  /// When the check or the dial started, in milliseconds after the tap
  /// began ([ConnectTrace.startedAt]). Null for a door not tried, and for a
  /// step that is not a check this tap ran, such as the sweep's hint.
  ///
  /// With [ms] it puts a tap's steps on one clock: which checks ran side by
  /// side, and how long the tap had run before each one began. Until this,
  /// the backend could only add the steps' times up, and checks that run
  /// several at once made that sum longer than the tap.
  final int? at;

  TraceStep withReason(TraceReason reason) => TraceStep(
    door: door,
    kind: kind,
    stage: stage,
    result: result,
    reason: reason,
    ms: ms,
    at: at,
  );

  /// Every key is sent, null ones included, except [at]: a step without a
  /// start leaves it out, because each upload holds at most 1 KB and the
  /// backend reads a missing key as none.
  Map<String, dynamic> toJson() => {
    'door': door,
    'kind': kind,
    'stage': stage.wire,
    'result': result.wire,
    'reason': reason?.wire,
    'ms': ms,
    'at': ?at,
  };
}

/// What one connect tap did, step by step, for
/// POST /api/v1/devices/{id}/connect-traces.
///
/// One phone ended three checklists in a row at "all doors closed" without
/// trying the one address that was open: the 20 second budget ran out on
/// its first server's doors, and later the skip-for-the-day rule hid the
/// second server's. The door checks it sent named only the doors it
/// checked, so nothing in our data said that the open doors were never
/// tried, or why. The trace names every door the flow considered, in
/// order, with the stage, the result and the reason, the doors it passed
/// over included, and how the tap ended.
///
/// A door is named by its key ([doorKey]), never by an address, and a
/// failure by its kind ([reasonOf]), never by the core's error text, which
/// can name the address it dialled. Nothing about the phone's own address
/// is read or kept.
///
/// The steps are added as the flow runs. [items] cuts them into parts that
/// each fit an upload of at most [VpnEventReporter.probeUploadBytes]: one
/// tap's trace can need several, and they share the tap's attempt id.
class ConnectTrace {
  ConnectTrace({
    required this.attemptId,
    required this.startedAt,
    DateTime? stepsFrom,
    Future<String?>? networkType,
    Future<String?>? transport,
    TraceTrigger? trigger,
  }) : _stepsFrom = stepsFrom ?? startedAt,
       _networkType = networkType ?? Future.value(),
       _transport = transport ?? Future.value(),
       _trigger = trigger,
       _keepsSteps = true;

  /// A trace that keeps only how the tap ended, for a tap the backend does
  /// not trace: the connect flow's record of its recent taps (RecentTaps)
  /// reads the outcome whether or not the trace is on. It keeps no step,
  /// reads nothing about the network and is never sent.
  ConnectTrace.outcomeOnly({required this.attemptId, required this.startedAt})
    : _stepsFrom = startedAt,
      _networkType = Future.value(),
      _transport = Future.value(),
      _keepsSteps = false;

  /// False for [ConnectTrace.outcomeOnly].
  final bool _keepsSteps;

  /// The tap's attempt id, the one its door checks and tunnel events carry.
  final String attemptId;

  /// When the tap started, on the phone's clock.
  final DateTime startedAt;

  /// The moment each step's start ([TraceStep.at]) is counted from, on the
  /// clock the checks and the dials read (DateTime.now). [startedAt] unless
  /// given: ConnectTraces gives it, because its own clock can be another.
  final DateTime _stepsFrom;

  /// Read when the tap started, and waited for only when the trace is
  /// queued, so a connect never waits on them.
  final Future<String?> _networkType;
  final Future<String?> _transport;

  final List<TraceStep> _steps = [];
  TraceOutcome? _outcome;
  String? _chosen;
  TraceTrigger? _trigger;

  /// The network type and the transport once their reads have answered,
  /// for the copy kept while the tap runs, which is written before they
  /// are known. Set by ConnectTraces.start.
  String? _networkTypeKnown;
  String? _transportKnown;

  /// Called when a step is added or changed. ConnectTraces.start sets it
  /// to keep the copy of the running tap.
  void Function()? _changed;

  List<TraceStep> get steps => List.unmodifiable(_steps);

  /// What started the run, or null when nothing said. ConnectFlow sets it
  /// when the run begins ([startedBy]).
  TraceTrigger? get trigger => _trigger;

  /// The run was started by [trigger].
  void startedBy(TraceTrigger trigger) => _trigger = trigger;

  /// Whether the tap checked or dialled this device's own IPv4 REALITY
  /// doors after its other doors, because one of them carried nothing on
  /// this network lately or earlier in the tap (ConnectFlow, clients
  /// #591). Only when that changed the order.
  bool get reality4Weak => _reality4Weak;
  bool _reality4Weak = false;

  /// The tap changed its order for [reality4Weak].
  void reality4Reordered() {
    if (_reality4Weak) return;
    _reality4Weak = true;
    _changed?.call();
  }

  /// How the tap ended, or null while it runs.
  TraceOutcome? get outcome => _outcome;

  /// The key of the door the tap ended on, when it ended on one.
  String? get chosen => _chosen;

  /// One step for [door]. [began] is when its check or its dial started.
  void add(
    Server door,
    TraceStage stage,
    TraceResult result, {
    TraceReason? reason,
    int? ms,
    DateTime? began,
  }) {
    if (!_keepsSteps) return;
    _steps.add(
      TraceStep(
        door: doorKey(door),
        kind: kindOf(door),
        stage: stage,
        result: result,
        reason: reason,
        ms: ms,
        at: atOf(began),
      ),
    );
    _changed?.call();
  }

  /// [began] in milliseconds after the tap began, or null. Null too for a
  /// time before the tap: a row whose check another tap ran.
  @visibleForTesting
  int? atOf(DateTime? began) {
    if (began == null) return null;
    final at = began.difference(_stepsFrom).inMilliseconds;
    return at < 0 ? null : at;
  }

  /// A step for each of [rows], in the order given, as each stands now.
  ///
  /// A row with a result is an ok or a fail step. A row the checklist
  /// skipped for the day is a skipped step with [TraceReason.skippedToday].
  /// A row that was not reached is a skipped step with [unreached], or no
  /// step when [unreached] is null. With [stopAtOpen], no row after the
  /// first open one gets a step: the search stopped there.
  void checks(
    Iterable<PathCheck> rows,
    TraceStage stage, {
    TraceReason? unreached,
    bool stopAtOpen = false,
  }) {
    for (final c in rows) {
      switch (c.state) {
        case PathCheckState.open:
          add(c.path, stage, TraceResult.ok, ms: c.ms, began: c.startedAt);
          if (stopAtOpen) return;
        case PathCheckState.blocked:
          add(
            c.path,
            stage,
            TraceResult.fail,
            reason: reasonOf(c),
            ms: c.ms,
            began: c.startedAt,
          );
        case PathCheckState.skipped when stage == TraceStage.checklist:
          add(
            c.path,
            stage,
            TraceResult.skipped,
            reason: TraceReason.skippedToday,
          );
        case PathCheckState.skipped:
        case PathCheckState.pending:
        case PathCheckState.running:
          if (unreached != null) {
            add(c.path, stage, TraceResult.skipped, reason: unreached);
          }
      }
    }
  }

  /// A skipped step with [reason] for each of [rows], in the order given.
  void skipped(Iterable<PathCheck> rows, TraceStage stage, TraceReason reason) {
    for (final c in rows) {
      add(c.path, stage, TraceResult.skipped, reason: reason);
    }
  }

  /// Give the last step, when it is a failed dial, [reason] instead.
  void dialEndedBy(TraceReason reason) {
    if (_steps.isEmpty) return;
    final last = _steps.last;
    if (last.stage != TraceStage.dial || last.result != TraceResult.fail) {
      return;
    }
    _steps[_steps.length - 1] = last.withReason(reason);
    _changed?.call();
  }

  /// The tap ended with [outcome], on [chosen] when it ended on a door.
  void end(TraceOutcome outcome, {Server? chosen}) {
    _outcome = outcome;
    _chosen = chosen == null ? null : doorKey(chosen);
  }

  /// The tap that already ended ended with [outcome] after all, on the
  /// door it ended on before. For a step after the end that changes why it
  /// ended, such as a refused VPN permission.
  void reword(TraceOutcome outcome) => _outcome = outcome;

  /// The trace as the items of the upload, in parts. A trace that did not
  /// record an end is a tap that was stopped.
  ///
  /// `trigger` says what started the run ([TraceTrigger]). It is left out
  /// when nothing set it. A backend that does not know the key ignores it,
  /// and one that does not know the word stores none.
  ///
  /// `reality4_weak` is true when the tap changed its order for
  /// [reality4Weak], and left out otherwise. A backend that does not know
  /// the key ignores it.
  Future<List<Map<String, dynamic>>> items() async {
    return parts(await _head(), [for (final s in _steps) s.toJson()]);
  }

  /// [items] for a trace held until a config says whether the trace is on
  /// (ConnectTraces.send): with no more steps than fit in
  /// ConnectTraces.openParts uploads, left out the way the copy of a
  /// running tap leaves them out (ConnectTraces.openSteps).
  Future<List<Map<String, dynamic>>> heldItems() async {
    final head = await _head();
    return parts(
      head,
      ConnectTraces.openSteps(head, [for (final s in _steps) s.toJson()]),
    );
  }

  Future<Map<String, dynamic>> _head() async => {
    'attempt_id': attemptId,
    'client_ts': startedAt.toUtc().toIso8601String(),
    'network_type': await _networkType,
    'transport': await _transport,
    'outcome': (_outcome ?? TraceOutcome.stopped).wire,
    'chosen': _chosen,
    'trigger': _trigger?.wire,
    'reality4_weak': _reality4Weak ? true : null,
  };

  /// [steps] cut into items that each fit an upload of at most
  /// [VpnEventReporter.probeUploadBytes] on their own, numbered from 0 in
  /// `part`, each carrying [head]. A trace with no steps is one item. A
  /// step that does not fit beside [head] on its own goes alone. A null
  /// `trigger` or `reality4_weak` in [head] is left out of every item, and
  /// so is a null `last_ms`, which only an abandoned trace has
  /// (ConnectTraces.fileAbandoned).
  @visibleForTesting
  static List<Map<String, dynamic>> parts(
    Map<String, dynamic> head,
    List<Map<String, dynamic>> steps,
  ) {
    Map<String, dynamic> item(int part, List<Map<String, dynamic>> s) => {
      'attempt_id': head['attempt_id'],
      'part': part,
      'client_ts': head['client_ts'],
      'network_type': head['network_type'],
      'transport': head['transport'],
      'outcome': head['outcome'],
      'chosen': head['chosen'],
      'trigger': ?head['trigger'],
      'reality4_weak': ?head['reality4_weak'],
      'last_ms': ?head['last_ms'],
      'steps': s,
    };

    final out = <Map<String, dynamic>>[];
    var piece = <Map<String, dynamic>>[];
    for (final step in steps) {
      if (piece.isNotEmpty &&
          ReportQueue.uploadBytes([
                item(out.length, [...piece, step]),
              ]) >
              VpnEventReporter.probeUploadBytes) {
        out.add(item(out.length, piece));
        piece = [];
      }
      piece.add(step);
    }
    out.add(item(out.length, piece));
    return out;
  }

  /// What a step calls [door]: the server's row on the backend and the
  /// door's name, such as "13:xhttp-reality-b", the way the backend's
  /// scoreboard names a door. A link that has neither, a shared or a
  /// community link, goes by its lid ([LinkId]), "lid:" and twelve hex
  /// characters of a hash of the link. Never the address a link dials.
  /// The backup network is "psiphon".
  static String doorKey(Server door) {
    if (door.isPsiphon) return Server.psiphonId;
    final row = door.serverId;
    final name = door.door;
    if (door.isDedicated && name != null && name.isNotEmpty) {
      return row == null ? name : '$row:$name';
    }
    return 'lid:${LinkId.of(door.connectionUri)}';
  }

  /// What kind of door [door] is: "v6" for one dialled at an IPv6
  /// address, "b" for the copy at a server's second IPv4 address, "cdn"
  /// for one behind Cloudflare, "a" for any other door of this device's
  /// own, and "shared" or "community" for a link that is not. The backup
  /// network is "psiphon".
  static String kindOf(Server door) {
    if (door.isPsiphon) return 'psiphon';
    if (door.isCommunity) return 'community';
    if (!door.isDedicated) return 'shared';
    final name = door.door ?? '';
    if (name.endsWith('-v6') || StandbyDoors.dialsIpv6(door)) return 'v6';
    if (name.endsWith('-b')) return 'b';
    if (VlessLink.security(door.connectionUri) == 'tls') return 'cdn';
    return 'a';
  }

  /// Why the check of [check] failed, as a kind. The error text stays on
  /// the phone: the core's words can name the address it dialled.
  static TraceReason reasonOf(PathCheck check) {
    final error = (check.error ?? '').toLowerCase();
    if (error.contains('refused')) return TraceReason.refused;
    if (check.phase == 'tcp') return TraceReason.tcp;
    if (check.phase == 'tls') return TraceReason.tls;
    if (check.phase == 'proxy') return TraceReason.proxy;
    if (error.contains('timeout') ||
        error.contains('timed out') ||
        error.contains('no answer in') ||
        error.contains('deadline')) {
      return TraceReason.timeout;
    }
    return TraceReason.other;
  }
}

/// Records each connect tap as a [ConnectTrace] and sends it to
/// POST /api/v1/devices/{id}/connect-traces as soon as the tap ends.
///
/// Only while the backend turns it on: the app config's `connect_trace`
/// block, `{"enabled": true}`, which AppConfigState puts in [enabled]. A
/// missing block is off. Each trace goes at once ([send]). The parts no
/// route carried wait in a [ReportQueue] like the size probe readings:
/// under 1 KB per upload, kept on the phone up to
/// [VpnEventReporter.closedProbesKeptFor], sent with the other reports,
/// and dropped when the user turns sharing off.
///
/// A trace is sent when its run ends, and a run whose app was swiped away
/// or ended by the system never ends. So while a run goes, a copy of its
/// trace is kept on the phone ([saveOpen]), and the next launch files it
/// as [TraceOutcome.abandoned] ([fileAbandoned]). Without it, a tap the
/// user gave up on left no record at all.
///
/// On a phone no config has reached yet, the trace is recorded too, and
/// held on the phone instead of sent ([heldKey]). The first config sends
/// what is held when it turns the trace on, and drops it otherwise
/// ([releaseHeld]). Until this, the trace was off until the first config
/// arrived, so a new phone's first tap often left no trace: in the week
/// the activation study read (2026-12-05), about 18 new devices tapped
/// and left neither a trace nor an event.
class ConnectTraces {
  ConnectTraces({
    ReportQueue? queue,
    bool? Function()? enabled,
    NetworkTypeProbe? networkType,
    Future<Map<String, Object>> Function()? linkFacts,
    DateTime Function()? clock,
    this.saveEvery = const Duration(seconds: 1),
  }) : _queue = queue ?? ReportQueue.connectTraces(),
       _enabled = enabled ?? (() => ConnectTraces.enabled),
       _networkType = networkType ?? VpnEventReporter.currentNetworkType,
       _linkFacts = linkFacts ?? LinkFacts().read,
       _clock = clock ?? DateTime.now;

  /// From the app config's `connect_trace.enabled`: true or false once a
  /// config has said, in this launch or an earlier one (AppConfigState).
  /// Null on a phone no config has reached yet: its traces are held
  /// ([heldKey]) until one says.
  static bool? enabled;

  /// Where the copy of the running tap's trace is kept ([saveOpen]). Only
  /// the app's main engine writes it.
  static const openKey = 'connect_trace_open';

  /// The copy keeps at most the steps that fit in this many uploads of at
  /// most [VpnEventReporter.probeUploadBytes], as [fileAbandoned] sends it.
  /// A held trace keeps as many ([ConnectTrace.heldItems]).
  static const openParts = 4;

  /// Where the traces of taps made before any config said whether the
  /// trace is on wait for one to say ([send], [releaseHeld]): a list of
  /// traces, oldest first, each the list of its parts. Only the app's main
  /// engine writes it.
  static const heldKey = 'connect_trace_held';

  /// At most this many traces are held, the oldest dropped first, so a
  /// phone that no config reaches keeps a few KB at most.
  static const maxHeld = 3;

  /// A held trace is dropped this long after its tap began.
  static const heldFor = Duration(hours: 24);

  /// The copy is written at most this often.
  final Duration saveEvery;

  final ReportQueue _queue;
  final bool? Function() _enabled;
  final NetworkTypeProbe _networkType;
  final Future<Map<String, Object>> Function() _linkFacts;
  final DateTime Function() _clock;

  /// The trace whose copy is kept: the latest run's, until it ends. Null
  /// while no traced run goes.
  ConnectTrace? _open;

  /// A write of the copy that is due, and when the last one started.
  Timer? _saveTimer;
  DateTime? _savedAt;

  /// Whether this instance has written a copy and not removed it since.
  bool _wrote = false;

  /// A trace for the tap [attemptId], or null when a config has turned the
  /// trace off. Before any config has said, there is one, which [send]
  /// holds.
  ///
  /// The network type and the transport are read now, for the network the
  /// tap runs on, and not waited for here. Both reads have a time limit,
  /// because [send] waits for them inside the lock every [ReportQueue]
  /// shares: a read that never answers would stop every queue for the rest
  /// of the app run. The network type gets [DeliveryLog.networkTimeout],
  /// the same read with the same limit as the delivery log's. [LinkFacts]
  /// has its own.
  ///
  /// From here until [clearOpen], a copy of the trace is kept on the phone
  /// ([saveOpen]).
  ConnectTrace? start(String attemptId) {
    if (_enabled() == false) return null;
    final networkType = _read(
      () => _networkType().timeout(DeliveryLog.networkTimeout),
    );
    final transport = _read(() async {
      final transport = (await _linkFacts())['transport'];
      return transport is String ? transport : null;
    });
    final trace = ConnectTrace(
      attemptId: attemptId,
      startedAt: _clock(),
      stepsFrom: DateTime.now(),
      networkType: networkType,
      transport: transport,
    );
    trace._changed = () => saveOpen(trace);
    unawaited(
      networkType.then((value) {
        trace._networkTypeKnown = value;
        saveOpen(trace);
      }),
    );
    unawaited(
      transport.then((value) {
        trace._transportKnown = value;
        saveOpen(trace);
      }),
    );
    _open = trace;
    saveOpen(trace);
    return trace;
  }

  /// Keep a copy of [trace], the running tap's, on the phone, under
  /// [openKey]: its head as far as it is known, its steps so far and
  /// `last_ms` ([lastMs]). [start] calls it, and so does every step the
  /// tap adds. Nothing for a trace whose run has ended ([clearOpen]) or
  /// that a newer run's replaced.
  ///
  /// The copy is written after the call, never during it, so a connect
  /// never waits on it. It is written at most once every [saveEvery]:
  /// changes that come sooner are written together at the end of that
  /// time. The copy keeps at most [openParts] uploads of steps
  /// ([openSteps]). Nothing is written while the user has sharing off or
  /// the backend has the trace off. Before any config has said, it is
  /// written, and the next launch holds it ([fileAbandoned]). Errors are
  /// logged, never thrown.
  void saveOpen(ConnectTrace trace) {
    if (!identical(trace, _open) || _saveTimer != null) return;
    final saved = _savedAt;
    final since = saved == null ? null : DateTime.now().difference(saved);
    _saveTimer = Timer(
      since == null || since >= saveEvery ? Duration.zero : saveEvery - since,
      _saveNow,
    );
  }

  void _saveNow() {
    _saveTimer = null;
    final trace = _open;
    if (trace == null) return;
    _savedAt = DateTime.now();
    unawaited(_write(trace));
  }

  Future<void> _write(ConnectTrace trace) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // From the check to the write nothing waits, so a [clearOpen] cannot
      // come between them and have its copy written back after it.
      if (!identical(trace, _open) || _enabled() == false) return;
      if (prefs.get(VpnEventReporter.sharePrefKey) == false) return;
      final copy = jsonEncode(openCopy(trace));
      _wrote = true;
      await prefs.setString(openKey, copy);
    } catch (e) {
      debugPrint('ConnectTraces: could not keep the open trace: $e');
    }
  }

  /// The run of [trace] has ended, so the copy of it goes: the trace is
  /// sent now, or it was stopped. A copy a newer run keeps stays. With no
  /// run's copy kept, a copy this instance wrote earlier goes too, so none
  /// is left for the next launch to file. Never throws.
  Future<void> clearOpen(ConnectTrace trace) async {
    final open = _open;
    if (open != null && !identical(open, trace)) return;
    _open = null;
    _saveTimer?.cancel();
    _saveTimer = null;
    if (!_wrote) return;
    _wrote = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(openKey);
    } catch (e) {
      debugPrint('ConnectTraces: could not clear the open trace: $e');
    }
  }

  /// File the copy an earlier run of the app left ([saveOpen]): its run
  /// never ended, so its trace goes as [TraceOutcome.abandoned], with
  /// `last_ms`. The copy is removed. Nothing is queued while the backend
  /// has the trace off or the user has sharing off, or for a tap that
  /// began more than [VpnEventReporter.closedProbesKeptFor] ago, which is
  /// as long as a trace waits in the queue: the copy is only removed.
  /// Before any config has said whether the trace is on, the trace is held
  /// instead of queued, as [send] holds one. Never throws.
  ///
  /// Called once a launch, by AppConfigState, once it has put
  /// [ConnectTraces.enabled] back as the last config left it. A run of
  /// this launch has its own copy by then, so this is called only once.
  /// The parts go into the queue and are sent with it, as a trace no route
  /// carried is: the backend stores each part once.
  Future<void> fileAbandoned() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.get(openKey);
      if (raw == null) return;
      final on = _enabled();
      final send =
          raw is String &&
          on != false &&
          prefs.get(VpnEventReporter.sharePrefKey) != false;
      final items = send
          ? abandonedItems(raw, now: _clock())
          : const <Map<String, dynamic>>[];
      var queued = false;
      if (items.isNotEmpty && (on != null || !await _hold(items))) {
        await _queue.add(items);
        queued = true;
      }
      // Unless a run of this launch has written its own copy meanwhile.
      if (prefs.get(openKey) == raw) await prefs.remove(openKey);
      if (!queued) return;
      debugPrint(
        'ConnectTraces: filed a run the app was closed in, '
        '${items.length} part(s)',
      );
      await _queue.flush(queued: true);
    } catch (e) {
      debugPrint('ConnectTraces: could not file the open trace: $e');
    }
  }

  /// The copy [saveOpen] keeps of [trace].
  @visibleForTesting
  static Map<String, dynamic> openCopy(ConnectTrace trace) {
    final copy = <String, dynamic>{
      'attempt_id': trace.attemptId,
      'client_ts': trace.startedAt.toUtc().toIso8601String(),
      'network_type': trace._networkTypeKnown,
      'transport': trace._transportKnown,
      'trigger': trace._trigger?.wire,
      'reality4_weak': trace._reality4Weak ? true : null,
      'last_ms': lastMs(trace._steps),
    };
    copy['steps'] = openSteps(_abandonedHead(copy), [
      for (final s in trace._steps) s.toJson(),
    ]);
    return copy;
  }

  /// The items [fileAbandoned] queues for the copy [raw], or none when it
  /// cannot be read. With [now], none for a tap that began more than
  /// [VpnEventReporter.closedProbesKeptFor] before it.
  @visibleForTesting
  static List<Map<String, dynamic>> abandonedItems(
    String raw, {
    DateTime? now,
  }) {
    try {
      final copy = jsonDecode(raw);
      if (copy is! Map || copy['attempt_id'] is! String) return const [];
      final began = DateTime.tryParse('${copy['client_ts']}');
      if (now != null &&
          (began == null ||
              now.difference(began) > VpnEventReporter.closedProbesKeptFor)) {
        return const [];
      }
      final steps = copy['steps'];
      return ConnectTrace.parts(_abandonedHead(copy.cast<String, dynamic>()), [
        if (steps is List)
          for (final s in steps)
            if (s is Map) s.cast<String, dynamic>(),
      ]);
    } catch (_) {
      return const [];
    }
  }

  /// The head of an abandoned trace's items, from a copy.
  static Map<String, dynamic> _abandonedHead(Map<String, dynamic> copy) => {
    'attempt_id': copy['attempt_id'],
    'client_ts': copy['client_ts'],
    'network_type': copy['network_type'],
    'transport': copy['transport'],
    'outcome': TraceOutcome.abandoned.wire,
    'chosen': null,
    'trigger': copy['trigger'],
    'reality4_weak': copy['reality4_weak'] == true ? true : null,
    'last_ms': copy['last_ms'],
  };

  /// When the latest of [steps] ended, in milliseconds after the tap
  /// began: its start plus how long it took. How long the user waited, at
  /// least. Null when no step has a start.
  @visibleForTesting
  static int? lastMs(List<TraceStep> steps) {
    int? last;
    for (final s in steps) {
      final at = s.at;
      if (at == null) continue;
      final end = at + max<int>(0, s.ms ?? 0);
      if (last == null || end > last) last = end;
    }
    return last;
  }

  /// [steps] as the copy keeps them: no more than [ConnectTrace.parts]
  /// cuts into [openParts] items beside [head]. The oldest skipped steps
  /// are left out first, then the oldest of the rest. A copy kept on every
  /// change must not grow with a run that checks hundreds of doors.
  @visibleForTesting
  static List<Map<String, dynamic>> openSteps(
    Map<String, dynamic> head,
    List<Map<String, dynamic>> steps,
  ) {
    bool fits(List<Map<String, dynamic>> s) =>
        ConnectTrace.parts(head, s).length <= openParts;
    if (steps.isEmpty) return steps;
    // No more steps fit than the uploads hold of the smallest one, or one
    // per upload. A run of hundreds of steps is not cut into parts whole,
    // and the search below starts there.
    final smallest = steps
        .map((s) => utf8.encode(jsonEncode(s)).length)
        .reduce(min);
    final most = max(
      openParts,
      openParts * VpnEventReporter.probeUploadBytes ~/ smallest,
    );
    if (steps.length <= most && fits(steps)) return steps;
    // The order steps are left out in.
    final skipped = TraceResult.skipped.wire;
    final order = [
      for (var i = 0; i < steps.length; i++)
        if (steps[i]['result'] == skipped) i,
      for (var i = 0; i < steps.length; i++)
        if (steps[i]['result'] != skipped) i,
    ];
    List<Map<String, dynamic>> without(int n) {
      final out = order.take(n).toSet();
      return [
        for (var i = 0; i < steps.length; i++)
          if (!out.contains(i)) steps[i],
      ];
    }

    var low = max(1, steps.length - most);
    var high = steps.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (fits(without(mid))) {
        high = mid;
      } else {
        low = mid + 1;
      }
    }
    return without(high);
  }

  /// Send [trace] now, the moment its tap has ended. Nothing is sent or
  /// queued once the backend has turned the trace off. Never throws.
  ///
  /// The trace's parts are stored and sent at once, in uploads of their
  /// own, ahead of the traces already waiting and without waiting for a
  /// flush of them that is running ([ReportQueue.addAndSend]). They go the
  /// way POST /configs/dedicated goes: the phone's own network first, then
  /// the tunnel when one is up, then the relays. Nothing waits for a
  /// tunnel: a tap that did not connect has none, and its trace goes on the
  /// phone's own network or through a relay.
  ///
  /// Until this, a trace went into the queue behind every trace still
  /// waiting, and a running flush made it wait for that flush. On the
  /// Tehran day of 2026-10-23 the traces of taps that found every door
  /// closed reached us a median of 160 s after the tap began. Of the 111
  /// such taps whose phone asked for its config again within 2 hours, 94
  /// traces had not arrived when that request was answered, and the rescue
  /// rule that reads them fired for 8 phones.
  ///
  /// Parts no route carried stay in the queue, ahead of the traces that
  /// waited longer ([ReportQueue.sendFirst]). They go at the next try of a
  /// tap that waits ([sendWaiting]), or at the queue's usual tries: the
  /// report timer, a change of network, the next event or the next trace.
  /// The backend stores a part once by its device, attempt id and part
  /// number, so one sent again after a lost answer is not stored twice.
  /// When every part went, the traces that were waiting go too, even when
  /// a flush of them is running and its upload then fails; when one did
  /// not, they are not tried now, since this one just failed on every
  /// route.
  ///
  /// Before any config has said whether the trace is on, nothing is sent:
  /// the trace is held on the phone ([heldKey]), cut to at most
  /// [openParts] uploads ([ConnectTrace.heldItems]), until a config says
  /// ([releaseHeld]).
  Future<void> send(ConnectTrace trace) async {
    try {
      final on = _enabled();
      if (on == false) return;
      if (on == null && await _hold(await trace.heldItems())) return;
      final now = _queue.addAndSend(trace.items);
      _sending.add(now);
      final bool sent;
      try {
        sent = await now;
      } finally {
        _sending.remove(now);
      }
      if (sent) await _queue.flush(queued: true);
    } catch (e) {
      debugPrint('ConnectTraces: could not send a trace: $e');
    }
  }

  /// The sends of [send] that are running now, without the flush after
  /// them.
  final Set<Future<bool>> _sending = {};

  /// Send the traces of the taps before, before a new try of a tap that
  /// waits: a [send] that is still running is waited for, and then the
  /// parts no route carried when their tap ended go, the newest tap's
  /// first ([ReportQueue.sendFirst]). The traces that waited longer are
  /// left to the queue's flush. Never throws. The caller bounds the wait.
  ///
  /// ConnectFlow calls it before the config request of each try it makes
  /// after a wait, because the backend reads a phone's traces when it
  /// answers that request (its rescue rule). The backend's first wait was
  /// 5 s on 2026-10-23, and an upload that times out takes 10 s, so the
  /// trace sent when the tap ended can still be on its way then. In the
  /// 24 h to that evening, 148 taps that found every door closed were
  /// followed by a direct config request after the tap's estimated end,
  /// and for 61 of them the trace was stored before that request.
  Future<void> sendWaiting() async {
    try {
      if (_enabled() != true) return;
      await Future.wait(_sending.toList());
      await _queue.sendFirst();
    } catch (e) {
      debugPrint('ConnectTraces: could not send the waiting traces: $e');
    }
  }

  /// Hold [items], the parts of one trace, until a config says whether the
  /// trace is on ([releaseHeld]). At most [maxHeld] traces are held, the
  /// oldest dropped first, and none whose tap began more than [heldFor]
  /// ago.
  ///
  /// True when the trace is done with: held, or dropped because a config
  /// has turned the trace off or the user has sharing off. False when a
  /// config has turned the trace on since the caller looked, so the
  /// caller sends it the usual way. The state is read inside [_heldLock],
  /// so a config that lands meanwhile either finds the trace held or is
  /// seen here.
  Future<bool> _hold(List<Map<String, dynamic>> items) => _heldLock(() async {
    final prefs = await SharedPreferences.getInstance();
    final on = _enabled();
    if (on != null) return !on;
    // From the check to the write nothing waits, so the sharing switch
    // cannot be turned off between them and its drop come before the
    // write (VpnEventReporter.setSharing).
    if (prefs.get(VpnEventReporter.sharePrefKey) == false) return true;
    if (items.isEmpty) return true;
    final held = [...heldTraces(prefs.get(heldKey), now: _clock()), items];
    while (held.length > maxHeld) {
      held.removeAt(0);
    }
    await prefs.setString(heldKey, jsonEncode(held));
    debugPrint(
      'ConnectTraces: held a trace until a config says, '
      '${held.length} held',
    );
    return true;
  });

  /// Send or drop the traces held while no config had said whether the
  /// trace is on ([send], [fileAbandoned]), now that one has. With the
  /// trace on, they go into the queue and are sent with it, oldest first,
  /// as a trace no route carried is. With it off, or with sharing off,
  /// they are removed and nothing is sent. Nothing while no config has
  /// said. Never throws.
  ///
  /// AppConfigState calls it each time it puts [enabled] in force: after a
  /// fetch that lands, and at launch when an earlier config was kept.
  Future<void> releaseHeld() async {
    try {
      final items = await _heldLock(() async {
        final prefs = await SharedPreferences.getInstance();
        final on = _enabled();
        final raw = prefs.get(heldKey);
        if (on == null || raw == null) return const <Map<String, dynamic>>[];
        final items = on && prefs.get(VpnEventReporter.sharePrefKey) != false
            ? [for (final trace in heldTraces(raw, now: _clock())) ...trace]
            : const <Map<String, dynamic>>[];
        if (items.isNotEmpty) await _queue.add(items);
        await prefs.remove(heldKey);
        return items;
      });
      if (items.isEmpty) return;
      debugPrint(
        'ConnectTraces: sent the traces held until the config, '
        '${items.length} part(s)',
      );
      await _queue.flush(queued: true);
    } catch (e) {
      debugPrint('ConnectTraces: could not send the held traces: $e');
    }
  }

  /// The traces held under [heldKey], as [raw] stores them, oldest first:
  /// each the list of its parts. None when [raw] cannot be read, and none
  /// whose tap began more than [heldFor] before [now].
  @visibleForTesting
  static List<List<Map<String, dynamic>>> heldTraces(
    Object? raw, {
    required DateTime now,
  }) {
    if (raw is! String) return const [];
    try {
      final held = jsonDecode(raw);
      if (held is! List) return const [];
      return [
        for (final trace in held)
          if (trace is List && trace.isNotEmpty && trace.every((p) => p is Map))
            if (_heldFresh(trace.first as Map, now))
              [for (final part in trace) (part as Map).cast<String, dynamic>()],
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Whether the tap of the held part [part] began [heldFor] or less
  /// before [now].
  static bool _heldFresh(Map part, DateTime now) {
    final began = DateTime.tryParse('${part['client_ts']}');
    return began != null && now.difference(began) <= heldFor;
  }

  /// Every change to the held traces, one at a time, across instances.
  static Future<void> _heldChain = Future.value();

  static Future<T> _heldLock<T>(Future<T> Function() body) {
    final run = _heldChain.then((_) => body());
    _heldChain = run.then((_) {}, onError: (_) {});
    return run;
  }

  static Future<String?> _read(Future<String?> Function() read) async {
    try {
      return await read();
    } catch (_) {
      return null;
    }
  }
}
