import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/data/models/connection_data.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The short summary of a crash of the tunnel core leaves the device only
/// while the backend's crash_summary switch is on (#627). The privacy
/// policy and the App Store privacy answers must say so before the switch
/// goes on, so a missing or unreadable switch is off. core_crash itself is
/// sent either way.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the crash summary', () {
    // What Android, iOS, Windows and macOS answer after a crash of the
    // tunnel core.
    const native = MethodChannel('test/crash-native');
    const answer = {
      'network': 'wifi',
      'core_crash': true,
      'core_crash_line': 'fatal error: out of memory',
      'core_crash_func': 'github.com/xtls/xray-core/common/buf.New',
    };

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(native, (call) async => answer);
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(native, null);
      ConnectionData.current = ConnectionData.off;
    });

    Future<Map<String, dynamic>> report(Object? block) {
      ConnectionData.current = ConnectionData.fromJson(block);
      return ConnectDiagnostics(channel: native).platformReport();
    }

    test('is left out while the switch is missing', () async {
      for (final block in [
        null,
        const {'timed_checks': true},
      ]) {
        final out = await report(block);
        expect(out['core_crash'], isTrue, reason: '$block');
        expect(out['network'], 'wifi', reason: '$block');
        expect(out.containsKey('core_crash_line'), isFalse, reason: '$block');
        expect(out.containsKey('core_crash_func'), isFalse, reason: '$block');
      }
    });

    test('is left out while the switch is off or unreadable', () async {
      for (final value in [false, 'true', 1, null]) {
        final out = await report({'crash_summary': value});
        expect(out['core_crash'], isTrue, reason: '$value');
        expect(out.containsKey('core_crash_line'), isFalse, reason: '$value');
        expect(out.containsKey('core_crash_func'), isFalse, reason: '$value');
      }
    });

    test('is sent while the switch is on', () async {
      final out = await report(const {'crash_summary': true});
      expect(out['core_crash'], isTrue);
      expect(out['core_crash_line'], 'fatal error: out of memory');
      expect(
        out['core_crash_func'],
        'github.com/xtls/xray-core/common/buf.New',
      );
    });

    test('a failure report follows the switch too', () async {
      // collect runs the platform report with the network checks.
      ConnectionData.current = ConnectionData.off;
      final out = await ConnectDiagnostics(channel: native).collect();
      expect(out['core_crash'], isTrue);
      expect(out.containsKey('core_crash_line'), isFalse);
      expect(out.containsKey('core_crash_func'), isFalse);
    });
  });
}
