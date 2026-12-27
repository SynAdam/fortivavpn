import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/models/connection_info.dart';
export '../../data/models/connection_info.dart' show VpnStatus;
import '../../data/models/server.dart';
import '../api/api_client.dart';
import '../api/account_service.dart';
import '../api/local_socks.dart';
import '../core/desktop_core.dart';
import '../core/tunnel_core.dart';
import '../data/models/app_config.dart' show FeatureFlags;
import '../data/models/connection_data.dart';
import '../data/models/door_outbound.dart';
import '../data/models/psiphon_settings.dart';
import '../data/models/stall_watch_settings.dart';
import '../utils/core_resolvers.dart';
import '../utils/link_source.dart';
// Every override of [VpnService.connect] names it.
export '../utils/link_source.dart' show LinkSource;
import '../utils/standby_doors.dart';
import '../utils/tls_fragment.dart';
import '../utils/vless_link.dart';
import 'app_keeper_beat.dart';
import 'block_adult.dart';
import 'direct_country.dart';
import 'connect_diagnostics.dart';
import 'door_sweep.dart';
import 'failure_verdict.dart';
import 'desktop_window.dart';
import 'keeper.dart';
import 'permission_failure.dart';
import 'psiphon_entries.dart';
import 'saved_tunnel.dart';
import 'stall_watch.dart';
import 'stored_from_background.dart';
import 'tunnel_channels.dart';
import 'tunnel_ends.dart';
export 'tunnel_channels.dart' show TunnelStop;
import 'vpn_event_reporter.dart';

