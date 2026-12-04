// After iOS stops a tunnel for an internal error of its own (stop 17), the
// native side starts it again once the app runs, with no call to Dart
// (OnDemand.restartAfterInternalStop in ios/Runner/TunnelManager.swift).
// Dart sees only the status lines of that start. These tests drive them as
// the status stream carries them.

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Row {
  _Row(this.type, this.error, this.diag);
  final VpnEventType type;
  final String? error;
  final Map<String, dynamic>? diag;
}

class _Reporter extends VpnEventReporter {
  _Reporter() : super(send: (_, _, _) async {});

  final rows = <_Row>[];

  @override
  Future<void> record(
    VpnEventType type, {
    String? serverHost,
    String? door,
    String? attemptId,
    Map<String, dynamic>? strategy,
    Duration? duration,
    String? error,
    Map<String, dynamic>? diag,
    int? bytesUp,
    int? bytesDown,
    DateTime? at,
  }) async {
    rows.add(_Row(type, error, diag));
  }
}

class _Diagnostics extends ConnectDiagnostics {
  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async => {'control': 'ok'};

  @override
  Future<Map<String, dynamic>> platformReport() async => {'network': 'wifi'};
}

/// What the native side gives for the drop: the extension's record of the
/// stop, and what the app knows of Connect On Demand at it.
const _stop17 = {
  'record_state': 'stopped',
  'stop_code': 17,
  'ran_s': 329.0,
  'alive_age_s': 0.4,
  'footprint_mib': 22.6,
  'footprint_peak_mib': 24.0,
  'ne_error_code': 0,
  'on_demand': 0,
  'on_demand_wish': 1,
  'restarted': 1,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fortiva/tunnel');
  late _Reporter reporter;
  late Map<String, Object?> answers;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    answers = {};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          channel,
          (call) async => answers[call.method],
        );
    reporter = _Reporter();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    VpnService.tunnelEndsOverride = null;
  });

  /// iOS's side, with a tunnel up and a traffic check that passes.
  VpnService upOnIos() {
    VpnService.tunnelEndsOverride = true;
    final vpn = VpnService(
      events: reporter,
      diagnostics: _Diagnostics(),
      trafficCheck: () async => true,
    );
    vpn.applyNativeStatus('connected');
    answers['tunnelEnd'] = _stop17;
    return vpn;
  }

  Iterable<_Row> rows(VpnEventType type) =>
      reporter.rows.where((r) => r.type == type);

  test('the drop says the app starts the tunnel again, and the new start '
      'shows as connected', () {
    fakeAsync((async) {
      final vpn = upOnIos();
      async.elapse(const Duration(milliseconds: 1));

      vpn.applyNativeStatus('disconnected:$dropReasonKilled');
      async.elapse(const Duration(seconds: 1));
      final drop = rows(VpnEventType.dropped).single;
      expect(drop.error, dropReasonKilled);
      expect(drop.diag, containsPair('stop_code', 17));
      expect(drop.diag, containsPair('restarted', 1));
      expect(drop.diag, containsPair('on_demand', 0));
      expect(drop.diag, containsPair('on_demand_wish', 1));
      expect(vpn.status, VpnStatus.disconnected);

      // The native side's own start, as iOS reports it.
      vpn.applyNativeStatus('connecting');
      expect(vpn.status, VpnStatus.connecting);
      vpn.applyNativeStatus('connected');
      expect(vpn.status, VpnStatus.connected);
      async.elapse(const Duration(seconds: 3));
      expect(vpn.isVerifying, isFalse);
      expect(vpn.status, VpnStatus.connected);
      expect(rows(VpnEventType.connected), hasLength(1));
      expect(rows(VpnEventType.dropped), hasLength(1));
      vpn.dispose();
    });
  });

  test('a restart iOS ends leaves the person a screen to connect from, not '
      'a start that never ends', () {
    fakeAsync((async) {
      final vpn = upOnIos();
      async.elapse(const Duration(milliseconds: 1));
      vpn.applyNativeStatus('disconnected:$dropReasonKilled');
      async.elapse(const Duration(seconds: 1));

      vpn.applyNativeStatus('connecting');
      vpn.applyNativeStatus('failed:session:ended');
      async.elapse(const Duration(seconds: 1));
      expect(vpn.status, VpnStatus.error);
      expect(vpn.isConnected, isFalse);
      // No connect of the app waited for that start.
      expect(rows(VpnEventType.connectFailed), isEmpty);
      vpn.dispose();
    });
  });
}
