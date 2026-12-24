import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import 'api_routes.dart';
import 'server_clock.dart';

/// API configuration - update this with your backend URL
class ApiConfig {
  static const String productionBaseUrl = 'https://api.fortivavpn.com';

  /// A backend for local testing, given at build time with
  /// `--dart-define=FORTIVA_API_BASE=http://10.0.2.2:8000` (the emulator's
  /// name for the computer it runs on). A release build ignores it, so a
  /// stray define can never point the store app anywhere else.
  static const String _baseOverride = String.fromEnvironment(
    'FORTIVA_API_BASE',
  );

  /// Whether this build talks to a local backend instead of ours.
  static const bool baseOverridden = !kReleaseMode && _baseOverride != '';

  static const String baseUrl = baseOverridden
      ? _baseOverride
      : productionBaseUrl;

  static const Duration timeout = Duration(seconds: 10);

  /// The running build's version, such as `1.6.11`, with no build number.
  /// Null until [readAppBuild] has run, or when the platform would not say.
  static String? appVersion;

  /// The running build's build number, such as `56`.
  static String? appBuild;

  /// `android`, `ios`, `windows` or `macos`, as the device registration
  /// names the platform.
  static String? appPlatform;

  /// Read the running build once, at startup, for [headers].
  ///
  /// It is a platform call, and [headers] is read on every request, so the
  /// answer is kept rather than asked for each time. Never throws: a build
  /// that cannot say what it is still talks to the backend, just without
  /// the headers that would have said so.
  static Future<void> readAppBuild() async {
    appPlatform = Platform.isAndroid
        ? 'android'
        : Platform.isIOS
        ? 'ios'
        : Platform.isWindows
        ? 'windows'
        : Platform.isMacOS
        ? 'macos'
        : null;
    try {
      final info = await PackageInfo.fromPlatform();
      appVersion = _clean(info.version.split('+').first);
      appBuild = _clean(info.buildNumber);
    } catch (e) {
      debugPrint('ApiConfig: could not read the running build ($e)');
    }
  }

  static String? _clean(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Sent with every call to the backend, on every route.
  ///
  /// The app headers say which build is calling, so the backend can treat
  /// each version differently, for example by telling only old builds to
  /// update. Builds up to 1.6.10 never said, which left the backend unable
  /// to send them anything different. A value that is not known is left
  /// out rather than sent empty, so the backend never mistakes an empty
  /// string for a version.
  static Map<String, String> get headers => {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    'X-App-Version': ?appVersion,
    'X-App-Build': ?appBuild,
    'X-App-Platform': ?appPlatform,
  };
}

/// API Exception for handling HTTP errors
class ApiException implements Exception {
  final int statusCode;
  final String message;
  final dynamic body;

  ApiException({required this.statusCode, required this.message, this.body});

  @override
  String toString() => 'ApiException($statusCode): $message';

  bool get isNotFound => statusCode == 404;
  bool get isUnauthorized => statusCode == 401;
  bool get isValidationError => statusCode == 422;
  bool get isServerError => statusCode >= 500;
}

/// A file ([ApiClient.getBytes]) whose route answered and whose body then
/// did not arrive whole: the answer broke off, took longer than its time,
/// or was larger than the most the call takes. [reason] says which, and
/// never holds any of the body.
class DownloadCutOff implements Exception {
  const DownloadCutOff(this.reason);

  final String reason;

  @override
  String toString() => 'DownloadCutOff: $reason';
}

/// How long a file's body may take, and how large it may be.
typedef _File = ({Duration timeout, int maxBytes});

/// Which calls on the phone's own network go on a connection of their own
/// ([ApiClient.freshConnections]). Calls through the tunnel never do.
@immutable
class FreshConnections {
  const FreshConnections({this.all = false, this.relays = const <String>{}});

  /// None: one connection carries many calls on every route, as before.
  static const none = FreshConnections();

  /// Every call on the direct route and on every relay dialled from the
  /// phone's own network.
  static const every = FreshConnections(all: true);

  /// Whether every call on the phone's own network does: its direct route
  /// showed the cut on this network (SizeCut).
  final bool all;

  /// The relays, by [relayLabel], whose calls do although [all] is false:
  /// each showed the cut on this network itself.
  final Set<String> relays;

  /// Whether a call through [relay], dialled from the phone's own network,
  /// goes on a connection of its own.
  bool forRelay(ApiRelay relay) => all || relays.contains(relayLabel(relay));
}

/// One try of one call on one route, as [ApiClient.onRouteAttempt] hears
/// it.
///
/// [status] is the HTTP status when an answer came back, of any kind, and
/// null when the route did not carry the call. [error] is then what went
/// wrong.
class RouteAttempt {
  const RouteAttempt({
    required this.method,
    required this.endpoint,
    required this.route,
    required this.bytes,
    required this.elapsed,
    this.status,
    this.error,
  });

  final String method;

