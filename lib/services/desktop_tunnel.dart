import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:win32_registry/win32_registry.dart';

import '../api/api_client.dart';
import '../api/api_routes.dart';
import '../api/device_service.dart';
import '../utils/core_resolvers.dart';
import 'block_adult.dart';
import 'direct_country.dart';
import 'mac_daemon.dart';
import 'tunnel_channels.dart';
import 'tunnel_pipe.dart';
import 'vpn_event_reporter.dart';

/// The desktop clients' side of the tunnel service (windows/core): a Windows
/// service on Windows, a launchd daemon on macOS.
///
/// The rest of the app reaches the tunnel through the method channel
/// [TunnelChannels.methodName] and the event channel
/// [TunnelChannels.statusName], whose native code Android and iOS
/// register. The desktops have no native tunnel code of their own: the
/// tunnel is a separate process that runs with the rights a tunnel needs.
/// [method] and [status] are those two channels in name only. They answer
/// here, in the shapes the mobile platforms answer in, by calling the
/// service over its pipe or socket, so nothing that uses the channels needs
/// to know which platform it is on.
class DesktopTunnel {
  DesktopTunnel({
    TunnelPipe? pipe,
    Future<Object?> Function()? installId,
    Future<Object?> Function(int bytes, int capMs)? throughputSample,
    MacDaemon? daemon,
    @visibleForTesting Future<bool> Function()? sharing,
    @visibleForTesting Future<Map<String, Object?>> Function()? reportingAs,
    @visibleForTesting this.retryDelay = const Duration(seconds: 2),
    @visibleForTesting this.daemonStartWait = const Duration(seconds: 8),
    @visibleForTesting this.settingsEvery = const Duration(minutes: 2),
  }) : _client = TunnelClient(pipe ?? const NamedPipe()),
       _installId = installId ?? _machineGuid,
       _throughputSample = throughputSample ?? _download,
       _daemon = daemon,
       _sharing = sharing ?? _sharingOn,
       _reportingAs = reportingAs ?? _thisDevice;

  /// The app's tunnel: the Windows service's pipe, or the macOS daemon's
  /// socket with the daemon itself to add when it is not there yet.
  static final instance = Platform.isMacOS
      ? DesktopTunnel(
          pipe: const UnixSocketPipe(macSocket),
          installId: _platformUuid,
          daemon: const MacDaemon(),
        )
      : DesktopTunnel();

  /// The macOS daemon's socket (windows/core/internal/control/listen_darwin.go).
  static const macSocket = '/var/run/fortiva-tunnel.sock';

  /// The code a connect fails with on macOS while the person has not
  /// allowed the daemon yet. The app has opened System Settings for them.
  static const approvalCode = 'SERVICE_APPROVAL';

  /// The code the service refuses a request with when it cannot read it,
  /// such as one with a field it does not have
  /// (windows/core/internal/control/protocol.go).
  static const badRequestCode = 'BAD_REQUEST';

  final TunnelClient _client;
  final Future<Object?> Function() _installId;
  final Future<Object?> Function(int bytes, int capMs) _throughputSample;

  /// Whether the person shares connection diagnostics, and whom the
  /// service's heartbeats are for besides the attempt ([reportAs]).
  final Future<bool> Function() _sharing;
  final Future<Map<String, Object?>> Function() _reportingAs;

  /// The macOS daemon, null on Windows, where the installer adds the
  /// service.
  final MacDaemon? _daemon;

  /// How long the status stream waits before asking a service that did not
  /// answer again.
  final Duration retryDelay;

  /// How long a connect waits for a daemon launchd has just been allowed
  /// to start.
  final Duration daemonStartWait;

  /// System Settings opens at most once in this time. Door checks run in
  /// the background too, and each would otherwise open it again.
  final Duration settingsEvery;
  DateTime? _settingsOpened;

  late final MethodChannel method = _TunnelMethodChannel(this);
  late final EventChannel status = _TunnelStatusChannel(this);

