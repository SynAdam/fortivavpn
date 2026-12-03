// Each stop the app makes on purpose tells the platform why (TunnelStop).
// Only iOS reads the reason: every stop there turns iOS's Connect On Demand
// off before the tunnel comes down, so iOS does not start it again (AppStop
// and OnDemand in ios/Runner/TunnelManager.swift). Android and the desktop
// ignore it. These pin the reason the service sends for each stop; the
// callers' own reasons are pinned where they stop (allowance_question_test,
// update_dialog_test, home_tap_stops_test, account_deletion_tunnel_test,
// failure_diagnosis_test).

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/stall_watch.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoDiagnostics extends ConnectDiagnostics {
  _NoDiagnostics() : super(channel: null);

  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async => {'control': 'ok'};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const tunnel = MethodChannel('fortiva/tunnel');
  const statusChannel = EventChannel('fortiva/tunnel/status');

  /// The arguments of every "disconnect" the service sent, in order.
  late List<Object?> stops;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    stops = [];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tunnel, (call) async {
      if (call.method == 'disconnect') stops.add(call.arguments);
      if (call.method == 'getStatus') return 'disconnected';
      return null;
    });
    messenger.setMockStreamHandler(
      statusChannel,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
  });

  tearDown(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tunnel, null);
    messenger.setMockStreamHandler(statusChannel, null);
  });

  /// A service with a tunnel up that it did not start, as the app finds
  /// one at launch.
  Future<VpnService> connected() async {
    final vpn = VpnService(
      events: VpnEventReporter(send: (_, _, _) async {}),
      diagnostics: _NoDiagnostics(),
    );
    addTearDown(vpn.dispose);
    vpn.applyNativeStatus('connected');
    await Future<void>.delayed(Duration.zero);
    expect(vpn.isConnected, isTrue);
    return vpn;
  }

  test('the words are the ones iOS reads', () {
    expect(
      {for (final stop in TunnelStop.values) stop.word},
      {
        'user',
        'allowance',
        'update',
        'account_deleted',
        'stalled',
        'failed',
        'restart',
      },
    );
    expect(TunnelStop.allowance.arguments, {'reason': 'allowance'});
  });

  test('a disconnect is the person\'s own stop', () async {
    final vpn = await connected();
    await vpn.disconnect();
    expect(stops, [
      {'reason': 'user'},
    ]);
  });

  test('a stop for a reason sends that reason, once', () async {
    final vpn = await connected();
    await vpn.stopFor(TunnelStop.allowance);
    expect(stops, [
      {'reason': 'allowance'},
    ]);

    // The next stop without a reason is the person's again.
    vpn.applyNativeStatus('disconnected');
    vpn.applyNativeStatus('connected');
    await Future<void>.delayed(Duration.zero);
    await vpn.disconnect();
    expect(stops.last, {'reason': 'user'});
  });

  test('a stop while the tunnel is already coming down sends its own '
      'reason', () async {
    final vpn = await connected();
    await vpn.stopFor(TunnelStop.update);
    expect(vpn.status, VpnStatus.disconnecting);
    await vpn.stopFor(TunnelStop.allowance);
    expect(stops, [
      {'reason': 'update'},
      {'reason': 'allowance'},
    ]);
  });

  test('a dead tunnel no door could replace comes down as stalled', () async {
    final vpn = await connected();
    vpn.debugStall(
      const StallFinding(
        trigger: StallWatch.triggerCounters,
        probes: 3,
        quietFor: Duration(minutes: 2),
      ),
    );
    expect(vpn.stalled, isTrue);
    await vpn.dropStalled();
    expect(stops, [
      {'reason': 'stalled'},
    ]);
  });
}