  /// The path as it was called, ids included. Whoever keeps it turns it
  /// into a template first (see DeliveryLog.pathTemplate).
  final String endpoint;

  /// "direct", "tunnel", or "relay:" and the relay's host.
  final String route;

  /// The size of the request body in bytes, 0 when there was none.
  final int bytes;
  final Duration elapsed;
  final int? status;
  final Object? error;
}

/// Central HTTP client for all API calls.
///
/// A call goes out on the phone's own network first. When that fails
/// before any answer arrives (no connection, a reset, a TLS handshake cut
/// off, a timeout), the same call is tried again through the running
/// tunnel's SOCKS port, then through a relay inside the tunnel, then
/// through each relay (see [ApiRelay]). An answer
/// of any status ends the search: a 404 or a 500 came from the backend and
/// another route would get the same one.
///
/// After the phone's own network has failed and another route carried a
/// call, the other routes go first for [preferOthersFor], so a network
/// that drops our calls costs one timeout rather than one per call.
class ApiClient {
  static final ApiClient _instance = ApiClient._internal();
  factory ApiClient() => _instance;
  ApiClient._internal()
    : _direct = directClient(timeout: ApiConfig.timeout),
      _newDirect = (() => directClient(timeout: ApiConfig.timeout)),
      _tunnelFor = ((socks) => tunnelClient(socks, timeout: ApiConfig.timeout)),
      _relayFor = ((relay) => relayClient(relay, timeout: ApiConfig.timeout)),
      _relayInTunnelFor = ((relay) =>
          relayClient(relay, timeout: ApiConfig.timeout, lookUpAddress: false)),
      _tunnelRelayFor = ((socks, relay) =>
          tunnelRelayClient(socks, relay, timeout: ApiConfig.timeout)),
      // The relays forward to our own backend, so a build pointed at a
      // local one must never fall back to them.
      _relays = ApiConfig.baseOverridden
          ? (() async => const <ApiRelay>[])
          : ApiRelays.current,
      _relayWorked = ApiRelays.noteWorked,
      _relayFailed = ApiRelays.noteFailed,
      _tunnelSocks = null,
      _onCommunity = null,
      _relaysOnCommunity = null,
      _appInTunnel = null,
      _ios = Platform.isIOS,
      _freshConnections = null,
      _now = DateTime.now;

  /// A client whose routes are given, for tests that have no network.
  @visibleForTesting
  ApiClient.forTest({
    required http.Client direct,
    http.Client Function(LocalSocks socks)? tunnel,
    http.Client Function(ApiRelay relay)? relay,
    http.Client Function(LocalSocks socks, ApiRelay relay)? tunnelRelay,
    Future<List<ApiRelay>> Function()? relays,
    Future<LocalSocks?> Function()? tunnelSocks,
    Future<bool?> Function()? tunnelOnCommunity,
    bool Function()? relaysOnCommunity,
    bool Function()? appTrafficInTunnel,
    bool ios = false,
    DateTime Function()? now,
    Future<void> Function(ApiRelay relay)? relayWorked,
    Future<void> Function(ApiRelay relay)? relayFailed,
    http.Client? directFresh,
    Future<FreshConnections> Function()? freshConnections,
  }) : _direct = direct,
       _newDirect = (() => directFresh ?? direct),
       _tunnelFor = tunnel ?? ((_) => direct),
       _relayFor = relay ?? ((_) => direct),
       _relayInTunnelFor = relay ?? ((_) => direct),
       _tunnelRelayFor = tunnelRelay ?? ((_, _) => direct),
       _relays = relays ?? (() async => const []),
       _relayWorked = relayWorked ?? ((_) async {}),
       _relayFailed = relayFailed ?? ((_) async {}),
       _tunnelSocks = tunnelSocks,
       _onCommunity = tunnelOnCommunity,
       _relaysOnCommunity = relaysOnCommunity ?? (() => false),
       _appInTunnel = appTrafficInTunnel ?? (() => false),
       _ios = ios,
       _freshConnections = freshConnections,
       _now = now ?? DateTime.now;

  /// The SOCKS port of a running tunnel and its credentials, or null when
  /// none is up or the tunnel cannot carry this app's calls. Set by
  /// VpnService, which owns the answer, and by the engines that run with
  /// no screen.
  static Future<LocalSocks?> Function()? tunnelSocks;

  /// Whether the running tunnel goes through a community server: true for
  /// one, false for one of ours, null when the engine cannot tell. Set by
  /// VpnService, and by the engines that run with no screen from what the
  /// app saved (SavedTunnel).
  static Future<bool?> Function()? tunnelOnCommunity;

  /// The backend's `api_via_relays_on_community` switch, as the last config
  /// that landed set it (AppConfigState). Off on a phone the backend has
  /// never answered, which keeps the routes as they were.
  ///
  /// While it is on and the tunnel goes through a community server, or the
  /// app cannot tell where it goes, a call is never sent to our API host
  /// through the tunnel. Through the tunnel it goes only to the relays,
  /// whose certificates are pinned and whose hello names another site, so
  /// the server's operator cannot tell the phone runs this app. The direct
  /// route leaves outside the tunnel and stays.
  static bool relaysOnCommunity = false;

