import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/utils/core_resolvers.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The DNS screen and the core agree on what a resolver is. The shared Go
/// core refuses a whole start for one it cannot read, so text the screen
/// took and the core refused made every start fail with a config error
/// until the person changed DNS.

/// What Go's netip.ParseAddr, then Is4, says of each text: the core's rule
/// (dnsServers in windows/core/internal/config/config.go). Read from Go
/// 1.25 when this table was written. RunnerTests.swift holds the same table
/// for the iOS extension (TunnelPayload.isCoreResolver).
const coreSays = <String, bool>{
  '1.1.1.1': true,
  '0.0.0.0': true,
  '255.255.255.255': true,
  '9.9.9.9': true,
  '10.0.0.1': true,
  '192.0.2.53': true,
  '01.1.1.1': false,
  '1.1.1.01': false,
  '00.1.1.1': false,
  '192.0.2.010': false,
  '1.1.1.0001': false,
  '256.1.1.1': false,
  '1111.1.1.1': false,
  '1.1.1': false,
  '1.1.1.1.1': false,
  '1..1.1': false,
  '.1.1.1': false,
  '1.1.1.1.': false,
  '+1.1.1.1': false,
  '-0.1.1.1': false,
  '0x1.1.1.1': false,
  '1.1.1.1:53': false,
  '1.1.1.1/32': false,
  '1.1.1.1%en0': false,
  '2001:db8::1': false,
  '::ffff:192.0.2.1': false,
  'one.one.one.one': false,
  '١.١.١.١': false,
  '': false,
};

Server _door() => Server(
  id: 'dedicated-door',
  name: 'door',
  country: '',
  city: 'door',
  connectionUri: 'vless://u@203.0.113.10:443?type=tcp#door',
  flagEmoji: '',
  isDedicated: true,
  door: 'xhttp-reality',
  serverId: 10,
);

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

  group('CoreResolvers.accepts', () {
    for (final MapEntry(key: text, value: ok) in coreSays.entries) {
      test('${ok ? 'takes' : 'refuses'} "$text"', () {
        expect(CoreResolvers.accepts(text), ok);
      });
    }
  });

  group('CoreResolvers.usable', () {
    test('drops what the core refuses and keeps the order', () {
      expect(
        CoreResolvers.usable(' 01.1.1.1, 192.0.2.53 ,,0x1.1.1.1,198.51.100.53'),
        ['192.0.2.53', '198.51.100.53'],
      );
      expect(CoreResolvers.usable(['192.0.2.53', '256.0.0.1', 7]), [
        '192.0.2.53',
      ]);
      expect(CoreResolvers.usable('01.1.1.1'), isEmpty);
      expect(CoreResolvers.usable(null), isEmpty);
    });
  });

  group('connect', () {
    const channel = MethodChannel('com.vpn.fortivavpn/tunnel');
    late Map<Object?, Object?> sent;
    late VpnService service;

    Future<void> connectWith(String? dns) async {
      SharedPreferences.setMockInitialValues({'pref_remote_dns': ?dns});
      sent = {};
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'connect') {
              sent = Map.of(call.arguments as Map<Object?, Object?>);
            }
            return call.method == 'getStatus' ? 'disconnected' : null;
          });
      service = VpnService(
        events: VpnEventReporter(send: (_, _, _) async {}),
        diagnostics: _FakeDiagnostics(),
      );
      await service.connect(_door());
    }

    tearDown(() {
      service.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('sends only the saved resolvers the core takes', () async {
      await connectWith('01.1.1.1,192.0.2.53');
      expect(sent['link'], isNotNull);
      expect(sent['dns'], '192.0.2.53');
    });

    test('sends no resolver when the core would take none of them', () async {
      await connectWith('192.0.2.010');
      expect(sent['link'], isNotNull);
      expect(sent.containsKey('dns'), isFalse);
    });

    test('sends the saved resolvers as they were when all are good', () async {
      await connectWith('192.0.2.53,198.51.100.53');
      expect(sent['dns'], '192.0.2.53,198.51.100.53');
    });
  });
}