  /// Answers one call of the method channel.
  Future<Object?> invoke(String method, Object? arguments) async {
    final args = arguments is Map ? arguments : const {};
    try {
      switch (method) {
        case 'connect':
          await _withService(
            () => _client.call(
              'connect',
              params: {
                'link': args['link'],
                if (args['alternates'] case final List a when a.isNotEmpty)
                  'alternates': a,
                if (args['exits'] case final List e when e.isNotEmpty)
                  'exits': e,
                if (args['penalties'] case final List p when p.isNotEmpty)
                  'penalties': p,
                if (_dnsList(args['dns']) case final d when d.isNotEmpty)
                  'dns': d,
                if (args[BlockAdult.argument] == true) 'blockAdult': true,
                if (args[DirectCountry.argument] case final String c
                    when c.isNotEmpty)
                  'directCountry': c,
                // The backend's outbound of each door, as JSON text, "" for
                // a door without one. The service checks each before it
                // dials a door with it (windows/core/internal/config/doors.go).
                if (args['doorOutbounds'] case final List o
                    when o.any((e) => e is String && e.isNotEmpty))
                  'doorOutbounds': o,
                // Our own doors behind a community link, and how often to
                // ask the core to check them again.
                if (args['own_doors'] case final List own when own.isNotEmpty)
                  'ownDoors': own,
                if (args['move_back_every_s'] case final int every)
                  'moveBackEverySec': every,
                // The backend's session readings; zero is off.
                if (args['session_sample_ms'] case final int ms when ms > 0)
                  'sessionSampleMs': ms,
                if (args['session_stall_ms'] case final int ms when ms > 0)
                  'sessionStallMs': ms,
                if (args['session_busy_bytes'] case final int b when b > 0)
                  'sessionBusyBytes': b,
              },
            ),
          );
          // The outcome arrives on the status stream, as on Android.
          return null;
        case 'disconnect':
          // The word for why (TunnelStop). The service keeps the person's
          // own stop with the tunnel's end, so a window closed before the
          // stop finished does not leave a drop for the next launch. An
          // older service does not read it.
          await _client.call(
            'disconnect',
            params: args['reason'] is String
                ? {'reason': args['reason']}
                : null,
          );
          return null;
        case 'getStatus':
          return statusLine(await _client.call('status'));
        case 'tunnelStats':
          // The heartbeat's read also carries the session block.
          return await _client.call(
            method,
            params: args['beat'] == true ? const {'beat': true} : null,
          );
        case 'diagnostics':
        case 'place':
          return await _client.call(method);
        case 'realPing':
        case 'realPingDetail':
          final params = checkParams(args);
          if (_daemon == null) {
            return await _check(method, params);
          }
          // A connect checks its doors before it sends "connect", so on a
          // first run the door check is what finds the daemon missing and
          // adds it. A check the daemon cannot run yet fails with the
          // reason, as a door that does not answer does, so the connect
          // flow carries on to its end and says so.
          try {
            return await _withService(() => _check(method, params));
          } on TunnelCallException catch (e) {
            if (e.code != approvalCode &&
                e.code != TunnelCallException.unavailable) {
              rethrow;
            }
            return method == 'realPing' ? -1 : {'ms': -1, 'error': _message(e)};
          }
        case 'prepareTimedChecks':
          // The service can time every door check from the moment it
          // starts (engine.InstallDoorTrace), so there is nothing to ask.
          return null;
        case 'checksAroundTunnel':
          // Whether the service's door checks and reach go around its
          // tunnel while it is up, as its hello says (windows/core README,
          // "Checks around the tunnel"). A service older than that, and
          // one that has not been seen to do it, say nothing: false.
          final hello = await _client.call('hello');
          return hello is Map && hello['checksAroundTunnel'] == true;
        case 'reach':
          // The control fetch, made by the service on the computer's own
          // network (Engine.Reach in windows/core/internal/engine/reach.go),
          // in the shape the iOS core takes and answers it.
          return await _client.call(method, params: reachParams(args));
        case 'tunnelEnds':
          // The ends the service kept of tunnels that ended while the app
          // was closed (windows/core/internal/tunnelend), in the shape
          // Android's channel gives them.
          return await _client.call(method);
        case 'tunnelEndsFiled':
          return await _client.call(method, params: {'ids': args['ids']});
        case 'reportAs':
          await reportAs(args);
          return null;
        case 'installId':
          return await _installId();
        case 'throughputSample':
          // VpnService says how much and for how long; a call without both
          // gets no sample rather than sizes of this bridge's own.
          final bytes = args['bytes'];
          final capMs = args['capMs'];
          if (bytes is! int || capMs is! int) return null;
          return await _throughputSample(bytes, capMs);
        case 'privateDns':
          // A Private DNS setting that breaks lookups is an Android problem.
          return null;
      }
    } on TunnelCallException catch (e) {
      if (method == 'diagnostics' &&
          e.code == TunnelCallException.unavailable) {
        // A failure with the service gone is itself the finding.
        return {
          'tunnel_service': 'not_running',
          if (_daemon != null) 'daemon': (await _daemonState()).name,
        };
      }
      throw PlatformException(code: e.code, message: _message(e));
    }
    // testConnection and localSocks go through the core's SOCKS port, which
    // only Android opens; the review prompt and the Play listing are Play's.
    // The callers already expect these to be missing.
    throw MissingPluginException(
      'No implementation found for method $method on '
      '${_daemon != null ? 'macOS' : 'Windows'}',
    );
  }