  /// Whether this app's own calls go into the tunnel now. On iOS, Windows
  /// and macOS they do while a tunnel is up, and so does a relay dialled by
  /// address: a try on it then says nothing about the phone's own network.
  /// Android leaves this app out of its own tunnel ([tunnelSocks] is the
  /// way in there), so there it is always false. Set by VpnService. Null,
  /// as in tests and the engines that run with no screen, means false.
  static bool Function()? appTrafficInTunnel;

  /// Told about every try of every call, on every route, when it ends. Set
  /// at startup by DeliveryLog.install. Called synchronously and never
  /// awaited; a listener that throws does not change the call.
  static void Function(RouteAttempt attempt)? onRouteAttempt;

  /// When our API last answered this phone on its own network, on the
  /// phone's clock: on the direct route, or through a relay reached on the
  /// phone's own network. An answer of any status counts, because it came
  /// back. Null before any did. Set where [onRouteAttempt] hears the answer.
  ///
  /// Such an answer says the phone has internet, whatever the control fetch
  /// says (ConnectFlow, verdictFor). On 2026-10-23 about 10 to 25 taps a
  /// day ended at no internet on phones whose own calls to us were being
  /// answered. An answer through the tunnel is left out: it says the
  /// tunnel works, not the phone's own network.
  static DateTime? lastAnsweredAt;

  /// Whether our API answered this phone on its own network at or after
  /// [since] ([lastAnsweredAt]).
  static bool answeredSince(DateTime since) {
    final at = lastAnsweredAt;
    return at != null && !at.isBefore(since);
  }

  /// Told when a call fails on the phone's own network before any answer.
  /// Set at startup to read the fallback file (Bootstrap.readSoon), which
  /// decides itself whether a read is due. Not after every route failed: on
  /// a phone cut off from all of them, the relays' timeouts alone took 40
  /// seconds. Called synchronously and never awaited.
  static void Function()? onDirectFailed;

  /// How long the other routes go first once the phone's own network has
  /// failed and another route carried the call.
  static const preferOthersFor = Duration(minutes: 10);

  /// Which calls on the phone's own network, on the direct route and on
  /// the relays dialled from it, go on a connection of their own, closed
  /// after the answer. Set at startup (main.dart) to what the size probe
  /// found on the network the phone is on (SizeCut.freshConnections): every
  /// such call where the direct route showed the cut, otherwise the calls
  /// through each relay that showed it itself. Null, or an answer of
  /// [FreshConnections.none], keeps one connection open for many calls on
  /// every route, as before.
  ///
  /// On a line that freezes a connection once a few kilobytes have crossed
  /// it, or cuts a kept connection to a relay after a few calls, a kept
  /// connection makes the next call wait out its timeout. Calls through the
  /// tunnel are left as they are: the tunnel carries them abroad, past the
  /// line.
  static Future<FreshConnections> Function()? freshConnections;

  /// How long one reading of [freshConnections] is used. A reading kept
  /// for longer could name the network the phone just left; read on every
  /// call it would cost a platform read each time.
  static const freshCheckFor = Duration(seconds: 30);

  /// How long a call waits for [freshConnections] before it goes on the
  /// connection it would have used anyway. The answer still counts for the
  /// calls after it. On mobile data the read asks the platform for the
  /// carrier, which can take seconds, and a call must not wait that long
  /// to learn how to connect (ApiRelays.networkWait is the same).
  static const freshWait = Duration(seconds: 1);

  /// How many relays a call tries through the tunnel. Each that does not
  /// answer costs a timeout, and a tunnel that carries nothing would fail
  /// them all.
  static const tunnelRelays = 2;

  final http.Client _direct;

  /// Makes the client for calls that go on a connection of their own
  /// ([freshConnections]). Kept apart from [_direct], so a fresh call never
  /// takes a connection the earlier calls left open and spent.
  final http.Client Function() _newDirect;
  http.Client? _directFresh;
  final Map<ApiRelay, http.Client> _relayFreshClients = {};
  final Future<FreshConnections> Function()? _freshConnections;
  FreshConnections _fresh = FreshConnections.none;
  DateTime? _freshReadAt;
  Future<FreshConnections>? _freshRead;
  final http.Client Function(LocalSocks socks) _tunnelFor;
  final http.Client Function(ApiRelay relay) _relayFor;

  /// A relay's client while this app's calls go into the tunnel. It dials
  /// the relay's address as it is (relayClient).
  final http.Client Function(ApiRelay relay) _relayInTunnelFor;
  final http.Client Function(LocalSocks socks, ApiRelay relay) _tunnelRelayFor;
  final Future<List<ApiRelay>> Function() _relays;
  final Future<void> Function(ApiRelay relay) _relayWorked;
  final Future<void> Function(ApiRelay relay) _relayFailed;
  final Future<LocalSocks?> Function()? _tunnelSocks;
  final Future<bool?> Function()? _onCommunity;
  final bool Function()? _relaysOnCommunity;
  final bool Function()? _appInTunnel;

