import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/api_routes.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _relay = ApiRelay(
  url: 'https://203.0.113.6:443',
  pin: 'abababababababababababababababababababababababababababababababab',
);

/// The community list and the links to test name this device, so the
/// backend can order them by what phones in its own country got through.
/// Without the id the calls still go, and the backend answers as before.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<http.Request> seen;

  ConfigService service(String? Function() deviceId) {
    seen = [];
    final client = ApiClient.forTest(
      direct: MockClient((request) async {
        seen.add(request);
        return http.Response(
          '[]',
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    return ConfigService.forTest(client: client, deviceId: deviceId);
  }

  test('the community list names the device', () async {
    final s = service(() => 'device-1');

    await s.getCommunityConfigs();

    final request = seen.single;
    expect(request.url.path, '/api/v1/configs/community');
    expect(request.headers[ConfigService.deviceIdHeader], 'device-1');
    // Beside the headers every call carries, not in place of them.
    expect(request.headers['Accept'], 'application/json');
  });

  test('the links to test name the device', () async {
    final s = service(() => 'device-1');

    await s.getProbeCandidates();

    final request = seen.single;
    expect(request.url.path, '/api/v1/configs/candidates');
    expect(request.headers[ConfigService.deviceIdHeader], 'device-1');
  });

  test('a device id that cannot be read leaves the header out, and the '
      'call still goes', () async {
    final s = service(() => throw Exception('no secure storage'));

    expect(await s.getCommunityConfigs(), isEmpty);
    expect(await s.getProbeCandidates(), isEmpty);

    expect(seen, hasLength(2));
    for (final request in seen) {
      expect(request.headers.containsKey(ConfigService.deviceIdHeader), false);
    }
  });

  test('an empty device id is not sent', () async {
    final s = service(() => '  ');

    await s.getCommunityConfigs();

    expect(
      seen.single.headers.containsKey(ConfigService.deviceIdHeader),
      false,
    );
  });

  test('an id not read yet in this run is not waited for, and the call '
      'goes without it', () async {
    final s = service(() => null);

    await s.getCommunityConfigs();

    expect(
      seen.single.headers.containsKey(ConfigService.deviceIdHeader),
      false,
    );
  });

  test('the official list does not carry it', () async {
    final s = service(() => 'device-1');

    await s.getOfficialConfigs();

    expect(
      seen.single.headers.containsKey(ConfigService.deviceIdHeader),
      false,
    );
  });

  test('a call that goes through a relay carries it too', () async {
    final relayed = <http.Request>[];
    final client = ApiClient.forTest(
      direct: MockClient((_) async => throw const SocketException('reset')),
      relay: (_) => MockClient((request) async {
        relayed.add(request);
        return http.Response('[]', 200);
      }),
      relays: () async => const [_relay],
    );
    final s = ConfigService.forTest(client: client, deviceId: () => 'device-1');

    await s.getCommunityConfigs();

    expect(relayed.single.headers[ConfigService.deviceIdHeader], 'device-1');
  });
}