/// A fresh id for one connection attempt: 32 hex characters from the
/// platform's secure random.
///
/// Random rather than derived from anything about the phone or the user, so
/// it joins rows from one tap and says nothing else. It lives for the length
/// of the attempt and is never stored.
String newAttemptId() {
  final rng = Random.secure();
  final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// Splits a native status line into the status and, when the platform said
/// why the tunnel went away, the reason.
///
/// The stream carries a bare word ("connected", "disconnected") and, for a
/// teardown Android could explain, "disconnected:killed" and friends. See
/// the REASON_ constants on V2RayVpnService for the vocabulary.
({String status, String? reason}) splitNativeStatus(String raw) {
  final line = raw.trim().toLowerCase();
  final colon = line.indexOf(':');
  if (colon == -1) return (status: line, reason: null);
  final reason = line.substring(colon + 1).trim();
  return (
    status: line.substring(0, colon).trim(),
    reason: reason.isEmpty ? null : reason,
  );
}

/// What the platform said about a failed start, as the keys the
/// connect_failed row's diag carries them under.
///
/// Android sends `failed:<step>:<reason>` (StartFailure on the native
/// side), for example "failed:core:port_in_use" or "failed:psiphon:timeout".
/// [reason] is the part after "failed:" ([splitNativeStatus]). Up to 2.3.0
/// every failed start but one said nothing, so all of them were filed as
/// "The tunnel did not start" with no cause.
///
/// Only short lower-case words pass, so nothing but the platform's own
/// fixed words can reach the report. A bare "failed", or anything else,
/// gives no keys.
Map<String, String> nativeStartFailure(String? reason) {
  if (reason == null) return const {};
  final word = RegExp(r'^[a-z][a-z0-9_]{0,31}$');
  final parts = reason.split(':');
  if (parts.length == 2 && parts.every(word.hasMatch)) {
    return {'native_step': parts[0], 'native_reason': parts[1]};
  }
  if (parts.length == 1 && word.hasMatch(parts[0])) {
    return {'native_reason': parts[0]};
  }
  return const {};
}

/// What the app files when the tunnel died and nothing could say why. iOS
/// has no equivalent of the Android callbacks, so every drop there is this.
const dropReasonUnknown = 'unknown';

/// What the platform says when the tunnel ended with no stop: on iOS, the
/// extension's record still said running, so iOS ended it, for example for
/// its memory.
const dropReasonKilled = 'killed';

/// The numbers iOS's extension record gives about a tunnel that ended
/// ([tunnelEndFacts]). See TunnelRecord.endFacts in
/// ios/Shared/TunnelRecord.swift. `ended_ms`, when the tunnel ended in Unix
/// milliseconds, comes only with a drop found at launch and is that row's
/// time, not part of its diag. The app's side adds what it knows of
/// Connect On Demand at the end, each 1 or 0 but the error code
/// (withDisconnectCode in ios/Runner/TunnelManager.swift): `on_demand`,
/// `on_demand_wish`, `on_demand_save_error`, and `restarted` when the app
/// starts the tunnel again after a stop iOS made for an internal error.
/// `trims` and `trim_closed` count the times the extension asked the core
/// to free memory near iOS's limit and the connections that ended
/// (MemoryTrim in ios/Shared/TunnelRecord.swift). `tcp_open`,
/// `syn_refused` and `limit_closed` are the core's TCP connections open
/// through the tunnel at the last reading, the SYNs it dropped at its
/// limit of connections at once (an app sends a SYN again about once a
/// second, so retries count too), and the idle ones it closed near that
/// limit.
const tunnelEndNumbers = {
  'ended_ms',
  'stop_code',
  'ne_error_code',
  'ran_s',
  'alive_age_s',
  'footprint_age_s',
  'footprint_every_s',
  'footprint_mib',
  'footprint_peak_mib',
  'go_heap_mib',
  'go_heap_peak_mib',
  'go_mib',
  'goroutines',
  'on_demand',
  'on_demand_wish',
  'on_demand_save_error',
  'restarted',
  'trims',
  'trim_closed',
  'tcp_open',
  'syn_refused',
  'limit_closed',
};

/// Why iOS's native side has no record of the extension for a drop
/// ("tunnelEnd" answers `no_record` with one of these instead of the
/// record's facts; NoRecord in ios/Runner/TunnelManager.swift): its tracker
/// did not have the tunnel up, a stop or restart was under way, or the
/// extension's state.json could not be read.
const tunnelEndNoRecordWords = {'not_up', 'stopping', 'unreadable'};

/// What iOS's native side said about a tunnel that ended (the channel's
/// "tunnelEnd" and "tunnelEndAtLaunch"), as a drop's diag carries it: the
/// numbers of [tunnelEndNumbers], the record's state as a short lower-case
/// word, and without a record, why, as one of [tunnelEndNoRecordWords]
/// (`no_record`). Nothing else passes, so no id, address, host or link can
/// reach the report. Empty for anything that is not such an answer.
Map<String, Object> tunnelEndFacts(Object? answer) {
  if (answer is! Map) return const {};
  final out = <String, Object>{};
  for (final key in tunnelEndNumbers) {
    final value = answer[key];
    if (value is num && value.isFinite) out[key] = value;
  }
  final state = answer['record_state'];
  if (state is String && RegExp(r'^[a-z][a-z0-9_]{0,31}$').hasMatch(state)) {
    out['record_state'] = state;
  }
  final missing = answer['no_record'];
  if (missing is String && tunnelEndNoRecordWords.contains(missing)) {
    out['no_record'] = missing;
  }
  return out;
}

/// The numbers iOS's native side gives about a start that failed
/// ([startFailureFacts]): `ne_error_code`, iOS's code for the last
/// disconnect (NEVPNConnectionError), 0 when iOS has none, and
/// `start_record`, 1 when the extension wrote a record for this start,
/// else 0. See takeStartFailure in ios/Runner/TunnelManager.swift.
const startFailureNumbers = {'ne_error_code', 'start_record'};

/// What iOS's native side said about a start that failed (the channel's
/// "startFailure"), as the connect_failed row's diag carries it: the
/// numbers of [startFailureNumbers], the state word of the extension's
/// record of this start (`record_state`), and the build of the core
/// (`core`, as "2.5.0+84"), the value a connected row's diag carries.
/// Nothing else passes, so no id, address, host or link can reach the
/// report. Empty for anything that is not such an answer.
Map<String, Object> startFailureFacts(Object? answer) {
  if (answer is! Map) return const {};
  final out = <String, Object>{};
  for (final key in startFailureNumbers) {
    final value = answer[key];
    if (value is num && value.isFinite) out[key] = value;
  }
  final state = answer['record_state'];
  if (state is String && RegExp(r'^[a-z][a-z0-9_]{0,31}$').hasMatch(state)) {
    out['record_state'] = state;
  }
  final core = answer['core'];
  if (core is String &&
      RegExp(r'^[0-9]{1,4}(\.[0-9]{1,4}){0,2}\+[0-9]{1,9}$').hasMatch(core)) {
    out['core'] = core;
  }
  return out;
}

/// What the app files when it found the tunnel up and carrying nothing
/// ([StallWatch]). The app itself ends such a session, by moving to another
/// door or taking the tunnel down.
const dropReasonStalled = 'stalled';

/// What Android says when it took the VPN slot from the app: the user turned
/// the VPN off in system settings, or another VPN app took the slot. The app
/// files the second as [dropReasonReplaced] ([VpnService.reportDrop]).
const dropReasonRevoked = 'revoked';

/// A tunnel another VPN app took the slot from.
const dropReasonReplaced = 'replaced';

/// Why the platform failed a start ("failed:slot_taken"): another VPN app
/// holds the phone's VPN slot, and the start was not one the user tapped
/// for, so it was not allowed to take it ([VpnService.allowTakingSlot]).
const startFailedSlotTaken = 'slot_taken';

/// Service class for managing VPN connections.
///
/// Both platforms start in full VPN mode and then verify traffic (see
/// _trafficFlows):
///   1. Android: through the core's SOCKS5 inbound, with the credentials
///      of that start of the tunnel (LocalSocks), because the app is left
///      out of its own tunnel
///   2. iOS: with an ordinary request, which the tunnel carries
class VpnService extends ChangeNotifier {
  static final _methodChannel = TunnelChannels.method;
  static final _eventChannel = TunnelChannels.status;

  VpnStatus _status = VpnStatus.disconnected;
  ConnectionInfo? _currentConnection;
  String? _errorMessage;
  bool _isVerifying = false;
  bool _isEnablingVpn = false; // true while switching from proxy → VPN mode
  bool _errorNeedsVpnSettings = false;
  bool _failedOnPermission = false;
  bool _failedOnInterface = false;
  PermissionFailure? _permissionFailure;
  bool _lostSlot = false;
  bool _mayTakeSlot = false;

  /// Whether the phone's VPN slot is Android's ([otherVpnUp],
  /// [takeSlotForTap], [otherVpnCount]).
  final bool _android;

  /// The clock the periodic beats are spaced on ([beatGap]).
  final DateTime Function() _now;

  /// Whether the app is in front ([_holdsMove]).
  final bool Function() _appInFront;

  /// Posts the keeper's dead tunnel notification, and says whether it was
  /// posted ([_tellHeld]).
  final Future<bool> Function() _tellStalled;

  /// Takes that notification away, once the tunnel carries again
  /// ([_revive]).
  final Future<void> Function() _clearStalled;

  /// Which site outside the tunnel the phone reaches, as the keeper asks
  /// it (Keeper.phoneReach), before the user is told of a dead tunnel
  /// ([_tellHeld]).
  final Future<String?> Function() _phoneReach;

  /// Whether it is iOS's: the configuration chosen in Settings, which runs
  /// alone. iOS answers [otherVpnUp] and [takeSlotForTap] too, and not
  /// [otherVpnCount]. Elsewhere there is no slot to ask about.
  final bool _ios;
  Timer? _connectWatchdog;
  Timer? _heartbeat;

  /// The native status updates ([_listenToStatusUpdates]), cancelled by
  /// [dispose].
  StreamSubscription<dynamic>? _statusUpdates;

  /// Set by [dispose]. The delayed checks read it and stop, because a
  /// disposed service must not notify.
  bool _disposed = false;

  /// Android's VPN permission dialog is on screen for the current attempt.
  /// Neither the watchdog here nor the connect flow's deadline counts that
  /// time: it is the user reading, not the tunnel failing to start.
  bool _awaitingPermission = false;

  /// A start that has said nothing for this long is not coming back on its
  /// own. Generous: the core stops the old tunnel, rebuilds the config and
  /// spawns tun2socks before it reports anything.
  static const _connectTimeout = Duration(seconds: 20);

  /// What a start through the backup network gets on top of the network's
  /// own time to come up (PsiphonSettings.establishTimeout): the same
  /// building of the core and the tunnel as any start.
  static const psiphonStartSlack = Duration(seconds: 15);

  /// How long the current start may say nothing: [_connectTimeout], or
  /// longer for the backup network.
  Duration _startTimeout = _connectTimeout;

  /// Whether the tunnel is a service that ends every start itself and says
  /// how: the desktop core (lib/services/desktop_tunnel.dart), on Windows
  /// and macOS. Its start can take longer than [_connectTimeout]: up to 8
  /// seconds of lookups, two fetches of 5 seconds through the doors, and the
  /// adapter, which some PCs took 11 seconds to make, and which the service
  /// tries up to three times. Until 2.6.0 the watchdog failed such a start
  /// at 20 seconds and sent a stop that reached the service just as the
  /// tunnel came up, so a tunnel that worked was reported as a failed start
  /// and then as a drop. So while the service still says "connecting", the
  /// watchdog waits once more.
  final bool _serviceEndsStarts;

  /// Whether the watchdog of the current start has waited once more for a
  /// service still connecting ([_serviceEndsStarts]).
  bool _watchdogWaitedForService = false;

  /// Whether the tunnel service sends this app's heartbeats while the
  /// window is closed: the desktop core, on Windows and macOS. Closing the
  /// window quits the app and leaves the tunnel up there, as Android's
  /// Keeper beats for a phone's app that is gone ([_reportAs]).
  final bool _reportsToService;

  VpnStatus get status => _status;
  bool get awaitingPermission => _awaitingPermission;
  ConnectionInfo? get currentConnection => _currentConnection;
  String? get errorMessage => _errorMessage;
  bool get isConnected => _status == VpnStatus.connected;
  bool get isConnecting => _status == VpnStatus.connecting || _isEnablingVpn;
  bool get isVerifying => _isVerifying;

  /// When the traffic of the current connection, or of the last one, was
  /// first found to flow. Null from the start of a connect until its first
  /// check passes. Kept with the connection, so a tunnel the app found
  /// already up has the time of its own check. Not cleared when the tunnel
  /// goes down, so read it only while the tunnel is up.
  DateTime? get verifiedAt => _verifiedAt;

  /// How many passes of the traffic check have failed on the tunnel being
  /// checked now ([isVerifying]). 0 until its first pass has failed, and
  /// whenever no tunnel is being checked.
  ///
  /// A tunnel that works usually passes on its first pass, about a second
  /// after the settle delay. The connect flow leaves a dial for a door its
  /// checklist found open only while the tunnel is not up yet, or once a
  /// pass through it has failed (ConnectFlow._dialLeavable).
  int get trafficMisses => _isVerifying ? _trafficMisses : 0;
  int _trafficMisses = 0;

  /// True when the current error is one the user can only clear from the
  /// system VPN screen, so the UI can offer a shortcut there.
  bool get errorNeedsVpnSettings => _errorNeedsVpnSettings;

  /// Whether the last connect failed because the VPN permission was
  /// refused, or Android would not ask for it. Kept until the next connect,
  /// not cleared with the error, so the connect flow can still tell after
  /// it has cleared the message off the screen.
  bool get failedOnPermission => _failedOnPermission;

  /// Whether the last connect failed because Android could not make the
  /// VPN interface ("failed:interface:establish_error", interfaceFailed in
  /// failure_verdict.dart). Kept until the next connect, like
  /// [failedOnPermission]. The connect flow counts these per tap
  /// (ConnectFlow.interfaceFailuresEndTap). Never on another platform.
  bool get failedOnInterface => _failedOnInterface;

  /// The VPN permission stop the error on screen is about, for the screen
  /// to say in the user's language (PermissionFailure.sentence). Null while
  /// there is no error, and when the error is about something else.
  /// Cleared with the error, unlike [failedOnPermission].
  PermissionFailure? get permissionFailure =>
      _errorMessage == null ? null : _permissionFailure;

  /// Whether the last connect found another VPN app holding the phone's VPN
  /// slot, and left it to that app ([startFailedSlotTaken]). Kept until the
  /// next connect, like [failedOnPermission]. Not a failure: the attempt
  /// ends as if the user had stopped it, shows no error and reports none.
  bool get lostSlot => _lostSlot;

  /// Let the next [connect] take the phone's VPN slot from another VPN app.
  /// Only for a dial the user tapped for: the connect flow calls this right
  /// before the first dial of a tap, and nothing else does.
  ///
  /// Android runs one VPN at a time, and the call that takes the slot
  /// (VpnService.prepare on the platform) tears down whatever other VPN
  /// holds it, with no question asked once the user has approved this app.
  /// Up to 2.2.0 every dial made that call, retries and searches nobody
  /// tapped for included, so a user who switched to Psiphon or NPV Tunnel
  /// had it torn down again within seconds. A connect without this leaves
  /// the slot to whoever holds it: the platform starts the tunnel only
  /// while no other app has taken the slot since this one last had it.
  void allowTakingSlot() => _mayTakeSlot = true;

  /// Take the phone's VPN slot now, for a tap made while another app's VPN
  /// is up, so the search's door checks see the phone's own network and
  /// not that VPN's. True once the slot is this app's and the other app's
  /// VPN no longer carries the app's traffic. False when the platform did
  /// not take it, as when the user has not approved this app yet: the tap's
  /// first dial then asks, as it always has.
  ///
  /// The connect flow calls this for a tap alone (ConnectFlow._takeSlotFirst).
  /// Up to 2.2.0 a carrier read did the same by accident on mobile data,
  /// and on Wi-Fi the checks ran through the other app's VPN.
  ///
  /// On iOS the app chooses its configuration, as a tap on it in Settings
  /// does, and iOS ends the other app's VPN (TunnelManager.takeSlot).
  /// Before 2026-12-17 iOS took nothing before the search, which ran
  /// through the other app's VPN until the dial ended it.
  Future<bool> takeSlotForTap() async {
    if (!_android && !_ios) return false;
    try {
      return await _methodChannel
              .invokeMethod<bool>('takeSlot')
              .timeout(const Duration(seconds: 4)) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// How many VPN networks on the phone are not this app's, a VPN that
  /// leaves this app out and one in a work profile included, which
  /// [otherVpnUp] does not see. Null where the platform will not say. For
  /// the connect flow's one question: has another VPN come up since the
  /// user tapped (ConnectFlow._tapMayTakeSlot).
  Future<int?> otherVpnCount() async {
    if (!_android) return null;
    try {
      return await _methodChannel
          .invokeMethod<int>('otherVpnCount')
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      return null;
    }
  }

  /// The connect flow gave way to another app's VPN: no tunnel is up or on
  /// its way, and the screen goes back to Tap to connect with no error or
  /// diagnosis left from the tap's dials. Nothing when a tunnel is up or
  /// starting, which is not the flow's to take down.
  ///
  /// clearError cannot do this: it leaves an error status in place.
  void clearAfterGivingWay() {
    if (isConnected || isConnecting || _isVerifying) return;
    _settleWithNothingUp();
  }

  /// Whether another app's VPN is up now. Read without touching the slot.
  /// False where the platform will not say. On iOS: a VPN interface is up
  /// while ours is down and not the configuration chosen
  /// (TunnelManager.otherVpnHoldsSlot).
  Future<bool> otherVpnUp() async {
    if (!_android && !_ios) return false;
    try {
      return await _methodChannel
              .invokeMethod<bool>('otherVpn')
              .timeout(const Duration(seconds: 2)) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Whether the last attempt failed after its tunnel came up: the check
  /// through it carried nothing ([_failVerification]), rather than the
  /// tunnel never starting. Kept until the next connect, like
  /// [failedOnPermission], so the connect flow can read it after the error
  /// is gone. The flow tries one more own door in the same tap after such
  /// a failure (ConnectFlow._anotherOwnDoor).
  bool get failedAfterUp => _failedAfterUp;
  bool _failedAfterUp = false;

  /// The verdict of the last failure's diagnosis, completed by that
  /// failure's own report as soon as its diagnosis is kept. Null before the
  /// first failure. Each failure gets its own, taken by its report before
  /// the report's first wait, so a late report never answers for a newer
  /// failure.
  Completer<FailureVerdict?>? _verdictReady;

  /// What the last failure's diagnosis found ([failureVerdict]), once it
  /// is in, or null when it had none or took longer than [wait]. The
  /// failure itself is on screen before its diagnosis has run, so a caller
  /// that must know whether the phone was offline waits here. The failure
  /// is the one before this call: a dial after it does not change the
  /// answer.
  Future<FailureVerdict?> failureSettled({
    Duration wait = const Duration(seconds: 12),
  }) async {
    final ready = _verdictReady;
    if (ready == null) return _failureVerdict;
    try {
      return await ready.future.timeout(wait);
    } catch (_) {
      return null;
    }
  }

  bool get canConnect =>
      _status == VpnStatus.disconnected || _status == VpnStatus.error;

  VpnService({
    VpnEventReporter? events,
    ConnectDiagnostics? diagnostics,
    PsiphonSettings? Function()? psiphon,
    Future<String?> Function(PsiphonSettings settings)? psiphonEntries,
    bool? android,
    bool? ios,
    @visibleForTesting bool? serviceEndsStarts,
    @visibleForTesting bool? reportsToService,
    @visibleForTesting bool? sampler,
    @visibleForTesting Future<bool> Function()? trafficCheck,
    @visibleForTesting TunnelEndStore? tunnelEnds,
    @visibleForTesting DateTime Function()? now,
    @visibleForTesting bool Function()? appInFront,
    @visibleForTesting Future<bool> Function()? tellStalled,
    @visibleForTesting Future<void> Function()? clearStalled,
    @visibleForTesting Future<String?> Function()? phoneReach,
    @visibleForTesting Duration? runRetryAfter,
    @visibleForTesting Duration? verifySettleDelay,
    @visibleForTesting Duration? verifyDeadline,
  }) : _android = android ?? Platform.isAndroid,
       _runRetryAfter = runRetryAfter ?? runRetryDelay,
       _settleDelay = verifySettleDelay ?? _verifySettleDelay,
       _giveUpAfter = verifyDeadline ?? _verifyDeadline,
       _now = now ?? DateTime.now,
       _appInFront = appInFront ?? _resumed,
       _tellStalled = tellStalled ?? AppKeeperBeat.instance.tellStalled,
       _clearStalled = clearStalled ?? AppKeeperBeat.instance.clearStalled,
       _phoneReach = phoneReach ?? Keeper.phoneReach,
       _ios = ios ?? Platform.isIOS,
       _serviceEndsStarts = serviceEndsStarts ?? DesktopCore.active,
       _reportsToService = reportsToService ?? DesktopCore.active,
       _hasSampler =
           sampler ??
           (android ?? Platform.isAndroid) ||
               (ios ?? Platform.isIOS) ||
               DesktopCore.active,
       _events = events ?? VpnEventReporter(),
       _diagnostics =
           diagnostics ?? ConnectDiagnostics(channel: _methodChannel),
       _psiphon = psiphon ?? _currentPsiphon,
       _psiphonEntries = psiphonEntries ?? PsiphonEntries.instance.fileFor,
       _trafficCheck = trafficCheck,
       _tunnelEnds =
           tunnelEnds ??
           (keepsTunnelEnds(android: android ?? Platform.isAndroid)
               ? ChannelTunnelEndStore(_methodChannel)
               : null) {
    // The reporter needs to say whether a batch left through the tunnel,
    // because the backend reads the carrier from the address the request
    // arrived on and that address is our own exit server when it did.
    //
    // On Android it never does. V2RayVpnService excludes this app from the
    // TUN and has to, or its own outbound traffic loops back through it, so
    // a report leaves on the real network whether or not a user is
    // connected. Saying otherwise cost us the carrier on every successful
    // connect, which is the reading the per-carrier rules compare failures
    // against. iOS carries the app's own traffic, so there the tunnel being
    // up is the answer. The backend checks the claim against its own exit
    // addresses either way.
    _events.reportsGoThroughTunnel = () =>
        Platform.isAndroid ? false : isConnected;
    // For the same reason a call that the phone's own network drops can be
    // sent again through the core's SOCKS port, and only while a tunnel is
    // up: with none, nothing listens there.
    ApiClient.tunnelSocks = () async =>
        Platform.isAndroid && isConnected ? await _localSocks() : null;
    // Elsewhere this app's own calls go into the tunnel while it is up, and
    // a relay try then says nothing about the phone's own network.
    ApiClient.appTrafficInTunnel = () => !Platform.isAndroid && isConnected;
    // And where that tunnel goes: while it goes through a community
    // server, the backend can keep our API host off it (ApiClient
    // relaysOnCommunity).
    ApiClient.tunnelOnCommunity = () async => onCommunityLink;
    // The heartbeat's lifetime is exactly the tunnel's, and every path that
    // changes the tunnel's state already notifies. Hanging it off that is
    // one rule in one place instead of a start and a stop in a dozen
    // branches, one of which would eventually be missed.
    addListener(_syncHeartbeat);
    addListener(_syncThroughput);
    addListener(_syncStallWatch);
    addListener(_syncChecksAround);
    addListener(_syncRunRetry);
    _listeningSince = DateTime.now();
    _listenToStatusUpdates();
    // A tunnel iOS ended while the app was closed or suspended.
    if (_readsTunnelEnds) unawaited(_reportEndAtLaunch());
    // A tunnel Android ended, or the person stopped outside the app, while
    // the app's process was gone. On Windows and macOS, one that ended after
    // the window closed.
    if (_tunnelEnds != null) unawaited(_fileEndsAtLaunch());
    // Anything queued while the phone was offline goes out at startup.
    unawaited(_events.flush());
  }

  /// Stands in for the platform in tests: whether the native side keeps a
  /// record of how each tunnel ended for its drop ([reportDrop],
  /// [_reportEndAtLaunch]), and the facts of a failed start for its report
  /// ([reportConnectFailure]). iOS does (TunnelEnds and takeStartFailure in
  /// ios/Runner/TunnelManager.swift).
  @visibleForTesting
  static bool? tunnelEndsOverride;

  bool get _readsTunnelEnds => tunnelEndsOverride ?? Platform.isIOS;

  /// What the native side says about the tunnel that ended, taken once by
  /// [method], or empty when it has nothing or does not answer.
  Future<Map<String, Object>> _tunnelEnd(String method) async {
    try {
      final answer = await _methodChannel
          .invokeMethod<Object?>(method)
          .timeout(const Duration(seconds: 5));
      return tunnelEndFacts(answer);
    } catch (e) {
      debugPrint('VpnService: $method: $e');
      return const {};
    }
  }

  /// What the native side says about the start whose failure it sent last
  /// ([startFailureFacts]), taken once, or empty when it has nothing or
  /// does not answer.
  Future<Map<String, Object>> _takeStartFailure() async {
    try {
      final answer = await _methodChannel
          .invokeMethod<Object?>('startFailure')
          .timeout(const Duration(seconds: 5));
      return startFailureFacts(answer);
    } catch (e) {
      debugPrint('VpnService: startFailure: $e');
      return const {};
    }
  }

  /// Files the drop of a tunnel that iOS ended with no stop while the app
  /// was closed or suspended, which no status line could report as it
  /// happened. The native side never gives one the person stopped. A drop
  /// this run saw goes through [reportDrop] instead and is never given
  /// here.
  ///
  /// The row carries the facts and is stamped with when the tunnel ended
  /// (`ended_ms`), and has no server, door, attempt or network: those of
  /// this launch need not be the tunnel's. Not an outcome for [onOutcome]:
  /// the app did not see it.
  ///
  /// Once the row is queued, the native side is told
  /// ("tunnelEndAtLaunchFiled"), and no later launch gives it again. A
  /// launch that ends before then gives it again at the next one, with the
  /// same time, and the backend keeps one row of a type and time.
  ///
  /// iOS can end the tunnel more than once while the app is away, when
  /// Connect On Demand starts it again each time. The native side then
  /// gives the ends one at a time, oldest first, each once the one before
  /// is filed, up to [endsAtLaunch].
  Future<void> _reportEndAtLaunch() async {
    for (var i = 0; i < endsAtLaunch; i++) {
      if (!await _reportOneEndAtLaunch()) return;
    }
  }

  /// The most ends one launch files: the ten the iOS extension keeps
  /// (TunnelEndStore.limit in ios/Shared/TunnelRecord.swift) and the last
  /// tunnel's own.
  @visibleForTesting
  static const endsAtLaunch = 11;

  /// Files one end found at launch ([_reportEndAtLaunch]). Answers whether
  /// it did and told the native side, so the next one can be asked for.
  Future<bool> _reportOneEndAtLaunch() async {
    final facts = await _tunnelEnd('tunnelEndAtLaunch');
    if (facts.isEmpty) return false;
    final ended = facts.remove('ended_ms');
    final ran = facts['ran_s'];
    final ago = facts['alive_age_s'];
    final settled = await _events.recordFound(
      VpnEventType.dropped,
      at: ended is num
          ? DateTime.fromMillisecondsSinceEpoch(ended.round(), isUtc: true)
          : DateTime.now().subtract(_secondsOf(ago) ?? Duration.zero),
      duration: _secondsOf(ran),
      error: dropReasonKilled,
      diag: {
        ...facts,
        'drop_reason': dropReasonKilled,
        'found_at_launch': true,
      },
    );
    if (!settled) return false;
    try {
      await _methodChannel
          .invokeMethod<void>('tunnelEndAtLaunchFiled')
          .timeout(const Duration(seconds: 5));
      return true;
    } catch (e) {
      debugPrint('VpnService: tunnelEndAtLaunchFiled: $e');
      return false;
    }
  }

  static Duration? _secondsOf(Object? seconds) =>
      seconds is num ? Duration(milliseconds: (seconds * 1000).round()) : null;

  /// Where the platform keeps how each tunnel ended until the app has filed
  /// it, or null where it keeps none. On Android the tunnel runs in its own
  /// process, which keeps them (TunnelEnds.kt). On Windows and macOS it runs
  /// in the tunnel service, which keeps them too
  /// (windows/core/internal/tunnelend).
  final TunnelEndStore? _tunnelEnds;

  /// Whether the platform keeps how each tunnel ended ([_tunnelEnds]):
  /// Android, and the desktop clients' tunnel service.
  @visibleForTesting
  static bool keepsTunnelEnds({required bool android}) =>
      android || DesktopCore.active;

  /// When this run began to listen to the tunnel's status. An end before it
  /// is one no run saw, and the launch files it ([_fileEndsAtLaunch]). An
  /// end after it is this run's, which [_updateStatus] files when its
  /// status comes ([_sawTunnelEnds]).
  late final DateTime _listeningSince;

  /// Files the end of each tunnel that ended while no run of the app was
  /// there to see it, oldest first, at when it ended: on Android, a tunnel
  /// stopped from the notification, the quick settings tile or the widget,
  /// from Android's VPN settings or by Android, while the app's process was
  /// gone, or by a restart of the phone or an update of the app. Before
  /// 2.9.0 these sessions got no end row and read 0 s online. On Windows and
  /// macOS, a tunnel that ended after the window closed: by a sign-out, a
  /// shut down or restart, an update, or the service stopping.
  ///
  /// A stop the person made ([stopReasonUser]), a restart and an update
  /// ([endsNotDrops]) are filed as disconnected, because no failure ended
  /// them. Any other end is a drop for the platform's reason, or
  /// [dropReasonUnknown]. The rows carry `found_at_launch`, as those of
  /// [_reportOneEndAtLaunch] do, and nothing of this launch: no server,
  /// door, attempt or network. Not an outcome for [onOutcome]: the app did
  /// not see it.
  ///
  /// Each end is marked filed once its row is queued. A launch that ends
  /// before then files it again at the next one, at the same time, and the
  /// backend keeps one row of a type and time.
  Future<void> _fileEndsAtLaunch() async {
    final store = _tunnelEnds;
    if (store == null) return;
    final ends = await store.unfiled();
    if (ends == null) return;
    for (final end in ends) {
      if (!end.endedAt.isBefore(_listeningSince)) continue;
      if (!await _fileFoundEnd(end)) return;
      if (!await store.filed([end.id])) return;
    }
  }

  /// Queues the row of [end] ([_fileEndsAtLaunch]). Answers whether it is
  /// settled ([VpnEventReporter.recordFound]).
  Future<bool> _fileFoundEnd(TunnelEnd end) {
    if (endsNotDrops.contains(end.reason)) {
      return _events.recordFound(
        VpnEventType.disconnected,
        at: end.endedAt,
        duration: end.ran,
        diag: const {'found_at_launch': true},
      );
    }
    final why = end.reason.isEmpty ? dropReasonUnknown : end.reason;
    return _events.recordFound(
      VpnEventType.dropped,
      at: end.endedAt,
      duration: end.ran,
      error: why,
      diag: {'drop_reason': why, 'found_at_launch': true},
    );
  }

  /// The platform says the tunnel is down. Every end since this run began
  /// to listen is one this run saw: [_updateStatus] filed it, or chose not
  /// to, as for a start the person stopped before it was verified. It is
  /// marked filed, so no later launch files it ([_fileEndsAtLaunch]).
  void _sawTunnelEnds() {
    final store = _tunnelEnds;
    if (store == null) return;
    unawaited(() async {
      final ends = await store.unfiled();
      if (ends == null) return;
      await store.filed([
        for (final end in ends)
          if (!end.endedAt.isBefore(_listeningSince)) end.id,
      ]);
    }());
  }

  /// Reports transitions to the backend; see VpnEventReporter for why every
  /// call is fire-and-forget.
  final VpnEventReporter _events;

  /// The backup network's settings, read when it is dialled.
  final PsiphonSettings? Function() _psiphon;
  static PsiphonSettings? _currentPsiphon() => PsiphonSettings.current;

  /// The path of the backup network's server list kept on the phone, when
  /// it is the one the settings name (PsiphonEntries.fileFor).
  final Future<String?> Function(PsiphonSettings settings) _psiphonEntries;

  /// Stands in for one pass of the traffic check ([_trafficFlows]) in
  /// tests, where the check itself would need a network.
  final Future<bool> Function()? _trafficCheck;

  /// Whether the tunnel being started, or up, goes through the backup
  /// network (Server.psiphon). Kept with the connection, so an app reopened
  /// over such a tunnel says so too.
  bool get onPsiphon => _currentConnection?.serverId == Server.psiphonId;

  /// Where the backup network's traffic leaves, as two capital letters,
  /// once the tunnel has said. Null before, and on any other tunnel.
  String? get psiphonRegion {
    final strategy = _currentStrategy;
    if (strategy?['src'] != LinkSource.psiphon.wire) return null;
    final region = strategy?['egress'];
    return region is String && _region.hasMatch(region) ? region : null;
  }

  static final _region = RegExp(r'^[A-Z]{2}$');

  /// A client version as the backup network names one: a whole number.
  static final _upgradeVersion = RegExp(r'^[0-9]{1,12}$');

  /// The newer client version the backup network says it has
  /// (`psiphon_upgrade` in [stats]), during a session on it. Null on any
  /// other tunnel, and for anything that is not a version.
  String? _psiphonUpgrade(Map<String, dynamic> stats) {
    if (!onPsiphon) return null;
    final version = stats['psiphon_upgrade'];
    return version is String && _upgradeVersion.hasMatch(version)
        ? version
        : null;
  }

  /// Takes the region the tunnel says the backup network's traffic leaves
  /// from (`psiphon_region`) into the strategy every event of the session
  /// carries. Only the region: nothing else the network says about itself
  /// or about the phone leaves the platform.
  void _notePsiphonRegion(Map<String, dynamic> stats) {
    final strategy = _currentStrategy;
    if (strategy?['src'] != LinkSource.psiphon.wire) return;
    final region = stats['psiphon_region'];
    if (region is! String || !_region.hasMatch(region)) return;
    if (strategy!['egress'] == region) return;
    _currentStrategy = {...strategy, 'egress': region};
    unawaited(_saveConnectionInfo(onlyIfKept: true));
    notifyListeners();
  }

  /// Send whatever reports are waiting on the phone. Called once the
  /// device has registered: until then the backend answers 404 to every
  /// batch, and nothing else would send them before the next event. Also
  /// called on a network change and on a timer (ReportSchedule).
  Future<void> flushReports() => _events.flush();

  /// The reporter this service sends through. ConnectFlow and its door
  /// sweep send their door checks through the same one, so the app has one
  /// reporter that knows whether its requests go through the tunnel.
  VpnEventReporter get reporter => _events;

  /// What [connect] adds for our doors held behind a community link: their
  /// positions in [server] and then [standby], and the backend's interval.
  /// Nothing on any other connect, or on a platform whose tunnel does not
  /// rank and check them this way. Android's core, the desktop's and the
  /// iOS extension's do ([TunnelCore.sameAsAndroid]).
  Map<String, dynamic> _moveBackArgs(Server server, List<Server> standby) {
    if (!TunnelCore.sameAsAndroid) return const {};
    return moveBackArgs(server, standby, every: StandbyDoors.moveBackEvery);
  }

  /// What the core's door group adds to [door]'s score in a connect that
  /// dials [dialled]: the backend's penalty ([Server.penaltyMs]), and for a
  /// shared link held behind one of our doors
  /// (StandbyDoors.withStandIn) [StandbyDoors.sharedBehindOwnMs], so the
  /// group keeps to our doors while one of them works.
  @visibleForTesting
  static int penaltyIn(Server dialled, Server door) =>
      dialled.isDedicated && !door.isDedicated && !door.isPsiphon
      ? StandbyDoors.sharedBehindOwnMs
      : door.penaltyMs;

  /// [_moveBackArgs] without the platform check, for tests.
  @visibleForTesting
  static Map<String, dynamic> moveBackArgs(
    Server server,
    List<Server> standby, {
    Duration? every,
  }) {
    if (!server.isCommunity || standby.isEmpty) return const {};
    final own = [
      for (final (i, door) in standby.indexed)
        if (door.isDedicated && door.door != null) i + 1,
    ];
    if (own.isEmpty) return const {};
    return {
      'own_doors': own,
      if (every != null && every >= FeatureFlags.moveBackFloor)
        'move_back_every_s': every.inSeconds,
    };
  }

  /// The core's local SOCKS port and the credentials of this start of the
  /// tunnel, from the platform, or null when it cannot say. Read on every
  /// call that needs it, not kept: every start of the tunnel has new
  /// credentials, and a call goes through the tunnel only after its direct
  /// route failed, so the read is rare. Without credentials no route
  /// through the port works, so there is no port of the app's own to fall
  /// back on.
  Future<LocalSocks?> _localSocks() async {
    try {
      return LocalSocks.fromChannel(
        await _methodChannel.invokeMethod<Object?>('localSocks'),
      );
    } catch (e) {
      debugPrint('VpnService: could not read the SOCKS port ($e)');
      return null;
    }
  }

  /// Whether the tunnel may carry this app's calls through a community
  /// server: true when the door in use, or any door the core holds, is a
  /// community link, false for a tunnel through our own doors or the
  /// backup network, null when the app cannot tell.
  ///
  /// Every door the core holds, not only the one in use: the core moves
  /// between them by itself, and the app hears of a move only on its next
  /// read. With our doors held behind a community link
  /// (StandbyDoors.ownBehind), a tunnel back on one of ours still counts.
  ///
  /// In an app reopened over a running tunnel the doors are not known, and
  /// this reads what the attempt kept ([_communityHeld], the strategy).
  bool? get onCommunityLink {
    if (onPsiphon) return false;
    if (_doors.isNotEmpty) return _doors.any((d) => d.isCommunity);
    if (_communityHeld) return true;
    return communitySource(_currentStrategy?['src']);
  }

  /// What a strategy's `src` says about community links: true for one,
  /// false for a source of ours, null for anything else.
  static bool? communitySource(Object? src) {
    if (src == LinkSource.communityPick.wire ||
        src == LinkSource.communityFallback.wire) {
      return true;
    }
    if (src == LinkSource.own.wire ||
        src == LinkSource.officialShared.wire ||
        src == LinkSource.psiphon.wire) {
      return false;
    }
    return null;
  }

  /// Whether the doors of the tunnel held a community link, as the attempt
  /// kept it, for an app reopened over it, which has no doors.
  bool _communityHeld = false;

  /// The community links among the doors of the tunnel, by position, as
  /// the attempt kept them, for an app reopened over it, which has no
  /// doors ([communityDoorInUse]).
  Map<int, Server> _keptCommunity = const {};

  /// The community link the tunnel is on now, or null when it is on none
  /// or the app cannot tell.
  ///
  /// With our doors held behind a community link the core can move from
  /// one of ours back to the link by itself, also while the app is closed.
  /// The selection then still names our door, so the home screen reads
  /// this to name the link instead. In an app reopened over the tunnel
  /// this is the link the attempt kept at the position the core reports.
  Server? get communityDoorInUse {
    if (onPsiphon) return null;
    if (_doors.isNotEmpty) {
      final door = activeDoor;
      return door != null && door.isCommunity ? door : null;
    }
    return _keptCommunity[_doorIndex];
  }

  /// The positions of the shared links among the doors of the tunnel, when
  /// the doors held one of this device's own doors too, as the attempt
  /// kept them, for an app reopened over it, which has no doors
  /// ([onSharedHeldWithOwn]).
  Set<int> _keptShared = const {};

  /// Whether the tunnel is on a shared link, community or official, that
  /// was held with this device's own doors: the link the tunnel stood on
  /// before it moved to them (StandbyDoors.withStandIn), or a community
  /// link they are held behind (StandbyDoors.ownBehind).
  ///
  /// The core goes to such a link by itself when our doors stop carrying,
  /// also while the app is closed, and nothing meters it. In an app
  /// reopened over the tunnel this reads the positions the attempt kept.
  /// False on the backup network and when the app cannot tell.
  bool get onSharedHeldWithOwn {
    if (onPsiphon) return false;
    if (_doors.isEmpty) return _keptShared.contains(_doorIndex);
    return _sharedHeldWithOwn().contains(_doorIndex);
  }

  /// Whether this run of the app has the doors of the tunnel. False in an
  /// app reopened over a running tunnel, which has only what the attempt
  /// kept, and before the first connect.
  bool get knowsDoors => _doors.isNotEmpty;

  /// The key the attempt is kept under, also read by the engines that run
  /// with no screen (SavedTunnel).
  static const attemptKey = _prefAttempt;

  /// Runs the checks that say why a connection failed. Without it every
  /// failure reaches the backend as a bare string and no verdict can be
  /// computed from it, which is what happened for the first two weeks this
  /// existed: the collector was written and nothing ever called it.
  final ConnectDiagnostics _diagnostics;

  /// Running since the tap that started the current attempt.
  ///
  /// One clock rather than a set of timestamps, so every mark is already
  /// the number the report wants: milliseconds since the user asked.
  Stopwatch? _attemptClock;

  /// How far the current attempt had got, and when.
  ///
  /// A tunnel that comes up in twelve seconds and one that comes up in
  /// two are both reported as connected today, so a carrier that has
  /// started shaping us is invisible until users say it feels slow. These
  /// are the marks that make it a number.
  final Map<String, int> _timeline = {};

  /// Record how long the current attempt took to reach [step].
  ///
  /// First mark wins: the platform can repeat a status, and a second
  /// "connected" for the same attempt is the same milestone, not a later
  /// one.
  void _mark(String step) {
    final clock = _attemptClock;
    if (clock == null) return;
    _timeline.putIfAbsent(step, () => clock.elapsedMilliseconds);
  }

  /// The marks so far, or null when there is nothing to say. Copied,
  /// because the next attempt clears the map this came from.
  Map<String, int>? get _timelineReport =>
      _timeline.isEmpty ? null : Map<String, int>.of(_timeline);

  /// What the checks found when the last attempt failed.
  ///
  /// Kept for the screen. The diagnosis was already being collected for
  /// the report and then thrown away, so the app knew "TCP to this server
  /// timed out while the internet works" and told the user "Server not
  /// working, try another".
  Map<String, dynamic>? _lastDiagnosis;

  /// The raw diagnosis behind [failureVerdict], for the details expander
  /// and for the people who screenshot it to us.
  Map<String, dynamic>? get lastDiagnosis =>
      _lastDiagnosis == null ? null : Map<String, dynamic>.of(_lastDiagnosis!);

  FailureVerdict? _failureVerdict;

  /// What the platform said about the failed start on screen
  /// ([nativeStartFailure]), for [failureVerdict] until its diagnosis is
  /// in. Empty for any other error. Kept for the screen only: the report
  /// carries its own copy.
  Map<String, String> _startFailure = const {};

  /// What went wrong, in a form the screen can turn into one sentence.
  /// Null when nothing has failed, or when the failure carried no
  /// diagnosis to read.
  ///
  /// A start the platform's words explain has its verdict from the moment
  /// it fails: the backup network running out of time (backupTimedOut) is
  /// [FailureVerdict.noWayThrough] at once. That is also the only verdict
  /// a start nobody tapped for can get, since no diagnosis runs for it
  /// ([_failConnect]). So is the second failure of a tap whose device could
  /// not make the VPN interface ([FailureVerdict.noInterface]).
  FailureVerdict? get failureVerdict =>
      _failureVerdict ??
      verdictFor(
        native: _startFailure,
        interfaceFailedBefore: _interfaceBefore,
      );

  /// Whether a dial of the tap had already failed because the device could
  /// not make the VPN interface when the failure on screen came
  /// ([interfaceFailedInTap]), for its verdict. False for a failure no
  /// connect waited for, and on any platform but Android.
  bool _interfaceBefore = false;

  /// Remember what a failure's checks found, and what they mean.
  ///
  /// Set from the reporting path, which is where the diagnosis is already
  /// collected. Running the checks a second time for the screen would
  /// double the cost and could disagree with the report.
  ///
  /// [ready] is the failure's own [_verdictReady], completed with the
  /// verdict.
  ///
  /// [since] is when the failed attempt's tap began ([_tapStartedAt]), read
  /// before the diagnosis, because the next dial replaces it.
  ///
  /// [native] is what the platform said about a failed start
  /// ([nativeStartFailure]), and [interfaceBefore] whether a dial of the
  /// same tap had already failed to make the VPN interface
  /// ([interfaceFailedInTap]), read before the diagnosis too.
  ///
  /// [shown] is [_failureShown] when the failure was put on screen. The
  /// screen keeps the diagnosis only while that failure is still the one
  /// on screen. A diagnosis takes up to about 5 seconds, and the connect
  /// flow clears a failed dial's error at once. Kept after that, its
  /// verdict stood for the next failure that had no diagnosis of its own,
  /// such as a start from the quick settings tile. [ready] gets the verdict
  /// either way, so the flow ends a try as it did.
  void _keepDiagnosis(
    Map<String, dynamic>? diag,
    String? error,
    Completer<FailureVerdict?>? ready,
    DateTime? since, {
    Map<String, String> native = const {},
    bool interfaceBefore = false,
    required int shown,
  }) {
    final verdict = verdictFor(
      diag: diag,
      error: error,
      online: since != null && ApiClient.answeredSince(since),
      native: native,
      interfaceFailedBefore: interfaceBefore,
    );
    if (ready != null && !ready.isCompleted) ready.complete(verdict);
    if (shown != _failureShown) return;
    _lastDiagnosis = diag;
    _failureVerdict = verdict;
    notifyListeners();
  }

  /// Goes up each time a failure is put on screen and each time one is
  /// cleared, so a diagnosis that lands late can tell whether its failure
  /// is still the one on screen ([_keepDiagnosis]).
  int _failureShown = 0;

  void _forgetDiagnosis() {
    _lastDiagnosis = null;
    _failureVerdict = null;
    _startFailure = const {};
    _interfaceBefore = false;
    _failureShown++;
  }

  /// When the tap the current attempt belongs to began, from [tapStarted],
  /// or when the attempt began. An answer from our API on the phone's own
  /// network after it says the phone had internet when the attempt failed
  /// ([_keepDiagnosis], verdictFor).
  DateTime? _tapStartedAt;

  /// When the tap the next [connect] belongs to began. The connect flow
  /// sets it just before each dial, and [connect] takes it and clears it,
  /// so a dial that no tap started reads from its own start. A field rather
  /// than an argument of [connect], so the test doubles that override
  /// [connect] keep their shape.
  DateTime? tapStarted;

  /// Whether a dial of the tap the next [connect] belongs to has already
  /// failed because the device could not make the VPN interface
  /// ([failedOnInterface]). Set and taken like [tapStarted]. A second such
  /// failure in the tap has a verdict of its own (verdictFor,
  /// FailureVerdict.noInterface); the first reads as it always did.
  bool interfaceFailedInTap = false;

  /// [interfaceFailedInTap] as the current attempt took it.
  bool _interfaceFailedInTap = false;

  /// Whether the next [connect] is a dial of the move off a shared link
  /// that only stood in for this device's own servers: the dial of one of
  /// its doors, or of that link again after the first dial failed
  /// (ConnectFlow.moveOffStandIn). Set and taken like [tapStarted].
  ///
  /// When such a dial fails, no connect_failed or verify_failed row is
  /// filed, no diagnosis runs and [onOutcome] is not told. The connect
  /// trace of its run is the record: trigger move, outcome failed.
  bool moveDial = false;

  /// [moveDial] as the current attempt took it.
  bool _moveAttempt = false;

  /// The link behind the current attempt. Kept because a diagnosis needs the
  /// port and the Reality SNI, and only the link carries them; the host on
  /// its own cannot say which handshake was supposed to happen.
  String? _currentUri;

  /// Host of the server the current attempt dialled, without the port or
  /// the credential. Null when the connection was restored from a running
  /// tunnel and the app no longer knows which server it is.
  String? _currentServerHost;
  // The door the current link goes through, when it is one of this
  // device's own. Travels on every event so the backend can tell a door
  // that failed from a server that failed.
  String? _currentDoor;

  /// Every door the core was given for this tunnel: the one dialled, then
  /// the ones standing by. One entry when the core holds one door.
  List<Server> _doors = const [];

  /// Where in [_doors] the core is now.
  int _doorIndex = 0;

  /// The path key of the door the tunnel was on when the app last saved
  /// the attempt ([_attemptFacts]), put back for an app reopened over a
  /// running tunnel, which has no [_doors]. Null once the app knows its
  /// doors again, or knows the core left that door ([_followDoor]).
  String? _restoredDoorKey;

  /// The server of that door ([tunnelServerId]), kept and put back with it.
  int? _restoredServerId;

  /// The time, in the core's milliseconds, of the newest door move already
  /// handled. The core keeps its last moves and hands them all over on
  /// every read, so this is what tells a new move from one already seen.
  int _movesSeenUntil = 0;

  /// Why the core left the door the app last knew it was on, as the core
  /// put it: `failover`, `faster`, `recovered` or `startup`. Null when the
  /// core gave no reason. Set before listeners hear of the move.
  String? _switchReason;

  /// The state the core's door group gave on the last read: `starting`,
  /// `ok`, `degraded`, `down` or `idle`. Null before a read, and with one
  /// door.
  String? _groupState;

  /// The [_attemptRun] whose connected event waits for the core's first
  /// pick ([_settleDoor]). A move found meanwhile is followed and not
  /// reported, as one found while verifying: the connected event names the
  /// door it moved to.
  int? _settlingRun;

  /// Bytes the core reported outside a heartbeat. Reading its counters
  /// resets them, so these are owed to the next beat.
  int _carriedUp = 0;
  int _carriedDown = 0;

  /// Every byte down this app has read from the counters since the connect,
  /// the ones a heartbeat already took included, for `verify_bytes`
  /// ([_verifyCarried]).
  int _readDown = 0;

  /// Bytes down through the door the tunnel is on since it came to that
  /// door: at the connect, or at the core's latest move ([_followDoor]).
  /// Counted from the same reads as [_carriedDown] ([_carry]), or from the
  /// tunnel's own count when a read has one ([_doorBase]).
  int _doorDown = 0;

  /// The tunnel's own count of the bytes down through that door
  /// (`in_use_down` in the door group's report) when [_doorDown] started
  /// again. Null until a read carried one.
  ///
  /// On Android the app's reads are not the only ones. The keeper reads
  /// the counters while no screen shows the app (KeeperJobService), and
  /// every read resets them, so those bytes never reach the app. The
  /// tunnel's process counts what every read took, and [_doorDown] is that
  /// count less this base. Kept with the attempt, so an app reopened over
  /// the tunnel goes on counting.
  int? _doorBase;

  /// Whether the throughput sample got a rate through that door.
  bool _doorSampled = false;

  /// When this session's traffic was verified (the `verified_ms` mark), for
  /// the heartbeat's `verified_s`. Null until it is.
  DateTime? _verifiedAt;

  /// Moves between doors since the connect, and those the core made
  /// because the door it left failed, for the heartbeat. Counted where the
  /// moves are found ([_followDoor]), the ones made while verifying too, so
  /// they can be more than the door_switched rows, which start after it.
  int _moves = 0;
  int _failovers = 0;

  /// The door the tunnel is on, or null before the first connect.
  ///
  /// With standby doors the core can leave the door it was told to dial for
  /// another that works, at connect or later. This follows it.
  Server? get activeDoor =>
      _doorIndex < _doors.length ? _doors[_doorIndex] : null;

  /// The path key (Server.pathKey) of the door the tunnel is on:
  /// [activeDoor]'s, or, in an app reopened over a running tunnel, the one
  /// the attempt kept. Null when neither is known.
  ///
  /// StallRecovery forgets this door when the tunnel stops carrying data.
  /// Until 2.2.0 it read [activeDoor], which a reopened app does not have,
  /// so the search after a dead tunnel dialled the dead door first again.
  String? get activeDoorKey => activeDoor?.pathKey ?? _restoredDoorKey;

  /// The backend's id of the server the tunnel is on now. Null while no
  /// tunnel is up, and on one that is not through a server of this device's
  /// own: a shared link or the backup network.
  int? get tunnelServerId => isConnected && !onPsiphon ? _doorServerId : null;

  /// The server of the door the tunnel is on: [activeDoor]'s, or, in an app
  /// reopened over a running tunnel, the one the attempt kept.
  int? get _doorServerId => activeDoor?.serverId ?? _restoredServerId;

  /// Why the core left the previous door for [activeDoor]. A move for
  /// speed is not a failure of the door it left; every other move is.
  String? get switchReason => _switchReason;

  /// How much a door must carry down, since the tunnel came to it, to be a
  /// door that carried data ([doorCarried]) when the throughput sample got
  /// no rate through it: as much as that sample downloads, about 1 MB.
  static const doorCarriesBytes = throughputBytes;

  /// The door the tunnel is on ([activeDoorKey], so also in an app reopened
  /// over the tunnel) and what it carried since the tunnel came to it: the
  /// bytes down, and whether the throughput sample got a rate through it.
  ({String? door, int down, bool sampled}) get doorTraffic =>
      (door: activeDoorKey, down: _doorDown, sampled: _doorSampled);

  /// The id of the attempt the tunnel belongs to, also in an app reopened
  /// over it. Null before the first connect.
  String? get attemptId => _currentAttemptId;

  /// Whether the door the tunnel is on carried data since the tunnel came
  /// to it: [doorCarriesBytes] down, or a rate from the throughput sample.
  /// Listeners hear when this turns true.
  ///
  /// A door that passed the checks can still carry almost nothing. In
  /// Russia many doors the core moved to answered its probes and then
  /// carried only a few kilobytes (clients #590).
  bool get doorCarried => _doorSampled || _doorDown >= doorCarriesBytes;

  /// One id for everything this tap produces: the tunnel events and the
  /// door checks a diagnosis wrote before them. Made when the user asks to
  /// connect and kept until the next ask.
  ///
  /// Without it a phone that tests six doors and walks through the seventh
  /// writes rows across two tables with nothing joining them, and the order
  /// it tried them in cannot be read back. The attempt, not the event, is
  /// the unit anything learns over.
  String? _currentAttemptId;

  /// The dialling settings behind the current attempt: transport, security,
  /// SNI, the TLS fingerprint the core imitates, and where the link came
  /// from ([LinkSource]). Read off the link once rather than parsed again
  /// on every event.
  Map<String, dynamic>? _currentStrategy;

  /// Where the link [connect] dialled came from. The standby doors next to
  /// one of this device's own doors are its own too (StandbyDoors.pick),
  /// so a move to one of them is [LinkSource.own]. The ones next to a
  /// community link the connect flow fell back on are community links of
  /// the same fallback (StandbyDoors.shared), which the user did not pick
  /// either.
  ///
  /// The one shared link held next to one of our own doors is the link the
  /// tunnel was on before it moved to our doors (StandbyDoors.withStandIn).
  /// The connect flow chose that link, never the user (ConnectFlow
  /// moveOffStandIn), so a community link there is
  /// [LinkSource.communityFallback] too.
  LinkSource _dialledSource = LinkSource.own;

  /// The [LinkSource] of the door at [index] of the doors the core holds.
  LinkSource _sourceOf(int index) {
    if (index == 0) return _dialledSource;
    final door = _doors[index];
    if (door.isCommunity &&
        (_dialledSource == LinkSource.communityFallback ||
            _dialledSource == LinkSource.own)) {
      return LinkSource.communityFallback;
    }
    return LinkSource.of(door);
  }

  /// True between the user asking to disconnect and the tunnel confirming
  /// it, so a 'disconnected' from the platform is not mistaken for a drop.
  bool _userDisconnecting = false;

  /// Increased by every connect and every stop. The work an attempt starts
  /// and then waits on (the dial on its way to the platform, the watchdog,
  /// the traffic check) reads it again after each wait, and gives up when
  /// it has changed: the user stopped that attempt, or another replaced it.
  int _attemptRun = 0;

  /// The user stopped the current attempt before its traffic was verified.
  /// It has no connected row, so its end is not recorded as a disconnect.
  bool _stoppedBeforeVerified = false;

  /// Until when the platform may still be finishing a start the user
  /// stopped. See [_lateAfterStop].
  DateTime? _stoppedStartUntil;

  /// The platform has answered the stop that set [_stoppedStartUntil]. Its
  /// "disconnected" for that stop comes after this answer, so one that
  /// comes before it is about something else.
  bool _stopAnswered = false;

  /// Why the next [disconnect] takes the tunnel down, when [stopFor] set
  /// it. [disconnect] takes it at once and clears it.
  TunnelStop? _nextStop;

  /// Why the tunnel was last taken down on purpose: a start that comes
  /// after that stop is stopped again for the same reason
  /// ([_lateAfterStop]).
  TunnelStop _lastStop = TunnelStop.user;

  /// Set by a stop during a start, and kept until the next attempt's dial
  /// has reached the platform. A "failed" before then cannot be that
  /// attempt's, because its start has not begun. It is the stopped start's.
  bool _dropFailedUntilDialled = false;

  /// How long after a stop a start can still report. Longer than the 20
  /// seconds [_connectTimeout] gives a start to say anything at all. A
  /// start through the backup network can take longer, and its hold is as
  /// much longer ([_holdAfterStop]).
  static const stoppedStartHold = Duration(seconds: 30);

  /// [stoppedStartHold], or longer for a start that has longer to report.
  Duration get _holdAfterStop {
    final hold = _startTimeout + const Duration(seconds: 10);
    return hold > stoppedStartHold ? hold : stoppedStartHold;
  }

  static String? _hostOf(Server server) {
    // Never an address of the backup network's.
    if (server.isPsiphon) return Server.psiphonHost;
    final hostPort = VlessLink.host(server.connectionUri);
    if (hostPort.isEmpty) return null;
    // IPv6 literals carry colons of their own; only strip a trailing :port.
    final colon = hostPort.lastIndexOf(':');
    if (colon == -1 || hostPort.contains(']') && !hostPort.endsWith(']')) {
      return hostPort.split(']').first.replaceFirst('[', '');
    }
    return hostPort.substring(0, colon);
  }

  /// Take one status line from the platform, in the form the event
  /// channel sends it.
  ///
  /// The listener below calls this rather than doing the work itself, so
  /// a test drives the same path a real status update takes instead of a
  /// copy of it that can drift.
  @visibleForTesting
  void applyNativeStatus(String raw) {
    final line = splitNativeStatus(raw);
    if (line.status == 'disconnected') _sawTunnelEnds();
    if (_lateAfterStop(line.status)) return;
    if (line.status == 'awaiting_permission') {
      // Not a tunnel state: the attempt stays "connecting" while the user
      // answers the dialog.
      _awaitingPermission = true;
      notifyListeners();
      return;
    }
    if (line.status == 'failed' && line.reason == startFailedSlotTaken) {
      _gaveWay();
      return;
    }
    if (line.status == 'failed') {
      // Why the start failed, for its report. Not a reason for a drop.
      _updateStatus(VpnStatus.error, native: nativeStartFailure(line.reason));
      return;
    }
    // The reason is this line's only. A line that ends no tunnel here, such
    // as iOS's "disconnected:killed" at launch while nothing is up, must not
    // lend it to a later drop that the platform could not explain.
    _updateStatus(_parseStatus(line.status), dropReason: line.reason);
  }

  /// Whether a connect of this app waits for its start: from [connect]
  /// until its tunnel is verified or it fails. Only then is a "failed" from
  /// the platform that connect's failure. [connect] always sets an attempt
  /// id, so a run of the app with none has made no connect at all.
  bool get _connectRunning =>
      _currentAttemptId != null &&
      (_status == VpnStatus.connecting || _isVerifying || _isEnablingVpn);

  /// The start found another VPN app holding the slot ([lostSlot]). The
  /// attempt ends with nothing up, as a stop ends it: no error on screen,
  /// no failure reported, and the door it dialled is not to blame.
  void _gaveWay() {
    _lostSlot = true;
    _settleWithNothingUp();
  }

  /// No tunnel, no error and no diagnosis: the state of Tap to connect.
  void _settleWithNothingUp() {
    _cancelConnectWatchdog();
    _awaitingPermission = false;
    _isVerifying = false;
    _isEnablingVpn = false;
    _errorMessage = null;
    _errorNeedsVpnSettings = false;
    _permissionFailure = null;
    _forgetDiagnosis();
    _status = VpnStatus.disconnected;
    _currentConnection = null;
    _clearConnectionInfo();
    notifyListeners();
  }

  /// Whether [status] comes from a start the user already stopped. Such a
  /// status is not shown.
  ///
  /// A stop can reach the platform before its service listens for one, for
  /// example while the link is still being imported. That stop is lost, and
  /// the start reports "connected" a second or two later. The screen then
  /// went back to "Connected" after the user had stopped, with a tunnel up
  /// that the user did not want. So for [stoppedStartHold] after a stop, a
  /// "connected" from the platform is answered with the stop again. Reports
  /// of progress or failure are ignored, because the user is not waiting
  /// for that start and its failure is not theirs.
  ///
  /// A start reports one outcome, so the hold ends at the first "connected"
  /// or "failed". It also ends when the platform confirms the stop with
  /// "disconnected": a start the stop reached reports nothing after that.
  /// A tunnel started after it, from the quick settings tile or by
  /// Android's always-on VPN, then stays up. The next connect ends the
  /// hold too, and [_dropFailedUntilDialled] covers the rest of its wait.
  bool _lateAfterStop(String status) {
    if (status == 'failed' && _dropFailedUntilDialled) {
      _stoppedStartUntil = null;
      return true;
    }
    final until = _stoppedStartUntil;
    if (until == null) return false;
    if (DateTime.now().isAfter(until)) {
      _stoppedStartUntil = null;
      return false;
    }
    switch (status) {
      case 'connected':
        _stoppedStartUntil = null;
        unawaited(_stopPlatform(_lastStop));
        return true;
      case 'failed':
        _stoppedStartUntil = null;
        return true;
      case 'disconnected':
        if (_stopAnswered) _stoppedStartUntil = null;
        return false;
      case 'connecting':
      case 'retrying':
      case 'awaiting_permission':
        return true;
      default:
        return false;
    }
  }

  /// Ask the platform to take the tunnel down, for [reason]. Never throws,
  /// and gives up after 3 seconds, because no caller can do more when the
  /// call fails.
  Future<void> _stopPlatform(TunnelStop reason) async {
    try {
      await _methodChannel
          .invokeMethod('disconnect', reason.arguments)
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
    } catch (_) {}
  }

  /// How far the current attempt has got. See [_timeline].
  @visibleForTesting
  Map<String, int> get debugTimeline =>
      Map<String, int>.unmodifiable(_timeline);

  /// Listen to native VPN status updates
  void _listenToStatusUpdates() {
    _statusUpdates = _eventChannel.receiveBroadcastStream().listen(
      (event) => applyNativeStatus(event.toString()),
      onError: (error) {
        _errorMessage = error.toString();
        _permissionFailure = null;
        _updateStatus(VpnStatus.error);
      },
    );

    // Fallback: poll native status after a short delay
    // Catches cases where the initial EventChannel event was missed,
    // or where VPN status was detected but connection info wasn't restored.
    Future.delayed(const Duration(seconds: 2), () async {
      if (_disposed) return;
      if (_status == VpnStatus.connected && _currentConnection == null) {
        // VPN detected but connection info missing — restore it
        await _restoreConnectionInfo();
        if (_disposed) return;
        notifyListeners();
      } else if (_status == VpnStatus.disconnected) {
        try {
          final result = await _methodChannel.invokeMethod<String>('getStatus');
          if (_disposed) return;
          // getStatus is read off the main thread, behind other reads, and
          // can answer seconds later. A connect the user started meanwhile
          // owns the status then, and this older reading must not end it.
          if (result == 'connected' && _status == VpnStatus.disconnected) {
            await _restoreConnectionInfo();
            if (_disposed || _status != VpnStatus.disconnected) return;
            _status = VpnStatus.connected;
            notifyListeners();
          }
        } catch (_) {}
      }
    });
  }

  /// Parse status string from native code
  VpnStatus _parseStatus(String status) {
    switch (status) {
      // switch statement starts here
      case 'connected':
        return VpnStatus.connected;
      case 'connecting':
      case 'retrying':
        return VpnStatus.connecting;
      case 'disconnected':
        return VpnStatus.disconnected;
      case 'failed':
        return VpnStatus.error;
      case 'disconnecting':
        return VpnStatus.disconnecting;
      default:
        return VpnStatus.disconnected;
    }
  }

  /// Update status and notify listeners. [native] is what the platform
  /// said about a failed start ([nativeStartFailure]), and [dropReason] why
  /// it said the tunnel went away, for the drop this status may report.
  void _updateStatus(
    VpnStatus newStatus, {
    Map<String, String> native = const {},
    String? dropReason,
  }) {
    // Must come first. The guards below deliberately drop the stale
    // "disconnected" that trails a teardown, and a failed start used to arrive
    // as exactly that — so the attempt died silently and the UI sat on
    // "Connecting" forever, offering nothing to connect, cancel or retry.
    if (newStatus == VpnStatus.error) {
      _failConnect(
        _errorMessage ?? 'The tunnel did not start. Try another location.',
        native: native,
      );
      return;
    }

    // During enableVpn: proxy stops (disconnected) then VPN starts (connected)
    // This MUST be checked first because _status is already "connected" from
    // the proxy phase, so the duplicate check below would silently drop the
    // VPN's "connected" event.
    if (_isEnablingVpn) {
      if (newStatus == VpnStatus.connected) {
        // VPN mode is now active — fully connected!
        _mark('vpn_ms');
        _isEnablingVpn = false;
        _isVerifying = false;
        _status = VpnStatus.connected;
        _saveConnectionInfo();
        notifyListeners();
      }
      // Ignore disconnected/connecting from proxy→VPN switch
      return;
    }

    if (_status == newStatus) {
      // The tunnel's process says "connected" once more after it has kept
      // the run. A record made at an earlier "connected", with no run read
      // ([_runUnknown]), gets it now.
      if (newStatus == VpnStatus.connected && _runUnknown) {
        unawaited(_saveConnectionInfo(onlyIfKept: true));
      }
      // iOS says at launch that a tunnel ended while the app was closed,
      // before it says that another one is up.
      if (_ios && newStatus == VpnStatus.disconnected && dropReason != null) {
        _savedTunnelEnded = true;
      }
      return;
    }

    // Ignore stale "disconnected" events while connecting to a new server.
    if (_status == VpnStatus.connecting &&
        newStatus == VpnStatus.disconnected) {
      return;
    }

    // Ignore stale native events during verification
    if (_isVerifying && newStatus != VpnStatus.connected) {
      return;
    }

    // Don't let native 'disconnected' overwrite our error (from _failVerification)
    if (_status == VpnStatus.error && newStatus == VpnStatus.disconnected) {
      return;
    }

    final oldStatus = _status;
    _status = newStatus;

    // A start this app did not make, as [connect] says "connecting" itself:
    // the last data test was about another tunnel. iOS says "connecting"
    // first when it starts the tunnel again by itself.
    if (oldStatus == VpnStatus.disconnected) _sample = _SessionSample();

    if (newStatus == VpnStatus.connected && oldStatus == VpnStatus.connecting) {
      _mark('tunnel_ms');
      _cancelConnectWatchdog();
      _errorMessage = null;
      // Show "Connected" immediately — don't block the UI
      _status = VpnStatus.connected;
      // Verifying from this same notification. The connect flow reads
      // "connected and not verifying" as a tunnel that carries traffic, and
      // set only inside _verifyTrafficInBackground this came one
      // notification late: a link whose tunnel came up and then carried
      // nothing was called a success, and the flow never tried the next.
      _isVerifying = true;
      _saveConnectionInfo();
      notifyListeners();
      // Verify traffic in the background; disconnect if it fails
      _verifyTrafficInBackground();
      return;
    } else if (newStatus == VpnStatus.connected &&
        oldStatus == VpnStatus.disconnected) {
      // App started with VPN already running — restore connection info
      // Must await before notifying so UI has complete state
      // A tunnel this run did not start is not the one found dead.
      _stall = null;
      _heldMove = null;
      // Nor, on Android, does it belong to this run's last attempt, which
      // ended with the tunnel that went down: the tile, the widget or
      // always-on started it. Its beats carry the attempt saved for it, or
      // none.
      if (_android) _forgetEndedAttempt();
      _restoreConnectionInfo().then((_) {
        if (!_disposed) notifyListeners();
      });
      unawaited(checkPrivateDns());
      return; // Don't call notifyListeners() below — the .then() handles it
    } else if (newStatus == VpnStatus.disconnected) {
      _cancelConnectWatchdog();
      final wasUp =
          oldStatus == VpnStatus.connected ||
          oldStatus == VpnStatus.disconnecting;
      // The deletion of the account stopped this tunnel (on iOS). Its
      // session belongs to the account that is gone: neither an end nor a
      // drop is recorded, and it is no bad day for the rating card.
      if (wasUp && !AccountService.stopsTunnel) {
        // The one transition nobody else reports: a tunnel that was up and
        // is not any more. The user asked for it, or something took it —
        // and which of the four things it was decides what to fix, so the
        // reason travels both as the error string the digest groups on and
        // as a field the rules can read.
        final reason = dropReason ?? dropReasonUnknown;
        final host = _currentServerHost;
        final uri = _currentUri;
        final duration = _currentConnection?.duration;
        // The person stopped it: in the app, or from the notification, the
        // quick settings tile or the widget, which Android says with
        // [stopReasonUser]. Before 2.9.0 those three were filed as drops of
        // no known cause, with the probes of a drop. Or no failure ended it
        // ([endsNotDrops]), as when Windows closed it at a sign-out, which
        // the next launch files as disconnected too.
        if (_userDisconnecting || endsNotDrops.contains(dropReason)) {
          // An attempt the user stopped in the app before it was verified
          // has no connected row to close, like one replaced in [connect].
          // Nor one already reported as dropped because it carried
          // nothing ([_reportStall]).
          final unverified = _userDisconnecting && _stoppedBeforeVerified;
          if (!unverified && _stall == null) {
            unawaited(
              _events.record(
                VpnEventType.disconnected,
                door: _currentDoor,
                attemptId: _currentAttemptId,
                strategy: _currentStrategy,
                serverHost: host,
                duration: duration,
                diag: _sampleFact(),
              ),
            );
          }
        } else {
          // The tunnel is already down here, so the probes run on the real
          // network without waiting for anything. On iOS `drop_reason` is
          // always "unknown", which is why it alone was never enough: the
          // platform has no callback saying what took the tunnel, and the
          // checks are the only thing that can answer it.
          // Not twice for a tunnel already reported as dropped because it
          // carried nothing ([_reportStall]).
          if (_stall == null) {
            unawaited(reportDrop(host, uri, duration, reason));
          }
        }
      }
      _stall = null;
      _heldMove = null;
      _userDisconnecting = false;
      _currentConnection = null;
      _isVerifying = false;
      _isEnablingVpn = false;
      _clearConnectionInfo();
    }

    notifyListeners();
  }

  /// How often a live tunnel reports in.
  ///
  /// Five minutes: a beat is about 300 bytes, so twelve an hour costs the
  /// user nothing, and it is short enough that "connected but nothing flows"
  /// shows up in our monitoring before the user has given up and switched
  /// server. Backed by an ordinary timer, so it fires while the app is
  /// running and never wakes a sleeping phone to send one.
  static const heartbeatInterval = Duration(minutes: 5);

  /// The least time between two of the app's periodic beats: the timer's,
  /// and the one the keeper's job asks for ([beatNow]). Shorter than
  /// [heartbeatInterval], so the timer's own beats always go.
  static const beatGap = Duration(minutes: 4);

  /// When the app's last periodic beat went out, on [_now]. Null before
  /// the first.
  DateTime? _lastBeatAt;

  /// The periodic beat that reads or sends now, if one does: whether it
  /// was recorded.
  Future<bool>? _beatOnItsWay;

  /// How long to wait for the platform's byte counters.
  static const _statsTimeout = Duration(seconds: 5);

  // ── dead tunnel ─────────────────────────────────────────────────────

  /// Watches a live tunnel for one that carries nothing. See [StallWatch].
  late final StallWatch _stallWatch = StallWatch(
    read: _stallCounts,
    probe: _stallProbe,
    onStall: _stalled,
    onThrottle: _throttled,
    onChange: notifyListeners,
    // The beats' clock: a look the keeper's job asks for ([beatNow]) is
    // spaced from the watch's last reading on it.
    now: _now,
    quietWatch: DesktopCore.active ? () => DesktopWindow.instance.hidden : null,
    online: () => Keeper.phoneReach(_diagnostics),
  );

  /// What the watch found, from the moment it called this tunnel dead until
  /// the tunnel goes down or another one replaces it. Null otherwise.
  StallFinding? _stall;

  /// A finding whose move to another door waits for the app to come to the
  /// front ([_holdsMove], [checkStall]). Null otherwise.
  _HeldMove? _heldMove;

  /// The findings being recorded now ([_reportStall], [_reportThrottle]).
  /// [beatNow] waits for them before it sends what the reporter holds.
  final _findingsOnTheirWay = <Future<void>>{};

  /// Whether the tunnel is up and was found carrying nothing.
  bool get stalled => _stall != null && isConnected;

  /// Whether the tunnel is up and being checked, because one check through
  /// it failed already (StallWatch.doubting). The screen says the
  /// connection is being checked then, not that it is connected.
  bool get checkingTunnel =>
      isConnected && _stall == null && _stallWatch.doubting;

  /// One check of the stall watch. With a download check set
  /// (StallWatchSettings.probeBytes), the tunnel must bring that many bytes
  /// in time, because a throttled tunnel still answers a 204 page; when the
  /// download's page itself refuses, the older check decides. Wherever the
  /// watch runs: on iOS the download is the app's own request, which the
  /// tunnel carries (ios/Runner/NetworkFacts.swift, ThroughputSample), and
  /// on the desktop too (DesktopTunnel, throughputSample).
  ///
  /// The download's time starts once the page's headers have arrived
  /// (MainActivity.throughputSample): the connection to the page and its
  /// answer have their own limits, each [StallWatchSettings.probeTimeout],
  /// and the bytes get that long after them. Until 2.2.0 the setup counted
  /// against the bytes' time, so a tunnel with a slow first round trip
  /// failed checks it would have passed. Hence three limits here, and two
  /// seconds for the platform.
  ///
  /// What the check brings back is the app's own ([_ownTraffic]).
  Future<bool> _stallProbe() => _ownTraffic(() async {
    final settings = StallWatchSettings.current;
    if (StallWatch.supported && settings.probeBytes > 0) {
      Map<Object?, Object?>? sample;
      try {
        sample = await _methodChannel
            .invokeMethod<Map<Object?, Object?>>('throughputSample', {
              'bytes': settings.probeBytes,
              'capMs': settings.probeTimeout.inMilliseconds,
            })
            .timeout(settings.probeTimeout * 3 + const Duration(seconds: 2));
      } catch (e) {
        debugPrint('VpnService: download check failed to run ($e)');
      }
      final passed = StallWatch.downloadPassed(sample, settings.probeBytes);
      if (passed != null) return passed;
    }
    return _trafficFlows();
  });

  // ── the app's own traffic through the tunnel ────────────────────────

  /// The app's own requests through the tunnel that run now
  /// ([_ownTraffic]).
  int _ownRunning = 0;

  /// How many of them have started, ever.
  int _ownStarted = 0;

  /// How many of them a read of the counters has taken all the bytes of
  /// ([_countersRead]).
  int _ownCounted = 0;

  /// Runs [traffic], a request of the app's own through the tunnel: a
  /// check of the stall watch ([_stallProbe]), the throughput sample, or a
  /// send of the keeper's job, which goes through the tunnel when the
  /// phone's own network refuses it (ApiClient.tunnelSocks). The counters
  /// count it with the user's traffic, so the next read that ends after it
  /// knows it may hold its bytes ([_countersRead]).
  ///
  /// A tunnel found dead while the app was away is taken as live again
  /// when the counters show data came back ([_carries]), at a keeper job
  /// only once a check passes too ([_askWhileStalled]). A download check
  /// that fails still brings back its handshake and the first few KB, so
  /// until 2026-12-23 the checks of one job made the next job take the
  /// tunnel as live, clear the notice, and find it dead again a job later,
  /// with a second drop and a second notice. The app's other calls through
  /// the tunnel are not marked ([_carries]).
  Future<T> _ownTraffic<T>(Future<T> Function() traffic) async {
    _ownRunning++;
    _ownStarted++;
    try {
      return await traffic();
    } finally {
      _ownRunning--;
    }
  }

  /// Whether the app's own traffic went through the tunnel since the
  /// counters were last read, or goes now.
  bool get _ownBytesUnread => _ownRunning > 0 || _ownStarted != _ownCounted;

  /// Told once when a tunnel is found dead, after the drop is filed. Set by
  /// the app once, for StallRecovery, which looks for another door.
  void Function()? onStall;

  /// Told when the stall watch found the tunnel throttled
  /// (StallWatch.triggerThrottle), or every check after a failed
  /// throughput sample failed (StallWatch.triggerSample) on a tunnel the
  /// reading taken then did not show dead, after the finding is reported. The tunnel stays up. Set by the app once, for
  /// StallRecovery, which checks the doors and leaves this one
  /// ([leaveThrottled]) only for a faster door, or, for the throttle
  /// trigger, when its door is not shown open.
  void Function(StallFinding finding)? onThrottle;

  /// Runs the watch exactly while a verified tunnel is up and has not been
  /// found dead, the same way as [_syncHeartbeat].
  void _syncStallWatch() {
    if (StallWatch.enabled &&
        StallWatch.supported &&
        isConnected &&
        !_isVerifying &&
        _stall == null) {
      _stallWatch.start();
      unawaited(_checkKeeperFinding());
    } else {
      _stallWatch.stop();
    }
  }

  /// Stands in for the platform in tests: whether the app asks the native
  /// side if its door checks go around the tunnel ([_syncChecksAround]).
  @visibleForTesting
  static bool? checksAroundOverride;

  bool get _asksChecksAround =>
      checksAroundOverride ?? (Platform.isIOS || DesktopCore.active);

  /// The tunnel [_syncChecksAround] last asked about: its attempt, or ''
  /// for one with no attempt known. Null while no tunnel is verified.
  String? _checksAroundFor;

  /// Once per verified tunnel on iOS and the desktop, asks whether the
  /// app's door checks go around it (DoorSweep.checksAroundTunnel). On iOS
  /// the native side binds them to the phone's own interface and looks
  /// where a bound socket leaves; on the desktop the tunnel service says
  /// it in its hello (DesktopTunnel). While no tunnel is verified the
  /// answer is cleared, because a check then reads the device's network
  /// anyway.
  void _syncChecksAround() {
    if (!_asksChecksAround) return;
    if (!isConnected || _isVerifying) {
      _checksAroundFor = null;
      DoorSweep.checksAroundTunnel = false;
      return;
    }
    final tunnel = _currentAttemptId ?? '';
    if (tunnel == _checksAroundFor) return;
    _checksAroundFor = tunnel;
    unawaited(_askChecksAround(tunnel));
  }

  Future<void> _askChecksAround(String tunnel) async {
    var around = false;
    try {
      around =
          await _methodChannel
              .invokeMethod<bool>('checksAroundTunnel')
              .timeout(const Duration(seconds: 5)) ==
          true;
    } catch (e) {
      debugPrint('VpnService: could not ask where door checks go ($e)');
    }
    if (_checksAroundFor != tunnel) return;
    DoorSweep.checksAroundTunnel = around;
    // For the device test of design PR 13 (ios/README.md): whether this
    // tunnel's door checks read the phone's network.
    debugPrint('VpnService: door checks go around the tunnel: $around');
    // On the desktop the stall watch waits for this answer
    // (StallWatch.supported).
    if (!_disposed) _syncStallWatch();
  }

  /// The attempt [_checkKeeperFinding] last looked at.
  String? _keeperFindingSeen;

  /// A tunnel the keeper found dead while the app was away (Keeper, which
  /// told the user in a notification) is checked again as soon as the app
  /// watches it, rather than at the watch's first minute: a user who opens
  /// the app from that notification is moved to another path at once.
  /// Looked at once per attempt, and only once the attempt is known: an
  /// app reopened over its tunnel puts the attempt back a moment after the
  /// watch can start.
  ///
  /// True when it found this attempt and looked at once.
  Future<bool> _checkKeeperFinding() async {
    final attempt = _currentAttemptId;
    if (attempt == null || attempt == _keeperFindingSeen) return false;
    _keeperFindingSeen = attempt;
    try {
      final prefs = await SharedPreferences.getInstance();
      // The keeper writes it from its own engine (StoredFromBackground).
      final found = await StoredFromBackground.current(
        prefs,
        Keeper.stalledKey,
      );
      if (found == null) return false;
      await prefs.remove(Keeper.stalledKey);
      if (found != attempt) return false;
      await _stallWatch.resumed();
      return true;
    } catch (e) {
      debugPrint('VpnService: could not read the keeper\'s finding ($e)');
      return false;
    }
  }

  /// Look now, for an app that came to the front with the tunnel up.
  ///
  /// The app's engine outlives the activity (AppEngine on Android), so the
  /// keeper may have found this attempt dead while no activity showed it.
  /// Its mark is read again here and removed, as a new engine used to do,
  /// or later keeper runs would take the attempt as reported and stay
  /// silent.
  ///
  /// A move a finding called for while the app was away during a keeper
  /// job ([_holdsMove]) is handed on first. A dead tunnel is looked at
  /// once more ([_carriesAgain]), as the watch looks at a live one when the
  /// app comes to the front ([StallWatch.resumed]): one that carries again
  /// is a session again ([_revive]), and otherwise [onStall] runs the
  /// search. Nothing more is looked at then, because the watch stopped for
  /// it.
  Future<void> checkStall() async {
    if (await _handOnHeldMove()) return;
    _keeperFindingSeen = null;
    if (await _checkKeeperFinding()) return;
    await _stallWatch.resumed();
  }

  /// The counters since the last read, for the watch. Carried into the next
  /// heartbeat, the way the throughput sample keeps them, so no byte goes
  /// unreported.
  Future<TunnelCounts?> _stallCounts() async => (await _readStalled())?.counts;

  /// The last reading the watch took, for the carrier it names.
  Map<String, dynamic>? _stallStats;

  void _stalled(StallFinding finding) {
    if (!isConnected || _isVerifying || _stall != null) return;
    _stall = finding;
    _doorForgotten = null;
    _tellOutcome(VpnEventType.dropped);
    _recordFinding(_reportStall(finding));
    // The session ended on the backend's books, and the app sends no more
    // beats for it ([_syncHeartbeat]): nor does the desktop service, should
    // the window close before the tunnel is replaced or taken down.
    if (_reportsToService) unawaited(_tellService(null));
    notifyListeners();
    if (_holdsMove) {
      final held = _HeldMove(finding, dead: true, attempt: _currentAttemptId);
      _heldMove = held;
      _recordFinding(_judgeDoor(finding));
      _recordFinding(
        _tellHeld(
          held,
          since: _askedAt ?? DateTime.now(),
          // The reading that started the checks.
          network: _stallStats?['network']?.toString(),
        ),
      );
      return;
    }
    _callOnStall();
  }

  /// Told when a tunnel is found dead while its move waits for the app
  /// ([_holdsMove]), to judge the dead door at the moment of the finding,
  /// on the network the phone is on then. The search [onStall] starts
  /// judges it first when it runs at once. Answers the network it forgot
  /// the door on, or null when it kept the door. Set by the app once, for
  /// StallRecovery (StallRecovery.judgeDoor).
  Future<String?> Function()? judgeStalledDoor;

  /// The finding whose door [judgeStalledDoor] forgot, and the network it
  /// forgot it on.
  ({StallFinding finding, String network})? _doorForgotten;

  /// The network the door of the tunnel found dead was forgotten on at the
  /// moment of the finding ([judgeStalledDoor]), or null. The search that
  /// runs once the app is in front (StallRecovery.recover) judges the door
  /// again on the network the phone is on then, because the check at open
  /// failed there ([checkStall]), and counts no second failure on this
  /// one.
  String? get stalledDoorForgottenOn {
    final forgotten = _doorForgotten;
    if (forgotten == null || !identical(forgotten.finding, _stall)) {
      return null;
    }
    return stalled ? forgotten.network : null;
  }

  Future<void> _judgeDoor(StallFinding finding) async {
    final judge = judgeStalledDoor;
    if (judge == null) return;
    try {
      final network = await judge();
      if (network != null && identical(_stall, finding)) {
        _doorForgotten = (finding: finding, network: network);
      }
    } catch (e) {
      debugPrint('VpnService: the dead door was not judged ($e)');
    }
  }

  /// When the keeper's job that runs now asked for its beat ([beatNow]),
  /// on the phone's clock, as our API's answers are kept
  /// (ApiClient.answeredSince).
  DateTime? _askedAt;

  /// Tell the user of a tunnel found dead while its move waits for the app
  /// ([_holdsMove]), in the keeper's notification ([_tellStalled]), as the
  /// keeper's own engine tells them (Keeper). The tunnel stays up, and a
  /// tap on the notification opens the app, which looks at the tunnel once
  /// more and moves when it still carries nothing ([checkStall]).
  ///
  /// As the keeper judges it, at the moment it asks: only once the phone
  /// shows it is online, because a tunnel also carries nothing while the
  /// phone's own network is down, and then it is not at fault. With no
  /// network at all ([network] `none`, from the counters), nothing is
  /// asked, posted or counted, and the next job looks again, as the keeper
  /// checks nothing then (Keeper.run). Otherwise the phone shows it is
  /// online when our API answered it on its own network since [since], for
  /// example to what the job sends meanwhile ([_askWhileStalled]), or a
  /// site outside the tunnel answers (Keeper.phoneReach). When neither
  /// does, nothing is posted, and the next keeper job asks again
  /// ([beatNow]), up to StallWatchSettings.keeperOfflineSkips jobs in a
  /// row. The job after them posts anyway, because some phones fail those
  /// checks while they are online. Before it posts, one more check through
  /// the tunnel must fail, because the line can come back meanwhile. It is
  /// the watch's own check ([_checkHeld]), the one that found the tunnel
  /// dead, because a throttled tunnel still answers a small page. A tunnel
  /// that passes it carries again by the watch's own rule, and is a
  /// session again ([_revive]). So a finding gets this check once, when
  /// the phone shows it is online or the offline skips run out, and again
  /// at each job while the notification could not be posted. A job whose
  /// first read shows data back runs the same check before this one
  /// ([_askWhileStalled]), so such a job can run it twice.
  ///
  /// Posted once. It runs as part of the finding's record, so it does not
  /// depend on the job that found the tunnel dead: a job that ran out of
  /// time before it was posted leaves it to run when Android next thaws
  /// the app, and the next job waits for it ([beatNow]). One that could
  /// not be posted is tried again at the next job. Nothing once the app is
  /// in front, which moves at once ([checkStall]), or once the tunnel went
  /// down or was replaced.
  Future<void> _tellHeld(
    _HeldMove held, {
    required DateTime since,
    String? network,
  }) async {
    if (!_stillHeld(held) || network == _noNetwork) return;
    final reached = ApiClient.answeredSince(since)
        ? 'api'
        : await _reach() ?? (ApiClient.answeredSince(since) ? 'api' : null);
    if (!_stillHeld(held)) return;
    final skipLimit = StallWatchSettings.current.keeperOfflineSkips;
    if (reached == null && held.offlineSkips < skipLimit) {
      held.offlineSkips++;
      return;
    }
    if (await _checkHeld()) {
      if (_stillHeld(held)) _revive(held);
      return;
    }
    if (!_stillHeld(held)) return;
    held.told = true;
    var posted = false;
    try {
      posted = await _tellStalled();
    } catch (e) {
      debugPrint('VpnService: the dead tunnel notification failed ($e)');
    }
    if (!posted) {
      held.told = false;
      return;
    }
    await _markForKeeper(held);
  }

  /// The writes of the keeper's mark ([_markForKeeper], [_unmarkForKeeper]),
  /// one after the other, so a removal never comes before the write it
  /// undoes.
  Future<void> _keeperMarks = Future<void>.value();

  /// Writes the keeper's mark (Keeper.markStalled) for [held], a tunnel
  /// found dead while the app was away, once the user was told of it
  /// ([_tellHeld]). The keeper's own engine runs instead of the app's when
  /// Android ends the app's process, or the activity goes, before the user
  /// opens the app (KeeperJobService.way). Until 2026-12-23 nothing told it
  /// of the finding: it sent a beat for an attempt whose drop was on
  /// record, checked the tunnel again, filed a second drop and posted the
  /// notice again. With the mark it does none of these until the tunnel
  /// carries again, as for a tunnel it found dead itself. The mark names
  /// the tunnel, as the keeper's own does, so one started again from the
  /// quick settings tile is checked on its own. Not written before the
  /// user is told, so the keeper still tells a user the app did not.
  Future<void> _markForKeeper(_HeldMove held) => _keepMark(() async {
    if (!_heldAway(held) || !held.told) return;
    final prefs = await SharedPreferences.getInstance();
    await Keeper.markStalled(
      prefs,
      held.attempt,
      _stallStats?['tunnel']?.toString(),
    );
  });

  /// Removes the keeper's mark of a tunnel the app told of
  /// ([_markForKeeper]), once it is a session again ([_revive]) or the app
  /// is in front and takes it from there ([_handOnHeldMove]).
  Future<void> _unmarkForKeeper() => _keepMark(() async {
    final prefs = await SharedPreferences.getInstance();
    await Keeper.unmarkStalled(prefs);
  });

  Future<void> _keepMark(Future<void> Function() write) {
    final next = _keeperMarks.then((_) => write()).catchError((Object e) {
      debugPrint('VpnService: the keeper\'s mark was not written ($e)');
    });
    _keeperMarks = next;
    return next;
  }

  /// The counters' `network` when the phone has no network at all.
  static const _noNetwork = 'none';

  /// [_phoneReach]'s answer. One that throws counts as not known, which
  /// the keeper reports as online ('error').
  Future<String?> _reach() async {
    try {
      return await _phoneReach();
    } catch (e) {
      debugPrint('VpnService: could not tell whether the phone is online ($e)');
      return 'error';
    }
  }

  /// Whether [held] is the dead tunnel's move that still waits for the app,
  /// and the user has not been told of it.
  bool _stillHeld(_HeldMove held) => _heldAway(held) && !held.told;

  /// Whether [held] is the dead tunnel's move that still waits for the app,
  /// told of or not.
  bool _heldAway(_HeldMove held) =>
      identical(_heldMove, held) && _stillDead(held) && !_appInFront();

  /// Whether the tunnel [held] found dead is up and still taken as dead.
  bool _stillDead(_HeldMove held) =>
      held.dead &&
      identical(_stall, held.finding) &&
      held.attempt == _currentAttemptId &&
      stalled;

  void _callOnStall() {
    try {
      onStall?.call();
    } catch (e) {
      debugPrint('VpnService: stall listener failed: $e');
    }
  }

  void _callOnThrottle(StallFinding finding) {
    try {
      onThrottle?.call(finding);
    } catch (e) {
      debugPrint('VpnService: throttle listener failed: $e');
    }
  }

  void _recordFinding(Future<void> report) {
    _findingsOnTheirWay.add(report);
    unawaited(report.whenComplete(() => _findingsOnTheirWay.remove(report)));
  }

  /// Whether the move to another door that a finding calls for waits for
  /// the app to come to the front ([_heldMove], [checkStall]): while a
  /// keeper job waits on [beatNow] and the app is away.
  ///
  /// The job ends when [beatNow] answers, and Android freezes the app's
  /// process again, so a search started now would stop halfway. A redial
  /// frozen in its check could call a tunnel that works failed once the
  /// process thaws, and the dead tunnel could be taken down while the
  /// search's retries are frozen, which leaves the phone with no tunnel and
  /// no one trying. The keeper's own engine never moves either: it leaves
  /// the tunnel up and tells the user in a notification (Keeper), and so
  /// does the app's ([_tellHeld]). The finding is recorded and sent before
  /// the job is answered.
  bool get _holdsMove => _keeperJobs > 0 && !_appInFront();

  /// Whether the app is in front, as Flutter last heard from the platform.
  static bool _resumed() =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  /// Hand the move a finding called for while the app was away
  /// ([_holdsMove]) to StallRecovery, now that the app is in front. True
  /// when it was a dead tunnel's. Nothing for a tunnel that went down or
  /// was replaced since.
  ///
  /// A dead tunnel's search runs only when the tunnel still carries
  /// nothing ([_carriesAgain]). Until 2026-12-23 it ran at once: a tunnel
  /// that carried again by the time the user opened the app was dialled
  /// again, and taken down when the search's first try opened nothing.
  /// The keeper found 96 of 170 dead tunnels carrying again on the same
  /// connection, a median of 14 minutes later (Keeper).
  Future<bool> _handOnHeldMove() async {
    final held = _heldMove;
    _heldMove = null;
    if (held == null || held.attempt != _currentAttemptId) return false;
    if (held.dead) {
      if (!stalled) return false;
      // The app takes it from here, whatever the look finds.
      if (held.told) await _unmarkForKeeper();
      final carries = await _carriesAgain();
      if (!_stillDead(held)) return true;
      if (carries) {
        // As checkStall reads the keeper's mark for a live tunnel.
        _keeperFindingSeen = null;
        _revive(held);
      } else {
        _callOnStall();
      }
      return true;
    }
    if (isConnected && !_isVerifying && _stall == null) {
      _callOnThrottle(held.finding);
    }
    return false;
  }

  /// The stall watch found the tunnel carrying far less than its own normal,
  /// and every download check failed (StallWatch.triggerThrottle). Until
  /// 2.2.0 that ended the session like a dead tunnel: on 2026-10-23 it made
  /// 106 drops on 72 phones, and the next session carried about half as
  /// much whether it moved to another door or not. The heartbeats before
  /// those drops were mostly as large as the session's own normal.
  ///
  /// Now the finding is reported on a heartbeat of its own, with the bytes
  /// owed to the next one and the finding's facts (StallFinding.facts,
  /// stall_trigger "throttle"), and [onThrottle] is told. No drop is filed
  /// here: the tunnel is left alone unless [onThrottle] leaves it
  /// ([leaveThrottled]).
  ///
  /// The checks that follow a failed throughput sample end here the same
  /// way when they all fail, with stall_trigger "sample"
  /// ([sampleThroughput], StallWatch.sampleFailed), unless the reading
  /// taken then sent something and got almost nothing back. That tunnel
  /// is dead, and the watch calls it dead ([_stalled]).
  ///
  /// On iOS [onThrottle] is told only once the app's door checks go around
  /// the tunnel (DoorSweep.checksAroundTunnel). Before that,
  /// ConnectFlow.checkThrottled would leave every throttled tunnel, which
  /// iOS builds before the stall watch never did.
  void _throttled(StallFinding finding) {
    if (!isConnected || _isVerifying || _stall != null) return;
    _recordFinding(_reportThrottle(finding));
    if (_asksChecksAround && !DoorSweep.checksAroundTunnel) return;
    if (_holdsMove) {
      _heldMove = _HeldMove(finding, dead: false, attempt: _currentAttemptId);
      return;
    }
    _callOnThrottle(finding);
  }

  Future<void> _reportThrottle(StallFinding finding) async {
    final stats = _stallStats;
    final (up, down) = _takeCarried();
    await _events.record(
      VpnEventType.heartbeat,
      door: _currentDoor,
      attemptId: _currentAttemptId,
      strategy: _currentStrategy,
      serverHost: _currentServerHost,
      duration: _currentConnection?.duration,
      bytesUp: up,
      bytesDown: down,
      diag: {if (stats != null) ..._networkOf(stats), ...finding.facts},
    );
  }

  /// Leave a tunnel the stall watch found throttled ([onThrottle]), because
  /// a door check found a faster door, or did not find its door open
  /// (ConnectFlow.checkThrottled). It ends as a dead tunnel does: the drop
  /// is filed with [finding], and [onStall] runs the search. Nothing when
  /// the tunnel is down, being checked, or already found dead.
  void leaveThrottled(StallFinding finding) => _stalled(finding);

  /// File the dead tunnel as a drop now, while the app runs, rather than
  /// when the session ends: that may be after Android has stopped the app,
  /// or never. Nothing else is filed for the session afterwards, however it
  /// ends. The checks run on the phone's own network, around the tunnel on
  /// Android, so they say whether the server is reachable at all.
  Future<void> _reportStall(StallFinding finding) async {
    // Before the first await, for the reason given in reportVerifyFailure.
    final door = _currentDoor;
    final attemptId = _currentAttemptId;
    final strategy = _currentStrategy;
    final host = _currentServerHost;
    final uri = _currentUri;
    final duration = _currentConnection?.duration;
    final stats = _stallStats;
    final sample = _sampleFact();
    final diag = await diagnose(host, uri) ?? <String, dynamic>{};
    await _events.record(
      VpnEventType.dropped,
      door: door,
      attemptId: attemptId,
      strategy: strategy,
      serverHost: host,
      duration: duration,
      error: dropReasonStalled,
      diag: {
        ...diag,
        if (stats != null) ..._networkOf(stats),
        ...finding.facts,
        ...sample,
        'drop_reason': dropReasonStalled,
      },
    );
  }

  /// Take down a tunnel found dead, when no other door could replace it.
  /// The drop is on record already, so this files nothing more.
  Future<void> dropStalled() async {
    if (!stalled) return;
    await stopFor(TunnelStop.stalled);
  }

  @visibleForTesting
  StallWatch get stallWatch => _stallWatch;

  /// What the watch does once its checks fail, for tests, which have no
  /// core to read counters from.
  @visibleForTesting
  void debugStall(StallFinding finding) => _stalled(finding);

  /// What the watch does once the throttle trigger's checks fail, for
  /// tests.
  @visibleForTesting
  void debugThrottle(StallFinding finding) => _throttled(finding);

  // ── throughput sample ───────────────────────────────────────────────

  /// How long after a verified connect to measure the tunnel's speed.
  ///
  /// A shaped tunnel looks connected and passes a trickle, so "connected"
  /// on its own says nothing on day one of a shaping campaign. Thirty
  /// seconds is late enough that the connect itself is over and early
  /// enough to be in the session the user is actually having.
  static const throughputDelay = Duration(seconds: 30);

  /// How much to download for the reading, and the most it may take.
  static const throughputBytes = 1000000;

  /// A quarter of that where the user pays by the megabyte. A tenth of a
  /// percent of the daily allowance is worth a reading; a full percent is
  /// not, and the number is a ratio, so a smaller object measures the
  /// same thing.
  static const throughputBytesMetered = 256000;
  static const throughputCap = Duration(seconds: 10);

  Timer? _throughputTimer;

  /// Once per session: this is a reading about the network, and taking it
  /// repeatedly would spend the user's data to learn the same thing.
  bool _throughputTaken = false;

  /// Whether the user is running a speed test of their own right now.
  ///
  /// Set by the app once, because two downloads at once measure each
  /// other rather than the tunnel, and theirs is the one they are
  /// watching. Left null in tests and anywhere the wiring is absent,
  /// which reads as "no test running".
  bool Function()? speedTestRunning;

  /// Told of each connect, failure and drop as it is reported, whether or
  /// not diagnostics sharing is on. Set by the app once, for ReviewPrompt,
  /// which asks for a rating only after good days with no recent failure.
  void Function(VpnEventType type)? onOutcome;

  void _tellOutcome(VpnEventType type) {
    try {
      onOutcome?.call(type);
    } catch (e) {
      debugPrint('VpnService: outcome listener failed: $e');
    }
  }

  /// Keeps the heartbeat running exactly while the tunnel is up. Called on
  /// every notification, so no state change can leave it running after a
  /// disconnect or stopped through one.
  void _syncHeartbeat() {
    // A tunnel found dead is a session that ended on the backend's books
    // ([_reportStall]). Beats after that would show it as still up.
    if (isConnected && _stall == null) {
      _heartbeat ??= Timer.periodic(
        heartbeatInterval,
        (_) => unawaited(_periodicBeat()),
      );
    } else {
      _heartbeat?.cancel();
      _heartbeat = null;
    }
  }

  /// Arms the one throughput reading of this session, and disarms it the
  /// moment the tunnel is not up. Same shape as [_syncHeartbeat], so no
  /// state change can leave a measurement pending over a dead tunnel.
  void _syncThroughput() {
    if (isConnected && !isVerifying) {
      if (_throughputTaken) return;
      _throughputTimer ??= Timer(
        throughputDelay,
        () => unawaited(_sampleThroughput()),
      );
    } else {
      _throughputTimer?.cancel();
      _throughputTimer = null;
    }
  }

  /// Measure what the tunnel is actually carrying, and send it.
  ///
  /// Reported on a heartbeat rather than an event of its own, because the
  /// backend's event type is a fixed set and a beat already means "still
  /// connected, and this is what it carried".
  ///
  /// A sample that brought nothing back, or whose page refused, is sent the
  /// same way with `sample` in its diag ([_reportSample]), once per session
  /// this app started ([_keepSample]). A tunnel that went down, was found
  /// dead or changed doors during the sample sends no such row. The row that
  /// ends the session says what the sample found ([_sampleFact]).
  ///
  /// A sample through one of this device's own doors that got no rate
  /// starts the stall watch's checks at once (StallWatch.sampleFailed).
  /// Not through a shared or community link or the backup network, not
  /// when the page answered with another status than 200, which says
  /// nothing about the tunnel, and not where the platform has no sampler.
  @visibleForTesting
  Future<void> sampleThroughput() => _sampleThroughput();

  Future<void> _sampleThroughput() async {
    _throughputTimer = null;
    if (_throughputTaken) return;
    // Their download and ours would measure each other rather than the
    // tunnel, and theirs is the one they are watching.
    if (speedTestRunning?.call() ?? false) return;

    _throughputTaken = true;
    final session = _sample;
    // The platform answers with nothing at all when the tunnel is not up,
    // so this is the liveness check as well as the counters the beat
    // needs. Read before the download, because it is what says how much
    // of the user's data the reading may cost.
    final facts = await _tunnelStats();
    if (facts == null) return;
    _carry(facts);
    _followDoor(facts);
    // The download's one connection goes through the door the core is on
    // now, and stays on it when the core moves.
    final onDoor = activeDoor;
    final door = onDoor?.pathKey;
    final place = (_doorIndex, _moves);

    final metered = facts['metered'] == true;
    final (:kbps, :result, :received) = await _measureThroughput(
      metered ? throughputBytesMetered : throughputBytes,
    );
    final nothing =
        result == _SampleResult.failed || result == _SampleResult.refused;
    if (nothing && isConnected && !await _platformUp()) return;
    // The download can take ten seconds, and a tunnel that went down in
    // the middle of it must not send a beat saying it is still up, nor one
    // that was replaced. The bytes read above stay carried for the next
    // beat.
    if (!isConnected || !identical(session, _sample)) return;
    // Nothing back through a door the core has left says nothing about the
    // door the tunnel is on now.
    final moved = place != (_doorIndex, _moves);
    final first = !(nothing && moved) && _keepSample(result);
    // Queued before the checks below can queue what they find. A tunnel
    // found dead meanwhile has ended on the backend's books.
    final row = nothing && first && _stall == null
        ? _reportSample(result, facts, received)
        : null;
    if (onDoor != null &&
        (kbps != null || result == _SampleResult.failed) &&
        !onPsiphon) {
      _tellSampled(onDoor, carried: kbps != null);
      // No rate through one of this device's own doors: the stall watch
      // checks the tunnel now rather than a minute or more from now, and
      // its checks decide (StallWatch.sampleFailed).
      if (kbps == null && onDoor.isDedicated && onDoor.door != null) {
        unawaited(_stallWatch.sampleFailed());
      }
    }
    if (kbps == null) return row;
    // Not when a read meanwhile found the core on another door: what that
    // door carried is counted from then on.
    if (activeDoor?.pathKey == door) _countDoor(sampled: true);

    // Everything carried, the read above included, goes on this beat and
    // is no longer owed to the next. Sending the read here while also
    // carrying it counted those bytes twice.
    final (up, down) = _takeCarried();
    await _events.record(
      VpnEventType.heartbeat,
      door: _currentDoor,
      attemptId: _currentAttemptId,
      strategy: _currentStrategy,
      serverHost: _currentServerHost,
      duration: _currentConnection?.duration,
      bytesUp: up,
      bytesDown: down,
      diag: {'throughput_kbps': kbps, ..._beatFacts(facts)},
    );
  }

  // ── what the sample said ────────────────────────────────────────────

  /// Whether this platform can take the sample. Without it no row says
  /// anything about one.
  bool _hasSampler;

  /// What the sample of the session up now said. Replaced when another
  /// session begins, so a sample still on its way then can tell that its
  /// tunnel is gone.
  _SessionSample _sample = _SessionSample();

  /// `sample` for the row that ends the session, and for the saved attempt:
  /// `passed`, `failed`, `refused` or `not_run`. Empty where the platform
  /// has no sampler, and, until this run has sampled it, for a tunnel this
  /// app did not start or whose start it does not know.
  Map<String, dynamic> _sampleFact() => {
    if (_hasSampler) 'sample': ?_sample.word,
  };

  /// Whether the tunnel the saved attempt is about ended while the app was
  /// closed, as iOS says. The tunnel up since still gets the rest of that
  /// attempt ([_restoreAttempt]), but not its sample. On Android the run id
  /// tells the two apart ([SavedTunnel.isFor]).
  bool _savedTunnelEnded = false;

  /// Keeps [result] as the session's, when it has none yet. True when it
  /// did. An app reopened over the tunnel samples it again, and the first
  /// result stands, so a session sends at most one row of [_reportSample].
  /// Nothing is saved for a tunnel started outside the app, so there each
  /// run of the app can send one.
  bool _keepSample(_SampleResult result) {
    if (!_hasSampler || result == _SampleResult.notRun || _sample.taken) {
      return false;
    }
    _sample.word = result.wire;
    unawaited(_saveConnectionInfo(onlyIfKept: true));
    return true;
  }

  /// The heartbeat that says the sample brought nothing back (`sample`:
  /// `failed`), or that its page answered with another status than 200
  /// (`refused`). Called only while the tunnel is on the door the sample
  /// ran on, so the row names that door, with the bytes owed to the next
  /// beat as every beat. A keeper job waits for it, as for a finding.
  ///
  /// While the backend's `failed_bytes` switch is on, a failed sample also
  /// says how many bytes it had [received] when it gave up
  /// (`sample_bytes`), left out when the platform could not say.
  Future<void> _reportSample(
    _SampleResult result,
    Map<String, dynamic> facts,
    int? received,
  ) {
    final says =
        result == _SampleResult.failed && ConnectionData.current.failedBytes;
    final (up, down) = _takeCarried();
    final row = _events.record(
      VpnEventType.heartbeat,
      door: _currentDoor,
      attemptId: _currentAttemptId,
      strategy: _currentStrategy,
      serverHost: _currentServerHost,
      duration: _currentConnection?.duration,
      bytesUp: up,
      bytesDown: down,
      diag: {
        'sample': result.wire,
        if (says) 'sample_bytes': ?received,
        ..._beatFacts(facts),
      },
    );
    _recordFinding(row);
    return row;
  }

  /// Whether the platform still says the tunnel is up. Asked when a sample
  /// brought nothing back: a tunnel stopped outside the app, or by the
  /// system, cuts the sample's connection, and its "disconnected" can reach
  /// the app after the sample's answer. No answer counts as up.
  Future<bool> _platformUp() async {
    try {
      final status = await _methodChannel
          .invokeMethod<String>('getStatus')
          .timeout(const Duration(seconds: 2));
      return status == null || status == 'connected';
    } catch (_) {
      return true;
    }
  }

  /// Told when the throughput sample ran through one of this device's own
  /// doors, with the door and whether the sample got a rate through it.
  /// Not when the sample page itself refused, or on a platform with no
  /// sampler: neither says anything about the door. Set by ConnectFlow,
  /// which keeps per network whether a Cloudflare door carried nothing
  /// (PathMemory.markCdnWeak).
  void Function(Server door, {required bool carried})? onDoorSampled;

  void _tellSampled(Server door, {required bool carried}) {
    // Never a shared or community link, nor the backup network.
    if (!door.isDedicated || door.door == null) return;
    try {
      onDoorSampled?.call(door, carried: carried);
    } catch (e) {
      debugPrint('VpnService: sample listener failed: $e');
    }
  }

  /// The longest a sample may take, all its waits together. The connection
  /// and the answer before the bytes have their own limits
  /// (MainActivity.throughputSample).
  static const _sampleTimeout = Duration(seconds: 25);

  /// A sample with no answer after this long was not only slow: the phone
  /// held the app meanwhile, as iOS does in the background, and that ends a
  /// download through any tunnel.
  static const _sampleHeld = Duration(seconds: 35);

  /// Kilobits per second through the tunnel, or null when no rate came,
  /// what the sample said ([_SampleResult]), and the bytes a sample that
  /// failed had received, null when the platform did not say
  /// ([_receivedOf]).
  ///
  /// The platform does the download, because on Android this app is
  /// excluded from its own tunnel and a request from here would time the
  /// bare carrier and call it the tunnel's speed.
  Future<({int? kbps, _SampleResult result, int? received})> _measureThroughput(
    int bytes,
  ) async {
    final asked = _now();
    ({int? kbps, _SampleResult result, int? received}) nothing([
      int? received,
    ]) => (
      kbps: null,
      result: _now().difference(asked) > _sampleHeld
          ? _SampleResult.notRun
          : _SampleResult.failed,
      received: received,
    );
    try {
      // The app's own download through the tunnel ([_ownTraffic]).
      final raw = await _ownTraffic(
        () => _methodChannel
            .invokeMethod<Map<Object?, Object?>>('throughputSample', {
              'bytes': bytes,
              'capMs': throughputCap.inMilliseconds,
            })
            .timeout(_sampleTimeout),
      );
      if (raw == null) return nothing();
      // Before the bytes: iOS also counts those of a page that refused
      // (StallWatch.downloadPassed reads it the same way).
      final status = (raw['status'] as num?)?.toInt();
      if (status != null && status != 200) {
        return (kbps: null, result: _SampleResult.refused, received: null);
      }
      // Since the headers arrived, so the rate is the tunnel's, without the
      // connection's setup (MainActivity.throughputSample).
      final read = (raw['bytes'] as num?)?.toInt() ?? 0;
      final ms = (raw['ms'] as num?)?.toInt() ?? 0;
      if (read <= 0 || ms <= 0) return nothing(_receivedOf(raw));
      return (
        kbps: (read * 8) ~/ ms,
        result: _SampleResult.passed,
        received: null,
      );
    } on MissingPluginException {
      _hasSampler = false;
      return (kbps: null, result: _SampleResult.notRun, received: null);
    } on TimeoutException {
      return nothing();
    } catch (_) {
      return (kbps: null, result: _SampleResult.notRun, received: null);
    }
  }

  /// The bytes of the page a sample that got no rate had received, from the
  /// platform's answer: `failed_bytes` when the download gave up, or
  /// `bytes` for a page that ended with nothing in it. Null when the
  /// platform gave neither, which is not 0.
  static int? _receivedOf(Map<Object?, Object?> raw) {
    final received = raw['failed_bytes'] ?? raw['bytes'];
    return received is int && received >= 0 ? received : null;
  }

  /// The tunnel process's memory, which the iOS extension sends in
  /// tunnelStats (design PR 14): its footprint, the part iOS holds against
  /// its 50 MiB, and the Go heap inside it, now and at their peaks. One
  /// line in the app's log at each beat, for the device memory test. Only
  /// numbers, and nothing of it goes into the beat.
  static void _logMemory(Map<String, dynamic> stats) {
    final memory = stats['memory'];
    if (memory is! Map) return;
    String mib(String key) {
      final value = memory[key];
      return value is num ? value.toStringAsFixed(1) : '?';
    }

    final goroutines = memory['goroutines'];
    debugPrint(
      'VpnService: tunnel memory: footprint ${mib('footprint_mib')} MiB, '
      'peak ${mib('footprint_peak_mib')} MiB; Go heap ${mib('go_heap_mib')} '
      'MiB, peak ${mib('go_heap_peak_mib')} MiB; goroutines '
      '${goroutines is num ? goroutines.toInt() : '?'}',
    );
  }

  /// One beat: the tunnel is still up, and this is what it carried since the
  /// last one.
  ///
  /// Queued through the same reporter as everything else and flushed at once,
  /// which is safe even mid-incident: on Android the app is excluded from its
  /// own tunnel, so the batch leaves around a tunnel that is carrying nothing.
  ///
  /// A beat with no reading is not sent at all. Reporting zero bytes because
  /// the platform would not answer would be indistinguishable from a stalled
  /// tunnel, which is exactly the thing this is here to detect.
  @visibleForTesting
  Future<void> sendHeartbeat() => _sendHeartbeat();

  /// Whether a beat was recorded.
  Future<bool> _sendHeartbeat({bool wokenByJob = false}) async {
    if (!isConnected) return false;
    // As the heartbeat, so the session readings close their interval on
    // this read and hand over its block.
    final stats = await _tunnelStats(beat: true);
    if (stats == null) return false;
    _logMemory(stats);
    final read = (stats['bytes_up'] as num?)?.toInt();
    final readDown = (stats['bytes_down'] as num?)?.toInt();
    if (read == null || readDown == null) return false;
    _carry(stats);
    final (up, down) = _takeCarried();
    _followDoor(stats);
    _lastBeatAt = _now();
    await _events.record(
      VpnEventType.heartbeat,
      door: _currentDoor,
      attemptId: _currentAttemptId,
      strategy: _currentStrategy,
      serverHost: _currentServerHost,
      duration: _currentConnection?.duration,
      bytesUp: up,
      bytesDown: down,
      // The carrier travels with every beat, because the backend cannot read
      // it from the address a batch arrives on while the tunnel is up, and a
      // stall that names no carrier says nothing about who is throttling.
      diag: {..._beatFacts(stats), if (wokenByJob) 'woken_by_job': true},
    );
    return true;
  }

  /// What [beatNow] answers: a beat went out.
  static const beatSent = 'sent';

  /// What [beatNow] answers: the app's own beat went out less than
  /// [beatGap] ago, or is on its way, so this one sent nothing.
  static const beatRecent = 'recent';

  /// What [beatNow] answers: no tunnel is up, or the one up was found dead
  /// and gets no more beats.
  static const beatNoTunnel = 'no_tunnel';

  /// What [beatNow] answers: the tunnel gave no reading, so no beat went.
  static const beatNoReading = 'no_reading';

  /// What [beatNow] answers: the stall watch found the tunnel dead while
  /// the app was away, during this job or an earlier one. The drop is
  /// recorded and sent, the tunnel stays up, and the move to another door
  /// waits for the app ([_holdsMove]). The user is told in the keeper's
  /// notification ([_tellHeld]), as the keeper's own engine tells them.
  static const beatStalled = AppKeeperBeat.stalled;

  /// How many of the keeper's asks for a beat ([beatNow]) run now.
  int _keeperJobs = 0;

  /// The app's periodic beat: the timer's, or the one the keeper's job asks
  /// for ([beatNow]). [beatRecent] and nothing sent when the last one went
  /// out less than [beatGap] ago, or one is on its way. So a timer that
  /// Android held while it froze the app, and the job that thawed it, never
  /// both send a beat for one period. Each read of the counters takes their
  /// bytes, and a read that sends no beat carries them to the next one
  /// ([_carry]), so no byte is counted twice and none is lost.
  ///
  /// A clock set back makes the last beat look later than now. That counts
  /// as long ago, so the beats go on.
  Future<String> _periodicBeat({bool wokenByJob = false}) async {
    final last = _lastBeatAt;
    final since = last == null ? null : _now().difference(last);
    if (_beatOnItsWay != null ||
        (since != null && !since.isNegative && since < beatGap)) {
      return beatRecent;
    }
    final beat = _sendHeartbeat(wokenByJob: wokenByJob);
    _beatOnItsWay = beat;
    try {
      return await beat ? beatSent : beatNoReading;
    } finally {
      _beatOnItsWay = null;
    }
  }

  /// One periodic beat and one look of the stall watch now, as their timers
  /// would run them. On Android the keeper's job asks for it
  /// (AppKeeperBeat), when the app's engine has an activity and still has
  /// not read the tunnel's counters for 7 minutes: Android held the app's
  /// timers, most likely by freezing its process, and the job thawed it.
  ///
  /// The beat is the app's normal one, with `woken_by_job` in diag. Nothing
  /// is sent when the app's own beat went out less than [beatGap] ago
  /// ([_periodicBeat]). That is the usual case: the held timer fires as
  /// soon as the job thaws the process, before this ask arrives. The stall
  /// watch reads first, so what it reads goes on this beat. Then the
  /// reporter sends what it holds, the timer's beat included, while the
  /// job keeps the process awake.
  ///
  /// The look ends with the check it calls for, or with the one the
  /// timer's held tick started (StallWatch.look). What a check finds is
  /// recorded before the send: the drop of a dead tunnel, after its
  /// diagnosis, or the throttle finding's beat. Its move to another door
  /// waits for the app to come to the front ([_holdsMove]), because the
  /// process freezes again once the job ends.
  ///
  /// A tunnel found dead gets no beat, as the timer sends none
  /// ([_syncHeartbeat]). Then the job waits for what an earlier job that
  /// ran out of time left on its way, the drop and the notification
  /// ([_tellHeld]), sends what the reporter holds, and asks again whether
  /// to tell the user, when they were not told: the phone had no network
  /// or looked offline, or the notification could not be posted
  /// ([_askWhileStalled]).
  ///
  /// Answers [beatSent], [beatRecent], [beatNoTunnel], [beatNoReading] or
  /// [beatStalled].
  Future<String> beatNow() async {
    if (!isConnected) return beatNoTunnel;
    final askedAt = DateTime.now();
    _askedAt = askedAt;
    _keeperJobs++;
    try {
      if (_stall != null) return await _askWhileStalled(askedAt);
      final look = _stallWatch.look();
      final answer = await _periodicBeat(wokenByJob: true);
      // The timer's beat, when it was on its way: queued before the send.
      final onItsWay = _beatOnItsWay;
      if (onItsWay != null) await onItsWay;
      await look;
      await _findingsRecorded();
      await _ownTraffic(_events.flush);
      final held = _heldMove;
      if (held != null && held.dead && stalled) {
        await _readPastOwnTraffic();
        return beatStalled;
      }
      return answer;
    } finally {
      _keeperJobs--;
    }
  }

  /// At the end of a job that leaves a tunnel found dead held for the app:
  /// one read of the counters when the app's own checks or sends went
  /// through the tunnel since the last one ([_ownTraffic]). Its bytes go
  /// on the next beat. The process freezes once the job ends, so the next
  /// job, or the app at open, then reads only what the user's apps got
  /// back meanwhile.
  Future<void> _readPastOwnTraffic() async {
    if (_ownBytesUnread) await _stallCounts();
  }

  /// [beatNow] for a tunnel found dead: no beat and no look.
  ///
  /// What the reporter holds, such as a drop whose send failed while the
  /// phone was offline, is sent while [_tellHeld] asks whether the phone is
  /// online, as the keeper's own engine sends its beat before it asks
  /// (Keeper.run). Our API's answer to it then shows the phone is online.
  /// A tunnel found dead gets no beat, so without it nothing of the job
  /// reached our API before the ask. Not awaited before the ask, because on
  /// a phone that is cut off the relays alone can take 40 s.
  ///
  /// The counters are read first ([_readStalled]), before the send starts,
  /// because the send goes through the tunnel when the phone's own network
  /// refuses it. When data came back since the last reading, none of it
  /// from the app's checks or sends ([_carries]), one check of the watch
  /// must pass too ([_checkHeld]), the check that found the tunnel dead.
  /// Then the tunnel carries again and is a session again ([_revive]), and
  /// the job sends its beat. The keeper's own engine takes the counters
  /// alone (Keeper.run). The app's engine needs the check, because not all
  /// of its calls through the tunnel are marked as its own: a call to our
  /// API that the phone's own network refuses goes through the core's
  /// SOCKS port (ApiClient.tunnelSocks), for example DoorRefresh's, whose
  /// timer Android held while the app was frozen and which fires as a job
  /// thaws it. Until 2026-12-23 the bytes such a call got back made a job
  /// take a dead tunnel as live and take the notice away, and the next job
  /// found it dead again, with a second drop and a second notice.
  ///
  /// Otherwise the reading gives the network the phone is on: with none at
  /// all, [_tellHeld] asks nothing and counts no skip, as the keeper does.
  /// The tunnel's process counts this read as the app being there
  /// (Keeper.noteAppAsked), so the next job comes about 10 minutes later
  /// rather than 5, as for a live tunnel. A job that leaves the tunnel held
  /// reads once more at its end ([_readPastOwnTraffic]), so each such job
  /// reads the counters twice.
  Future<String> _askWhileStalled(DateTime askedAt) async {
    await _findingsRecorded();
    final held = _heldMove;
    final reading = held != null && _heldAway(held)
        ? await _readStalled()
        : null;
    final sending = _ownTraffic(_events.flush).catchError((Object e) {
      debugPrint('VpnService: the send during the job failed ($e)');
    });
    if (held != null && _heldAway(held)) {
      if (_carries(reading) && await _checkHeld()) {
        if (_heldAway(held)) _revive(held);
      } else if (_stillHeld(held)) {
        final tell = _tellHeld(held, since: askedAt, network: reading?.network);
        _recordFinding(tell);
        await tell;
      }
    }
    await sending;
    if (held != null && identical(_heldMove, held) && _stillDead(held)) {
      await _readPastOwnTraffic();
      return beatStalled;
    }
    if (!isConnected || _stall != null) return beatNoTunnel;
    // A session again ([_revive]), found by this job or by the last check
    // of one that ran out of time: the beat this job asked for, with what
    // the reads took.
    final answer = await _periodicBeat(wokenByJob: true);
    await _events.flush();
    return answer;
  }

  /// One reading of the counters, for the watch ([_stallCounts]) and for a
  /// tunnel found dead ([_askWhileStalled], [_carriesAgain]): what the
  /// tunnel carried since the last reading, the network the phone is on
  /// (`network` in the counters, `none` with no network at all), and
  /// whether the app's own traffic may be in it ([_ownTraffic]). Its bytes
  /// go on the next beat. Null when there is no reading.
  Future<_Reading?> _readStalled() async {
    final read = await _countersRead();
    if (read == null) return null;
    final stats = read.stats;
    _carry(stats);
    _followDoor(stats);
    _stallStats = stats;
    final up = (stats['bytes_up'] as num?)?.toInt();
    final down = (stats['bytes_down'] as num?)?.toInt();
    if (up == null || down == null) return null;
    return (
      counts: (up: up, down: down),
      network: stats['network']?.toString(),
      own: read.own,
    );
  }

  /// Whether [reading] says data came back, by the watch's own rule
  /// (StallWatchSettings.minDown). Not when the app's checks or sends went
  /// through the tunnel since the last reading ([_ownTraffic]): their bytes
  /// cannot be told from the user's, and a check that fails brings some
  /// back. A check then decides, or a later reading.
  ///
  /// The data can still be the app's: its other calls to our API through
  /// the core's SOCKS port (ApiClient.tunnelSocks), and the fallback file's
  /// reads through it (Bootstrap), are not marked as its own. So a keeper
  /// job takes a tunnel found dead as live only when a check passes too
  /// ([_askWhileStalled]).
  static bool _carries(_Reading? reading) =>
      reading != null &&
      !reading.own &&
      reading.counts.down >= StallWatchSettings.current.minDown;

  /// Whether a tunnel found dead while the app was away carries again, now
  /// that the app is in front ([checkStall]): data came back since the
  /// last reading, none of it from the app's checks or sends ([_carries]),
  /// or one check of the watch passes ([_checkHeld]), the check that found
  /// it dead. The app is in front, so a download check is worth its bytes.
  ///
  /// Here data alone is enough, unlike at a keeper job, although some of
  /// it can come from the app's other calls ([_carries]). The search that
  /// runs for a dead tunnel dials again, and that must not happen to a
  /// tunnel that still carries, even slowly. A dead tunnel taken as live
  /// here is found dead again by the watch within a few minutes, and the
  /// search runs then.
  Future<bool> _carriesAgain() async {
    if (_carries(await _readStalled())) return true;
    return _checkHeld();
  }

  /// One check of the watch through the tunnel ([_stallProbe]). One that
  /// throws failed.
  Future<bool> _checkHeld() async {
    try {
      return await _stallProbe();
    } catch (e) {
      debugPrint('VpnService: the check through the tunnel failed ($e)');
      return false;
    }
  }

  /// A tunnel found dead while the app was away carries again: a session
  /// again, as the keeper takes it (Keeper.run). Its held move is dropped,
  /// the watch and the beats start again ([_syncStallWatch],
  /// [_syncHeartbeat]), and the notification the user got for it is taken
  /// away, as the keeper takes its own away, with the keeper's mark
  /// ([_markForKeeper]). The drop stays on record, as the keeper's does.
  void _revive(_HeldMove held) {
    if (identical(_heldMove, held)) _heldMove = null;
    _stall = null;
    _doorForgotten = null;
    if (held.told) {
      unawaited(_untell());
      _recordFinding(_unmarkForKeeper());
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> _untell() async {
    try {
      await _clearStalled();
    } catch (e) {
      debugPrint('VpnService: the dead tunnel notification stays ($e)');
    }
  }

  /// Waits for the findings being recorded now ([_findingsOnTheirWay]).
  Future<void> _findingsRecorded() async {
    try {
      await Future.wait([..._findingsOnTheirWay]);
    } catch (e) {
      debugPrint('VpnService: a finding was not recorded ($e)');
    }
  }

  /// The link as the platform wants it: the API sends ampersands
  /// HTML-encoded, and sometimes a trailing one.
  static String _sendable(String link) {
    var clean = link.replaceAll('&amp;', '&').trim();
    while (clean.endsWith('&')) {
      clean = clean.substring(0, clean.length - 1);
    }
    return clean;
  }

  /// Asks the core which door it is on. Only when it holds more than one.
  ///
  /// The answer comes with the traffic counters, and reading those resets
  /// them, so the bytes are kept for the next heartbeat.
  Future<void> _learnDoor() async {
    if (_doors.length < 2) return;
    await _readDoor();
  }

  /// Reads the door the core is on, and keeps the bytes that came with it
  /// for the next heartbeat.
  Future<void> _readDoor() async {
    final stats = await _tunnelStats();
    if (stats == null) return;
    _carry(stats);
    _followDoor(stats);
  }

  /// Keeps the bytes in [stats] for the next heartbeat, and counts the ones
  /// down for the door the tunnel is on ([doorTraffic]).
  void _carry(Map<String, dynamic> stats) {
    final down = (stats['bytes_down'] as num?)?.toInt() ?? 0;
    _carriedUp += (stats['bytes_up'] as num?)?.toInt() ?? 0;
    _carriedDown += down;
    _readDown += down;
    // A read that finds the core on another door holds bytes of both
    // doors, so neither door gets them.
    final index = (stats['door_index'] as num?)?.toInt();
    if (index == null || index == _doorIndex) {
      _countDoor(down: down, total: _inUseDown(_doorGroup(stats)));
    }
  }

  /// Adds to what the door the tunnel is on carried ([doorTraffic]), and
  /// tells listeners when that makes it a door that carried data
  /// ([doorCarried]).
  ///
  /// [total] is the tunnel's own count for that door, which also holds
  /// what other readers took ([_doorBase]). The first one after the count
  /// started again sets the base, so it adds nothing the reads did not.
  /// One below the base comes from a core that started again, and the
  /// reads alone count from then on.
  void _countDoor({int down = 0, int? total, bool sampled = false}) {
    final before = doorCarried;
    _doorDown += down;
    if (total != null) {
      final base = _doorBase ??= total - _doorDown;
      _doorDown = max(_doorDown, total - base);
    }
    if (sampled) _doorSampled = true;
    if (!before && doorCarried && !_disposed) notifyListeners();
  }

  /// Starts counting what the door the tunnel is on carries from zero, for
  /// a tunnel that came to it just now. [base] is the tunnel's own count
  /// for that door at that moment, when the read that found it had one.
  void _countDoorFromNow([int? base]) {
    _doorDown = 0;
    _doorSampled = false;
    _doorBase = base;
  }

  /// The tunnel's own count of the bytes down through the door it is on
  /// (`in_use_down`), from the door group's report ([_doorGroup]). Null
  /// when there is none: one door, the backup network, or a platform that
  /// does not count it.
  static int? _inUseDown(Map<String, dynamic>? group) =>
      (group?['in_use_down'] as num?)?.toInt();

  /// The bytes owed to a heartbeat, which is about to send them. Each byte
  /// goes on exactly one beat: the backend adds them up.
  (int, int) _takeCarried() {
    final taken = (_carriedUp, _carriedDown);
    _carriedUp = 0;
    _carriedDown = 0;
    return taken;
  }

  /// Points the current door at the one the core says it is on, and
  /// reports every move the core made since the last read.
  ///
  /// Everything reported from here on carries that door: a heartbeat that
  /// named the dialled door after the core left it would credit a door
  /// that is not carrying the traffic.
  ///
  /// Not through the backup network, which is no door and has no doors to
  /// move between: nothing a reading says about doors is taken from it.
  void _followDoor(Map<String, dynamic> stats) {
    if (onPsiphon) return;
    final group = _doorGroup(stats);
    final index = (stats['door_index'] as num?)?.toInt();
    final moved =
        index != null &&
        index >= 0 &&
        index < _doors.length &&
        index != _doorIndex;
    final from = activeDoor;
    final previous = _doorIndex;
    final moves = group == null ? const <_DoorMove>[] : _newMoves(group);
    var forgot = false;
    if (_doors.isEmpty && index != null && index != _doorIndex) {
      // Reopened over a running tunnel, the app has the door it last knew
      // but not the list of doors (see _restoreConnectionInfo). A core on
      // another door is on one the app cannot name, so the reports name
      // none, as they did before the door was kept.
      _doorIndex = index;
      _currentDoor = null;
      _currentStrategy = null;
      _currentServerHost = null;
      _currentUri = null;
      _restoredDoorKey = null;
      _restoredServerId = null;
      _countDoorFromNow(_inUseDown(group));
      forgot = true;
    }
    if (group != null) {
      _moves += moves.length;
      _failovers += moves.where((m) => m.reason == 'failover').length;
      final state = group['state'];
      _groupState = state is String ? state : null;
    } else if (moved) {
      _moves++;
    }
    if (moved) {
      _doorIndex = index;
      // What the new door carried before this read is not counted, as
      // [_carry] does not count this read's bytes.
      _countDoorFromNow(_inUseDown(group));
      final door = _doors[index];
      final link = TlsFragment.apply(door.connectionUri);
      _currentUri = link;
      _currentDoor = door.door;
      _currentStrategy = _sourceOf(index).strategy(door, link);
      _currentServerHost = _hostOf(door);
      final left = moves.where((m) => m.from == previous).firstOrNull;
      _switchReason = left?.reason;
    }
    // A move while connecting or verifying shows up in the connected event,
    // which names the door in use, and so does one while that event waits
    // for the core's first pick ([_settleDoor]). A move after it gets a row
    // of its own, so the switch and the door it left are on record when it
    // happens and not only inferred from the next heartbeat.
    final settling = _settlingRun != null && _settlingRun == _attemptRun;
    if (isConnected && !_isVerifying && !settling) {
      if (group != null) {
        for (final move in moves) {
          unawaited(_reportMove(move, group, stats));
        }
      } else if (moved) {
        unawaited(_reportSwitch(from, index, stats));
      }
    }
    // Kept for a reopened app, which goes on reporting this door and count.
    // A door forgotten is kept as none, or the next reopen would put back
    // the door the core left.
    if (moved || moves.isNotEmpty || forgot) {
      unawaited(_saveConnectionInfo(onlyIfKept: true));
    }
    // A reopened app hears of the core's door only here, and the home
    // screen names a community link it moved to ([communityDoorInUse]).
    if (moved || forgot) notifyListeners();
  }

  /// What the core's door group says about itself, from a stats reply.
  /// Null when the core holds one door or the reply carries none.
  static Map<String, dynamic>? _doorGroup(Map<String, dynamic> stats) {
    final raw = stats['door_status'];
    if (raw is! String || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  /// The moves in [group] newer than the last one handled, oldest first.
  ///
  /// The core's own first pick has no door it left, so it is not a move.
  /// A move naming a door this tunnel was not given is not reported.
  List<_DoorMove> _newMoves(Map<String, dynamic> group) {
    final out = <_DoorMove>[];
    var newest = _movesSeenUntil;
    for (final raw in (group['switches'] as List?) ?? const []) {
      if (raw is! Map) continue;
      final at = (raw['at'] as num?)?.toInt() ?? 0;
      if (at <= _movesSeenUntil) continue;
      if (at > newest) newest = at;
      final from = (raw['from'] as num?)?.toInt();
      final to = (raw['to'] as num?)?.toInt();
      if (from == null || to == null) continue;
      if (from < 0 || from >= _doors.length) continue;
      if (to < 0 || to >= _doors.length) continue;
      out.add(
        _DoorMove(
          from: from,
          to: to,
          reason: raw['reason'] as String?,
          at: DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
        ),
      );
    }
    _movesSeenUntil = newest;
    return out;
  }

  /// What the core measured about each door when the app last read it.
  ///
  /// Read at most a few minutes after the move it rides along with, so it
  /// describes the doors around that move, not at its exact moment.
  List<Map<String, dynamic>> _doorStates(Map<String, dynamic> group) => [
    for (final raw in (group['doors'] as List?) ?? const [])
      if (raw is Map &&
          raw['index'] is num &&
          (raw['index'] as num).toInt() < _doors.length)
        {
          ...Map<String, dynamic>.from(raw),
          'door': _doors[(raw['index'] as num).toInt()].door,
          'server_id': _doors[(raw['index'] as num).toInt()].serverId,
        },
  ];

  /// The carrier and network a stats reply carried, for an event that has
  /// no other way to name them. The live feed falls back to whoever owns
  /// the address a batch arrived from, which is not always the carrier.
  static Map<String, dynamic> _networkOf(Map<String, dynamic> stats) => {
    if (stats['carrier'] != null) 'carrier': stats['carrier'],
    if (stats['network'] != null) 'network': stats['network'],
  };

  /// What a heartbeat says besides its bytes: the carrier and network, and
  /// with standby doors each door's measurements and the group's own state
  /// (`ok`, `degraded`, `down`...), so a session's moves can be read
  /// against what the core saw between them. Then how the session has gone
  /// ([_sessionFacts]).
  Map<String, dynamic> _beatFacts(Map<String, dynamic> stats) => {
    ..._networkOf(stats),
    if (!onPsiphon)
      if (_doorGroup(stats) case final group?) ...{
        'door_states': _doorStates(group),
        'switch_count': ?group['switch_count'],
        'group_state': ?group['state'],
        // Moves back from a community link to one of our doors, counted in
        // the tunnel's process, so the ones made while the app was away
        // are in too.
        'move_backs': ?group['move_backs'],
      },
    // The backup network's library is built into the app, so a newer one
    // needs a release. The backend counts the phones that hear of one.
    'psiphon_upgrade': ?_psiphonUpgrade(stats),
    ..._sessionFacts(stats),
  };

  /// How good the session has been, not only that it is up (backend #365):
  ///
  /// - `verified_s`: seconds since its traffic was verified
  /// - `moves`, `failovers`: moves between doors since the connect, and
  ///   those away from a door that failed
  /// - `session`: the tunnel process's readings since the last heartbeat,
  ///   as it sent them, when the backend turned them on (see
  ///   SessionMeter.report on the Android side). Totals live only in
  ///   there: the beat's own bytes stay the bytes since the last beat.
  ///
  /// No reconnect count: the app does not reconnect by itself. A new
  /// connect is a new attempt id, which the backend reads from the events.
  Map<String, dynamic> _sessionFacts(Map<String, dynamic> stats) {
    final verified = _verifiedAt;
    final session = stats['session'];
    return {
      if (verified != null)
        'verified_s': max(0, DateTime.now().difference(verified).inSeconds),
      'moves': _moves,
      'failovers': _failovers,
      if (session is Map)
        'session': {
          for (final entry in session.entries)
            entry.key.toString(): entry.value,
        },
    };
  }

  /// [_followDoor] for tests: what a stats reply naming [stats]'s
  /// door_index does.
  @visibleForTesting
  void followDoor(Map<String, dynamic> stats) => _followDoor(stats);

  /// The doors the core holds, as [connect] sets them. For tests that
  /// drive [followDoor] without a platform to connect through.
  @visibleForTesting
  set debugDoors(List<Server> doors) {
    _doors = doors;
    _doorIndex = 0;
    _movesSeenUntil = 0;
    _switchReason = null;
    _groupState = null;
    _countDoorFromNow();
  }

  /// Whether traffic verification is running, for tests that need the
  /// state between "connected" and the connected event.
  @visibleForTesting
  set debugVerifying(bool value) => _isVerifying = value;

  @visibleForTesting
  set debugAttemptId(String? id) => _currentAttemptId = id;

  /// When the session's traffic was verified, for tests, where the check
  /// itself would need a network.
  @visibleForTesting
  set debugVerifiedAt(DateTime? at) => _verifiedAt = at;

  /// The end of a check through the tunnel that never answered, for tests,
  /// where the check itself would need a network: the same as after its
  /// deadline.
  @visibleForTesting
  void debugFailVerification(String reason) => _failVerification(reason);

  /// The same from the deadline itself, with the reading before it
  /// ([_verifyGaveUp]).
  @visibleForTesting
  Future<void> debugVerifyGaveUp() => _verifyGaveUp(_attemptRun);

  /// One move the core made, with the reason it gave and when it made it.
  Future<void> _reportMove(
    _DoorMove move,
    Map<String, dynamic> group,
    Map<String, dynamic> stats,
  ) {
    final to = _doors[move.to];
    final from = _doors[move.from];
    return _events.record(
      VpnEventType.doorSwitched,
      door: to.door,
      attemptId: _currentAttemptId,
      strategy: _sourceOf(
        move.to,
      ).strategy(to, TlsFragment.apply(to.connectionUri)),
      serverHost: _hostOf(to),
      at: move.at,
      diag: {
        'from_door': from.door,
        'from_host': _hostOf(from),
        'from_index': move.from,
        'from_server_id': ?from.serverId,
        'door_index': move.to,
        'server_id': ?to.serverId,
        'doors': _doors.length,
        'reason': ?move.reason,
        'switch_count': ?group['switch_count'],
        'door_states': _doorStates(group),
        ..._moveBackFacts(move.from, move.to),
        ..._networkOf(stats),
      },
    );
  }

  /// A move the app saw only as a new door index: the core gave no list of
  /// moves, so there is no reason and no time but now.
  Future<void> _reportSwitch(
    Server? from,
    int index,
    Map<String, dynamic> stats,
  ) => _events.record(
    VpnEventType.doorSwitched,
    door: _currentDoor,
    attemptId: _currentAttemptId,
    strategy: _currentStrategy,
    serverHost: _currentServerHost,
    diag: {
      'from_door': from?.door,
      'from_host': from == null ? null : _hostOf(from),
      'from_server_id': ?from?.serverId,
      'door_index': index,
      'server_id': ?_doors[index].serverId,
      'doors': _doors.length,
      if (from != null && _doors.contains(from))
        ..._moveBackFacts(_doors.indexOf(from), index),
      ..._networkOf(stats),
    },
  );

  /// For a move from a community link back to one of our doors held behind
  /// it: `move_back` true, and `from_src`, where the link it left came from
  /// (community_fallback or community_pick). The backend counts these from
  /// door_switched rows.
  ///
  /// For a move from a shared link held behind one of our doors, the link
  /// the tunnel was on before it moved to them (StandbyDoors.withStandIn),
  /// back to one of our doors: `stand_in_back` true and `from_src`, and no
  /// `move_back`. Those counts are of the move back a community link holds
  /// our doors for (StandbyDoors.ownBehind), and this is another move.
  ///
  /// Empty for any other move.
  Map<String, dynamic> _moveBackFacts(int from, int to) {
    if (from < 0 || from >= _doors.length || to < 0 || to >= _doors.length) {
      return const {};
    }
    final left = _doors[from];
    final now = _doors[to];
    if (!now.isDedicated || now.door == null) return const {};
    if (_dialledSource == LinkSource.own) {
      if (left.isDedicated || left.isPsiphon) return const {};
      return {'stand_in_back': true, 'from_src': _sourceOf(from).wire};
    }
    if (!left.isCommunity) return const {};
    return {'move_back': true, 'from_src': _sourceOf(from).wire};
  }

  /// Whether the tunnel is on one of our doors although it was dialled
  /// through a community link: the core moved back while connecting.
  bool get _movedBackWhileConnecting {
    final door = activeDoor;
    return _doors.isNotEmpty &&
        _doors.first.isCommunity &&
        door != null &&
        door.isDedicated &&
        door.door != null;
  }

  /// The read in flight, so the next one waits for it. See [_tunnelStats].
  Future<void> _statsQueue = Future<void>.value();

  /// Bytes the tunnel has carried since this was last asked, plus the carrier
  /// and transport. Null when there is no reading to be had.
  ///
  /// [beat] is the periodic heartbeat asking. While the session readings
  /// run, only its answer carries their block, so a read for anything else
  /// (the door, the speed sample, the update dialog, the stall watch) does
  /// not cut the heartbeat's interval short.
  ///
  /// One at a time. The platform holds one question at a time: a second
  /// answers the first with nothing, and the reply to the first then finds
  /// nobody waiting. Each read resets the core's counters, so those bytes
  /// were lost from the heartbeats. The stall watch reads every minute, which
  /// made two at once likely enough to matter.
  ///
  /// [verify] is a verify that gave up asking ([_verifyCarried]). Android
  /// answers it with 0 bytes when nothing was counted yet, and answers no
  /// other read then (CounterReads.kt).
  ///
  /// [wanted] is asked when this read's turn comes. False gives null and
  /// asks the platform nothing, for a caller that stopped waiting: the
  /// tunnel up by then can be another one, and the read would take its
  /// bytes.
  Future<Map<String, dynamic>?> _tunnelStats({
    bool beat = false,
    bool verify = false,
    bool Function()? wanted,
  }) => _countersRead(
    beat: beat,
    verify: verify,
    wanted: wanted,
  ).then((read) => read?.stats);

  /// [_tunnelStats], and whether the read may hold bytes of the app's own
  /// traffic through the tunnel ([_ownTraffic]): some ran, or began, since
  /// a read last took all of it, or some ran while this one was asked. A
  /// read takes all of what ended before it was asked.
  Future<({Map<String, dynamic> stats, bool own})?> _countersRead({
    bool beat = false,
    bool verify = false,
    bool Function()? wanted,
  }) {
    final read = _statsQueue.then((_) async {
      if (wanted != null && !wanted()) return null;
      final started = _ownStarted;
      final settled = _ownRunning == 0;
      final stats = await _readTunnelStats(beat: beat, verify: verify);
      if (stats == null) return null;
      final own = !settled || _ownStarted != _ownCounted;
      if (settled) _ownCounted = started;
      return (stats: stats, own: own);
    });
    _statsQueue = read.then((_) {});
    return read;
  }

  Future<Map<String, dynamic>?> _readTunnelStats({
    bool beat = false,
    bool verify = false,
  }) async {
    try {
      final raw = await _methodChannel
          .invokeMethod<Map<Object?, Object?>>(
            'tunnelStats',
            beat
                ? const {'beat': true}
                : verify
                ? const {'verify': true}
                : null,
          )
          .timeout(_statsTimeout);
      if (raw == null) return null;
      final stats = raw.map((k, v) => MapEntry(k.toString(), v));
      _notePsiphonRegion(stats);
      return stats;
    } on MissingPluginException {
      return null; // a platform with no counters to read
    } catch (_) {
      return null;
    }
  }

  /// How long to let the tunnel settle before the first check.
  ///
  /// A packet tunnel reports "connected" as soon as its provider returns,
  /// which is before routes and DNS are reliably usable. Checking at
  /// 500ms caught a tunnel that was up but not yet ready and tore it
  /// down, so a working server looked broken. See _verifyTrafficInBackground.
  static const _verifySettleDelay = Duration(seconds: 2);

  /// How long to keep retrying before calling the tunnel dead.
  ///
  /// A deadline rather than a retry count, so the worst case stays a
  /// number the user can wait through. A dead server costs this much
  /// before the error appears; a healthy one usually passes on the first
  /// try, about a second after the settle delay.
  static const _verifyDeadline = Duration(seconds: 16);

  /// [_verifySettleDelay] and [_verifyDeadline], which tests shorten.
  final Duration _settleDelay;
  final Duration _giveUpAfter;
  static const _verifyRetryGap = Duration(milliseconds: 1500);
  static const _verifyRequestTimeout = Duration(seconds: 4);

  /// Endpoints to test through the tunnel, tried in order within each
  /// attempt.
  ///
  /// More than one because a single blocked or unreachable host must not
  /// be enough to condemn the tunnel. Both answer 204 with an empty body
  /// and are the standard captive-portal probes on Android and for
  /// Cloudflare, so they are cheap and widely reachable.
  static const _verifyUrls = [
    'http://connectivitycheck.gstatic.com/generate_204',
    'http://cp.cloudflare.com/generate_204',
  ];

  /// Verify traffic in the background after showing "Connected".
  ///
  /// The user sees "Connected" immediately. The tunnel is only torn down
  /// once every attempt has failed, because tearing down a healthy tunnel
  /// is far worse for the user than briefly leaving a dead one up: the
  /// dead one shows no traffic and they switch server, while the healthy
  /// one that was killed looks like the app cannot connect at all.
  Future<void> _verifyTrafficInBackground() async {
    // The user may stop this attempt, a new one may start, or the service
    // may be disposed, while this waits. A new one sets the flag again, so
    // the flag alone would let this check carry on as if it were the new
    // attempt's. A disposed service must not tell its listeners.
    final run = _attemptRun;
    bool gone() => _verifyOver(run);
    _isVerifying = true;
    _trafficMisses = 0;
    notifyListeners();

    await Future.delayed(_settleDelay);

    final deadline = DateTime.now().add(_giveUpAfter);
    while (true) {
      if (gone()) return;

      if (await (_trafficCheck ?? _trafficFlows)()) {
        _mark('verified_ms');
        _verifiedAt ??= DateTime.now();
        // With standby doors the core may already have left the dialled
        // door for one that works. Learn which, before anything is told
        // that this attempt succeeded through the dialled one. Through the
        // backup network, where its traffic leaves, for the same reason.
        await (onPsiphon ? _readDoor() : _learnDoor());
        if (gone()) return;
        _isVerifying = false;
        // The door and the time it was verified, for an app reopened over
        // this tunnel.
        unawaited(_saveConnectionInfo(onlyIfKept: true));
        notifyListeners();
        unawaited(checkPrivateDns());
        unawaited(
          reportConnected(
            _currentServerHost,
            _currentConnection == null
                ? null
                : DateTime.now().difference(_currentConnection!.startTime),
          ),
        );
        return;
      }

      if (gone()) return;
      _trafficMisses++;
      notifyListeners();
      if (DateTime.now().isAfter(deadline)) break;
      await Future.delayed(_verifyRetryGap);
    }

    if (gone()) return;
    await _verifyGaveUp(run);
  }

  /// Whether the verify of attempt [run] no longer matters: the user
  /// stopped the attempt, a new one started, or the service is disposed.
  bool _verifyOver(int run) => _disposed || run != _attemptRun || !_isVerifying;

  /// Fails attempt [run], whose verify got no answer.
  ///
  /// What the tunnel carried is read here and not in the report: the tunnel
  /// is still up, and the next dial starts only once the failure is told.
  /// While the backend's `failed_bytes` switch is off nothing is read and
  /// nothing waits. A dial that files no row is not read either
  /// ([moveDial]).
  Future<void> _verifyGaveUp(int run) async {
    var carried = const <String, dynamic>{};
    if (ConnectionData.current.failedBytes && !_moveAttempt) {
      carried = await _verifyCarried();
      if (_verifyOver(run)) return;
    }
    _failVerification('Server not working, try another', carried);
  }

  /// The longest a failed verify waits for the counters before it tells the
  /// failure ([_verifyCarried]). The teardown and the next dial wait with
  /// it, so this is also the most the reading can delay them.
  @visibleForTesting
  static const verifyReadTimeout = Duration(milliseconds: 500);

  /// What a verify_failed event says about the tunnel whose verify gave up,
  /// read while it is still up:
  ///
  /// - `verify_bytes`: the bytes that came down the tunnel since it came
  ///   up, through all its doors together. The app's own checks are in
  ///   them, and the probes the core's door group sends through the standby
  ///   doors. The TLS or REALITY handshake of a door over TCP is not. Left
  ///   out when the platform gives no reading within [verifyReadTimeout].
  /// - `verify_door`: the door key of the door the core was on, when it is
  ///   one of this device's own doors ([_verifyDoor]). The event's `door`
  ///   stays the one dialled. With standby doors `verify_bytes` is not this
  ///   door's count: another door may have brought them.
  ///
  /// The core of iOS, Windows and macOS checks its doors before the tunnel
  /// comes up, and its counters hold those bytes too. It says how many
  /// (`down_before_up`), and they are taken off here.
  ///
  /// The reading moves no door and keeps no bytes for a heartbeat: the
  /// tunnel comes down next, and gets none.
  Future<Map<String, dynamic>> _verifyCarried() async {
    var waiting = true;
    final stats = await _tunnelStats(
      verify: true,
      wanted: () => waiting,
    ).timeout(verifyReadTimeout, onTimeout: () => null);
    waiting = false;
    final down = stats?['bytes_down'];
    final before = stats?['down_before_up'];
    return {
      if (down is int)
        'verify_bytes': max(0, _readDown + down - (before is int ? before : 0)),
      'verify_door': ?_verifyDoor(stats),
    };
  }

  /// The door key (Server.door) of the door the tunnel is on by [stats].
  /// Null for a link that is not one of this device's own doors, and when
  /// the core holds several doors and did not say which one it is on.
  String? _verifyDoor(Map<String, dynamic>? stats) {
    final said = stats?['door_index'];
    final index = _doors.length == 1 ? 0 : (said is int ? said : -1);
    if (index < 0 || index >= _doors.length) return null;
    final door = _doors[index];
    return door.isDedicated ? door.door : null;
  }

  /// One pass of the traffic check, for a screen that has to know whether a
  /// tunnel that says it is connected still carries anything. The check
  /// after connecting runs once, and a tunnel can die after it has passed.
  /// The forced update dialog runs this while it covers the home screen.
  Future<bool> checkTraffic() => _trafficFlows();

  /// Bytes the tunnel brought down since its counters were last read, or
  /// null when the platform has no reading (no tunnel, or no reply).
  ///
  /// The counters reset on every read, and the heartbeat reports them, so
  /// what this reads is carried into the next beat, the way the throughput
  /// sample does, and no byte goes unreported.
  Future<int?> tunnelBytesDown() async {
    final stats = await _tunnelStats();
    if (stats == null) return null;
    _carry(stats);
    _followDoor(stats);
    return (stats['bytes_down'] as num?)?.toInt();
  }

  /// One pass of the traffic check. True as soon as anything answers.
  Future<bool> _trafficFlows() async {
    if (Platform.isAndroid) {
      // Android: native SOCKS proxy test, because the app is excluded
      // from the TUN and cannot test by making an ordinary request.
      try {
        final result = await _methodChannel
            .invokeMethod('testConnection')
            .timeout(const Duration(seconds: 8));
        return result == true;
      } catch (_) {
        return false;
      }
    }

    // iOS: an ordinary request, which the tunnel carries.
    for (final url in _verifyUrls) {
      HttpClient? client;
      try {
        client = HttpClient();
        client.connectionTimeout = _verifyRequestTimeout;
        final request = await client
            .getUrl(Uri.parse(url))
            .timeout(_verifyRequestTimeout);
        final response = await request.close().timeout(_verifyRequestTimeout);
        if (response.statusCode == 204 || response.statusCode == 200) {
          return true;
        }
      } catch (_) {
        // Try the next endpoint, then the next attempt.
      } finally {
        client?.close(force: true);
      }
    }
    return false;
  }

  /// What was true about the network when this attempt failed.
  ///
  /// Never throws and never returns half an answer as a failure: a report
  /// that could not be collected must not stop the event that carries it.
  /// The host and link are passed in rather than read from the fields,
  /// because the teardown that follows a failure clears them.
  ///
  /// The backup network has no server of ours to check, so only the
  /// control fetch and the platform report run for it.
  @visibleForTesting
  Future<Map<String, dynamic>?> diagnose(String? host, String? uri) async {
    final psiphon = host == Server.psiphonHost;
    try {
      final diag = await _diagnostics.collect(
        host: psiphon ? null : host,
        port: uri == null || psiphon ? 443 : VlessLink.port(uri),
        sni: uri == null || psiphon ? null : VlessLink.sni(uri),
      );
      return diag.isEmpty ? null : diag;
    } catch (e) {
      debugPrint('VpnService: diagnosis failed: $e');
      return null;
    }
  }

  /// Handle verification failure: show the error, tear the tunnel down, and
  /// report what the network looked like once it is down. [carried] is what
  /// the tunnel had carried ([_verifyCarried]).
  void _failVerification(
    String reason, [
    Map<String, dynamic> carried = const {},
  ]) {
    final host = _currentServerHost;
    final uri = _currentUri;
    _cancelConnectWatchdog();
    _isVerifying = false;
    _isEnablingVpn = false;
    _errorMessage = reason;
    _permissionFailure = null;
    _startFailure = const {};
    _failureShown++;
    // Before the listeners hear of the error: the connect flow reads it
    // as soon as its attempt ends.
    _failedAfterUp = true;
    _status = VpnStatus.error;
    _currentConnection = null;
    notifyListeners();

    _verdictReady = Completer<FailureVerdict?>();
    unawaited(reportVerifyFailure(host, uri, reason, carried: carried));
  }

  /// Tear the tunnel down, then diagnose, then report. That order matters.
  ///
  /// A verification failure happens while the tunnel is still up. On iOS the
  /// app's own traffic goes through it, so probing before the teardown would
  /// measure the dead tunnel and call a working network broken. Waiting for
  /// the disconnect first means every probe runs on the real network, which
  /// is the same thing Android measures and the only thing the verdict rules
  /// can read.
  ///
  /// [carried] was read while the tunnel was up ([_verifyCarried]), and
  /// goes in the event's diag as it is.
  @visibleForTesting
  Future<void> reportVerifyFailure(
    String? host,
    String? uri,
    String reason, {
    Map<String, dynamic> carried = const {},
  }) async {
    // Read before the first await. The connect flow dials the next door as
    // soon as this attempt fails, and that overwrites all four; read after
    // the teardown and the diagnosis, a failed shared link was reported
    // under the door that replaced it.
    final move = _moveAttempt;
    if (!move) _tellOutcome(VpnEventType.verifyFailed);
    final door = _currentDoor;
    final attemptId = _currentAttemptId;
    final strategy = _currentStrategy;
    // This failure's own, for the same reason ([failureSettled]).
    final ready = _verdictReady;
    final since = _tapStartedAt;
    final shown = _failureShown;
    // The timeline says how far this attempt got before it stalled: a
    // tunnel that came up in one second and then carried nothing is a
    // different fault from one that never came up.
    final timeline = _timelineReport;
    try {
      await _methodChannel
          .invokeMethod('disconnect', TunnelStop.failed.arguments)
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
    } catch (_) {
      // A teardown that failed is not a reason to lose the report.
    }
    if (move) {
      // A failed dial of the move files no row and runs no diagnosis
      // ([moveDial]). A wait for the verdict ends here ([failureSettled]).
      _keepDiagnosis(null, reason, ready, since, shown: shown);
      return;
    }
    await _tunnelGone();
    final diag = await diagnose(host, uri);
    _keepDiagnosis(diag, reason, ready, since, shown: shown);
    await _events.record(
      VpnEventType.verifyFailed,
      door: door,
      attemptId: attemptId,
      strategy: strategy,
      serverHost: host,
      error: reason,
      diag: timeline == null && carried.isEmpty
          ? diag
          : {...?diag, 'timeline': ?timeline, ...carried},
    );
  }

  /// The longest a failure's diagnosis waits for the platform to say the
  /// tunnel is down, and the pause after it says so.
  static const _teardownWait = Duration(seconds: 2);
  static const _teardownSettle = Duration(milliseconds: 300);

  /// Waits until the platform says no tunnel is up, for at most
  /// [_teardownWait], then [_teardownSettle] more.
  ///
  /// Android's `disconnect` returns as soon as it has asked the service to
  /// stop, while the tunnel is still going down and the phone is moving its
  /// traffic back to its own network. A diagnosis started then can find
  /// "no internet" on a phone that has it: in the 24 hours to 10:15 Tehran
  /// on 2026-10-20, 7 of the 28 verification failures whose diagnosis said
  /// the phone was offline had their checks fail within 16 to 200 ms.
  /// Returns at once on a platform without the call.
  Future<void> _tunnelGone() async {
    final until = DateTime.now().add(_teardownWait);
    while (DateTime.now().isBefore(until)) {
      var up = true;
      try {
        final native = await _methodChannel
            .invokeMethod<String>('getStatus')
            .timeout(const Duration(milliseconds: 500));
        up = native == 'connected';
      } on MissingPluginException {
        return;
      } catch (_) {
        // No answer in time: ask again, up to the limit.
      }
      if (!up) break;
      await Future.delayed(const Duration(milliseconds: 100));
    }
    await Future.delayed(_teardownSettle);
  }

  void _cancelConnectWatchdog() {
    _connectWatchdog?.cancel();
    _connectWatchdog = null;
  }

  /// Give up on an attempt that never reported an outcome, or reported failure.
  /// [native] is what the platform said about the failed start.
  ///
  /// The failure is filed only while a connect waits for its start
  /// ([_connectRunning]). A "failed" can also come from a start no connect
  /// of this app is waiting for: the quick settings tile, the widget, the
  /// notification's restart button, Android's always-on VPN or its restart
  /// of the service, or a start the app's own watchdog already failed. No
  /// tap failed there, so no connect_failed row is filed and no new
  /// diagnosis runs; the screen shows the error as before. In the week to
  /// 2026-10-27, 16 such failures arrived with no attempt id and the Live
  /// page counted each as a failed tap.
  void _failConnect(String reason, {Map<String, String> native = const {}}) {
    // A new failure on screen. A second "failed" while the first is still
    // on screen keeps the first one's diagnosis.
    if (_status != VpnStatus.error || _errorMessage == null) _failureShown++;
    final running = _connectRunning;
    if (running) {
      _verdictReady = Completer<FailureVerdict?>();
      unawaited(
        reportConnectFailure(
          _currentServerHost,
          _currentUri,
          reason,
          native: native,
        ),
      );
    } else {
      debugPrint(
        'VpnService: a start no connect waits for failed '
        '(${native['native_reason'] ?? 'no reason'}); not filed',
      );
    }
    _failedAfterUp = false;
    _cancelConnectWatchdog();
    _isVerifying = false;
    _isEnablingVpn = false;
    // The error text stays [reason], the text the report files, so counts
    // by error do not move. The screen shows the verdict's sentence when
    // there is one ([failureVerdict]), and [native] gives one at once for
    // the backup network running out of time and for a tap's second
    // failure to make the VPN interface.
    _errorMessage = reason;
    _startFailure = native;
    _failedOnInterface = _android && interfaceFailed(native);
    _interfaceBefore = running && _android && _interfaceFailedInTap;
    _errorNeedsVpnSettings = false;
    _permissionFailure = null;
    _status = VpnStatus.error;
    _currentConnection = null;
    _clearConnectionInfo();
    notifyListeners();
  }

  /// Report a connection that worked.
  ///
  /// The platform report always runs. It is what buys the carrier, which
  /// the backend cannot read from the address a success arrives on, since
  /// that batch leaves through the tunnel. Without it every per-carrier
  /// failure rate has a numerator and no denominator.
  ///
  /// Once a day per network the full diagnosis runs too: DNS, TCP, TLS and
  /// the control fetch, the same four checks a failure gets. Successes used
  /// to carry none of them, which meant every DNS, TCP and TLS timing we
  /// held came from an attempt that failed. Anything learned from that
  /// learns "was measured, therefore failed" and nothing about the network.
  ///
  /// Once a day rather than every time, because the checks cost about a
  /// second and the user is watching. A daily reading per network is enough
  /// for a baseline and cheap enough that nobody notices it.
  @visibleForTesting
  Future<void> reportConnected(String? host, Duration? duration) async {
    _tellOutcome(VpnEventType.connected);
    // Before the first await, for the reason given in reportVerifyFailure.
    var door = _currentDoor;
    final attemptId = _currentAttemptId;
    var strategy = _currentStrategy;
    final timeline = _timelineReport;
    var uri = _currentUri;
    var movedBack = _movedBackWhileConnecting;
    var doorIndex = _doorIndex;
    final run = _attemptRun;
    // Held in the queue now, before the platform report and the day's
    // diagnosis: "Connected" is on screen, and the app can be closed before
    // they finish (VpnEventReporter.hold).
    final held = _events.hold(
      VpnEventType.connected,
      door: door,
      attemptId: attemptId,
      strategy: strategy,
      serverHost: host,
      duration: duration,
      diag: timeline == null && !movedBack
          ? null
          : {'timeline': ?timeline, if (movedBack) 'move_back': true},
    );
    // The core's first pick may still be a guess it is measuring. The
    // event then names the door the core settles on, which is the one
    // carrying the tunnel: on 2026-11-04 a connected row named a gRPC door
    // whose port was blocked while XHTTP carried the traffic, and the
    // move came 29 seconds later with the next read. Unless another
    // attempt has started since, in which case the door is not this
    // attempt's.
    if (await _settleDoor(run)) {
      door = _currentDoor;
      strategy = _currentStrategy;
      host = _currentServerHost;
      uri = _currentUri;
      movedBack = _movedBackWhileConnecting;
      doorIndex = _doorIndex;
    }
    Map<String, dynamic>? diag;
    try {
      final report = await _diagnostics.platformReport();
      if (report.isNotEmpty) diag = report;
      // Not through the backup network: its diagnosis checks no server, and
      // would take the day's measure of this network without one.
      if (host != Server.psiphonHost && await _baselineDue(report)) {
        final full = await diagnose(host, uri);
        if (full != null && full.isNotEmpty) {
          // Merged rather than replaced. The carrier is the one key a
          // success must never arrive without, and a full diagnosis that
          // lost its platform half would take it with it.
          diag = {...report, ...full};
          await _markBaselineTaken(report);
        }
      }
    } catch (e) {
      debugPrint('VpnService: platform report failed: $e');
    }
    if (timeline != null) diag = {...?diag, 'timeline': timeline};
    if (movedBack) diag = {...?diag, 'move_back': true};
    // A standby door carries the tunnel, not the one dialled: where it sits
    // among the doors the core holds, and which door was dialled.
    if (doorIndex > 0 && doorIndex < _doors.length && run == _attemptRun) {
      diag = {
        ...?diag,
        'door_index': doorIndex,
        'dialled_door': ?_doors.first.door,
      };
    }
    await _events.recordHeld(
      held,
      VpnEventType.connected,
      door: door,
      attemptId: attemptId,
      strategy: strategy,
      serverHost: host,
      duration: duration,
      diag: diag,
    );
  }

  /// The longest the connected event waits for the core's first pick
  /// ([_settleDoor]). The core gives its first pick's probe 5 seconds
  /// before it moves to a door that answered (the autoselect patch's
  /// defaultProbeTimeout), and a check through the tunnel can pass on a
  /// connection the core already moved, before the group does.
  @visibleForTesting
  static Duration doorSettleLimit = const Duration(seconds: 8);

  /// How often [_settleDoor] reads the core's door meanwhile.
  @visibleForTesting
  static Duration doorSettleGap = const Duration(seconds: 1);

  /// The door group's state while its pick is a guess not yet measured.
  static const _groupStarting = 'starting';

  /// Waits, at most [doorSettleLimit], while the core's door group says
  /// its pick is still a guess (`starting`), reading the door it is on
  /// every [doorSettleGap]. True when it waited and the attempt of [run] is
  /// still the one up, so what the service holds about the door is fresh
  /// and still this attempt's. False at once with one door, through the
  /// backup network, and once the group has settled.
  Future<bool> _settleDoor(int run) async {
    if (onPsiphon || _doors.length < 2 || _groupState != _groupStarting) {
      return false;
    }
    _settlingRun = run;
    try {
      final deadline = DateTime.now().add(doorSettleLimit);
      while (_groupState == _groupStarting &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(doorSettleGap);
        if (run != _attemptRun || !isConnected) return false;
        await _readDoor();
        if (run != _attemptRun || !isConnected) return false;
      }
      return true;
    } finally {
      if (_settlingRun == run) _settlingRun = null;
    }
  }

  /// Where the "measured a success on this network today" marks live.
  static const baselineMarksKey = 'fortiva_success_baseline_days';

  /// How many networks keep a mark. Only today's are ever read, so this is
  /// a ceiling on a phone that meets many networks in one day.
  static const maxBaselineMarks = 20;

  /// Which network a baseline is remembered against: the transport and the
  /// carrier, the same two facts that decide whether a door works.
  static String _baselineKey(Map<String, dynamic> report) {
    final network = report['network']?.toString() ?? '?';
    final carrier =
        (report['carrier'] ?? report['sim_carrier'])?.toString() ?? '?';
    return '$network|$carrier';
  }

  static String _today() =>
      DateTime.now().toUtc().toIso8601String().split('T').first;

  /// True when this network has no measured success today.
  ///
  /// Never throws: a preferences read that fails must not cost the event.
  /// It answers false in that case, so a broken store means fewer probes
  /// rather than one on every connect.
  Future<bool> _baselineDue(Map<String, dynamic> report) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final seen = prefs.getStringList(baselineMarksKey) ?? const [];
      return !seen.contains('${_baselineKey(report)}@${_today()}');
    } catch (e) {
      debugPrint('VpnService: could not read baseline marks: $e');
      return false;
    }
  }

  /// Remember that this network was measured today. Capped, because a phone
  /// that meets many networks must not grow this without bound, and only
  /// today's marks are ever read.
  Future<void> _markBaselineTaken(Map<String, dynamic> report) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final today = _today();
      final seen = (prefs.getStringList(baselineMarksKey) ?? const [])
          .where((e) => e.endsWith('@$today'))
          .toList();
      seen.add('${_baselineKey(report)}@$today');
      while (seen.length > maxBaselineMarks) {
        seen.removeAt(0);
      }
      await prefs.setStringList(baselineMarksKey, seen);
    } catch (e) {
      debugPrint('VpnService: could not store baseline mark: $e');
    }
  }

  /// Diagnose and report a tunnel that went away without the user asking.
  ///
  /// A tunnel Android took the slot from ([dropReasonRevoked]) is filed as
  /// [dropReasonReplaced] when another app's VPN comes up within
  /// [slotTakerWait]: the user turned that app on. Otherwise they turned
  /// ours off in system settings. Up to 2.2.0 the platform told the two
  /// apart by taking the slot back, which tore the other app down: in the
  /// 30 days to 2026-10-21 it filed 1,077 drops on 271 phones as revoked
  /// and 1 as replaced.
  @visibleForTesting
  Future<void> reportDrop(
    String? host,
    String? uri,
    Duration? duration,
    String reason,
  ) async {
    _tellOutcome(VpnEventType.dropped);
    // Before the first await, for the reason given in reportVerifyFailure.
    final door = _currentDoor;
    final attemptId = _currentAttemptId;
    final strategy = _currentStrategy;
    final sample = _sampleFact();
    // On iOS, what the extension's record says about the tunnel: iOS's stop
    // code, its memory and when it last ran. Taken before the diagnosis,
    // while it is still this drop's.
    final end = _readsTunnelEnds ? _tunnelEnd('tunnelEnd') : null;
    // Asked beside the diagnosis, which takes seconds of its own.
    final replaced = reason == dropReasonRevoked ? _anotherVpnCameUp() : null;
    final diag = await diagnose(host, uri) ?? <String, dynamic>{};
    final why = replaced != null && await replaced
        ? dropReasonReplaced
        : reason;
    await _events.record(
      VpnEventType.dropped,
      door: door,
      attemptId: attemptId,
      strategy: strategy,
      serverHost: host,
      duration: duration,
      error: why,
      diag: {...diag, ...?await end, ...sample, 'drop_reason': why},
    );
  }

  /// How long after Android takes the slot another app's VPN may take to
  /// come up and still count as the app that took it. An app holds the slot
  /// before its VPN is up, and may connect to its own servers first.
  @visibleForTesting
  static Duration slotTakerWait = const Duration(seconds: 10);

  /// Whether another app's VPN comes up within [slotTakerWait].
  Future<bool> _anotherVpnCameUp() async {
    final until = DateTime.now().add(slotTakerWait);
    while (true) {
      if (await otherVpnUp()) return true;
      if (!DateTime.now().isBefore(until)) return false;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  /// Diagnose and report a connect failure. The tunnel never came up here,
  /// so unlike a verification failure there is nothing to tear down first.
  ///
  /// [native] is what the platform said about the failed start
  /// ([nativeStartFailure]): native_step and native_reason, added to the
  /// diag. The error stays the text the user saw, so counts by error do
  /// not move.
  @visibleForTesting
  Future<void> reportConnectFailure(
    String? host,
    String? uri,
    String reason, {
    Map<String, String> native = const {},
  }) async {
    // Before the first await, for the reason given in reportVerifyFailure.
    final move = _moveAttempt;
    final door = _currentDoor;
    final attemptId = _currentAttemptId;
    final strategy = _currentStrategy;
    final ready = _verdictReady;
    final since = _tapStartedAt;
    final shown = _failureShown;
    if (move) {
      // A failed dial of the move files no row and runs no diagnosis
      // ([moveDial]). What the platform kept about the start is taken all
      // the same, so the next failure does not read it.
      if (_readsTunnelEnds) unawaited(_takeStartFailure());
      _keepDiagnosis(null, reason, ready, since, native: native, shown: shown);
      return;
    }
    _tellOutcome(VpnEventType.connectFailed);
    // For the verdict only: nothing about it goes into the row.
    final interfaceBefore = _android && _interfaceFailedInTap;
    // On iOS, what the native side knows about the start that failed:
    // iOS's error code, whether the extension wrote a record for it, and
    // the core's build. Taken before the diagnosis, while it is still this
    // start's.
    final start = _readsTunnelEnds ? _takeStartFailure() : null;
    final diag = await diagnose(host, uri);
    // Awaited only when asked, and before the verdict, so the row is still
    // recorded in the same turn as the verdict, as before.
    final facts = start == null ? const <String, Object>{} : await start;
    _keepDiagnosis(
      diag,
      reason,
      ready,
      since,
      native: native,
      interfaceBefore: interfaceBefore,
      shown: shown,
    );
    await _events.record(
      VpnEventType.connectFailed,
      door: door,
      attemptId: attemptId,
      strategy: strategy,
      serverHost: host,
      error: reason,
      diag: native.isEmpty && facts.isEmpty
          ? diag
          : {...?diag, ...native, ...facts},
    );
  }

  /// Backstop for an attempt that reports nothing at all — a native crash, a
  /// killed daemon process, a lost broadcast. Without it the UI has no exit
  /// from "Connecting" but killing the app.
  void _armConnectWatchdog() {
    _cancelConnectWatchdog();
    final run = _attemptRun;
    _connectWatchdog = Timer(_startTimeout, () async {
      if (_status != VpnStatus.connecting) return;
      if (_awaitingPermission) {
        _armConnectWatchdog();
        return;
      }

      // The tunnel may well be up with only its broadcast lost, so ask the
      // platform directly before calling a live connection a failure.
      try {
        final native = await _methodChannel.invokeMethod<String>('getStatus');
        // Stopped or replaced while the platform answered: whatever it
        // says is about an attempt nobody is waiting for.
        if (run != _attemptRun) return;
        if (native == 'connected') {
          _cancelConnectWatchdog();
          _updateStatus(VpnStatus.connected);
          return;
        }
        // The dialog is open and its event was missed.
        if (native == 'awaiting_permission') {
          _awaitingPermission = true;
          _armConnectWatchdog();
          return;
        }
        if (native == 'connecting' &&
            _serviceEndsStarts &&
            !_watchdogWaitedForService) {
          _watchdogWaitedForService = true;
          _armConnectWatchdog();
          return;
        }
      } catch (_) {}

      if (run != _attemptRun || _status != VpnStatus.connecting) return;
      _failConnect('Could not start the tunnel. Try another location.');
      // Leave nothing half-started behind.
      _methodChannel
          .invokeMethod('disconnect', TunnelStop.failed.arguments)
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
    });
  }

  /// Connect to a VPN server.
  /// Dial [server].
  ///
  /// [attemptId] joins these events to the door checks that led here. The
  /// flow makes one id when the user taps and hands the same one to every
  /// step; a caller that dials directly leaves it null and gets a fresh id,
  /// because an attempt with no id cannot be read back at all.
  ///
  /// [standby] are other doors for the core to hold next to this one and
  /// move to when it fails. See StandbyDoors.
  ///
  /// [source] is where [server] came from, for the `src` of every event of
  /// this attempt. Null works it out from [server] ([LinkSource.of]); the
  /// connect flow names a community link it dialled as its fallback.
  ///
  /// [Server.psiphon] dials the backup network with the settings in force
  /// (PsiphonSettings), through the platform's `connectPsiphon`. Its start
  /// gets the network's own time to come up on top of the usual one, and
  /// its events name the server "psiphon" and no door.
  Future<void> connect(
    Server server, {
    String? attemptId,
    List<Server> standby = const [],
    LinkSource? source,
  }) async {
    // Read again after every wait below. A stop that lands in one of them
    // must not be followed by a dial.
    final run = ++_attemptRun;
    // This dial's alone: the next one may take the slot only if allowed
    // again.
    final takeSlot = _mayTakeSlot;
    _mayTakeSlot = false;
    _stoppedStartUntil = null;
    _stoppedBeforeVerified = false;
    // Cleared before the first wait below, so a caller waiting for a dead
    // tunnel to be replaced (StallRecovery) sees at once that it is being
    // replaced, and does not take down the new one while it comes up.
    final replacingStalled = _stall != null;
    _stall = null;
    _heldMove = null;
    // Before the teardown below, not after it: the user's wait starts at
    // the tap, and taking down a live tunnel first is part of it.
    _attemptClock = Stopwatch()..start();
    // Taken before the first wait, so a later dial's value is never read.
    _tapStartedAt = tapStarted ?? DateTime.now();
    tapStarted = null;
    _interfaceFailedInTap = interfaceFailedInTap;
    interfaceFailedInTap = false;
    _moveAttempt = moveDial;
    moveDial = false;
    _timeline.clear();
    _throughputTaken = false;
    _throughputTimer?.cancel();
    _throughputTimer = null;
    // Last attempt's diagnosis describes a server and a network that may
    // both have changed. Cleared here rather than on success, so a
    // failure never shows the reason the previous one failed.
    _forgetDiagnosis();

    // If already connected or verifying, disconnect old tunnel first
    if (_status == VpnStatus.connected ||
        _status == VpnStatus.connecting ||
        _isVerifying ||
        _isEnablingVpn) {
      // A verified tunnel moved to another server ends by the user's choice.
      // Recorded here, under its own door and attempt, because everything
      // below replaces them. An attempt still being verified has no
      // connected row to close, so it ends without one.
      // One found dead was reported as dropped already ([_reportStall]).
      if (_status == VpnStatus.connected &&
          !_isVerifying &&
          !_isEnablingVpn &&
          !replacingStalled) {
        unawaited(
          _events.record(
            VpnEventType.disconnected,
            door: _currentDoor,
            attemptId: _currentAttemptId,
            strategy: _currentStrategy,
            serverHost: _currentServerHost,
            duration: _currentConnection?.duration,
            diag: _sampleFact(),
          ),
        );
      }
      _isVerifying = false;
      _isEnablingVpn = false;
      // Connecting from before the teardown, so the platform's
      // "disconnected" for the old tunnel is the stale one _updateStatus
      // ignores. Still "connected" when it arrived, it was reported as a
      // drop with no reason: on 2026-10-03, 39 of 108 drops in two days were
      // users picking another server.
      _status = VpnStatus.connecting;
      try {
        await _methodChannel.invokeMethod(
          'disconnect',
          TunnelStop.restart.arguments,
        );
      } catch (_) {}
      // Brief pause to let the tunnel fully tear down
      await Future.delayed(const Duration(milliseconds: 500));
      if (run != _attemptRun) return;
    }

    // Clear previous states
    _errorMessage = null;
    _startFailure = const {};
    _errorNeedsVpnSettings = false;
    _permissionFailure = null;
    _failedOnPermission = false;
    _failedOnInterface = false;
    _lostSlot = false;
    _failedAfterUp = false;
    _cancelConnectWatchdog();
    final psiphon = server.isPsiphon ? _psiphon() : null;
    _startTimeout = psiphon == null
        ? _connectTimeout
        : psiphon.establishTimeout + psiphonStartSlack;
    _watchdogWaitedForService = false;
    _isVerifying = false;
    _isEnablingVpn = false;

    // Set connecting state immediately
    _userDisconnecting = false;
    _currentServerHost = _hostOf(server);
    // Dialled as the probes dial it, so the fragment the link carries is
    // in the strategy the reports record.
    final link = TlsFragment.apply(server.connectionUri);
    // The backup network has no link to diagnose or to keep.
    _currentUri = server.isPsiphon ? null : link;
    _currentDoor = server.door;
    _doors = [server, ...standby];
    _doorIndex = 0;
    _restoredDoorKey = null;
    _restoredServerId = null;
    _movesSeenUntil = 0;
    _switchReason = null;
    _groupState = null;
    _carriedUp = 0;
    _carriedDown = 0;
    _readDown = 0;
    _countDoorFromNow();
    _verifiedAt = null;
    _moves = 0;
    _failovers = 0;
    _currentAttemptId = attemptId ?? newAttemptId();
    _sample = _SessionSample(_SampleResult.notRun.wire);
    _communityHeld = false;
    _keptCommunity = const {};
    _keptShared = const {};
    _dialledSource = source ?? LinkSource.of(server);
    _currentStrategy = _dialledSource.strategy(server, link);
    _status = VpnStatus.connecting;
    _currentConnection = ConnectionInfo(
      startTime: DateTime.now(),
      serverId: server.id,
      serverName: server.name,
    );
    notifyListeners();
    _armConnectWatchdog();

    try {
      final cleanLink = _sendable(link);
      final alternates = [
        for (final door in standby)
          _sendable(TlsFragment.apply(door.connectionUri)),
      ];
      // The backend's own outbound of each door, in the order of the link
      // and then the alternates, "" for a door without one. Android dials
      // a door that has one with it (DoorOutbound). Left out when no door
      // has one, so such a connect is sent as before.
      final outbounds = [
        for (final door in [server, ...standby])
          DoorOutbounds.nativeFor(
                door.connectionUri,
                TlsFragment.apply(door.connectionUri),
              ) ??
              '',
      ];

      // The kept record names the tunnel before this one, which is gone or
      // going. It is removed before the connect goes out, and this tunnel's
      // "connected" creates it again ([_saveConnectionInfo]). When it was
      // kept, an app reopened over this tunnel before its "connected"
      // reached the app put back the old attempt as verified, and told the
      // tunnel service to beat for it. Nothing else removes it here: the
      // old tunnel's "disconnected" is ignored while connecting, and a
      // tunnel that ended while the window was closed leaves its record.
      await _clearConnectionInfo();
      final prefs = await SharedPreferences.getInstance();
      // The DNS screen's resolvers, without one the tunnel's core would
      // refuse, so an older build's saved text cannot fail every start.
      final remoteDns = CoreResolvers.usable(
        prefs.getString('pref_remote_dns'),
      ).join(',');
      final blockAdult = BlockAdult.isOn(prefs);
      final directCountry = DirectCountry.of(prefs);
      // The network's server list, when the phone has the one the
      // settings name. Without it the network starts as it always has.
      final entries = psiphon == null ? null : await _psiphonEntries(psiphon);
      if (run != _attemptRun) return;
      // How the tunnel's process reads its byte counters this session, as
      // the backend set it. Zero when it set none, which turns the readings
      // off, so a value from an earlier connect never lingers there.
      final readings = ConnectionData.current;
      final readingsOn = readings.sessionReadings;
      final session = {
        'session_sample_ms': readingsOn
            ? readings.sessionSample!.inMilliseconds
            : 0,
        'session_stall_ms': readingsOn
            ? readings.stallAfter!.inMilliseconds
            : 0,
        'session_busy_bytes': readingsOn ? readings.busyBytes : 0,
      };
      if (server.isPsiphon && psiphon == null) {
        // The backend turned the network off between the decision to dial
        // it and the dial.
        _failConnect('The backup network is off.');
        return;
      }

      try {
        if (psiphon != null) {
          await _methodChannel.invokeMethod('connectPsiphon', {
            'config': psiphon.tunnelConfig,
            'establish_timeout_ms': psiphon.establishTimeout.inMilliseconds,
            'server_entries_file': ?entries,
            'take_slot': takeSlot,
            // Left out while it is off, which the platform reads as off, so
            // such a connect is sent as before.
            if (blockAdult) BlockAdult.argument: true,
            // Left out while it is off, as block_adult is.
            DirectCountry.argument: ?directCountry,
            ...session,
          });
        } else {
          await _methodChannel.invokeMethod('connect', {
            'link': cleanLink,
            if (alternates.isNotEmpty) 'alternates': alternates,
            // The server each door sends traffic out from, in the order of the
            // link and then the alternates. A failover in the core prefers a
            // door on the server it is leaving, so the address the user's
            // traffic leaves from does not change when it does not have to.
            // Empty for a door that is not on one of our servers.
            if (alternates.isNotEmpty)
              'exits': [
                for (final door in [server, ...standby])
                  door.serverId?.toString() ?? '',
              ],
            // The backend's penalty for each door, in the same order. The core
            // adds it to the door's score, so a door that answers its probes
            // fast and then fails in the middle of sessions stops winning on
            // its probes alone. Left out when no door has one. A shared link
            // held behind our doors ranks behind them ([penaltyIn]).
            if (alternates.isNotEmpty &&
                [server, ...standby].any((door) => penaltyIn(server, door) > 0))
              'penalties': [
                for (final door in [server, ...standby])
                  penaltyIn(server, door),
              ],
            if (outbounds.any((o) => o.isNotEmpty)) 'doorOutbounds': outbounds,
            // Our own doors held behind a community link, by position in
            // the link and then the alternates (StandbyDoors.ownBehind).
            // The core ranks every other door behind them, so it moves
            // back to one of ours once it opens, and the tunnel's process
            // asks it to check them again every move_back_every_s.
            ..._moveBackArgs(server, standby),
            if (remoteDns.isNotEmpty) 'dns': remoteDns,
            if (blockAdult) BlockAdult.argument: true,
            DirectCountry.argument: ?directCountry,
            'take_slot': takeSlot,
            ...session,
          });
        }
      } finally {
        // From here a "failed" can be this attempt's own.
        if (run == _attemptRun) _dropFailedUntilDialled = false;
        // The call returns once the user has answered the dialog. The start
        // gets its full time from here, not what was left of it before.
        if (_awaitingPermission && run == _attemptRun) {
          _awaitingPermission = false;
          if (_status == VpnStatus.connecting) _armConnectWatchdog();
          notifyListeners();
        }
      }

      // Flow: connect (proxy-only) → "connected" → _verifyTraffic → enableVpn → "connected" → done
    } on PlatformException catch (e) {
      // A superseded request belongs to an attempt the user already replaced —
      // failing here would clobber the state of the attempt still in flight.
      if (e.code == 'PERMISSION_SUPERSEDED') return;
      // Stopped by the user or replaced while the platform answered. A
      // failure of an attempt the user ended is not shown and not reported.
      if (run != _attemptRun) return;

      _cancelConnectWatchdog();
      // The platform's own text, for whatever only asks whether there is
      // an error. A permission stop is said on screen from
      // [permissionFailure], in the user's language.
      _errorMessage = e.message ?? 'Connection failed';
      _permissionFailure = PermissionFailure.fromPlatform(e.code, e.details);
      _errorNeedsVpnSettings = _needsVpnSettings(e.code);
      _failedOnPermission = _isPermissionError(e.code);
      unawaited(reportConnectFailure(_currentServerHost, _currentUri, e.code));
      _status = VpnStatus.error;
      _currentConnection = null;
      _isVerifying = false;
      _isEnablingVpn = false;
      notifyListeners();
      // Permission outcomes are already surfaced through errorMessage, and
      // every caller fires connect() without awaiting it.
      if (!_isPermissionError(e.code)) rethrow;
    } catch (e) {
      if (run != _attemptRun) return;
      _cancelConnectWatchdog();
      _errorMessage = 'Unexpected error: $e';
      unawaited(
        reportConnectFailure(
          _currentServerHost,
          _currentUri,
          'Unexpected error: $e',
        ),
      );
      _status = VpnStatus.error;
      _currentConnection = null;
      _isVerifying = false;
      _isEnablingVpn = false;
      notifyListeners();
      rethrow;
    }
  }

  /// Keeps the setting to block adult content, and tells the platform where
  /// a start without the app reads it: on Android the tile, the widget and
  /// always-on; on iOS the connect map stored in the VPN configuration,
  /// which a start from the Settings app or by iOS reads
  /// (TunnelManager.setBlockAdult). The desktop core is started by the app
  /// alone, so it is not told. A tunnel that is up keeps what it was
  /// started with: the caller connects again (reconnect, in
  /// dial_server.dart).
  Future<void> setBlockAdult(bool on) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(BlockAdult.prefKey, on);
    if (!BlockAdult.platformKeeps) return;
    try {
      await _methodChannel.invokeMethod('setBlockAdult', {'on': on});
    } catch (e) {
      // The next connect carries it.
      debugPrint('VpnService: the platform was not told of the setting ($e)');
    }
  }

  /// Keeps the setting "a country's sites without the VPN" ([code] in any
  /// case, null for off), and tells the platform where a start without
  /// the app reads it, as [setBlockAdult] does. A tunnel that is up keeps
  /// what it was started with: the caller connects again.
  Future<void> setDirectCountry(String? code) async {
    final country = DirectCountry.normal(code);
    final prefs = await SharedPreferences.getInstance();
    if (country == null) {
      await prefs.remove(DirectCountry.prefKey);
    } else {
      await prefs.setString(DirectCountry.prefKey, country);
    }
    if (!DirectCountry.platformKeeps) return;
    try {
      await _methodChannel.invokeMethod('setDirectCountry', {
        'country': country,
      });
    } catch (e) {
      // The next connect carries it.
      debugPrint('VpnService: the platform was not told of the setting ($e)');
    }
  }

  static bool _isPermissionError(String code) =>
      code == 'PERMISSION_DENIED' ||
      code == 'PERMISSION_BLOCKED' ||
      code == 'PERMISSION_UNAVAILABLE' ||
      code == 'PERMISSION_GRANTED_NO_LINK';

  static bool _needsVpnSettings(String code) =>
      code == 'PERMISSION_BLOCKED' || code == 'PERMISSION_UNAVAILABLE';

  String? _privateDnsHost;

  /// The provider Android's Private DNS is set to, when name lookups fail
  /// through it while the tunnel is up. Null when Private DNS is off or
  /// automatic, when lookups work, or when the platform will not say.
  ///
  /// Android keeps asking that provider while the tunnel is up. Most
  /// providers answer through the tunnel and need nothing from the user.
  /// Some providers in Iran answer only phones inside Iran, and then every
  /// lookup fails; only in that case does the home screen ask the user to
  /// change the setting.
  String? get privateDnsHost => _privateDnsHost;

  /// Check the Private DNS setting and whether lookups work. Never throws.
  ///
  /// Only Android answers; elsewhere the call fails and the warning stays
  /// off.
  Future<void> checkPrivateDns() async {
    String? host;
    try {
      host = await _methodChannel.invokeMethod<String>('privateDns');
    } catch (_) {
      // An older native side, or a platform that would not say. Leave the
      // warning off rather than guess.
      host = null;
    }
    if (host != null && host.trim().isEmpty) host = null;
    if (host == _privateDnsHost) return;
    _privateDnsHost = host;
    notifyListeners();
  }

  /// Open the system network settings, where Private DNS lives.
  Future<bool> openNetworkSettings() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _methodChannel.invokeMethod<bool>('openNetworkSettings') ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Open the system VPN screen. Returns false when the device has no such
  /// screen to open, so the caller can leave the message as the only guidance.
  Future<bool> openVpnSettings() => openSystemVpnSettings();

  /// Whether the error bar may offer [openVpnSettings]. Not on iOS, where
  /// an app cannot open the VPN page of the Settings app, so the button
  /// would do nothing. There the bar offers Try again, which asks iOS for
  /// the VPN configuration again.
  static bool get offersVpnSettings =>
      defaultTargetPlatform != TargetPlatform.iOS;

  /// [openVpnSettings] with no service, for the Settings row about Android's
  /// own block of connections without a VPN (KillSwitchStatus).
  static Future<bool> openSystemVpnSettings() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _methodChannel.invokeMethod<bool>('openVpnSettings') ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Take the tunnel down, or stop the attempt that is bringing it up.
  ///
  /// This is the user's stop, and it works from every state a connect can
  /// be in: the dial still on its way to the platform, a start the platform
  /// has not confirmed, a tunnel up and still being verified, or one that
  /// is verified. The screen shows "Disconnecting" from this call on. What
  /// the attempt still has in flight gives up (see [_attemptRun]), and
  /// nothing it reports afterwards is shown as a connection or a failure.
  ///
  /// The platform hears why: [TunnelStop.user], or what [stopFor] gave.
  Future<void> disconnect() async {
    final reason = _nextStop ?? TunnelStop.user;
    _nextStop = null;
    if (_status == VpnStatus.error) return _dropFailure(reason);
    if (_status == VpnStatus.disconnecting) {
      // Already stopping. Asking the platform again costs nothing.
      return _stopPlatform(reason);
    }
    if (!_status.isActive && !_isVerifying && !_isEnablingVpn) return;
    _lastStop = reason;

    final run = ++_attemptRun;
    final starting = _status == VpnStatus.connecting || _isEnablingVpn;
    _stoppedBeforeVerified = starting || _isVerifying;
    // The platform has not confirmed the start, so it may still finish it.
    if (starting) {
      _stoppedStartUntil = DateTime.now().add(_holdAfterStop);
      _stopAnswered = false;
      _dropFailedUntilDialled = true;
    }
    _awaitingPermission = false;
    try {
      _userDisconnecting = true;
      _cancelConnectWatchdog();
      _isVerifying = false;
      _isEnablingVpn = false;
      _updateStatus(VpnStatus.disconnecting);
      // Safety: if native doesn't send "disconnected" within 4s, force it.
      // Armed before the platform is asked, so a call that never returns
      // cannot leave the screen on "Disconnecting".
      Future.delayed(const Duration(seconds: 4), () {
        if (!_disposed &&
            run == _attemptRun &&
            _status == VpnStatus.disconnecting) {
          _status = VpnStatus.disconnected;
          _currentConnection = null;
          notifyListeners();
        }
      });
      await _methodChannel.invokeMethod('disconnect', reason.arguments);
      if (run == _attemptRun) _stopAnswered = true;
    } on PlatformException catch (e) {
      _errorMessage = e.message ?? 'Disconnection failed';
      _permissionFailure = null;
      _updateStatus(VpnStatus.error);
      rethrow;
    }
  }

  /// A stop while the status is a failure. A failed door leaves it there
  /// while the connect flow moves on to the next door. The user ended the
  /// search, so the failure is no longer the result to show. It was
  /// reported when it happened.
  Future<void> _dropFailure(TunnelStop reason) async {
    _attemptRun++;
    _errorMessage = null;
    _errorNeedsVpnSettings = false;
    _permissionFailure = null;
    _forgetDiagnosis();
    _status = VpnStatus.disconnected;
    _currentConnection = null;
    notifyListeners();
    // A failed attempt has already been taken down. A stop still makes
    // sure, because a half-started tunnel would hold the phone's routes.
    await _stopPlatform(reason);
  }

  /// Take the tunnel down for [reason], as [disconnect] does for the
  /// person's own stop. A stand-in that overrides [disconnect] still gets
  /// the call.
  Future<void> stopFor(TunnelStop reason) {
    _nextStop = reason;
    return disconnect();
  }

  /// Get current connection duration
  Duration? get connectionDuration {
    if (_currentConnection == null || !isConnected) return null;
    return _currentConnection!.duration;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_statusUpdates?.cancel());
    _statusUpdates = null;
    _cancelConnectWatchdog();
    _stallWatch.dispose();
    _heartbeat?.cancel();
    _heartbeat = null;
    _throughputTimer?.cancel();
    _throughputTimer = null;
    _stopRunRetry();
    super.dispose();
  }

  /// Clear error message
  void clearError() {
    _errorMessage = null;
    _errorNeedsVpnSettings = false;
    _permissionFailure = null;
    _forgetDiagnosis();
    if (_status == VpnStatus.error) {
      _updateStatus(VpnStatus.disconnected);
    }
    notifyListeners();
  }

  // --- Persistence helpers ---

  static const _prefServerId = 'vpn_connected_server_id';
  static const _prefServerName = 'vpn_connected_server_name';
  static const _prefStartTime = 'vpn_connected_start_time';

  /// The attempt behind the tunnel, as JSON: its id, the door in use and
  /// its position, the dialling strategy, the server host and link, when it
  /// was verified, and its moves. Without it a reopened app sent every
  /// heartbeat with no door, attempt or strategy.
  static const _prefAttempt = 'vpn_connected_attempt';

  /// The tunnel the record above is for, as the platform names it
  /// ([_platformRun]). A tunnel started without the app, from the quick
  /// settings tile, the widget or always-on, saves no record, so the keeper
  /// and an app reopened over a tunnel use the record only for the tunnel
  /// it names (SavedTunnel.isFor). Before 2.9.0 they sent the heartbeats of
  /// such a tunnel under the earlier tunnel's attempt, with a length from
  /// that tunnel's start, and the Home screen counted from there.
  static const _prefRun = 'vpn_connected_run';

  /// The key [_prefRun] is kept under, also read by the keeper.
  static const runKey = _prefRun;

  /// The tunnel the session is for ([_prefRun]): read when this app's
  /// connect comes up, or put back with the session.
  String? _tunnelRun;

  /// True while the run of this app's own connect is not known: the read
  /// at "connected" failed, took more than 5 s, or came before the tunnel's
  /// process kept the run, as when the quick settings tile asked how the
  /// tunnel was during the connect. Every later save of the session reads
  /// it again until it is known: the save once the traffic is verified,
  /// the tunnel's own "connected", which comes after the run is kept, a
  /// door move, and the saves of [_runRetry]. Without it the record named
  /// no run, and the keeper and a reopened app took the app's own session
  /// for an earlier build's.
  bool _runUnknown = false;

  /// How long after a save that left the run unknown the app saves the
  /// record again, which reads the run ([_runRetry]), and how many such
  /// saves a session gets.
  static const runRetryDelay = Duration(seconds: 20);
  static const runRetries = 6;
  final Duration _runRetryAfter;

  /// Saves the record again a little later while the run is not known
  /// after a save ([_runUnknown]). The tunnel's side answers the read on
  /// one thread, shared with the status and network reads, and a busy
  /// phone can hold that thread for more than 5 s while the VPN network
  /// comes up. Then the read at the connect and the read at the save once
  /// the traffic is verified, about 2 s later, both fail. On a server with
  /// one door nothing else saves the record in the session, so it kept no
  /// run until the tunnel went down.
  Timer? _runRetry;

  /// Saves left to [_runRetry] in this session.
  int _runRetriesLeft = 0;

  void _retryRunRead() {
    if (_disposed || !isConnected) return;
    if (_runRetry != null || _runRetriesLeft <= 0) return;
    _runRetriesLeft--;
    _runRetry = Timer(_runRetryAfter, () {
      _runRetry = null;
      if (_runUnknown && isConnected) {
        unawaited(_saveConnectionInfo(onlyIfKept: true));
      }
    });
  }

  /// Stops [_runRetry] once the tunnel is not up. Called on every
  /// notification, like [_syncHeartbeat], so no state change leaves it
  /// reading for a tunnel that is down.
  void _syncRunRetry() {
    if (isConnected) return;
    _stopRunRetry();
  }

  void _stopRunRetry() {
    _runRetry?.cancel();
    _runRetry = null;
  }

  /// The tunnel up now, as the platform names it: on Android when it began
  /// (TunnelEnds.runId), which the tunnel's process keeps before it says the
  /// tunnel is up. The run is null when the platform keeps none for a
  /// tunnel that runs. [read] is false when there was no answer: on other
  /// platforms, which never ask, on an error, and after 5 s.
  Future<({bool read, String? run})> _platformRun() async {
    if (!_android) return (read: false, run: null);
    try {
      final run = await _methodChannel
          .invokeMethod<String>('tunnelRun')
          .timeout(const Duration(seconds: 5));
      return (read: true, run: run);
    } catch (e) {
      debugPrint('VpnService: tunnelRun: ${e.runtimeType}');
      return (read: false, run: null);
    }
  }

  /// Keeps the connection for an app reopened over this tunnel.
  ///
  /// With [onlyIfKept] it only updates a record that is still there. That
  /// is every save in the middle of a session: deleting the account removes
  /// the record while the tunnel can stay up, and a door move after that
  /// must not write the deleted account's link and attempt back. Only the
  /// tunnel coming up creates the record.
  Future<void> _saveConnectionInfo({bool onlyIfKept = false}) async {
    // Read once: a tunnel that drops while prefs load clears the field, and
    // reading it again after the await threw.
    final connection = _currentConnection;
    if (connection == null) return;
    if (_android && !onlyIfKept) {
      // The record is made when this app's connect comes up, and it names
      // that tunnel. Not known until a read finds it ([_runUnknown]).
      _tunnelRun = null;
      _runUnknown = true;
      _stopRunRetry();
      _runRetriesLeft = runRetries;
    }
    if (_android && _runUnknown) {
      // A tunnel that went down or was replaced meanwhile keeps no record.
      // A read with no run leaves the one a later read found.
      final read = await _platformRun();
      if (!identical(_currentConnection, connection)) return;
      if (read.run != null) {
        _tunnelRun = read.run;
        _runUnknown = false;
      }
    }
    final attempt = _attemptFacts();
    final run = _tunnelRun;
    final prefs = await SharedPreferences.getInstance();
    if (onlyIfKept && !prefs.containsKey(_prefServerId)) return;
    // Started together, with no await between the check and the writes, so
    // a deletion cannot land between them and lose half of its removals.
    await Future.wait([
      prefs.setString(_prefServerId, connection.serverId),
      prefs.setString(_prefServerName, connection.serverName),
      prefs.setString(_prefStartTime, connection.startTime.toIso8601String()),
      prefs.setString(_prefAttempt, jsonEncode(attempt)),
      if (run != null)
        prefs.setString(_prefRun, run)
      else
        prefs.remove(_prefRun),
    ]);
    // Still not known: saved again a little later, which reads it.
    if (_android && _runUnknown) _retryRunRead();
    // The same facts for the tunnel service's heartbeats, once the window
    // is closed.
    await _reportAs();
  }

  /// On Windows and macOS, tells the tunnel service the attempt behind a
  /// tunnel whose traffic was verified, so that it sends this app's
  /// heartbeats once the window is closed (DesktopTunnel.reportAs, which
  /// adds the device and the backend). Sent again on every change of the
  /// attempt's facts, which [_saveConnectionInfo] keeps, and by an app
  /// reopened over a tunnel verified before ([_restoreConnectionInfo]), but
  /// not for a tunnel found dead ([_stalled]). Never throws.
  Future<void> _reportAs() async {
    final connection = _currentConnection;
    final verified = _verifiedAt;
    if (!_reportsToService ||
        connection == null ||
        verified == null ||
        _isVerifying ||
        _stall != null) {
      return;
    }
    await _tellService({
      'attemptId': ?_currentAttemptId,
      'door': ?_currentDoor,
      'strategy': ?_currentStrategy,
      'serverHost': ?_currentServerHost,
      'connectedMs': connection.startTime.millisecondsSinceEpoch,
      'verifiedMs': verified.millisecondsSinceEpoch,
      'moves': _moves,
      'failovers': _failovers,
    });
  }

  /// "reportAs" with [attempt]; with none, the service forgets whom its
  /// heartbeats are for.
  Future<void> _tellService(Map<String, Object?>? attempt) async {
    try {
      await _methodChannel.invokeMethod<void>('reportAs', attempt);
    } catch (e) {
      debugPrint('VpnService: reportAs failed (${e.runtimeType})');
    }
  }

  /// The person turned sharing connection diagnostics on or off. The
  /// tunnel service beats for this app only while it is on: off, it
  /// forgets whom for at once; on again, it hears it for a tunnel that is
  /// up, unless the account was deleted meanwhile.
  Future<void> sharingChanged(bool on) async {
    if (!_reportsToService) return;
    if (on) {
      await _saveConnectionInfo(onlyIfKept: true);
    } else {
      await _tellService(null);
    }
  }

  Map<String, dynamic> _attemptFacts() => {
    'attempt_id': ?_currentAttemptId,
    'door': ?_currentDoor,
    'door_key': ?activeDoorKey,
    'server_id': ?_doorServerId,
    'door_index': _doorIndex,
    'door_base': ?_doorBase,
    'strategy': ?_currentStrategy,
    'server_host': ?_currentServerHost,
    'link': ?_currentUri,
    'verified_at': ?_verifiedAt?.toUtc().toIso8601String(),
    'moves': _moves,
    'failovers': _failovers,
    ..._sampleFact(),
    if (_communityHeld || _doors.any((d) => d.isCommunity))
      'community_held': true,
    if (_communityDoors().isNotEmpty)
      'community_doors': [
        for (final e in _communityDoors().entries)
          {'at': e.key, 'id': e.value.id, 'uri': e.value.connectionUri},
      ],
    if (_sharedHeldWithOwn().isNotEmpty)
      'shared_doors': (_sharedHeldWithOwn().toList()..sort()),
  };

  /// The positions of the shared links among the doors, community or
  /// official, when the doors hold one of this device's own doors too:
  /// from the doors when the app has them, else what the attempt kept.
  /// Empty otherwise. The backup network is no shared link here.
  Set<int> _sharedHeldWithOwn() {
    if (_doors.isEmpty) return _keptShared;
    if (!_doors.any((d) => d.isDedicated)) return const {};
    return {
      for (var i = 0; i < _doors.length; i++)
        if (!_doors[i].isDedicated && !_doors[i].isPsiphon) i,
    };
  }

  /// [_attemptFacts]' shared_doors read back. Anything that is not a
  /// position is left out.
  static Set<int> _readPositions(Object? raw) {
    if (raw is! List) return const {};
    return {
      for (final at in raw)
        if (at is int && at >= 0) at,
    };
  }

  /// The community links among the doors, by position: from the doors
  /// when the app has them, else what the attempt kept.
  Map<int, Server> _communityDoors() {
    if (_doors.isEmpty) return _keptCommunity;
    return {
      for (var i = 0; i < _doors.length; i++)
        if (_doors[i].isCommunity) i: _doors[i],
    };
  }

  /// [_attemptFacts]' community_doors read back. A row that does not read
  /// as a community link at a position is left out.
  static Map<int, Server> _readCommunityDoors(Object? raw) {
    if (raw is! List) return const {};
    final out = <int, Server>{};
    for (final row in raw) {
      if (row is! Map) continue;
      final at = row['at'];
      final id = row['id'];
      final uri = row['uri'];
      if (at is! int || at < 0 || id is! String || uri is! String) continue;
      if (!id.startsWith(Server.communityIdPrefix) || uri.isEmpty) continue;
      final index = int.tryParse(id.substring(Server.communityIdPrefix.length));
      if (index == null || index < 0) continue;
      out[at] = Server.fromConnectionUri(uri, index: index);
    }
    return out;
  }

  Future<void> _restoreConnectionInfo() async {
    if (_currentConnection != null) return; // already set
    // Which tunnel is up, read before the record: a connect or a stop
    // during the read replaces or removes the record, and is seen below.
    var current = (read: false, run: null as String?);
    if (_android) {
      current = await _platformRun();
      if (_disposed || _currentConnection != null) return;
    }
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString(_prefServerId);
    final name = prefs.getString(_prefServerName);
    final startStr = prefs.getString(_prefStartTime);
    if (id != null && name != null && startStr != null) {
      final saved = prefs.getString(_prefRun);
      // Started from the tile, the widget or always-on after the tunnel the
      // record is for: its start and attempt are not this tunnel's. The
      // app then has no session, as when nothing was saved. Its beats carry
      // no attempt and no length, and the Home screen shows no start.
      //
      // So is a tunnel up that has no run kept yet. The tunnel's process
      // keeps the run only after Android has made the tunnel, and an app
      // opened in between hears "connected" before it. A run kept by a
      // process that is gone, as after a restart, reads as none
      // (TunnelEnds.runId). Only a read with no answer leaves the record
      // used as before.
      final notKept = current.read && current.run == null;
      if (notKept || !SavedTunnel.isFor(saved: saved, current: current.run)) {
        debugPrint('VpnService: the saved session is an earlier tunnel\'s');
        return;
      }
      _tunnelRun = saved;
      _runUnknown = false;
      _currentConnection = ConnectionInfo(
        startTime: DateTime.tryParse(startStr) ?? DateTime.now(),
        serverId: id,
        serverName: name,
      );
      // The door put back is the one the app last knew. The core may have
      // left it while the app was closed, so it is read at once, before a
      // drop or a beat can name it. Otherwise the first read could come
      // from the speed sample or the first beat, minutes later.
      //
      // Then the tunnel service hears whom its heartbeats are for again,
      // with that door. It may have none for this tunnel: the app that
      // found it dead told it to forget them, and the tunnel carried again
      // before the window was closed. Without them it sends no beats once
      // the window is closed again.
      if (_restoreAttempt(prefs.getString(_prefAttempt))) {
        unawaited(_readDoor().then((_) => _reportAs()));
        // Out of the record too: the next launch does not hear of that end.
        if (_savedTunnelEnded) {
          unawaited(_saveConnectionInfo(onlyIfKept: true));
        }
      }
    }
  }

  /// Forgets the attempt of a tunnel that went down while this run of the
  /// app was there: its id, and when it was verified and how often it
  /// moved, which a beat of the next tunnel would carry. Before 2.9.0 the
  /// beats of a tunnel started next from the tile, the widget or always-on
  /// went out under that attempt. The doors stay: they are the settings
  /// such a start dials again.
  void _forgetEndedAttempt() {
    _currentAttemptId = null;
    _verifiedAt = null;
    _moves = 0;
    _failovers = 0;
  }

  /// Puts back what [_attemptFacts] kept, when this run of the app has no
  /// attempt of its own. True when it did. The doors themselves are not
  /// kept, so moves made after the reopen are not followed (see
  /// [_followDoor]).
  bool _restoreAttempt(String? saved) {
    if (saved == null || _currentAttemptId != null) return false;
    Map<String, dynamic> facts;
    try {
      final decoded = jsonDecode(saved);
      if (decoded is! Map<String, dynamic>) return false;
      facts = decoded;
    } catch (_) {
      return false;
    }
    String? text(String key) => facts[key] is String ? facts[key] : null;
    int whole(String key) => facts[key] is int ? facts[key] : 0;
    final strategy = facts['strategy'];
    _currentAttemptId = text('attempt_id');
    _currentDoor = text('door');
    _restoredDoorKey = text('door_key');
    _restoredServerId = Server.backendId(facts['server_id']);
    _doorIndex = whole('door_index');
    _doorBase = facts['door_base'] is int ? facts['door_base'] : null;
    _currentStrategy = strategy is Map<String, dynamic> ? strategy : null;
    _currentServerHost = text('server_host');
    _currentUri = text('link');
    _verifiedAt = DateTime.tryParse(text('verified_at') ?? '');
    _moves = whole('moves');
    _failovers = whole('failovers');
    _sample = _SessionSample(_savedTunnelEnded ? null : text('sample'));
    _communityHeld = facts['community_held'] == true;
    _keptCommunity = _readCommunityDoors(facts['community_doors']);
    _keptShared = _readPositions(facts['shared_doors']);
    return true;
  }

  Future<void> _clearConnectionInfo() async {
    _tunnelRun = null;
    _runUnknown = false;
    _stopRunRetry();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefServerId);
    await prefs.remove(_prefServerName);
    await prefs.remove(_prefStartTime);
    await prefs.remove(_prefAttempt);
    await prefs.remove(_prefRun);
  }
}

/// What came of one throughput sample (VpnService._sampleThroughput).
enum _SampleResult {
  /// Data came back through the tunnel.
  passed('passed'),

  /// The sample ran through the tunnel and brought nothing back.
  failed('failed'),

  /// The page answered with another status than 200, which says nothing
  /// about the tunnel.
  refused('refused'),

  /// No sample was taken, or it could not be.
  notRun('not_run');

  const _SampleResult(this.wire);

  /// As the backend reads it, in `sample`.
  final String wire;
}

/// What the throughput sample of one session said (VpnService._sample).
class _SessionSample {
  _SessionSample([this.word]);

  /// A [_SampleResult.wire], or null when the app cannot tell.
  String? word;

  /// Whether the session has a result already.
  bool get taken => word != null && word != _SampleResult.notRun.wire;
}

/// One move between doors, as the core recorded it.
class _DoorMove {
  const _DoorMove({
    required this.from,
    required this.to,
    required this.reason,
    required this.at,
  });

  /// Positions in the doors the tunnel was given.
  final int from;
  final int to;

  /// The core's word for why: `failover`, `faster`, `recovered`...
  final String? reason;

  final DateTime at;
}

/// One reading of the counters (VpnService._readStalled): what the tunnel
/// carried since the last one, the network the phone is on, and whether the
/// app's own traffic may be in it (VpnService._ownTraffic).
typedef _Reading = ({TunnelCounts counts, String? network, bool own});

/// A finding whose move to another door waits for the app to come to the
/// front (VpnService._holdsMove, VpnService.checkStall).
class _HeldMove {
  _HeldMove(this.finding, {required this.dead, required this.attempt});

  final StallFinding finding;

  /// True for a finding that called the tunnel dead (VpnService.onStall),
  /// false for a throttle finding (VpnService.onThrottle).
  final bool dead;

  /// The attempt the finding was made on.
  final String? attempt;

  /// For a dead tunnel: whether the user was told in the keeper's
  /// notification (VpnService._tellHeld), or is being told now.
  bool told = false;

  /// For a dead tunnel: the asks in a row that told nothing because the
  /// phone showed no sign it was online (Keeper.offlineSkipsKey).
  int offlineSkips = 0;
}