  /// Whether this is iOS, whose core refuses every IPv6 connection inside
  /// the tunnel.
  final bool _ios;
  final DateTime Function() _now;

  final Map<LocalSocks, http.Client> _tunnelClients = {};
  final Map<ApiRelay, http.Client> _relayClients = {};
  final Map<(LocalSocks, ApiRelay), http.Client> _tunnelRelayClients = {};

  /// The tunnel the clients above were made for. A new start of the tunnel
  /// has new credentials, and the clients of the old one are closed.
  LocalSocks? _clientsFor;
  DateTime? _directFailedAt;

  /// When a relay through the tunnel last carried a call after the tunnel
  /// itself failed: that tunnel's exit cannot reach us, so for
  /// [preferOthersFor] the relays inside it go before it, and a call does
  /// not wait out the tunnel's timeout every time.
  DateTime? _tunnelExitFailedAt;

  /// The relays' clients while this app's calls go into the tunnel
  /// ([appTrafficInTunnel]). Kept apart from [_relayClients], so a
  /// connection the tunnel carried is not used on the phone's own network
  /// once the tunnel is down.
  final Map<ApiRelay, http.Client> _relayInTunnelClients = {};

  /// GET request. [fallback] false keeps the call on the phone's own
  /// network, for a call whose answer depends on the route it took.
  /// [headers] go with this call on every route, after [ApiConfig.headers].
  Future<dynamic> get(
    String endpoint, {
    bool fallback = true,
    Map<String, String>? headers,
  }) => _send('GET', endpoint, null, fallback: fallback, headers: headers);

  /// POST request
  Future<dynamic> post(String endpoint, {Map<String, dynamic>? body}) =>
      _send('POST', endpoint, body, fallback: true);

  /// DELETE request
  Future<dynamic> delete(String endpoint) =>
      _send('DELETE', endpoint, null, fallback: true);

  /// How long the body of a file ([getBytes]) may take to arrive once its
  /// route has answered. The backup network's server list can be a few
  /// megabytes, which on a slow line takes minutes, not the seconds of
  /// [ApiConfig.timeout] a JSON answer gets.
  static const fileTimeout = Duration(minutes: 3);

  /// The largest file [getBytes] takes: the most the backend serves
  /// (MAX_SERVER_ENTRIES_BYTES in its psiphon service).
  static const fileMaxBytes = 16 * 1024 * 1024;

  /// GET a file: the body's bytes exactly as they arrived, for an answer
  /// that is not JSON. Takes every route [get] takes, and each route has
  /// the same [ApiConfig.timeout] to answer. Throws [ApiException] for an
  /// answer that is not a success.
  ///
  /// Once a route has answered, the body has [bodyTimeout] to arrive and
  /// may be at most [maxBytes] long. A body that does not arrive whole
  /// throws [DownloadCutOff]. That says nothing about whether the route
  /// carries calls, so the route is not marked failed for it, and no other
  /// route is tried, because each would download the file again. A route
  /// that has not answered in time, and a body that is cut off, are
  /// closed, so nothing more is downloaded once the call has ended.
  Future<Uint8List> getBytes(
    String endpoint, {
    Duration bodyTimeout = fileTimeout,
    int maxBytes = fileMaxBytes,
  }) async =>
      await _send(
            'GET',
            endpoint,
            null,
            fallback: true,
            file: (timeout: bodyTimeout, maxBytes: maxBytes),
          )
          as Uint8List;

