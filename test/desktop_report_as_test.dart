// Whom the desktop tunnel service's heartbeats are for while the window is
// closed (clients #583). Closing the window quits the app and leaves the
// tunnel up in the service, which then sends the app's heartbeats
// (windows/core/internal/keeper). The app tells it whom they are for once
// the tunnel's traffic is verified, and only while the person shares
// connection diagnostics.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/account_service.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/desktop_tunnel.dart';
import 'package:fortiva_vpn/services/stall_watch.dart';
import 'package:fortiva_vpn/services/tunnel_pipe.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'desktop_tunnel_test.dart' show FakeService;

const _door = Server(
  id: 'dedicated-edge-a.example:443',
  name: 'edge-a',
  country: '',
  city: 'edge-a',
  connectionUri: 'vless://u@edge-a.example:443?type=tcp#edge-a',
  flagEmoji: '',
  isDedicated: true,
  door: 'xhttp-reality',
);

/// Whom this app's heartbeats are for, besides the attempt. A made-up id
/// and a documentation address.
const _who = {
  'deviceId': '6f1c2d3e-4a5b-4c6d-8e7f-0a1b2c3d4e5f',
  'apiBase': 'https://api.example.test',
  'relays': [
    {
      'url': 'https://192.0.2.10:8443',
      'pin': 'abababababababababababababababababababababababababababababababab',
    },
  ],
  'appVersion': '2.9.0',
  'platform': 'windows',
};

class _FakeDiagnostics extends ConnectDiagnostics {
  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async => const {};

  @override
  Future<Map<String, dynamic>> platformReport() async => const {};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const tunnel = MethodChannel('fortiva/tunnel');
  const statusChannel = EventChannel('fortiva/tunnel/status');

  late FakeService service;
  late DesktopTunnel desktop;

  /// What the service was told: the params of each "reportAs".
  List<Map<String, dynamic>?> told() => [
    for (final r in service.requests)
      if (r['method'] == 'reportAs') r['params'] as Map<String, dynamic>?,
  ];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    service = await FakeService.start((method, params) => null);
    // The service's call goes through DesktopTunnel with the app's own
    // sharing switch; the rest of the channel stands in for the tunnel.
    desktop = DesktopTunnel(
      pipe: UnixSocketPipe(service.path),
      reportingAs: () async => _who,
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tunnel, (call) async {
      switch (call.method) {
        case 'reportAs':
          return desktop.invoke(call.method, call.arguments);
        case 'getStatus':
          return 'disconnected';
      }
      return null;
    });
    messenger.setMockStreamHandler(
      statusChannel,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
  });

  tearDown(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tunnel, null);
    messenger.setMockStreamHandler(statusChannel, null);
    AccountService.desktopOverride = null;
    AccountService.instance.backendDelete = null;
    await service.close();
  });

  VpnService app({bool desktop = true}) {
    final vpn = VpnService(
      events: VpnEventReporter(send: (_, _, _) async {}, queues: const []),
      diagnostics: _FakeDiagnostics(),
      android: false,
      ios: false,
      reportsToService: desktop,
      trafficCheck: () async => true,
    );
    addTearDown(vpn.dispose);
    return vpn;
  }

  Future<void> until(bool Function() done) async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!done()) {
      if (DateTime.now().isAfter(deadline)) fail('timed out waiting');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// Dial [_door], let the platform say the tunnel is up, and wait for its
  /// traffic to be verified.
  Future<DateTime> verified(VpnService vpn) async {
    final before = DateTime.now();
    unawaited(vpn.connect(_door));
    await until(() => vpn.isConnecting);
    vpn.applyNativeStatus('connected');
    expect(vpn.isVerifying, isTrue);
    // Up, not verified yet: the service hears nothing.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(told(), isEmpty);
    await until(() => !vpn.isVerifying);
    return before;
  }

  test('after a verified connect the service hears whom its beats are for, '
      'and the attempt behind the tunnel', () async {
    final vpn = app();
    final before = await verified(vpn);
    await until(() => told().isNotEmpty);

    final params = told().single!;
    expect({...params}..remove('attempt'), {
      ..._who,
      'osVersion': ?params['osVersion'],
    });
    final attempt = params['attempt'] as Map<String, dynamic>;
    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString(VpnService.attemptKey)!) as Map;
    expect(attempt['attemptId'], saved['attempt_id']);
    expect(attempt['attemptId'], isNotEmpty);
    expect(attempt['door'], 'xhttp-reality');
    expect(attempt['moves'], 0);
    expect(attempt['failovers'], 0);
    final connected = DateTime.fromMillisecondsSinceEpoch(
      attempt['connectedMs'] as int,
    );
    expect(connected.isBefore(before), isFalse);
    expect(attempt['verifiedMs'], vpn.verifiedAt!.millisecondsSinceEpoch);
    // Nothing else of the attempt: no link.
    expect(
      attempt.keys.toSet().difference({
        'attemptId',
        'door',
        'strategy',
        'serverHost',
        'connectedMs',
        'verifiedMs',
        'moves',
        'failovers',
      }),
      isEmpty,
    );
  });

  test('sharing off tells the service to forget them, and nothing more is '
      'sent until it is on again', () async {
    final vpn = app();
    await verified(vpn);
    await until(() => told().length == 1);

    await VpnEventReporter.setSharing(false);
    await vpn.sharingChanged(false);
    await until(() => told().length == 2);
    expect(told().last, anyOf(isNull, isEmpty));

    // A change of the attempt while sharing is off: the service is told
    // to forget, never told whom.
    await vpn.sharingChanged(true);
    await until(() => told().length == 3);
    expect(told().last, anyOf(isNull, isEmpty));

    await VpnEventReporter.setSharing(true);
    await vpn.sharingChanged(true);
    await until(() => told().length == 4);
    expect(told().last!['deviceId'], _who['deviceId']);
  });

  test('a tunnel found dead: the service forgets them, as the app sends no '
      'more beats for it', () async {
    final vpn = app();
    await verified(vpn);
    await until(() => told().length == 1);
    vpn.debugStall(
      const StallFinding(
        trigger: StallWatch.triggerCounters,
        probes: 3,
        quietFor: Duration(minutes: 2),
      ),
    );
    await until(() => told().length == 2);
    expect(told().last, anyOf(isNull, isEmpty));
    // A change of the dead tunnel's attempt is not sent.
    await vpn.sharingChanged(true);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(told(), hasLength(2));
  });

  test('a phone tells no service', () async {
    final vpn = app(desktop: false);
    await verified(vpn);
    await vpn.sharingChanged(false);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(told(), isEmpty);
  });

  test('an account deletion tells the service to forget them', () async {
    AccountService.desktopOverride = true;
    AccountService.instance.backendDelete = () async {};
    await AccountService.instance.deleteAccount();
    await until(() => told().isNotEmpty);
    expect(told().single, anyOf(isNull, isEmpty));
  });
}
