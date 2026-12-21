import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/api_routes.dart';
import 'package:fortiva_vpn/api/app_config_service.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _relay = ApiRelay(
  url: 'https://203.0.113.7:443',
  pin: 'cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd',
);

const _id = '6f1c2b3a-0000-4000-8000-00000000a477';

/// The smallest config the app reads.
final _config = jsonEncode({
  'privacy_policy_url': 'https://example.com/privacy',
  'terms_of_service_url': 'https://example.com/terms',
  'eula_url': 'https://example.com/eula',
  'support_email': 'support@example.com',
  'force_update': {
    for (final os in ['ios', 'android'])
      os: {
        'latest_version': '1.0.0',
        'minimum_version': '1.0.0',
        'update_url': 'https://example.com/update',
      },
  },
});

/// The config names this device, so the backend can place the phone by
/// its own country rather than by the network it calls from. Without the
/// id the call still goes, and the backend answers as before.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<http.Request> seen;

  AppConfigService service(
    Future<String?> Function() deviceId, {
    Duration idWait = AppConfigService.idReadWait,
  }) {
    seen = [];
    final client = ApiClient.forTest(
      direct: MockClient((request) async {
        seen.add(request);
        return http.Response(
          _config,
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    return AppConfigService.forTest(
      client: client,
      deviceId: deviceId,
      idWait: idWait,
    );
  }

  test('the config names the device', () async {
    final s = service(() async => _id);

    await s.getAppConfig();

    final request = seen.single;
    expect(request.url.path, '/api/v1/app/config');
    expect(request.headers[ConfigService.deviceIdHeader], _id);
    // Beside the headers every call carries, not in place of them.
    expect(request.headers['Accept'], 'application/json');
  });

  test(
    'an install with no id yet sends none, and the call still goes',
    () async {
      final s = service(() async => null);

      await s.getAppConfig();

      expect(
        seen.single.headers.containsKey(ConfigService.deviceIdHeader),
        false,
      );
    },
  );

  test('an empty device id is not sent', () async {
    final s = service(() async => '  ');

    await s.getAppConfig();

    expect(
      seen.single.headers.containsKey(ConfigService.deviceIdHeader),
      false,
    );
  });

  test('a device id that cannot be read leaves the header out, and the '
      'call still goes', () async {
    final s = service(() async => throw Exception('no secure storage'));

    await s.getAppConfig();

    expect(
      seen.single.headers.containsKey(ConfigService.deviceIdHeader),
      false,
    );
  });

  test('storage that never answers does not hold up the config', () async {
    final never = Completer<String?>();
    final s = service(
      () => never.future,
      idWait: const Duration(milliseconds: 20),
    );

    await s.getAppConfig();

    expect(
      seen.single.headers.containsKey(ConfigService.deviceIdHeader),
      false,
    );
  });

  test('a config that goes through a relay carries it too', () async {
    final relayed = <http.Request>[];
    final client = ApiClient.forTest(
      direct: MockClient((_) async => throw const SocketException('reset')),
      relay: (_) => MockClient((request) async {
        relayed.add(request);
        return http.Response(_config, 200);
      }),
      relays: () async => const [_relay],
    );
    final s = AppConfigService.forTest(
      client: client,
      deviceId: () async => _id,
    );

    await s.getAppConfig();

    expect(relayed.single.headers[ConfigService.deviceIdHeader], _id);
  });

  test('the fallback file calls do not carry it', () async {
    final s = service(() async => _id);

    await s.getFallbackFile();
    await s.getFallbackFileV2();

    expect(seen, hasLength(2));
    for (final request in seen) {
      expect(request.headers.containsKey(ConfigService.deviceIdHeader), false);
    }
  });
}