  /// [file] is set for [getBytes], and null for a JSON call. [headers] are
  /// sent beside [ApiConfig.headers] on a JSON call.
  Future<dynamic> _send(
    String method,
    String endpoint,
    Map<String, dynamic>? body, {
    required bool fallback,
    _File? file,
    Map<String, String>? headers,
  }) async {
    final routes = fallback ? _routes() : Stream.value(_Route.direct());
    var tunnelFailed = false;
    Object? firstError;
    StackTrace? firstStack;
    await for (final route in routes) {
      final encoded = _encode(route, body);
      final watch = Stopwatch()..start();
      final http.BaseResponse response;
      try {
        response = file == null
            ? await _attempt(route, method, endpoint, encoded, headers)
            : await _open(route, endpoint);
      } catch (e, st) {
        _observe(method, endpoint, route, encoded, watch, error: e);
        if (!_isRouteFailure(e)) rethrow;
        debugPrint('ApiClient: $method $endpoint failed on ${route.name} ($e)');
        if (route.kind == _RouteKind.direct) {
          _directFailedAt = _now();
          _directFailed();
        }
        if (route.kind == _RouteKind.tunnel) tunnelFailed = true;
        // Only a relay on the phone's own network, as for one that worked
        // below: one that failed through the tunnel says nothing about
        // which relays this network lets through.
        if (route.kind == _RouteKind.relay) {
          unawaited(_relayFailed(route.relay!));
        }
        if (firstError == null) {
          firstError = e;
          firstStack = st;
        }
        continue;
      }
      _observe(
        method,
        endpoint,
        route,
        encoded,
        watch,
        status: response.statusCode,
      );
      ServerClock.heard(response.headers['date'], _now());
      if (route.kind == _RouteKind.direct || route.kind == _RouteKind.relay) {
        lastAnsweredAt = _now();
      }
      if (route.kind == _RouteKind.direct) {
        _directFailedAt = null;
      } else if (route.kind == _RouteKind.tunnel) {
        _tunnelExitFailedAt = null;
      }
      // Only when the tunnel itself failed on this call. While the relays
      // go first nobody tries the tunnel, so after [preferOthersFor] it
      // gets its turn again, for an exit that can reach us by then, or
      // another link.
      if (route.kind == _RouteKind.tunnelRelay && tunnelFailed) {
        _tunnelExitFailedAt = _now();
      }
      if (route.kind != _RouteKind.direct) {
        debugPrint('ApiClient: $method $endpoint went through ${route.name}');
      }
      // Only a relay on the phone's own network: one that worked through
      // the tunnel says nothing about which relay this network lets
      // through, and would put a blocked one first.
      if (route.kind == _RouteKind.relay) {
        unawaited(_relayWorked(route.relay!));
      }
      // The route has answered. What happens to the body from here is
      // not the route's failure.
      return file == null
          ? _handleResponse(response as http.Response)
          : await _read(response as http.StreamedResponse, file);
    }
    // Every route failed. The first error is the one the phone's own
    // network gave, which is what callers have always been told.
    final e = firstError!;
    if (e is SocketException) {
      throw ApiException(statusCode: 0, message: 'No internet connection');
    }
    if (e is http.ClientException) {
      throw ApiException(statusCode: 0, message: 'Network error: ${e.message}');
    }
    Error.throwWithStackTrace(e, firstStack!);
  }

  static void _directFailed() {
    try {
      onDirectFailed?.call();
    } catch (e) {
      debugPrint('ApiClient: direct failure listener failed ($e)');
    }
  }

  /// The routes to try, in order.
  ///
  /// With a tunnel up: the tunnel, then the first [tunnelRelays] relays
  /// through it, then the relays on the phone's own network. Through the
  /// tunnel the relays are dialled from abroad, where their addresses are
  /// not blocked; on the phone's own network they often are.
  ///
  /// With [relaysOnCommunity] on, a tunnel through a community server, or
  /// one the app cannot place, is left out as a route of its own: only the
  /// relays go through it ([_relaysOnly]). Then every relay goes through
  /// it, not only the first [tunnelRelays], in place of the route that was
  /// left out: a relay that is down, or that this exit cannot reach, must
  /// not end the call while another relay would answer.
  ///
  /// While this app's own calls go into the tunnel ([appTrafficInTunnel]),
  /// so do the relays dialled by address: they come as relays through the
  /// tunnel, and how they do counts for nothing on the phone's own network.
  /// On iOS the relays at an IPv6 address are left out then, because its
  /// core refuses every IPv6 connection inside the tunnel.
  ///
  /// A generator that runs only as far as the call has asked. When the
  /// phone's own network goes first, the other routes are worked out only
  /// once it has failed, so a call that network carries never waits for
  /// the relays to be put in order: that reads which network the phone is
  /// on, and on mobile data asks the platform for the carrier
  /// (ApiRelays.current).
  Stream<_Route> _routes() async* {
    final failedAt = _directFailedAt;
    final directFailedLately =
        failedAt != null && _now().difference(failedAt) < preferOthersFor;
    if (!directFailedLately) yield _Route.direct();
    final others = <_Route>[];
    LocalSocks? socks;
    try {
      socks = await (_tunnelSocks ?? tunnelSocks)?.call();
    } catch (e) {
      debugPrint('ApiClient: could not read the tunnel port ($e)');
    }
    if (socks != null) _useTunnel(socks);
    final relaysOnly = socks != null && await _relaysOnly();
    final exitFailedAt = _tunnelExitFailedAt;
    final exitFailedLately =
        exitFailedAt != null &&
        _now().difference(exitFailedAt) < preferOthersFor;
    if (socks != null && !relaysOnly && !exitFailedLately) {
      others.add(_Route.tunnel(socks));
    }
    try {
      final relays = await _relays();
      if (socks != null) {
        final inTunnel = relaysOnly ? relays.length : tunnelRelays;
        for (final relay in relays.take(inTunnel)) {
          others.add(_Route.tunnelRelay(socks, relay));
        }
        // Its exit could not reach us lately: the tunnel goes after the
        // relays inside it.
        if (exitFailedLately && !relaysOnly) others.add(_Route.tunnel(socks));
      }
      final appInTunnel = (_appInTunnel ?? appTrafficInTunnel)?.call() ?? false;
      for (final relay in relays) {
        if (!appInTunnel) {
          others.add(_Route.relay(relay));
        } else if (!_ios || !_onIpv6(relay)) {
          others.add(_Route.relayInTunnel(relay));
        }
      }
    } catch (e) {
      debugPrint('ApiClient: could not read the relays ($e)');
    }
    for (final route in others) {
      yield route;
    }
    if (directFailedLately) yield _Route.direct();
  }