  /// Tells the service whom its own heartbeats are for while the window is
  /// closed (windows/core/internal/keeper): this device, the backend and
  /// the relays the app uses now, and [attempt], the attempt behind the
  /// tunnel. VpnService sends the attempt once the tunnel's traffic is
  /// verified, and again when it changes. With no attempt, or while the
  /// person does not share connection diagnostics, the service is told to
  /// forget them instead: sharing went off, or the account was deleted.
  ///
  /// The service keeps them in memory only, for the tunnel up now, and
  /// forgets them when it ends. An older service does not have the call,
  /// and one whose tunnel ended meanwhile refuses it: either is left at
  /// that, as ChannelTunnelEndStore leaves an older service's answer.
  /// Never throws, and never prints what it sends.
  ///
  /// The calls go to the service one at a time, in the order they were
  /// made: each starts once the one before it has ended. The service keeps
  /// whichever call reaches it last, and each pipe call runs on an isolate
  /// of its own. A forget sent while a report was still reading the
  /// sharing switch reached the service first, and the service then beat
  /// for a person who had turned sharing off.
  Future<void> reportAs(Map<dynamic, dynamic> attempt) =>
      _lastReportAs = _lastReportAs.then((_) => _sendReportAs(attempt));

  /// The last [reportAs] call, which the next one waits for. It never
  /// fails, because [_sendReportAs] never throws.
  Future<void> _lastReportAs = Future<void>.value();

  Future<void> _sendReportAs(Map<dynamic, dynamic> attempt) async {
    try {
      final share = attempt.isNotEmpty && await _sharing();
      await _client.call(
        'reportAs',
        params: share
            ? {...await _reportingAs(), 'attempt': attemptParams(attempt)}
            : null,
      );
    } on TunnelCallException catch (e) {
      debugPrint('DesktopTunnel: reportAs: ${e.code}');
    } catch (e) {
      debugPrint('DesktopTunnel: reportAs: ${e.runtimeType}');
    }
  }

  /// The attempt's facts the service's heartbeat names, as VpnService
  /// sends them: nothing else it may hold goes on.
  @visibleForTesting
  static Map<String, Object?> attemptParams(Map<dynamic, dynamic> attempt) => {
    for (final key in const [
      'attemptId',
      'door',
      'strategy',
      'serverHost',
      'connectedMs',
      'verifiedMs',
      'moves',
      'failovers',
    ])
      if (attempt[key] != null) key: attempt[key],
  };

