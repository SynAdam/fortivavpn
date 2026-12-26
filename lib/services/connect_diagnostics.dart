import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/store_rules.dart';
import '../data/models/checklist_settings.dart';
import '../data/models/connection_data.dart';
import 'door_sweep.dart';

/// What was true about the network at the moment a connection failed.
///
/// About one second of checks, run in parallel, each with its own cap, so a
/// failure report costs the user nothing they would notice. Four questions
/// the server cannot answer on its own:
///
///  * did the server's name resolve,
///  * did TCP to the server open,
///  * did a TLS handshake carrying the Reality SNI complete,
///  * does the phone reach a known-open site at all (a control), and when
///    it does not, does it reach one inside the country.
///
/// Plus whatever the platform knows: carrier, network type, power and data
/// settings, the core's own log tail. The backend turns these into a verdict
/// such as "blocked at TLS on this carrier"; the app does not interpret them.
class ConnectDiagnostics {
  ConnectDiagnostics({MethodChannel? channel}) : _channel = channel;

  static const timeout = Duration(milliseconds: 2500);

  /// The control sites abroad [controlCheck] races when the backend sends
  /// none (ChecklistSettings.control).
  static const controlUrls = [
    'http://connectivitycheck.gstatic.com/generate_204',
    'http://cp.cloudflare.com/generate_204',
  ];

  /// How long [controlCheck] gives each site to connect and answer. Until
  /// 2.2.0 it was [timeout] for each step, one site after the other, so a
  /// slow line could take 10 seconds to answer and a site that needed 3
  /// seconds failed.
  static const controlTimeout = Duration(seconds: 4);

  /// The sites [controlCheck] races: the backend's, or [controlUrls].
  static List<String> get currentControlUrls =>
      ChecklistSettings.current?.control ?? controlUrls;

  /// Sites inside Iran for [homeCheck], when the backend sends none
  /// (ChecklistSettings.homeControl). Each one has its name servers and its
  /// hosting inside Iran, on two different networks (Digikala's own and
  /// Sotoon), so its name still resolves and it still answers when only
  /// the national network is up: the June 2025 cut dropped about 90% of
  /// traffic abroad, and in January 2026 the routes abroad were withdrawn
  /// altogether, while sites like these kept working. Aparat, Snapp and
  /// Varzesh3 were left out: their name servers are abroad.
  ///
  /// A third site, Bale's web app, was dropped on 2026-10-24. Bale is a
  /// state platform, and the app never asks one by itself
  /// (StatePlatforms).
  ///
  /// None on iOS, which may hold no address of a site in Iran
  /// (StoreRules.asksSitesInIran). A release build for iOS compiles
  /// Platform.isIOS as a constant, so the compiler leaves the two
  /// addresses out of the iOS app.
  static final List<String> homeUrls = Platform.isIOS
      ? const <String>[]
      : const ['https://www.digikala.com/', 'https://divar.ir/'];

  /// How long [homeCheck] waits for each of the connection and the answer.
  /// Longer than [timeout]: it runs only once the sites abroad failed, on a
  /// network that may be slow, and a phone that is offline fails at once.
  static const homeTimeout = Duration(seconds: 4);

  /// The sites [homeCheck] tries: the backend's, or [homeUrls]. None on
  /// iOS, whatever the backend sends (StoreRules.asksSitesInIran).
  static List<String> get currentHomeUrls => StoreRules.asksSitesInIran
      ? ChecklistSettings.current?.homeControl ?? homeUrls
      : const <String>[];

  final MethodChannel? _channel;

  /// Run every check. [host] null means no server was being dialled, so
  /// only the control fetch and the platform report run.
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async {
    final started = Stopwatch()..start();
    final parts = await Future.wait<Map<String, dynamic>>([
      host == null ? Future.value({}) : dnsCheck(host),
      host == null ? Future.value({}) : tcpTlsCheck(host, port, sni),
      controlCheck().then(
        (control) async => control['control'] == 'ok'
            ? control
            : {...control, ...await homeCheck()},
      ),
      platformReport(),
    ]);
    return {
      for (final p in parts) ...p,
      'diag_ms': started.elapsedMilliseconds,
    };
  }

  /// Where the tunnel's own DNS setting is kept. The native side reads
  /// the same key, so both halves of this report name one resolver.
  static const prefRemoteDns = 'pref_remote_dns';

  /// The keys of the platform's report that hold the short summary of the
  /// tunnel core's last crash: its first line, with addresses and hosts
  /// taken out, and the function it stopped in. Android, iOS, Windows and
  /// macOS answer them beside `core_crash`.
  static const crashSummaryKeys = ['core_crash_line', 'core_crash_func'];