  /// Whether a call may go through the tunnel only to the relays: the
  /// switch is on and the tunnel goes through a community server, or the
  /// app cannot tell. A wrong guess this way costs little, because the
  /// relays through the tunnel are still there. A wrong guess the other
  /// way would show our API host's name to a stranger's server. Never
  /// throws.
  Future<bool> _relaysOnly() async {
    final on = (_relaysOnCommunity ?? (() => relaysOnCommunity))();
    if (!on) return false;
    try {
      final community = await (_onCommunity ?? tunnelOnCommunity)?.call();
      return community != false;
    } catch (e) {
      debugPrint('ApiClient: could not tell where the tunnel goes ($e)');
      return true;
    }
  }

  /// Whether [relay] is dialled at an IPv6 address.
  static bool _onIpv6(ApiRelay relay) {
    final host = Uri.tryParse(relay.url)?.host ?? '';
    return InternetAddress.tryParse(host)?.type == InternetAddressType.IPv6;
  }

  /// Closes the clients made for an earlier start of the tunnel, whose
  /// credentials the core no longer takes, when [socks] is a new one.
  void _useTunnel(LocalSocks socks) {
    final known = _clientsFor;
    if (known == socks) return;
    _clientsFor = socks;
    if (known == null) return;
    for (final client in _tunnelClients.values) {
      client.close();
    }
    for (final client in _tunnelRelayClients.values) {
      client.close();
    }
    _tunnelClients.clear();
    _tunnelRelayClients.clear();
  }

  /// The body [route] sends, as JSON, or null when there is none.
  ///
  /// Through the tunnel the call reaches the backend from our own exit
  /// server, so a body that says how it travelled has to say so. A relay
  /// dialled on the phone's own network passes the phone's own address on,
  /// so the phone's answer stands.
  static String? _encode(_Route route, Map<String, dynamic>? body) {
    if (body == null) return null;
    final throughTunnel =
        route.kind == _RouteKind.tunnel ||
        route.kind == _RouteKind.tunnelRelay ||
        route.kind == _RouteKind.relayInTunnel;
    final sent = throughTunnel && body.containsKey('via_tunnel')
        ? {...body, 'via_tunnel': true}
        : body;
    return jsonEncode(sent);
  }

  /// Tell [onRouteAttempt] how one try went. Never throws.
  static void _observe(
    String method,
    String endpoint,
    _Route route,
    String? encoded,
    Stopwatch watch, {
    int? status,
    Object? error,
  }) {
    final listener = onRouteAttempt;
    if (listener == null) return;
    try {
      listener(
        RouteAttempt(
          method: method,
          endpoint: endpoint,
          route: route.label,
          bytes: encoded == null ? 0 : utf8.encode(encoded).length,
          elapsed: watch.elapsed,
          status: status,
          error: error,
        ),
      );
    } catch (e) {
      debugPrint('ApiClient: route listener failed ($e)');
    }
  }

  Future<http.Response> _attempt(
    _Route route,
    String method,
    String endpoint,
    String? encoded, [
    Map<String, String>? extra,
  ]) async {
    final fresh = await _freshFor(route);
    final (client, base) = _clientFor(route, fresh: fresh);
    final uri = Uri.parse('$base$endpoint');
    final headers = {...ApiConfig.headers, ...?extra};
    if (fresh) return _sendFresh(client, method, uri, headers, encoded);
    final Future<http.Response> request = switch (method) {
      'GET' => client.get(uri, headers: headers),
      'POST' => client.post(uri, headers: headers, body: encoded),
      'DELETE' => client.delete(uri, headers: headers),
      _ => throw ArgumentError.value(method, 'method'),
    };
    return request.timeout(ApiConfig.timeout);
  }

  /// One call on a connection of its own: the request says
  /// `Connection: close`, so the connection is closed after the answer and
  /// never kept for the next call. A call that gets no answer in time is
  /// aborted, so its frozen connection does not stay open behind it.
  Future<http.Response> _sendFresh(
    http.Client client,
    String method,
    Uri uri,
    Map<String, String> headers,
    String? body,
  ) {
    final abort = Completer<void>();
    final request =
        http.AbortableRequest(method, uri, abortTrigger: abort.future)
          ..persistentConnection = false
          ..headers.addAll(headers);
    if (body != null) request.body = body;
    final answer = client.send(request).then(http.Response.fromStream);
    // After a timeout the aborted request still ends, with an error that
    // nobody waits for any more.
    unawaited(answer.then((_) {}, onError: (_) {}));
    return answer.timeout(
      ApiConfig.timeout,
      onTimeout: () {
        abort.complete();
        throw TimeoutException('no answer', ApiConfig.timeout);
      },
    );
  }

