// How the ends of Windows tunnels are filed. Closing the window quits the
// app and leaves the tunnel up in the service, so a tunnel that ended after
// that got no end row (clients #583). The service keeps each end
// (windows/core/internal/tunnelend), and the app files the ones it did not
// see at its next launch, through the same store Android's ends use.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/desktop_core.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/desktop_tunnel.dart';
import 'package:fortiva_vpn/services/tunnel_ends.dart';
import 'package:fortiva_vpn/services/tunnel_pipe.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'desktop_tunnel_test.dart' show FakeService;

/// Counts the drop probes, which an end no failure made must not run.
class _CountingDiagnostics extends ConnectDiagnostics {
  _CountingDiagnostics() : super(channel: null);

  int runs = 0;

  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async {
    runs++;
    return {'control': 'ok'};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const tunnel = MethodChannel('fortiva/tunnel');
  const statusChannel = EventChannel('fortiva/tunnel/status');

  late FakeService service;
  late List<Map<String, Object?>> kept;
  late List<Map<String, dynamic>> sent;
  late VpnEventReporter reporter;
  late _CountingDiagnostics diagnostics;

  /// The service's answers: its kept ends, marked as the app files them.
  Object? answer(String method, Map<String, dynamic> params) {
    switch (method) {
      case 'tunnelEnds':
        return kept;
      case 'tunnelEndsFiled':
        final ids = (params['ids'] as List).cast<String>();
        kept.removeWhere((e) => ids.contains(e['id']));
        return null;
      case 'disconnect':
        return {'seq': 9, 'state': 'disconnected'};
    }
    throw TunnelCallException('UNKNOWN_METHOD', method);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    kept = [];
    sent = [];
    diagnostics = _CountingDiagnostics();
    service = await FakeService.start(answer);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tunnel, (call) async {
      if (call.method == 'getStatus') return 'disconnected';
      return null;
    });
    messenger.setMockStreamHandler(
      statusChannel,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    reporter = VpnEventReporter(
      send: (_, events, _) async => sent.addAll(events),
      deviceId: () async => 'DEV-1',
      appVersion: () async => '2.9.0',
      platform: 'windows',
      osVersion: '10.0.26100',
      networkType: () async => 'wifi',
      queues: const [],
    );
  });