  /// Only the platform's report: carrier, network type and so on. Cheap
  /// enough to attach to successful connections too, which is what gives
  /// the per-carrier baseline its denominator.
  ///
  /// The crash summary ([crashSummaryKeys]) is left out unless the
  /// backend's `crash_summary` switch is on (ConnectionData.crashSummary),
  /// which stays off until the privacy policy says the app sends it.
  /// `core_crash` itself is always sent.
  Future<Map<String, dynamic>> platformReport() async {
    final report = await _nativeReport();
    if (!ConnectionData.current.crashSummary) {
      crashSummaryKeys.forEach(report.remove);
    }
    if (report.containsKey('resolver')) return report;

    // Android answers with the resolver its core is really running with,
    // defaults included. iOS and the desktop answer without one, and
    // without a native side there is no answer at all. Then the user's own
    // setting is the most that can honestly be said, and a guess at the
    // core's default would go stale the day it changes.
    final configured = await _configuredResolver();
    if (configured == null) return report;
    return {...report, 'resolver': configured};
  }

  Future<Map<String, dynamic>> _nativeReport() async {
    final channel = _channel;
    if (channel == null) return {};
    try {
      final raw = await channel
          .invokeMethod<Map<Object?, Object?>>('diagnostics')
          .timeout(timeout);
      if (raw == null) return {};
      return raw.map((k, v) => MapEntry(k.toString(), v));
    } on MissingPluginException {
      return {}; // nothing answers the channel here, as in a test
    } catch (_) {
      return {};
    }
  }

