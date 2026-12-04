// What a failed start on iOS files besides the extension's words: iOS's
// error code, whether the extension wrote a record for the start, that
// record's state and the core's build, as numbers and words only. The
// native side is takeStartFailure in ios/Runner/TunnelManager.swift.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Row {
  _Row(this.type, this.diag);
  final VpnEventType type;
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
    rows.add(_Row(type, diag));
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
  Future<Map<String, dynamic>> platformReport() async => {};
}

/// What the native side gives for a start iOS ended, with keys that must
/// never reach a report mixed in.
const _answer = {
  'start_record': 1,
  'record_state': 'starting',
  'ne_error_code': 12,
  'core': '2.5.0+84',
  // Not facts: an id, an address, a link and a nested map.
  'start_id': 'not-a-number',
  'server': '192.0.2.10',
  'link': 'vless://00000000-0000-4000-8000-000000000000@192.0.2.10:443',
  'memory': {'footprint_mib': 1},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the facts of a failed start', () {
    test('only the numbers, the state word and the build pass', () {
      expect(startFailureFacts(_answer), {
        'start_record': 1,
        'record_state': 'starting',
        'ne_error_code': 12,
        'core': '2.5.0+84',
      });
    });

    test('anything else is dropped', () {
      expect(
        startFailureFacts({
          'start_record': '1',
          'ne_error_code': double.nan,
          'record_state': 'Running at 192.0.2.1',
          'core': '192.0.2.1+0',
        }),
        isEmpty,
      );
      for (final core in [
        '198.51.100.20',
        'vless://x',
        '2.5.0',
        '2.5.0+84 (core)',
        '',
      ]) {
        expect(startFailureFacts({'core': core}), isEmpty, reason: core);
      }
      expect(startFailureFacts(null), isEmpty);
      expect(startFailureFacts('ended'), isEmpty);
    });
  });

  group('a failed start', () {
    const channel = MethodChannel('fortiva/tunnel');
    const door = Server(
      id: 'dedicated-0',
      name: 'Fortiva DE',
      country: 'Germany',
      city: 'Nuremberg',
      connectionUri: 'vless://u@198.51.100.20:443?security=reality#DE',
      flagEmoji: '',
      isDedicated: true,
      door: 'xhttp-reality',
    );
    late _Reporter reporter;
    late VpnService service;
    late List<String> asked;
    Object? answer;

    void start({required bool ios}) {
      VpnService.tunnelEndsOverride = ios;
      service = VpnService(events: reporter, diagnostics: _Diagnostics());
    }

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      asked = [];
      answer = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            asked.add(call.method);
            return call.method == 'startFailure' ? answer : null;
          });
      reporter = _Reporter();
    });

    tearDown(() {
      service.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      VpnService.tunnelEndsOverride = null;
    });

    Future<Map<String, dynamic>> failedDiag() async {
      await pumpEventQueue();
      return reporter.rows
              .singleWhere((r) => r.type == VpnEventType.connectFailed)
              .diag ??
          const {};
    }

    test('on iOS it carries the facts beside the extension\'s words', () async {
      start(ios: true);
      answer = _answer;
      await service.connect(door, attemptId: 'a' * 32);
      service.applyNativeStatus('failed:session:ended');

      final diag = await failedDiag();
      expect(diag, containsPair('native_step', 'session'));
      expect(diag, containsPair('native_reason', 'ended'));
      expect(diag, containsPair('start_record', 1));
      expect(diag, containsPair('record_state', 'starting'));
      expect(diag, containsPair('ne_error_code', 12));
      expect(diag, containsPair('core', '2.5.0+84'));
      expect(
        diag,
        containsPair('control', 'ok'),
        reason: 'the diagnosis stays',
      );
      for (final key in ['start_id', 'server', 'link', 'memory']) {
        expect(diag.containsKey(key), isFalse, reason: key);
      }
      expect(asked.where((m) => m == 'startFailure'), hasLength(1));
    });

    test('without an answer the failure is filed as before', () async {
      start(ios: true);
      await service.connect(door, attemptId: 'a' * 32);
      service.applyNativeStatus('failed:session:ended');

      final diag = await failedDiag();
      expect(diag, {
        'control': 'ok',
        'native_step': 'session',
        'native_reason': 'ended',
      });
    });

    test('elsewhere the native side is not asked', () async {
      start(ios: false);
      answer = _answer;
      await service.connect(door, attemptId: 'a' * 32);
      service.applyNativeStatus('failed:core:port_in_use');

      final diag = await failedDiag();
      expect(asked, isNot(contains('startFailure')));
      expect(diag.containsKey('start_record'), isFalse);
      expect(diag, containsPair('native_reason', 'port_in_use'));
    });
  });
}
