import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/api_routes.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The relays while this app's own calls go into the tunnel: on iOS,
/// Windows and macOS with a tunnel up (ApiClient.appTrafficInTunnel). A
/// relay dialled by address goes through the tunnel then, so how it does
/// says nothing about the phone's own network. On 2026-12-06 one burst of
/// such failures on an iPhone put every relay at the back for 30 minutes,
/// and the IPv6 relays were refused at once by the iOS core.
const _pin = 'abababababababababababababababababababababababababababababababab';
const _v4a = ApiRelay(url: 'https://203.0.113.5:443', pin: _pin);
const _v6 = ApiRelay(url: 'https://[2001:db8::5]:443', pin: _pin);
const _v4b = ApiRelay(url: 'https://203.0.113.6:443', pin: _pin);

http.Response _ok() => http.Response(jsonEncode({'ok': true}), 200);

/// Stands in for the platform's answer on whether a tunnel is up.
class _FakeVpn extends VpnService {
  _FakeVpn() : super(events: VpnEventReporter(send: (_, _, _) async {}));

  bool connected = false;

  @override
  bool get isConnected => connected;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final at = DateTime.utc(2026, 12, 6, 1, 47);
  late List<String> asked;
  late List<String> labels;
  late List<ApiRelay> failed;
  late List<ApiRelay> worked;
  late List<String> bodies;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiRelays.resetForTest();
    ApiClient.lastAnsweredAt = null;
    asked = [];
    labels = [];
    failed = [];
    worked = [];
    bodies = [];
    ApiClient.onRouteAttempt = (a) => labels.add(a.route);
  });
  tearDown(() {
    ApiClient.onRouteAttempt = null;
    ApiClient.lastAnsweredAt = null;
    ApiClient.appTrafficInTunnel = null;
  });

  /// A client whose direct route fails and whose relays answer as
  /// [relayAnswer] says.
  ApiClient client({
    required bool inTunnel,
    required bool ios,
    Object Function(ApiRelay relay)? relayAnswer,
  }) => ApiClient.forTest(
    direct: MockClient((_) async => throw const SocketException('reset')),
    relay: (r) => MockClient((request) async {
      asked.add(r.url);
      bodies.add(request.body);
      final a = relayAnswer == null
          ? TimeoutException('no answer')
          : relayAnswer(r);
      if (a is http.Response) return a;
      throw a;
    }),
    relays: () async => const [_v4a, _v6, _v4b],
    relayWorked: (r) async => worked.add(r),
    relayFailed: (r) async => failed.add(r),
    appTrafficInTunnel: () => inTunnel,
    ios: ios,
    now: () => at,
  );

  group('while this app\'s calls go into the tunnel', () {
    test('on iOS the relays at an IPv6 address are left out, and the others '
        'are tried and filed as through the tunnel', () async {
      final c = client(inTunnel: true, ios: true);

      await expectLater(
        c.get('/api/v1/app/config'),
        throwsA(isA<ApiException>()),
      );

      expect(asked, [_v4a.url, _v4b.url]);
      expect(labels, ['direct', 'tunnel', 'tunnel']);
    });

    test('elsewhere the relays at an IPv6 address are tried too, through the '
        'tunnel', () async {
      final c = client(inTunnel: true, ios: false);

      await expectLater(
        c.get('/api/v1/app/config'),
        throwsA(isA<ApiException>()),
      );

      expect(asked, [_v4a.url, _v6.url, _v4b.url]);
      expect(labels, ['direct', 'tunnel', 'tunnel', 'tunnel']);
    });

    test('a relay that fails is not noted for the phone own network, so it '
        'is not held back there', () async {
      final c = client(inTunnel: true, ios: true);

      await expectLater(
        c.get('/api/v1/app/config'),
        throwsA(isA<ApiException>()),
      );
      await pumpEventQueue();

      expect(asked, isNotEmpty);
      expect(failed, isEmpty);
    });

    test('a relay that carries the call is not noted for the phone own '
        'network, and is not our API answering there', () async {
      final c = client(
        inTunnel: true,
        ios: true,
        relayAnswer: (r) => r == _v4b ? _ok() : TimeoutException('no answer'),
      );

      expect(await c.get('/api/v1/app/config'), {'ok': true});
      await pumpEventQueue();

      expect(asked, [_v4a.url, _v4b.url]);
      expect(failed, isEmpty);
      expect(worked, isEmpty);
      expect(ApiClient.lastAnsweredAt, isNull);
    });

    test('a body that says how it travelled says through the tunnel, because '
        'the backend sees the tunnel exit', () async {
      final c = client(inTunnel: true, ios: true, relayAnswer: (_) => _ok());

      await c.post('/api/v1/events', body: {'via_tunnel': false});

      expect(jsonDecode(bodies.single), {'via_tunnel': true});
    });
  });

  group('while they do not', () {
    test('the relays are tried on the phone own network as before, IPv6 '
        'included, and are noted there', () async {
      final c = client(
        inTunnel: false,
        ios: true,
        relayAnswer: (r) => r == _v4b ? _ok() : TimeoutException('no answer'),
      );

      expect(await c.get('/api/v1/app/config'), {'ok': true});
      await pumpEventQueue();

      expect(asked, [_v4a.url, _v6.url, _v4b.url]);
      expect(labels, [
        'direct',
        'relay:203.0.113.5',
        'relay:2001:db8::5',
        'relay:203.0.113.6',
      ]);
      expect(failed, [_v4a, _v6]);
      expect(worked, [_v4b]);
      expect(ApiClient.lastAnsweredAt, at);
    });

    test('a body keeps what the phone said about how it travelled', () async {
      final c = client(inTunnel: false, ios: true, relayAnswer: (_) => _ok());

      await c.post('/api/v1/events', body: {'via_tunnel': false});

      expect(jsonDecode(bodies.single), {'via_tunnel': false});
    });
  });

  test('VpnService says this app\'s calls go into the tunnel only while one '
      'is up, and never on Android', () {
    final vpn = _FakeVpn();
    final inTunnel = ApiClient.appTrafficInTunnel!;

    expect(inTunnel(), isFalse);
    vpn.connected = true;
    expect(inTunnel(), !Platform.isAndroid);
    vpn.connected = false;
    expect(inTunnel(), isFalse);
    vpn.dispose();
  });
}