  tearDown(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tunnel, null);
    messenger.setMockStreamHandler(statusChannel, null);
    DesktopCore.macOSForTest = null;
    await service.close();
  });

  /// The service's ends, read through DesktopTunnel as the app reads them.
  ChannelTunnelEndStore store() => ChannelTunnelEndStore(
    DesktopTunnel(pipe: UnixSocketPipe(service.path)).method,
  );

  VpnService app() {
    final vpn = VpnService(
      events: reporter,
      diagnostics: diagnostics,
      android: false,
      ios: false,
      tunnelEnds: store(),
    );
    addTearDown(vpn.dispose);
    return vpn;
  }

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<void> settle() async {
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      if (sent.isNotEmpty && await reporter.pending() == 0) return;
    }
  }

  Map<String, Object?> end(String id, String ended, int ranS, String reason) =>
      {
        'id': id,
        'ended_ms': DateTime.parse(ended).millisecondsSinceEpoch,
        'ran_s': ranS,
        'reason': reason,
      };

  group('the service', () {
    test('gives its ends through DesktopTunnel, oldest first', () async {
      kept = [
        end('1797850800000', '2026-12-21T11:00:00Z', 60, 'killed'),
        end('1797847200000', '2026-12-21T10:00:00Z', 95, 'signed_out'),
      ];
      final ends = await store().unfiled();
      expect(ends, [
        TunnelEnd(
          id: '1797847200000',
          endedAt: DateTime.utc(2026, 12, 21, 10),
          ran: const Duration(seconds: 95),
          reason: endReasonSignedOut,
        ),
        TunnelEnd(
          id: '1797850800000',
          endedAt: DateTime.utc(2026, 12, 21, 11),
          ran: const Duration(seconds: 60),
          reason: dropReasonKilled,
        ),
      ]);
      expect(service.requests.single['method'], 'tunnelEnds');
    });

    test('is told which ends the app filed', () async {
      expect(await store().filed(['1797847200000']), isTrue);
      final request = service.requests.single;
      expect(request['method'], 'tunnelEndsFiled');
      expect(request['params'], {
        'ids': ['1797847200000'],
      });
    });

    test('that does not have the calls gives nothing', () async {
      await service.close();
      service = await FakeService.start(
        (method, _) => throw TunnelCallException('UNKNOWN_METHOD', method),
      );
      expect(await store().unfiled(), isNull);
      expect(await store().filed(['1']), isFalse);
    });
  });

  group('an end the service kept while the app was closed', () {
    test('a sign-out, a shut down and an update are filed as disconnected, '
        'with no probes', () async {
      kept = [
        end('1797840000000', '2026-12-21T08:30:00Z', 1800, 'signed_out'),
        end('1797843600000', '2026-12-21T09:20:00Z', 600, 'phone_restart'),
        end('1797847200000', '2026-12-21T10:00:00Z', 95, 'app_update'),
      ];
      app();
      await until(() => kept.isEmpty);
      await settle();

      expect(sent.map((e) => e['type']), [
        'disconnected',
        'disconnected',
        'disconnected',
      ]);
      expect(sent.map((e) => e['platform']), everyElement('windows'));
      expect(sent.map((e) => e['client_ts']), [
        '2026-12-21T08:30:00.000Z',
        '2026-12-21T09:20:00.000Z',
        '2026-12-21T10:00:00.000Z',
      ]);
      expect(sent.map((e) => e['duration_seconds']), [1800, 600, 95]);
      for (final row in sent) {
        expect(row.containsKey('error'), isFalse);
        expect(row['diag'], {'found_at_launch': true});
      }
      expect(diagnostics.runs, 0);
    });

    test('a service that stopped or died is a drop, killed', () async {
      kept = [end('1797847200000', '2026-12-21T10:00:00Z', 95, 'killed')];
      app();
      await until(() => kept.isEmpty);
      await settle();

      final row = sent.single;
      expect(row['type'], 'dropped');
      expect(row['error'], dropReasonKilled);
      expect(row['diag'], {
        'drop_reason': dropReasonKilled,
        'found_at_launch': true,
      });
      expect(row['duration_seconds'], 95);
    });

    test('the person\'s own stop, which the window closed before it '
        'finished, is filed as disconnected, with no probes', () async {
      kept = [end('1797847200000', '2026-12-21T10:00:00Z', 95, 'user_stop')];
      app();
      await until(() => kept.isEmpty);
      await settle();

      final row = sent.single;
      expect(row['type'], 'disconnected');
      expect(row.containsKey('error'), isFalse);
      expect(row['diag'], {'found_at_launch': true});
      expect(row['duration_seconds'], 95);
      expect(diagnostics.runs, 0);
    });

    test('is marked filed, so the next launch files nothing', () async {
      kept = [end('1797847200000', '2026-12-21T10:00:00Z', 95, 'signed_out')];
      app();
      await until(() => kept.isEmpty);
      await settle();
      app();
      await until(
        () =>
            service.requests.where((r) => r['method'] == 'tunnelEnds').length >=
            2,
      );
      await settle();
      expect(sent, hasLength(1));
    });
  });

  test(
    'the app tells the service when the person stopped the tunnel',
    () async {
      final method = DesktopTunnel(pipe: UnixSocketPipe(service.path)).method;
      await method.invokeMethod('disconnect', TunnelStop.user.arguments);
      await method.invokeMethod('disconnect', TunnelStop.stalled.arguments);
      await method.invokeMethod('disconnect');

      final stops = service.requests.where((r) => r['method'] == 'disconnect');
      expect(stops.map((r) => r['params']), [
        {'reason': 'user'},
        {'reason': 'stalled'},
        null,
      ]);
    },
  );

  test('a stop of the service the app sees is one drop, and the next launch '
      'files none', () async {
    final vpn = app();
    vpn.applyNativeStatus('connected');
    await until(() => vpn.status == VpnStatus.connected);
    // The service stops with the window open: it keeps the end, then the
    // app's watch hears the tunnel was killed.
    kept = [
      {
        'id': '1797847200000',
        'ended_ms': DateTime.now().millisecondsSinceEpoch,
        'ran_s': 95,
        'reason': 'killed',
      },
    ];
    vpn.applyNativeStatus(
      DesktopTunnel.statusLine({
        'seq': 7,
        'state': 'disconnected',
        'reason': 'killed',
      }),
    );
    await until(() => kept.isEmpty);
    await settle();
    expect(vpn.status, VpnStatus.disconnected);
    expect(sent.map((e) => e['type']), ['dropped']);
    expect(sent.single['error'], dropReasonKilled);
    expect(sent.single['diag']['found_at_launch'], isNull);

    int asked() =>
        service.requests.where((r) => r['method'] == 'tunnelEnds').length;
    final before = asked();
    app();
    await until(() => asked() > before);
    await settle();
    expect(sent, hasLength(1));
  });

  test('a sign-out the app sees is a disconnect, as the one it finds at '
      'launch', () async {
    final vpn = app();
    vpn.applyNativeStatus('connected');
    await until(() => vpn.status == VpnStatus.connected);
    vpn.applyNativeStatus('disconnected:$endReasonSignedOut');
    await settle();

    expect(vpn.status, VpnStatus.disconnected);
    expect(sent.map((e) => e['type']), ['disconnected']);
    expect(diagnostics.runs, 0);
  });

  test('Android and the desktop clients keep the ends, other platforms '
      'do not', () {
    expect(VpnService.keepsTunnelEnds(android: true), isTrue);
    expect(VpnService.keepsTunnelEnds(android: false), isFalse);
    DesktopCore.macOSForTest = true;
    expect(VpnService.keepsTunnelEnds(android: false), isTrue);
  });
}