  /// Whether a call on [route] goes on a connection of its own
  /// ([freshConnections]). Only the direct route and the relays dialled
  /// from the phone's own network: the direct route where its own readings
  /// showed the cut, and a relay where the direct route's or that relay's
  /// own did. Never throws.
  Future<bool> _freshFor(_Route route) async {
    return switch (route.kind) {
      _RouteKind.direct => (await _freshReading()).all,
      _RouteKind.relay => (await _freshReading()).forRelay(route.relay!),
      _ => false,
    };
  }

  /// The reading of [freshConnections] for the network the phone is on.
  /// Calls that start together share one read, and none waits for it
  /// longer than [freshWait]: past that it goes the way the last reading
  /// said, kept connections at first. Never throws.
  Future<FreshConnections> _freshReading() async {
    final now = _now();
    final readAt = _freshReadAt;
    if (readAt != null && now.difference(readAt).abs() < freshCheckFor) {
      return _fresh;
    }
    // Cleared once the read is over, never before it is in place: a
    // callback on a future always runs later.
    final read = _freshRead ??= _readFresh(now).whenComplete(() {
      _freshRead = null;
    });
    try {
      return await read.timeout(freshWait);
    } on TimeoutException {
      debugPrint('ApiClient: no answer yet on how to connect');
      return _fresh;
    }
  }

  Future<FreshConnections> _readFresh(DateTime at) async {
    var fresh = FreshConnections.none;
    try {
      fresh =
          await (_freshConnections ?? freshConnections)?.call() ??
          FreshConnections.none;
    } catch (e) {
      debugPrint('ApiClient: could not tell how to connect ($e)');
    }
    _fresh = fresh;
    _freshReadAt = at;
    return fresh;
  }

  /// Asks [route] for a file ([getBytes]) and waits up to
  /// [ApiConfig.timeout] for the answer to begin. [_read] then reads the
  /// body. A route that has not answered by then is closed, so the request
  /// stops there instead of downloading the file in the background.
  Future<http.StreamedResponse> _open(_Route route, String endpoint) async {
    final fresh = await _freshFor(route);
    final (client, base) = _clientFor(route, fresh: fresh);
    final abort = Completer<void>();
    final request =
        http.AbortableRequest(
            'GET',
            Uri.parse('$base$endpoint'),
            abortTrigger: abort.future,
          )
          ..persistentConnection = !fresh
          ..headers.addAll(ApiConfig.headers);
    final sent = client.send(request);
    return sent.timeout(
      ApiConfig.timeout,
      onTimeout: () {
        abort.complete();
        // An answer that still arrives is closed unread.
        unawaited(
          sent.then(
            (answer) => answer.stream.listen(null, onError: (_) {}).cancel(),
            onError: (_) {},
          ),
        );
        throw TimeoutException('no answer', ApiConfig.timeout);
      },
    );
  }

  /// The body of a file [_open] got an answer for, read within [file]'s
  /// time and size. A body that does not arrive whole throws
  /// [DownloadCutOff], and its connection is closed. An answer that is not
  /// a success throws [ApiException], as for any call.
  Future<Uint8List> _read(http.StreamedResponse response, _File file) async {
    final length = response.contentLength;
    if (length != null && length > file.maxBytes) {
      unawaited(response.stream.listen(null, onError: (_) {}).cancel());
      throw DownloadCutOff('$length bytes, more than ${file.maxBytes}');
    }
    final done = Completer<Uint8List>();
    final bytes = BytesBuilder(copy: false);
    StreamSubscription<List<int>>? body;
    void cut(String why) {
      if (done.isCompleted) return;
      unawaited(body?.cancel());
      done.completeError(DownloadCutOff(why));
    }

    final timer = Timer(
      file.timeout,
      () => cut('not whole after ${file.timeout.inSeconds} s'),
    );
    body = response.stream.listen(
      (chunk) {
        bytes.add(chunk);
        if (bytes.length > file.maxBytes) {
          cut('more than ${file.maxBytes} bytes');
        }
      },
      onError: (Object e) => cut('the answer broke off ($e)'),
      onDone: () {
        if (!done.isCompleted) done.complete(bytes.takeBytes());
      },
      cancelOnError: true,
    );
    final Uint8List received;
    try {
      received = await done.future;
    } finally {
      timer.cancel();
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return received;
    }
    throw _errorOf(
      http.Response.bytes(
        received,
        response.statusCode,
        headers: response.headers,
      ),
    );
  }