  /// Whether the person shares connection diagnostics: unset means yes,
  /// as VpnEventReporter reads it.
  static Future<bool> _sharingOn() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.get(VpnEventReporter.sharePrefKey) != false;
  }

  /// Whom this app's heartbeats are for, as VpnEventReporter sends them.
  static Future<Map<String, Object?>> _thisDevice() async {
    final device = DeviceService();
    final os = Platform.operatingSystemVersion.trim();
    return {
      'deviceId': await device.getDeviceId(),
      'apiBase': ApiConfig.baseUrl,
      'relays': [for (final r in await ApiRelays.current()) r.toJson()],
      'appVersion': await device.getAppVersion(),
      'platform': device.platform,
      if (os.isNotEmpty) 'osVersion': os.length > 50 ? os.substring(0, 50) : os,
    };
  }

  /// The service's parameters for a door check: the link, and when the
  /// app sent them, the backend's outbound for the door, the app's TLS hello
  /// split, how long the core waits for data and whether to time the check.
  /// Android takes the same (PingService._testArgs and readDoor); the
  /// service reads them as engine.Check in
  /// windows/core/internal/engine/ping.go.
  @visibleForTesting
  static Map<String, Object?> checkParams(Map<dynamic, dynamic> args) => {
    'link': args['link'],
    if (args['doorOutbound'] case final String o when o.isNotEmpty)
      'doorOutbound': o,
    if (args['splitter'] case final String s when s.isNotEmpty) 'splitter': s,
    if (args['timeoutMs'] case final int ms) 'timeoutMs': ms,
    if (args['timed'] == true) 'timed': true,
  };

  /// The service's parameters for a control fetch: the addresses, and when
  /// the app sent them, how long each gets and what answer counts.
  @visibleForTesting
  static Map<String, Object?> reachParams(Map<dynamic, dynamic> args) => {
    'urls': args['urls'],
    if (args['timeoutMs'] case final int ms) 'timeoutMs': ms,
    if (args['answer'] case final String a when a.isNotEmpty) 'answer': a,
  };

  /// A door check with [params]. A service older than the app refuses the
  /// parameters it does not have, as it refuses any unknown field, so a
  /// refused check is asked again with what an older service takes
  /// ([olderCheckParams]), until the link alone.
  Future<Object?> _check(String method, Map<String, Object?> params) async {
    var ask = params;
    while (true) {
      try {
        return await _client.call(method, params: ask);
      } on TunnelCallException catch (e) {
        final older = olderCheckParams(ask);
        if (e.code != badRequestCode || older == null) rethrow;
        ask = older;
      }
    }
  }

  /// What a service one step older than [params] takes: without `timed`,
  /// which came after the door's outbound, the split and the wait, and then
  /// the link alone. Null for the link alone.
  @visibleForTesting
  static Map<String, Object?>? olderCheckParams(Map<String, Object?> params) {
    if (params.containsKey('timed')) {
      return {...params}..remove('timed');
    }
    if (params.length > 1) return {'link': params['link']};
    return null;
  }

  /// Runs [call]. On macOS a daemon that is not there is added first:
  /// macOS asks the person to allow it, and the app opens System Settings
  /// where they do. Once it is allowed, launchd starts it, and the call is
  /// made again until the daemon answers or [daemonStartWait] has passed.
  Future<T> _withService<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on TunnelCallException catch (e) {
      final daemon = _daemon;
      if (daemon == null || e.code != TunnelCallException.unavailable) {
        rethrow;
      }
      final state = await _daemonState(ensure: true);
      if (state == MacDaemonState.requiresApproval) {
        final now = DateTime.now();
        final last = _settingsOpened;
        if (last == null || now.difference(last) >= settingsEvery) {
          _settingsOpened = now;
          try {
            await daemon.openSettings();
          } catch (e) {
            debugPrint('DesktopTunnel: could not open System Settings ($e)');
          }
        }
        throw const TunnelCallException(approvalCode, 'not allowed yet');
      }
      if (state != MacDaemonState.enabled) rethrow;
      final deadline = DateTime.now().add(daemonStartWait);
      while (true) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        try {
          return await call();
        } on TunnelCallException catch (again) {
          if (again.code != TunnelCallException.unavailable ||
              DateTime.now().isAfter(deadline)) {
            rethrow;
          }
        }
      }
    }
  }

  /// Adds the macOS daemon when it is not there yet, without opening System
  /// Settings: macOS itself then says that Fortiva added a background item.
  /// Called once at launch, so the daemon is there before the first
  /// connect. Does nothing on Windows, whose installer adds the service.
  Future<void> prepareService() async {
    if (_daemon == null) return;
    await _daemonState(ensure: true);
  }

  /// The daemon's state, added first when [ensure]. Unknown when the app's
  /// native code cannot say.
  Future<MacDaemonState> _daemonState({bool ensure = false}) async {
    final daemon = _daemon;
    if (daemon == null) return MacDaemonState.unknown;
    try {
      return ensure ? await daemon.ensure() : await daemon.status();
    } catch (e) {
      debugPrint('DesktopTunnel: the daemon cannot be asked ($e)');
      return MacDaemonState.unknown;
    }
  }

  String _message(TunnelCallException e) {
    if (e.code == approvalCode) {
      return 'Allow Fortiva VPN in System Settings, under General, '
          'Login Items & Extensions, then connect again.';
    }
    if (e.code != TunnelCallException.unavailable) return e.message;
    return _daemon != null
        ? 'The Fortiva service is not running. Quit Fortiva VPN, open it '
              'again and connect.'
        : 'The Fortiva service is not running. Reinstall Fortiva to restore it.';
  }

  /// The DNS screen stores its resolvers as "ip,ip"; the service takes a
  /// list, and refuses the whole connect for one it cannot read, so such a
  /// one is left out (CoreResolvers).
  static List<String> _dnsList(Object? value) =>
      value is String ? CoreResolvers.usable(value) : const [];

  /// The line the status stream carries for a status of the service: the
  /// state as the mobile platforms spell it, and, for a tunnel the service
  /// took down by stopping, the reason after a colon ("disconnected:killed").
  /// A failure carries no reason: the app files any reason it sees as the
  /// cause of the next drop.
  @visibleForTesting
  static String statusLine(Object? status) {
    if (status is! Map) return 'disconnected';
    final state = status['state'] as String? ?? 'disconnected';
    final reason = status['reason'] as String?;
    if (state == 'disconnected' && reason != null && reason.isNotEmpty) {
      return '$state:$reason';
    }
    return state;
  }

  StreamController<String>? _statuses;
  bool _watching = false;

  /// The tunnel's status, current first, then every change, as the event
  /// channel carries it on Android and iOS. One "watch" call is held open
  /// at a time; the service answers it the moment the status changes.
  Stream<String> get statusStream {
    return (_statuses ??= StreamController<String>.broadcast(
      onListen: () {
        _watching = true;
        unawaited(_watch());
      },
      onCancel: () => _watching = false,
    )).stream;
  }

  Future<void> _watch() async {
    // -1: nothing heard yet, so ask for the status rather than wait for a
    // change.
    var seen = -1;
    var reachable = true;
    while (_watching) {
      try {
        final status = seen < 0
            ? await _client.call('status')
            : await _client.call(
                'watch',
                params: {'after': seen, 'timeoutMs': 25000},
              );
        final seq = status is Map ? (status['seq'] as int? ?? 0) : 0;
        // A number lower than the last means the service restarted, and
        // its state is news too.
        if (seq != seen && _watching) _statuses?.add(statusLine(status));
        seen = seq;
        reachable = true;
      } on TunnelCallException {
        // No service, no tunnel. Said once, then asked again until it
        // answers.
        if (reachable && _watching) _statuses?.add('disconnected');
        reachable = false;
        seen = -1;
        await Future<void>.delayed(retryDelay);
      } catch (e) {
        debugPrint('DesktopTunnel: status watch failed ($e)');
        seen = -1;
        await Future<void>.delayed(retryDelay);
      }
    }
  }

  /// IOPlatformUUID: the Mac's own identifier, the same for every user of
  /// the Mac and unchanged by reinstalling the app or macOS, which is
  /// MachineGuid's part on Windows. Readable without administrator rights.
  static Future<Object?> _platformUuid() async {
    try {
      final result = await Process.run('/usr/sbin/ioreg', [
        '-rd1',
        '-c',
        'IOPlatformExpertDevice',
      ]);
      return platformUuidOf('${result.stdout}');
    } catch (e) {
      debugPrint('DesktopTunnel: no IOPlatformUUID ($e)');
      return null;
    }
  }

  /// The IOPlatformUUID line of ioreg's answer, or null.
  @visibleForTesting
  static String? platformUuidOf(String ioreg) => RegExp(
    r'"IOPlatformUUID"\s*=\s*"([0-9A-Fa-f-]{36})"',
  ).firstMatch(ioreg)?.group(1);

  /// MachineGuid: made when Windows is installed, the same for every user
  /// of the PC, and unchanged by reinstalling the app. That is what the
  /// install ID needs (DeviceIdentity salts and hashes it; it never leaves
  /// the PC as it is). Readable without administrator rights.
  static Future<Object?> _machineGuid() async {
    try {
      return LOCAL_MACHINE.getString(
        'MachineGuid',
        path: r'SOFTWARE\Microsoft\Cryptography',
      );
    } catch (e) {
      debugPrint('DesktopTunnel: no MachineGuid ($e)');
      return null;
    }
  }

  /// [bytes] downloaded from Cloudflare's speed test, as Android's
  /// throughputSample does. Android reaches it through the core's SOCKS
  /// port because the app is outside its own tunnel; here the app's traffic
  /// is inside the tunnel, so a plain request measures it.
  static Future<Object?> _download(int bytes, int capMs) => downloadSample(
    Uri.https('speed.cloudflare.com', '/__down', {'bytes': '$bytes'}),
    capMs,
  );

  /// One download of [page], in the shape Android's sample has
  /// (ThroughputSample.kt), which StallWatch.downloadPassed and the
  /// heartbeat's speed read:
  ///
  /// - {bytes, ms} for a 200 that brought bytes. The bytes get [capMs] from
  ///   the moment the headers came, and ms counts from then, so a slow
  ///   first round trip through the tunnel does not count against them.
  ///   After capMs the next byte ends the download, as Android's read loop
  ///   ends at the first read that returns after capMs.
  /// - {failed_bytes} for a 200 body that stops, with no byte for [capMs].
  ///   Android's read times out then (its soTimeout is capMs), and iOS's
  ///   too (ThroughputSample in ios/Runner/NetworkFacts.swift), and both
  ///   answer the same. It is no reading: before clients #781 this answered
  ///   with the bytes that had come as `bytes`, so a path that stopped each
  ///   download after some KB gave a rate here, and the stall watch did not
  ///   check the tunnel at once (StallWatch.sampleFailed), as it does on a
  ///   phone.
  /// - {bytes: 0, ms, status} for any other status, with ms the wait for
  ///   the headers. The page refusing says nothing about the tunnel, so the
  ///   stall watch falls back to its older check.
  /// - {failed_bytes} for no answer, or a 200 that brought nothing.
  ///
  /// `failed_bytes` is how many bytes of the page had come when the download
  /// gave up, 0 when the page never answered. VpnService sends it only while
  /// the backend's failed_bytes switch is on.
  ///
  /// The connection and the wait for the headers get [capMs] each.
  @visibleForTesting
  static Future<Map<String, int>> downloadSample(Uri page, int capMs) async {
    final timeout = Duration(milliseconds: capMs);
    var read = 0;
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final asked = Stopwatch()..start();
      final request = await client.getUrl(page).timeout(timeout);
      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        return {
          'bytes': 0,
          'ms': asked.elapsedMilliseconds,
          'status': response.statusCode,
        };
      }
      // The headers are in. From here on, only the bytes.
      final watch = Stopwatch()..start();
      var stalled = false;
      final done = Completer<void>();
      void stop() {
        if (!done.isCompleted) done.complete();
      }

      // No byte for capMs, from the headers or from the last byte: the
      // body stopped, and there is no sample. A body that keeps coming
      // ends at its first byte after capMs, so at the latest twice capMs
      // after the headers.
      Timer? idle;
      void waitForBytes() {
        idle?.cancel();
        idle = Timer(timeout, () {
          if (done.isCompleted) return;
          stalled = true;
          stop();
        });
      }

      final body = response.listen(
        (chunk) {
          read += chunk.length;
          if (watch.elapsedMilliseconds >= capMs) {
            stop();
          } else {
            waitForBytes();
          }
        },
        onDone: stop,
        onError: (Object e) {
          if (!done.isCompleted) done.completeError(e);
        },
        cancelOnError: true,
      );
      waitForBytes();
      try {
        await done.future;
      } finally {
        idle?.cancel();
        unawaited(body.cancel());
      }
      if (stalled || read <= 0) return {'failed_bytes': read};
      // A body that was already in with the headers takes no time on a
      // millisecond clock. It still counts as one.
      return {'bytes': read, 'ms': max(1, watch.elapsedMilliseconds)};
    } catch (e) {
      debugPrint('DesktopTunnel: throughput sample failed ($e)');
      return {'failed_bytes': read};
    } finally {
      client.close(force: true);
    }
  }
}

class _TunnelMethodChannel extends MethodChannel {
  _TunnelMethodChannel(this._tunnel) : super(TunnelChannels.methodName);

  final DesktopTunnel _tunnel;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async =>
      await _tunnel.invoke(method, arguments) as T?;
}

class _TunnelStatusChannel extends EventChannel {
  _TunnelStatusChannel(this._tunnel) : super(TunnelChannels.statusName);

  final DesktopTunnel _tunnel;

  @override
  Stream<dynamic> receiveBroadcastStream([dynamic arguments]) =>
      _tunnel.statusStream;
}
