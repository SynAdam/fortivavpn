import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/api_routes.dart';
import 'package:fortiva_vpn/data/models/app_config.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_config_state_test.dart' as base show configWith;

/// On a network where a connection to the backend freezes once a few
/// kilobytes have crossed it (SizeCut), each call on the phone's own
/// network goes on a connection of its own, so no earlier call can spend
/// what its answer needs. Everywhere else one connection carries many
/// calls, as before.
const _pin = 'abababababababababababababababababababababababababababababababab';
const _relay = ApiRelay(url: 'https://203.0.113.5:443', pin: _pin);

http.Response _ok() => http.Response(jsonEncode({'ok': true}), 200);

/// A client that keeps every request it is sent and answers with [answer].
(http.Client, List<http.Request>) _recording([
  Object Function(http.Request)? answer,
]) {
  final seen = <http.Request>[];
  final client = MockClient((request) async {
    seen.add(request);
    final a = answer?.call(request) ?? _ok();
    if (a is http.Response) return a;
    throw a;
  });
  return (client, seen);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiRelays.resetForTest();
  });

  test('on a cut network a call goes on a connection of its own, kept apart '
      'from the connections earlier calls left open', () async {
    final (kept, keptSeen) = _recording();
    final (fresh, freshSeen) = _recording();
    final c = ApiClient.forTest(
      direct: kept,
      directFresh: fresh,
      freshConnections: () async => true,
    );

    await c.post('/api/v1/configs/dedicated', body: {'device_id': 'DEV-1'});

    expect(keptSeen, isEmpty);
    expect(freshSeen, hasLength(1));
    final request = freshSeen.single;
    expect(request.persistentConnection, isFalse);
    expect(request.method, 'POST');
    expect(request.url.path, '/api/v1/configs/dedicated');
    expect(jsonDecode(request.body), {'device_id': 'DEV-1'});
    expect(request.headers['Content-Type'], startsWith('application/json'));
  });

  test('anywhere else one connection carries many calls, as before', () async {
    final (kept, keptSeen) = _recording();
    final (fresh, freshSeen) = _recording();
    final c = ApiClient.forTest(
      direct: kept,
      directFresh: fresh,
      freshConnections: () async => false,
    );

    await c.post('/api/v1/configs/dedicated', body: {'device_id': 'DEV-1'});
    await c.get('/api/v1/app/config');

    expect(freshSeen, isEmpty);
    expect(keptSeen.map((r) => r.persistentConnection), [true, true]);
  });

  test(
    'with nothing set, as before startup wires it, calls are kept',
    () async {
      final (kept, keptSeen) = _recording();
      final (fresh, freshSeen) = _recording();
      final c = ApiClient.forTest(direct: kept, directFresh: fresh);

      await c.get('/api/v1/app/config');

      expect(freshSeen, isEmpty);
      expect(keptSeen.single.persistentConnection, isTrue);
    },
  );

  test('a reading that fails keeps the calls as before', () async {
    final (kept, keptSeen) = _recording();
    final (fresh, freshSeen) = _recording();
    final c = ApiClient.forTest(
      direct: kept,
      directFresh: fresh,
      freshConnections: () async => throw StateError('no network'),
    );

    await c.get('/api/v1/app/config');

    expect(freshSeen, isEmpty);
    expect(keptSeen, hasLength(1));
  });

  test('a relay dialled from the phone own network gets a connection of its '
      'own too', () async {
    final (relay, relaySeen) = _recording();
    final c = ApiClient.forTest(
      direct: MockClient((_) async => throw const SocketException('reset')),
      relay: (_) => relay,
      relays: () async => const [_relay],
      freshConnections: () async => true,
    );

    await c.get('/api/v1/app/config');

    expect(relaySeen.single.persistentConnection, isFalse);
    expect(relaySeen.single.url.host, '203.0.113.5');
  });

  // The tunnel carries the call abroad, past the line, so its connection
  // is kept as before.
  test('a call through the tunnel keeps its connection', () async {
    final (tunnel, tunnelSeen) = _recording();
    final c = ApiClient.forTest(
      direct: MockClient((_) async => throw const SocketException('reset')),
      tunnel: (_) => tunnel,
      tunnelSocks: () async => const LocalSocks.noAuth(10808),
      freshConnections: () async => true,
    );

    await c.get('/api/v1/app/config');

    expect(tunnelSeen.single.persistentConnection, isTrue);
  });

  test('the network is read once for calls close together, and again once '
      'the reading is old', () async {
    var reads = 0;
    var now = DateTime.utc(2026, 12, 14, 6);
    final (kept, _) = _recording();
    final c = ApiClient.forTest(
      direct: kept,
      now: () => now,
      freshConnections: () async {
        reads++;
        return false;
      },
    );

    await c.get('/api/v1/app/config');
    await c.get('/api/v1/app/config');
    expect(reads, 1);

    now = now.add(ApiClient.freshCheckFor + const Duration(seconds: 1));
    await c.get('/api/v1/app/config');
    expect(reads, 2);
  });

  test('a fresh call that gets no answer moves on to the next route', () async {
    final (relay, relaySeen) = _recording();
    final c = ApiClient.forTest(
      direct: MockClient((_) async => throw TimeoutException('no answer')),
      directFresh: MockClient((_) async => throw TimeoutException('no answer')),
      relay: (_) => relay,
      relays: () async => const [_relay],
      freshConnections: () async => true,
    );

    final answer = await c.get('/api/v1/app/config');

    expect(answer, {'ok': true});
    expect(relaySeen, hasLength(1));
  });

  test('calls that start together share one read of the network', () async {
    var reads = 0;
    final answer = Completer<bool>();
    final (kept, _) = _recording();
    final (fresh, freshSeen) = _recording();
    final c = ApiClient.forTest(
      direct: kept,
      directFresh: fresh,
      freshConnections: () {
        reads++;
        return answer.future;
      },
    );

    final calls = [
      c.get('/api/v1/app/config'),
      c.get('/api/v1/messages'),
      c.post('/api/v1/configs/dedicated', body: {'device_id': 'DEV-1'}),
    ];
    answer.complete(true);
    await Future.wait(calls);

    expect(reads, 1);
    expect(freshSeen, hasLength(3));
  });

  test('a call does not wait for a slow read: it goes on the kept '
      'connection, and the answer counts for the calls after it', () async {
    final answer = Completer<bool>();
    final (kept, keptSeen) = _recording();
    final (fresh, freshSeen) = _recording();
    final c = ApiClient.forTest(
      direct: kept,
      directFresh: fresh,
      freshConnections: () => answer.future,
    );

    final watch = Stopwatch()..start();
    await c.get('/api/v1/app/config');
    watch.stop();

    expect(keptSeen, hasLength(1));
    expect(freshSeen, isEmpty);
    expect(
      watch.elapsed,
      lessThan(ApiClient.freshWait + const Duration(seconds: 1)),
    );

    answer.complete(true);
    await Future<void>.delayed(Duration.zero);
    await c.get('/api/v1/app/config');
    expect(freshSeen, hasLength(1));
  });

  group('the backend switch in the size probe block', () {
    Map<String, dynamic> block({bool enabled = true, Object? fresh}) => {
      'enabled': enabled,
      'down_sizes': [200],
      'up_sizes': [200],
      'min_interval_minutes': 180,
      'timeout_ms': 8000,
      'api_fresh_connections': ?fresh,
    };

    AppConfig configWith(Object? sizeProbe) => AppConfig.fromJson({
      ...base.configWith('').toJson(),
      'size_probe': ?sizeProbe,
    });

    test('a config without it leaves it on', () {
      expect(configWith(null).apiFreshConnections, isTrue);
      expect(configWith(block()).apiFreshConnections, isTrue);
    });

    test('only a JSON false turns it off', () {
      expect(configWith(block(fresh: false)).apiFreshConnections, isFalse);
      expect(configWith(block(fresh: true)).apiFreshConnections, isTrue);
      expect(configWith(block(fresh: 'false')).apiFreshConnections, isTrue);
    });

    test('it turns off also with the probe off', () {
      final config = configWith(block(enabled: false, fresh: false));
      expect(config.sizeProbe, isNull);
      expect(config.apiFreshConnections, isFalse);
    });

    test('it goes back out with the config, with the probe on or off', () {
      for (final enabled in [true, false]) {
        final config = configWith(block(enabled: enabled, fresh: false));
        final again = AppConfig.fromJson(config.toJson());
        expect(again.apiFreshConnections, isFalse, reason: 'enabled $enabled');
        expect(again.sizeProbe == null, !enabled);
      }
      expect(
        AppConfig.fromJson(configWith(block()).toJson()).apiFreshConnections,
        isTrue,
      );
    });
  });
}