  /// The client that carries a call on [route], and the base URL the call
  /// goes to there.
  (http.Client, String) _clientFor(_Route route, {bool fresh = false}) {
    if (fresh && route.kind == _RouteKind.direct) {
      return (_directFresh ??= _newDirect(), ApiConfig.baseUrl);
    }
    if (fresh && route.kind == _RouteKind.relay) {
      return (
        _relayFreshClients.putIfAbsent(
          route.relay!,
          () => _relayFor(route.relay!),
        ),
        route.relay!.url,
      );
    }
    return switch (route.kind) {
      _RouteKind.direct => (_direct, ApiConfig.baseUrl),
      _RouteKind.tunnel => (
        _tunnelClients.putIfAbsent(
          route.socks!,
          () => _tunnelFor(route.socks!),
        ),
        ApiConfig.baseUrl,
      ),
      _RouteKind.tunnelRelay => (
        _tunnelRelayClients.putIfAbsent((
          route.socks!,
          route.relay!,
        ), () => _tunnelRelayFor(route.socks!, route.relay!)),
        route.relay!.url,
      ),
      _RouteKind.relay => (
        _relayClients.putIfAbsent(route.relay!, () => _relayFor(route.relay!)),
        route.relay!.url,
      ),
      _RouteKind.relayInTunnel => (
        _relayInTunnelClients.putIfAbsent(
          route.relay!,
          () => _relayInTunnelFor(route.relay!),
        ),
        route.relay!.url,
      ),
    };
  }

  /// Whether [e] means the route did not deliver the call, rather than the
  /// backend answering it.
  static bool _isRouteFailure(Object e) =>
      e is IOException || e is http.ClientException || e is TimeoutException;

  /// Handle HTTP response
  dynamic _handleResponse(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (response.body.isEmpty) return null;
      return jsonDecode(response.body);
    }
    throw _errorOf(response);
  }

  ApiException _errorOf(http.Response response) {
    // Parse error body if available
    dynamic errorBody;
    try {
      errorBody = jsonDecode(response.body);
    } catch (_) {
      errorBody = response.body;
    }

    return ApiException(
      statusCode: response.statusCode,
      message: _getErrorMessage(response.statusCode, errorBody),
      body: errorBody,
    );
  }

  String _getErrorMessage(int statusCode, dynamic body) {
    // Try to extract message from common error formats
    if (body is Map) {
      if (body.containsKey('detail')) {
        final detail = body['detail'];
        if (detail is String) return detail;
        if (detail is List && detail.isNotEmpty) {
          return detail.map((e) => e['msg'] ?? e.toString()).join(', ');
        }
      }
      if (body.containsKey('message')) return body['message'];
    }

    // Default messages
    switch (statusCode) {
      case 400:
        return 'Bad request';
      case 401:
        return 'Unauthorized';
      case 403:
        return 'Forbidden';
      case 404:
        return 'Not found';
      case 422:
        return 'Validation error';
      case 500:
        return 'Server error';
      default:
        return 'Request failed';
    }
  }
}

/// [relayInTunnel] is a relay dialled by address while this app's own
/// calls go into the tunnel (ApiClient.appTrafficInTunnel), so the tunnel
/// carries it, as it does [tunnelRelay] through the SOCKS port.
enum _RouteKind { direct, tunnel, tunnelRelay, relay, relayInTunnel }

/// One way a call can reach the backend.
class _Route {
  const _Route._(this.kind, {this.socks, this.relay});

  factory _Route.direct() => const _Route._(_RouteKind.direct);
  factory _Route.tunnel(LocalSocks socks) =>
      _Route._(_RouteKind.tunnel, socks: socks);
  factory _Route.relay(ApiRelay relay) =>
      _Route._(_RouteKind.relay, relay: relay);
  factory _Route.tunnelRelay(LocalSocks socks, ApiRelay relay) =>
      _Route._(_RouteKind.tunnelRelay, socks: socks, relay: relay);
  factory _Route.relayInTunnel(ApiRelay relay) =>
      _Route._(_RouteKind.relayInTunnel, relay: relay);

  final _RouteKind kind;
  final LocalSocks? socks;
  final ApiRelay? relay;

  String get name => switch (kind) {
    _RouteKind.direct => 'the direct route',
    _RouteKind.tunnel => 'the tunnel',
    _RouteKind.tunnelRelay ||
    _RouteKind.relayInTunnel => 'relay ${relay!.url} through the tunnel',
    _RouteKind.relay => 'relay ${relay!.url}',
  };

  /// The route as the delivery log and the size probe name it.
  String get label => switch (kind) {
    _RouteKind.direct => 'direct',
    // Through the tunnel: the backend sees the tunnel's exit, as it does
    // for the tunnel route, so the delivery log files it the same way.
    _RouteKind.tunnel ||
    _RouteKind.tunnelRelay ||
    _RouteKind.relayInTunnel => 'tunnel',
    _RouteKind.relay => relayLabel(relay!),
  };
}

/// "relay:" and the relay's host, such as `relay:203.0.113.5`. The host is
/// our own server's address, never the phone's.
String relayLabel(ApiRelay relay) =>
    'relay:${Uri.tryParse(relay.url)?.host ?? relay.url}';
