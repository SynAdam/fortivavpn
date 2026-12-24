import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/data/models/checklist_settings.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/desktop_tunnel.dart';
import 'package:fortiva_vpn/services/door_sweep.dart';
import 'package:fortiva_vpn/services/tunnel_pipe.dart';

import 'desktop_tunnel_test.dart' show FakeService;

void main() {
  // The control fetch on Windows and macOS: the desktop tunnel service
  // makes it on the computer's own network while it says its checks go
  // around the tunnel, so a tunnel that carries nothing does not read as
  // a computer without internet. Otherwise the app makes it itself, as
  // before, and its request enters the tunnel. No Flutter binding here,
  // so the app's own fetch reaches a server on this machine.
  group('on the desktop', () {
    late HttpServer site;
    late String url;
    late int hits;
    late FakeService service;
    late Map<String, Object?> Function(Map<String, dynamic> params) reach;
    late ConnectDiagnostics diagnostics;

    setUp(() async {
      ChecklistSettings.current = null;
      DoorSweep.checksAroundTunnel = false;
      hits = 0;
      site = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      site.listen((request) {
        hits++;
        request.response
          ..statusCode = HttpStatus.noContent
          ..close();
      });
      url = 'http://127.0.0.1:${site.port}/generate_204';
      reach = (params) => {'ok': true, 'ms': 48, 'url': url};
      service = await FakeService.start(
        (method, params) => method == 'reach' ? reach(params) : null,
      );
      diagnostics = ConnectDiagnostics(
        channel: DesktopTunnel(pipe: UnixSocketPipe(service.path)).method,
      );
    });

    tearDown(() async {
      DoorSweep.checksAroundTunnel = false;
      await service.close();
      await site.close(force: true);
    });

    List<Map<String, dynamic>> reaches() =>
        service.requests.where((r) => r['method'] == 'reach').toList();

    test('the service makes the control fetch while it says the checks go '
        'around the tunnel', () async {
      DoorSweep.checksAroundTunnel = true;
      final out = await diagnostics.controlCheck(urls: [url]);
      expect(out['control'], 'ok');
      expect(out['control_url'], url);
      expect(hits, 0, reason: 'the app did not fetch through the tunnel');
      expect(reaches().single['params'], {
        'urls': [url],
        'timeoutMs': ConnectDiagnostics.controlTimeout.inMilliseconds,
        'answer': 'ok',
      });
    });

    test('a dead tunnel on a network that is up reads as online', () async {
      DoorSweep.checksAroundTunnel = true;
      // The site cannot be reached through the tunnel, and the service
      // reaches it around the tunnel.
      await site.close(force: true);
      final out = await diagnostics.controlCheck(urls: [url]);
      expect(out['control'], 'ok');
    });

    test('the service reaching nothing is a computer without internet, and '
        'the app does not ask through the tunnel after it', () async {
      DoorSweep.checksAroundTunnel = true;
      reach = (_) => {'ok': false, 'ms': 4000};
      expect(await diagnostics.controlCheck(urls: [url]), {'control': 'fail'});
      expect(hits, 0);
    });

    test('the check of a site inside the country goes to the service with '
        'any answer counting', () async {
      DoorSweep.checksAroundTunnel = true;
      final out = await diagnostics.homeCheck(urls: [url]);
      expect(out['control_home'], 'ok');
      expect(out['control_home_url'], url);
      expect(hits, 0);
      expect(reaches().single['params'], {
        'urls': [url],
        'timeoutMs': ConnectDiagnostics.homeTimeout.inMilliseconds * 2,
        'answer': 'any',
      });
    });

    test('without the service\'s yes the app makes both fetches itself, and '
        'the service is not asked', () async {
      expect((await diagnostics.controlCheck(urls: [url]))['control'], 'ok');
      expect((await diagnostics.homeCheck(urls: [url]))['control_home'], 'ok');
      expect(hits, 2);
      expect(reaches(), isEmpty);
    });

    test('a service that refuses or is gone leaves the fetch to the '
        'app', () async {
      DoorSweep.checksAroundTunnel = true;
      reach = (_) =>
          throw const TunnelCallException('BAD_REQUEST', 'reach: bad');
      expect((await diagnostics.controlCheck(urls: [url]))['control'], 'ok');
      expect(hits, 1);

      final gone = ConnectDiagnostics(
        channel: DesktopTunnel(
          pipe: UnixSocketPipe('${service.path}-missing'),
        ).method,
      );
      expect((await gone.controlCheck(urls: [url]))['control'], 'ok');
      expect(hits, 2);
    });
  });

  test('classifies socket errors the way the backend expects', () {
    String c(int code, String msg) => ConnectDiagnostics.classifySocketError(
      SocketException(msg, osError: OSError(msg, code)),
    );
    expect(c(104, 'Connection reset by peer'), 'reset');
    expect(c(111, 'Connection refused'), 'refused');
    expect(c(113, 'No route to host'), 'unreachable');
    expect(c(110, 'Connection timed out'), 'timeout');
    expect(c(1, 'something else'), 'fail');
  });

  test('reads Windows socket errors by number, whatever the language', () {
    String c(int code) => ConnectDiagnostics.classifySocketError(
      // Persian Windows words these in Persian, so no word can be matched.
      SocketException('x', osError: OSError('خطا', code)),
    );
    expect(c(10054), 'reset');
    expect(c(10061), 'refused');
    expect(c(10051), 'unreachable');
    expect(c(10065), 'unreachable');
    expect(c(10060), 'timeout');
  });

  test('a handshake cut mid-way reads as reset', () {
    expect(
      ConnectDiagnostics.classifyTlsError(
        HandshakeException('Connection reset by peer'),
      ),
      'reset',
    );
    expect(
      ConnectDiagnostics.classifyTlsError(
        HandshakeException('CERTIFICATE_VERIFY_FAILED'),
      ),
      'handshake',
    );
  });

  test('ip literals skip dns', () async {
    final d = ConnectDiagnostics();
    expect(await d.dnsCheck('198.51.100.202'), {'dns': 'skipped'});
    expect(ConnectDiagnostics.isIpLiteral('2001:db8:f21::1'), isTrue);
    expect(ConnectDiagnostics.isIpLiteral('example.com'), isFalse);
  });

  test(
    'collect without a host runs only the control and platform parts',
    () async {
      final d = ConnectDiagnostics();
      final out = await d.collect(host: null);
      expect(out.containsKey('tcp'), isFalse);
      expect(out.containsKey('dns'), isFalse);
      expect(out['control'], anyOf('ok', 'fail'));
      expect(out['diag_ms'], isA<int>());
    },
  );
}