  Future<String?> _configuredResolver() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getString(prefRemoteDns)?.trim();
      return (value == null || value.isEmpty) ? null : value;
    } catch (_) {
      return null;
    }
  }

  static bool isIpLiteral(String host) =>
      InternetAddress.tryParse(host) != null;

  Future<Map<String, dynamic>> dnsCheck(String host) async {
    if (isIpLiteral(host)) return {'dns': 'skipped'};
    final sw = Stopwatch()..start();
    try {
      final addrs = await InternetAddress.lookup(host).timeout(timeout);
      return {
        'dns': addrs.isEmpty ? 'empty' : 'ok',
        'dns_ms': sw.elapsedMilliseconds,
      };
    } on TimeoutException {
      return {'dns': 'timeout', 'dns_ms': sw.elapsedMilliseconds};
    } catch (e) {
      return {
        'dns': 'fail',
        'dns_ms': sw.elapsedMilliseconds,
        'dns_error': _short(e),
      };
    }
  }

  /// TCP to the server, then a TLS handshake over that socket carrying the
  /// Reality SNI. The certificate is not checked: what matters is whether
  /// the handshake completes or is cut, not who signed it.
  Future<Map<String, dynamic>> tcpTlsCheck(
    String host,
    int port,
    String? sni,
  ) async {
    final out = <String, dynamic>{};
    final sw = Stopwatch()..start();
    Socket? socket;
    try {
      socket = await Socket.connect(host, port, timeout: timeout);
      out['tcp'] = 'ok';
      out['tcp_ms'] = sw.elapsedMilliseconds;
    } on TimeoutException {
      return {
        'tcp': 'timeout',
        'tcp_ms': sw.elapsedMilliseconds,
        'tls': 'skipped',
      };
    } on SocketException catch (e) {
      return {
        'tcp': classifySocketError(e),
        'tcp_ms': sw.elapsedMilliseconds,
        'tcp_error': _short(e),
        'tls': 'skipped',
      };
    } catch (e) {
      return {
        'tcp': 'fail',
        'tcp_ms': sw.elapsedMilliseconds,
        'tcp_error': _short(e),
        'tls': 'skipped',
      };
    }

    if (sni == null || sni.isEmpty) {
      socket.destroy();
      return {...out, 'tls': 'skipped'};
    }
    sw.reset();
    SecureSocket? secure;
    try {
      secure = await SecureSocket.secure(
        socket,
        host: sni,
        onBadCertificate: (_) => true,
      ).timeout(timeout);
      out['tls'] = 'ok';
      out['tls_ms'] = sw.elapsedMilliseconds;
      final proto = secure.selectedProtocol;
      if (proto != null) out['tls_alpn'] = proto;
    } on TimeoutException {
      out['tls'] = 'timeout';
      out['tls_ms'] = sw.elapsedMilliseconds;
    } on HandshakeException catch (e) {
      out['tls'] = classifyTlsError(e);
      out['tls_ms'] = sw.elapsedMilliseconds;
      out['tls_error'] = _short(e);
    } on SocketException catch (e) {
      out['tls'] = classifySocketError(e) == 'reset' ? 'reset' : 'fail';
      out['tls_ms'] = sw.elapsedMilliseconds;
      out['tls_error'] = _short(e);
    } catch (e) {
      out['tls'] = 'fail';
      out['tls_ms'] = sw.elapsedMilliseconds;
      out['tls_error'] = _short(e);
    } finally {
      secure?.destroy();
      socket.destroy();
    }
    return out;
  }

  /// Known-open sites abroad ([urls], null: [currentControlUrls]), raced:
  /// `control` is `ok` as soon as one answers 204 or 200 within
  /// [controlTimeout], and `fail` once none did. If this fails the phone
  /// may have no internet, and the failure is not ours to count. An answer
  /// from our own API during the tap says otherwise (PathFinder.answered,
  /// verdictFor).
  ///
  /// Every site starts at once, so the check takes as long as the fastest
  /// answer, and [controlTimeout] at most. The rest are closed then.
  ///
  /// [only204] counts only a 204 and follows no redirect. A captive portal
  /// answers the 204 page with its login page, or a redirect to it, and
  /// the default check counts that as ok. The keeper asks this way
  /// (Keeper.phoneReach), because there a portal must not read as online.
  ///
  /// On iOS and the desktop, while our tunnel is up and the app's door
  /// checks go around it, the tunnel core makes the fetch
  /// ([_reachThroughCore]).
  Future<Map<String, dynamic>> controlCheck({
    List<String>? urls,
    bool only204 = false,
  }) async {
    final list = urls ?? currentControlUrls;
    if (list.isEmpty) return {'control': 'fail'};
    final sw = Stopwatch()..start();
    final core = await _reachThroughCore(
      list,
      controlTimeout,
      only204 ? _answer204 : _answerOk,
    );
    if (core != null) {
      final url = core.url;
      if (url == null) return {'control': 'fail'};
      return {
        'control': 'ok',
        'control_ms': sw.elapsedMilliseconds,
        'control_url': url,
      };
    }
    final clients = <HttpClient>[];
    final first = Completer<String?>();
    var left = list.length;
    for (final url in list) {
      final client = HttpClient()..connectionTimeout = controlTimeout;
      clients.add(client);
      unawaited(() async {
        try {
          final ok = await () async {
            final req = await client.getUrl(Uri.parse(url));
            if (only204) req.followRedirects = false;
            final res = await req.close();
            if (only204) return res.statusCode == 204;
            return res.statusCode == 204 || res.statusCode == 200;
          }().timeout(controlTimeout);
          if (ok && !first.isCompleted) first.complete(url);
        } catch (_) {
          // The others may still answer.
        } finally {
          left -= 1;
          if (left == 0 && !first.isCompleted) first.complete(null);
        }
      }());
    }
    final url = await first.future;
    for (final c in clients) {
      c.close(force: true);
    }
    if (url == null) return {'control': 'fail'};
    return {
      'control': 'ok',
      'control_ms': sw.elapsedMilliseconds,
      'control_url': url,
    };
  }

  /// Does the phone reach a site inside the country, for a phone that
  /// reached none abroad ([controlCheck]). `control_home` is `ok` when one
  /// of [urls] (null: [currentHomeUrls]) answered, `fail` when none did.
  ///
  /// The phone's network is then up and only its way abroad is cut, as in
  /// Iran in June 2025 and January 2026: not "no internet", and the app
  /// keeps searching (ConnectStage.cutOff). The sites are tried at once.
  /// Any answer counts, a redirect or an error page too: over HTTPS with
  /// the certificate checked it can only come from the site itself, so a
  /// captive portal or any page put in its place does not pass.
  ///
  /// Run only after the sites abroad failed, never on its own: a phone
  /// that reaches them says nothing to a site inside the country. No
  /// user agent is sent.
  ///
  /// Never made on iOS, whatever [urls] holds: the iOS app asks no site
  /// inside a country (StoreRules.asksSitesInIran), and answers `fail` at
  /// once, as it does for an empty list.
  ///
  /// On the desktop, while our tunnel is up and the app's door checks go
  /// around it, the tunnel core makes it ([_reachThroughCore]), with any
  /// answer counting and no redirect followed, as here.
  Future<Map<String, dynamic>> homeCheck({List<String>? urls}) async {
    final list = StoreRules.asksSitesInIran
        ? urls ?? currentHomeUrls
        : const <String>[];
    if (list.isEmpty) return {'control_home': 'fail'};
    final sw = Stopwatch()..start();
    // The connection and the answer each get [homeTimeout] below, so the
    // core gets both.
    final core = await _reachThroughCore(list, homeTimeout * 2, _answerAny);
    if (core != null) {
      final ms = sw.elapsedMilliseconds;
      final url = core.url;
      if (url == null) return {'control_home': 'fail', 'control_home_ms': ms};
      return {
        'control_home': 'ok',
        'control_home_ms': ms,
        'control_home_url': url,
      };
    }
    final clients = <HttpClient>[];
    final first = Completer<String?>();
    var left = list.length;
    for (final url in list) {
      final client = HttpClient()
        ..connectionTimeout = homeTimeout
        ..userAgent = null;
      clients.add(client);
      unawaited(() async {
        try {
          final req = await client.getUrl(Uri.parse(url)).timeout(homeTimeout);
          req.followRedirects = false;
          await req.close().timeout(homeTimeout);
          if (!first.isCompleted) first.complete(url);
        } catch (_) {
          // The others may still answer.
        } finally {
          left -= 1;
          if (left == 0 && !first.isCompleted) first.complete(null);
        }
      }());
    }
    final url = await first.future;
    for (final c in clients) {
      c.close(force: true);
    }
    final ms = sw.elapsedMilliseconds;
    if (url == null) return {'control_home': 'fail', 'control_home_ms': ms};
    return {
      'control_home': 'ok',
      'control_home_ms': ms,
      'control_home_url': url,
    };
  }

  /// What the tunnel core's fetch counts (the channel's `reach`): a 204
  /// or a 200 with redirects followed, only a 204 with no redirect
  /// followed, or any answer with no redirect followed. Only the home
  /// check asks for any answer, and only the desktop asks the core for it:
  /// iOS makes no home check ([homeCheck]).
  static const _answerOk = 'ok';
  static const _answer204 = '204';
  static const _answerAny = 'any';

  /// [urls] asked by the tunnel core, each with [wait], all at once, with
  /// [answer] saying what counts: the address that answered, or a null
  /// url when none did. Null when the core was not asked or gave no
  /// answer, and the caller makes the fetch itself.
  ///
  /// The core is asked only on iOS and the desktop, while our tunnel is up
  /// and the app's door checks go around it (DoorSweep.checksAroundTunnel).
  /// The app's own requests would enter that tunnel, which may be the one
  /// that stopped answering. The core makes the fetch on the device's own
  /// network instead, as Android's app, which its tunnel leaves out, makes
  /// it at all times. The iOS side answers null when the tunnel went down
  /// or the checks are not bound around it; the desktop service answers
  /// with the computer's network whether a tunnel is up or not.
  Future<({String? url})?> _reachThroughCore(
    List<String> urls,
    Duration wait,
    String answer,
  ) async {
    final channel = _channel;
    if (channel == null || !DoorSweep.checksAroundTunnel) return null;
    try {
      final out = await channel
          .invokeMethod<Map<Object?, Object?>>('reach', {
            'urls': urls,
            'timeoutMs': wait.inMilliseconds,
            'answer': answer,
          })
          .timeout(wait + const Duration(seconds: 3));
      if (out == null) return null;
      final url = out['url'];
      if (out['ok'] != true) return (url: null);
      return (url: url is String && url.isNotEmpty ? url : urls.first);
    } catch (_) {
      // Not answered: the app makes the fetch itself, as before.
      return null;
    }
  }

  /// `reset`, `refused`, `unreachable`, `timeout` or `fail`, from the OS
  /// error: Linux's numbers (Android), the BSDs' (iOS, macOS), and Windows'
  /// WSA ones. Windows words its messages in the display language, Persian
  /// on many of the PCs this runs on, so there only the number is read.
  static String classifySocketError(SocketException e) {
    final code = e.osError?.errorCode;
    final msg = (e.osError?.message ?? e.message).toLowerCase();
    if (code == 104 || code == 54 || code == 10054 || msg.contains('reset')) {
      return 'reset';
    }
    if (code == 111 || code == 61 || code == 10061 || msg.contains('refused')) {
      return 'refused';
    }
    if (code == 113 ||
        code == 101 ||
        code == 51 ||
        code == 10051 ||
        code == 10065 ||
        msg.contains('unreachable')) {
      return 'unreachable';
    }
    if (code == 10060 || msg.contains('timed out')) return 'timeout';
    return 'fail';
  }

  /// `reset` when the handshake was cut mid-way, otherwise `handshake`.
  static String classifyTlsError(HandshakeException e) {
    final msg = e.message.toLowerCase();
    if (msg.contains('reset') ||
        msg.contains('eof') ||
        msg.contains('closed')) {
      return 'reset';
    }
    return 'handshake';
  }

  static String _short(Object e) {
    final s = e.toString();
    return s.length > 160 ? s.substring(0, 160) : s;
  }
}
