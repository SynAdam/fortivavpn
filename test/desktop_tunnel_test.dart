import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/services/tunnel_pipe.dart';
import 'package:fortiva_vpn/services/desktop_tunnel.dart';

/// A stand-in for the Windows tunnel service: the same protocol
/// (windows/core/internal/control), served on a Unix socket, answering from
/// [answer]. Every request it got is kept in [requests].
class FakeService {
  FakeService._(this._server, this.path);

  static Future<FakeService> start(
    FutureOr<Object?> Function(String method, Map<String, dynamic> params)
    answer,
  ) async {
    final dir = await Directory.systemTemp.createTemp('fc');
    final path = '${dir.path}/s';
    final server = await ServerSocket.bind(
      InternetAddress(path, type: InternetAddressType.unix),
      0,
    );
    final fake = FakeService._(server, path);
    server.listen((socket) async {
      final line = await utf8.decoder
          .bind(socket)
          .transform(const LineSplitter())
          .first;
      final request = jsonDecode(line) as Map<String, dynamic>;
      fake.requests.add(request);
      Map<String, Object?> reply;
      try {
        final params =
            (request['params'] as Map<String, dynamic>?) ?? <String, dynamic>{};
        final result = await answer(request['method'] as String, params);
        reply = {'ok': true, 'result': ?result};
      } on TunnelCallException catch (e) {
        reply = {
          'ok': false,
          'error': {'code': e.code, 'message': e.message},
        };
      }
      socket.write('${jsonEncode(reply)}\n');
      await socket.flush();
      await socket.close();
    });
    return fake;
  }

  final ServerSocket _server;
  final String path;
  final requests = <Map<String, dynamic>>[];

  Future<void> close() => _server.close();
}

void main() {
  late FakeService service;

  tearDown(() async => service.close());

  group('TunnelClient', () {
    test('returns the result and sends the protocol version', () async {
      service = await FakeService.start((method, params) => {'echo': params});
      final client = TunnelClient(UnixSocketPipe(service.path));
      final result = await client.call('hello', params: {'x': 1});
      expect(result, {
        'echo': {'x': 1},
      });
      expect(service.requests.single['v'], TunnelClient.protocolVersion);
      expect(service.requests.single['method'], 'hello');
    });

    test('turns a refusal into the service\'s code', () async {
      service = await FakeService.start(
        (method, params) =>
            throw const TunnelCallException('INVALID_LINK', 'bad door'),
      );
      final client = TunnelClient(UnixSocketPipe(service.path));
      expect(
        client.call('connect'),
        throwsA(
          isA<TunnelCallException>().having(
            (e) => e.code,
            'code',
            'INVALID_LINK',
          ),
        ),
      );
    });

    test('says when nothing is listening', () async {
      service = await FakeService.start((m, p) => null);
      final client = TunnelClient(UnixSocketPipe('${service.path}-missing'));
      expect(
        client.call('status'),
        throwsA(
          isA<TunnelCallException>().having(
            (e) => e.code,
            'code',
            TunnelCallException.unavailable,
          ),
        ),
      );
    });
  });

  group('DesktopTunnel', () {
    test(
      'connect sends the doors, and the DNS screen\'s resolvers as a list',
      () async {
        service = await FakeService.start(
          (method, params) => {'seq': 1, 'state': 'connecting'},
        );
        final tunnel = DesktopTunnel(pipe: UnixSocketPipe(service.path));
        final result = await tunnel.method.invokeMethod('connect', {
          'link': 'vless://a',
          'alternates': ['vless://b'],
          'exits': ['10', ''],
          'penalties': [0, 1200],
          'dns': '8.8.8.8, 9.9.9.9,,08.8.4.4',
        });
        expect(result, isNull);
        expect(service.requests.single['method'], 'connect');
        expect(service.requests.single['params'], {
          'link': 'vless://a',
          'alternates': ['vless://b'],
          'exits': ['10', ''],
          'penalties': [0, 1200],
          'dns': ['8.8.8.8', '9.9.9.9'],
        });
      },
    );

    test(
      'connect without standby doors or resolvers sends only the link',
      () async {
        service = await FakeService.start((m, p) => {'seq': 1});
        final tunnel = DesktopTunnel(pipe: UnixSocketPipe(service.path));
        await tunnel.method.invokeMethod('connect', {'link': 'vless://a'});
        expect(service.requests.single['params'], {'link': 'vless://a'});
      },
    );

    test('connect passes the door outbounds, our own doors and the session '
        'readings on, in the service\'s names', () async {
      service = await FakeService.start((m, p) => {'seq': 1});
      final tunnel = DesktopTunnel(pipe: UnixSocketPipe(service.path));
      await tunnel.method.invokeMethod('connect', {
        'link': 'vless://a',
        'alternates': ['vless://b', 'vless://c'],
        'doorOutbounds': ['', '{"outbound":{}}', ''],
        'own_doors': [1, 2],
        'move_back_every_s': 120,
        'take_slot': true,
        'session_sample_ms': 5000,
        'session_stall_ms': 8000,
        'session_busy_bytes': 0,
      });
      expect(service.requests.single['params'], {
        'link': 'vless://a',
        'alternates': ['vless://b', 'vless://c'],
        'doorOutbounds': ['', '{"outbound":{}}', ''],
        'ownDoors': [1, 2],
        'moveBackEverySec': 120,
        'sessionSampleMs': 5000,
        'sessionStallMs': 8000,
      });
    });

    test('connect leaves out door outbounds when no door has one, and readings '
        'that are off', () async {
      service = await FakeService.start((m, p) => {'seq': 1});
      final tunnel = DesktopTunnel(pipe: UnixSocketPipe(service.path));
      await tunnel.method.invokeMethod('connect', {
        'link': 'vless://a',
        'doorOutbounds': [''],
        'session_sample_ms': 0,
        'session_stall_ms': 0,
        'session_busy_bytes': 0,
      });
      expect(service.requests.single['params'], {'link': 'vless://a'});
    });

    test('a heartbeat\'s stats read asks for the session block', () async {
      service = await FakeService.start((m, p) => {'bytes_up': 1});
      final channel = DesktopTunnel(pipe: UnixSocketPipe(service.path)).method;
      await channel.invokeMethod('tunnelStats', {'beat': true});
      expect(service.requests.last['params'], {'beat': true});
      await channel.invokeMethod('tunnelStats');
      expect(service.requests.last.containsKey('params'), isFalse);
    });

    test(
      'connect carries the setting to block adult content only when it is on',
      () async {
        service = await FakeService.start((m, p) => {'seq': 1});
        final tunnel = DesktopTunnel(pipe: UnixSocketPipe(service.path));
        await tunnel.method.invokeMethod('connect', {
          'link': 'vless://a',
          'block_adult': true,
        });
        expect(service.requests.single['params'], {
          'link': 'vless://a',
          'blockAdult': true,
        });
      },
    );

    test('connect carries the country whose sites go around the tunnel only '
        'when one is picked', () async {
      service = await FakeService.start((m, p) => {'seq': 1});
      final tunnel = DesktopTunnel(pipe: UnixSocketPipe(service.path));
      await tunnel.method.invokeMethod('connect', {
        'link': 'vless://a',
        'direct_country': 'ru',
      });
      await tunnel.method.invokeMethod('connect', {
        'link': 'vless://b',
        'direct_country': '',
      });
      expect(service.requests.map((r) => r['params']), [
        {'link': 'vless://a', 'directCountry': 'ru'},
        {'link': 'vless://b'},
      ]);
    });

    test(
      'a refused link is a PlatformException with the service\'s code',
      () async {
        service = await FakeService.start(
          (m, p) => throw const TunnelCallException('INVALID_LINK', 'no'),
        );
        final tunnel = DesktopTunnel(pipe: UnixSocketPipe(service.path));
        expect(
          tunnel.method.invokeMethod('connect', {'link': 'vmess://x'}),
          throwsA(
            isA<PlatformException>().having(
              (e) => e.code,
              'code',
              'INVALID_LINK',
            ),
          ),
        );
      },
    );

    test('no service is a PlatformException the user can read', () async {
      service = await FakeService.start((m, p) => null);
      final tunnel = DesktopTunnel(
        pipe: UnixSocketPipe('${service.path}-missing'),
      );
      expect(
        tunnel.method.invokeMethod('connect', {'link': 'vless://a'}),
        throwsA(
          isA<PlatformException>()
              .having((e) => e.code, 'code', TunnelCallException.unavailable)
              .having((e) => e.message, 'message', contains('not running')),
        ),
      );
      // Diagnostics answer anyway: a missing service is the finding.
      expect(await tunnel.method.invokeMethod('diagnostics'), {
        'tunnel_service': 'not_running',
      });
    });

    test('calls the service has pass through with their answer', () async {
      service = await FakeService.start(
        (method, params) => switch (method) {
          'realPing' => 120,
          'realPingDetail' => {'ms': -1, 'elapsedMs': 3001, 'tcp': 'timeout'},
          'tunnelStats' => {'bytes_up': 10, 'bytes_down': 20},
          'place' => {'time_zone': 'Asia/Tehran'},
          _ => null,
        },
      );
      final channel = DesktopTunnel(pipe: UnixSocketPipe(service.path)).method;
      expect(await channel.invokeMethod<int>('realPing', {'link': 'l'}), 120);
      expect(service.requests.last['params'], {'link': 'l'});
      final detail = await channel.invokeMethod<Map<Object?, Object?>>(
        'realPingDetail',
        {'link': 'l'},
      );
      expect(detail!['tcp'], 'timeout');
      expect(await channel.invokeMethod<Map<Object?, Object?>>('tunnelStats'), {
        'bytes_up': 10,
        'bytes_down': 20,
      });
      expect(await channel.invokeMethod<Map<Object?, Object?>>('place'), {
        'time_zone': 'Asia/Tehran',
      });
    });

    test('door checks send what Android takes besides the link', () async {
      service = await FakeService.start(
        (method, params) => method == 'realPing' ? 90 : {'ms': 90},
      );
      final channel = DesktopTunnel(pipe: UnixSocketPipe(service.path)).method;
      const outbound = '{"outbound":{"tag":"proxy","protocol":"vless"}}';
      final args = {
        'link': 'l',
        'doorOutbound': outbound,
        'splitter': 'tlshello,10-20,1-2',
        'timeoutMs': 8000,
        'timed': true,
        'url': 'https://example.net/generate_204',
      };
      for (final method in ['realPing', 'realPingDetail']) {
        await channel.invokeMethod<Object?>(method, args);
        expect(service.requests.last['params'], {
          'link': 'l',
          'doorOutbound': outbound,
          'splitter': 'tlshello,10-20,1-2',
          'timeoutMs': 8000,
          'timed': true,
        }, reason: method);
      }
      await channel.invokeMethod<int>('realPing', {
        'link': 'l',
        'doorOutbound': '',
        'splitter': '',
        'timed': false,
      });
      expect(service.requests.last['params'], {'link': 'l'});
    });

    test('a timed check comes back with its timeline as the service '
        'answers it', () async {
      final timeline = {
        'ms': 42,
        'elapsedMs': 300,
        'timed': true,
        'phase': 'ok',
        'bootMs': 3,
        'coldMs': 120,
        'dialMs': 20,
        'firstByteMs': 40,
        'tlsMs': 60,
        'replyMs': 110,
        'bytesOut': 2100,
        'bytesIn': 2600,
        'dials': 1,
        'dialFails': 0,
      };
      service = await FakeService.start((method, params) => timeline);
      final channel = DesktopTunnel(pipe: UnixSocketPipe(service.path)).method;
      expect(
        await channel.invokeMethod<Object?>('realPingDetail', {
          'link': 'l',
          'timed': true,
        }),
        timeline,
      );
    });

    test('a service that has the outbound but not the timed check is asked '
        'again without it, then with the link alone', () async {
      service = await FakeService.start((method, params) {
        if (params.containsKey('timed')) {
          throw const TunnelCallException(
            'BAD_REQUEST',
            'params: json: unknown field "timed"',
          );
        }
        return {'ms': 60};
      });
      final channel = DesktopTunnel(pipe: UnixSocketPipe(service.path)).method;
      final args = {
        'link': 'l',
        'doorOutbound': '{"outbound":{}}',
        'timeoutMs': 8000,
        'timed': true,
      };
      expect(await channel.invokeMethod<Object?>('realPingDetail', args), {
        'ms': 60,
      });
      expect(service.requests.map((r) => r['params']).toList(), [
        {
          'link': 'l',
          'doorOutbound': '{"outbound":{}}',
          'timeoutMs': 8000,
          'timed': true,
        },
        {'link': 'l', 'doorOutbound': '{"outbound":{}}', 'timeoutMs': 8000},
      ]);
      expect(DesktopTunnel.olderCheckParams({'link': 'l', 'timed': true}), {
        'link': 'l',
      });
      expect(DesktopTunnel.olderCheckParams({'link': 'l', 'timeoutMs': 1}), {
        'link': 'l',
      });
      expect(DesktopTunnel.olderCheckParams({'link': 'l'}), isNull);
    });

    test('the checks go around the tunnel only when the service\'s hello '
        'says so', () async {
      Map<String, Object?> hello = {
        'protocol': 1,
        'os': 'windows',
        'checksAroundTunnel': true,
      };
      service = await FakeService.start(
        (method, params) => method == 'hello' ? hello : null,
      );
      final channel = DesktopTunnel(pipe: UnixSocketPipe(service.path)).method;
      expect(await channel.invokeMethod<bool>('checksAroundTunnel'), isTrue);
      expect(service.requests.single['method'], 'hello');
      expect(service.requests.single.containsKey('params'), isFalse);

      // A service older than the field, and the Mac's, which has not been
      // seen to do it yet, leave it out.
      hello = {'protocol': 1, 'os': 'darwin'};
      expect(await channel.invokeMethod<bool>('checksAroundTunnel'), isFalse);
      hello = {'protocol': 1, 'os': 'windows', 'checksAroundTunnel': false};
      expect(await channel.invokeMethod<bool>('checksAroundTunnel'), isFalse);
      hello = {'protocol': 1, 'os': 'windows', 'checksAroundTunnel': 'yes'};
      expect(await channel.invokeMethod<bool>('checksAroundTunnel'), isFalse);
    });

    test('no service to ask is no yes', () async {
      service = await FakeService.start((m, p) => null);
      final channel = DesktopTunnel(
        pipe: UnixSocketPipe('${service.path}-missing'),
      ).method;
      await expectLater(
        channel.invokeMethod<bool>('checksAroundTunnel'),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            TunnelCallException.unavailable,
          ),
        ),
      );
    });

    test('reach goes to the service with the addresses, the wait and what '
        'counts, and comes back as it answers', () async {
      var answer = <String, Object?>{
        'ok': true,
        'ms': 48,
        'url': 'http://192.0.2.7/generate_204',
      };
      service = await FakeService.start(
        (method, params) => method == 'reach' ? answer : null,
      );
      final channel = DesktopTunnel(pipe: UnixSocketPipe(service.path)).method;
      final urls = [
        'http://198.51.100.4/generate_204',
        'http://192.0.2.7/generate_204',
      ];
      expect(
        await channel.invokeMethod<Map<Object?, Object?>>('reach', {
          'urls': urls,
          'timeoutMs': 4000,
          'answer': '204',
        }),
        answer,
      );
      expect(service.requests.last['method'], 'reach');
      expect(service.requests.last['params'], {
        'urls': urls,
        'timeoutMs': 4000,
        'answer': '204',
      });

      // Without a wait or an answer the service takes its own.
      answer = {'ok': false, 'ms': 4000};
      expect(
        await channel.invokeMethod<Map<Object?, Object?>>('reach', {
          'urls': urls,
          'answer': '',
        }),
        answer,
      );
      expect(service.requests.last['params'], {'urls': urls});
    });

    test('a reach the service refuses is a PlatformException', () async {
      service = await FakeService.start(
        (method, params) =>
            throw const TunnelCallException('BAD_REQUEST', 'reach: no urls'),
      );
      final channel = DesktopTunnel(pipe: UnixSocketPipe(service.path)).method;
      await expectLater(
        channel.invokeMethod('reach', {'urls': <String>[]}),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'BAD_REQUEST'),
        ),
      );
    });

    test('preparing the timed check asks the service nothing', () async {
      service = await FakeService.start((method, params) => null);
      final channel = DesktopTunnel(pipe: UnixSocketPipe(service.path)).method;
      expect(await channel.invokeMethod<Object?>('prepareTimedChecks'), isNull);
      expect(service.requests, isEmpty);
    });

    test('a service older than the app gets the link alone', () async {
      service = await FakeService.start((method, params) {
        if (params.keys.any((k) => k != 'link')) {
          throw const TunnelCallException(
            'BAD_REQUEST',
            'params: json: unknown field "doorOutbound"',
          );
        }
        return 70;
      });
      final channel = DesktopTunnel(pipe: UnixSocketPipe(service.path)).method;
      expect(
        await channel.invokeMethod<int>('realPing', {
          'link': 'l',
          'doorOutbound': '{"outbound":{}}',
          'timeoutMs': 8000,
        }),
        70,
      );
      expect(service.requests.map((r) => r['params']).toList(), [
        {'link': 'l', 'doorOutbound': '{"outbound":{}}', 'timeoutMs': 8000},
        {'link': 'l'},
      ]);

      // A timed check steps down twice to reach it.
      service.requests.clear();
      expect(
        await channel.invokeMethod<Object?>('realPingDetail', {
          'link': 'l',
          'timeoutMs': 8000,
          'timed': true,
        }),
        70,
      );
      expect(service.requests.map((r) => r['params']).toList(), [
        {'link': 'l', 'timeoutMs': 8000, 'timed': true},
        {'link': 'l', 'timeoutMs': 8000},
        {'link': 'l'},
      ]);
    });

    test('a refused link alone is not asked again', () async {
      service = await FakeService.start(
        (method, params) =>
            throw const TunnelCallException('BAD_REQUEST', 'params: bad'),
      );
      final channel = DesktopTunnel(pipe: UnixSocketPipe(service.path)).method;
      await expectLater(
        channel.invokeMethod<int>('realPing', {'link': 'l'}),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'BAD_REQUEST'),
        ),
      );
      expect(service.requests, hasLength(1));
    });

    test('getStatus answers in the mobile platforms\' words', () async {
      var status = <String, Object?>{'seq': 3, 'state': 'connected'};
      service = await FakeService.start((m, p) => status);
      final channel = DesktopTunnel(pipe: UnixSocketPipe(service.path)).method;
      expect(await channel.invokeMethod<String>('getStatus'), 'connected');
      status = {'seq': 4, 'state': 'disconnected', 'reason': 'killed'};
      expect(
        await channel.invokeMethod<String>('getStatus'),
        'disconnected:killed',
      );
    });

    test('a failure carries no reason, which the app would file as a drop', () {
      expect(
        DesktopTunnel.statusLine({'state': 'failed', 'reason': 'verify'}),
        'failed',
      );
      expect(DesktopTunnel.statusLine(null), 'disconnected');
    });

    test('Android-only calls are missing, as they are on iOS', () async {
      service = await FakeService.start((m, p) => null);
      final channel = DesktopTunnel(pipe: UnixSocketPipe(service.path)).method;
      for (final method in [
        'testConnection',
        'localSocks',
        'requestReview',
        'openPlayListing',
      ]) {
        expect(
          channel.invokeMethod(method),
          throwsA(isA<MissingPluginException>()),
          reason: method,
        );
      }
      expect(await channel.invokeMethod('privateDns'), isNull);
      expect(service.requests, isEmpty);
    });

    test('installId and throughputSample are answered on the PC', () async {
      service = await FakeService.start((m, p) => null);
      final channel = DesktopTunnel(
        pipe: UnixSocketPipe(service.path),
        installId: () async => 'machine-guid',
        throughputSample: (bytes, capMs) async => {'bytes': bytes, 'ms': capMs},
      ).method;
      expect(await channel.invokeMethod<String>('installId'), 'machine-guid');
      expect(
        await channel.invokeMethod('throughputSample', {
          'bytes': 256000,
          'capMs': 5000,
        }),
        {'bytes': 256000, 'ms': 5000},
      );
      expect(service.requests, isEmpty);
    });

    test('a throughput call without its sizes gets no sample', () async {
      service = await FakeService.start((m, p) => null);
      var sampled = false;
      final channel = DesktopTunnel(
        pipe: UnixSocketPipe(service.path),
        throughputSample: (bytes, capMs) async => sampled = true,
      ).method;
      expect(
        await channel.invokeMethod('throughputSample', {'bytes': 1}),
        isNull,
      );
      expect(sampled, isFalse);
    });
  });

  group('reportAs', () {
    // Whom the service's heartbeats are for while the window is closed
    // (windows/core/internal/keeper). Made-up ids and documentation
    // addresses.
    const who = {
      'deviceId': '6f1c2d3e-4a5b-4c6d-8e7f-0a1b2c3d4e5f',
      'apiBase': 'https://api.example.test',
      'relays': [
        {
          'url': 'https://192.0.2.10:8443',
          'pin':
              'abababababababababababababababababababababababababababababababab',
        },
      ],
      'appVersion': '2.9.0',
      'platform': 'windows',
      'osVersion': '10.0.26100',
    };
    const attempt = {
      'attemptId': 'a1b2c3d4e5f60718',
      'door': 'reality-tcp',
      'strategy': {'transport': 'tcp'},
      'serverHost': '203.0.113.7',
      'connectedMs': 1797850800000,
      'verifiedMs': 1797850803000,
      'moves': 0,
      'failovers': 0,
    };

    DesktopTunnel tunnel({bool share = true}) => DesktopTunnel(
      pipe: UnixSocketPipe(service.path),
      sharing: () async => share,
      reportingAs: () async => who,
    );

    test('tells the service whom its beats are for', () async {
      service = await FakeService.start((method, params) => null);
      final result = await tunnel().method.invokeMethod<Object?>('reportAs', {
        ...attempt,
        // What the app holds of an attempt besides the beat's facts stays
        // with the app.
        'link': 'vless://made-up@198.51.100.4:443',
      });
      expect(result, isNull);
      final request = service.requests.single;
      expect(request['method'], 'reportAs');
      expect(request['params'], {...who, 'attempt': attempt});
    });

    test('with sharing off, or no attempt, tells it to forget them', () async {
      service = await FakeService.start((method, params) => null);
      await tunnel(share: false).method.invokeMethod<void>('reportAs', attempt);
      await tunnel().method.invokeMethod<void>('reportAs');
      expect(service.requests.map((r) => r['method']), [
        'reportAs',
        'reportAs',
      ]);
      for (final r in service.requests) {
        expect(r['params'], anyOf(isNull, isEmpty));
      }
    });

    test('a forget sent right after a report reaches the service after it, '
        'once the report has ended', () async {
      final ended = <String>[];
      service = await FakeService.start((method, params) async {
        // The report is answered later than the forget would be.
        if (params.isNotEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        ended.add(params.isEmpty ? 'forget' : 'report');
        return null;
      });
      final desktop = DesktopTunnel(
        pipe: UnixSocketPipe(service.path),
        sharing: () async => true,
        // The report reads whom it is for while the forget is already
        // made: a door move's report, then sharing turned off.
        reportingAs: () async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          return who;
        },
      );
      final report = desktop.reportAs({'attemptId': 'a1'});
      final forget = desktop.reportAs({});
      await Future.wait([report, forget]);
      expect(service.requests.map((r) => r['params']), [
        {
          ...who,
          'attempt': {'attemptId': 'a1'},
        },
        isNull,
      ]);
      expect(ended, ['report', 'forget']);
    });

    test('one that fails does not hold up the next', () async {
      service = await FakeService.start((method, params) {
        if (params.isNotEmpty) throw TunnelCallException('NOT_CONNECTED', '');
        return null;
      });
      var reads = 0;
      final desktop = DesktopTunnel(
        pipe: UnixSocketPipe(service.path),
        sharing: () async => true,
        reportingAs: () async {
          // The first report cannot read whom it is for.
          if (reads++ == 0) throw StateError('no device id');
          return who;
        },
      );
      final calls = [
        desktop.reportAs({'attemptId': 'a1'}),
        desktop.reportAs({'attemptId': 'a2'}),
        desktop.reportAs({}),
      ];
      await Future.wait(calls);
      expect(service.requests.map((r) => r['params']), [
        {
          ...who,
          'attempt': {'attemptId': 'a2'},
        },
        isNull,
      ]);
    });

    test('an older service, or a tunnel that ended, is left at that', () async {
      for (final code in ['UNKNOWN_METHOD', 'NOT_CONNECTED', 'BAD_REQUEST']) {
        service = await FakeService.start(
          (method, params) => throw TunnelCallException(code, method),
        );
        await tunnel().method.invokeMethod<void>('reportAs', attempt);
        expect(service.requests.single['method'], 'reportAs');
        await service.close();
      }
      service = await FakeService.start((method, params) => null);
      // No service at all.
      await DesktopTunnel(
        pipe: UnixSocketPipe('${service.path}-none'),
        sharing: () async => true,
        reportingAs: () async => who,
      ).method.invokeMethod<void>('reportAs', attempt);
    });
  });

  group('status stream', () {
    test('sends the current status, then each change', () async {
      final changes = StreamController<Map<String, Object?>>();
      final pending = StreamIterator(changes.stream);
      service = await FakeService.start((method, params) async {
        if (method == 'status') return {'seq': 1, 'state': 'disconnected'};
        expect(method, 'watch');
        expect(params['timeoutMs'], 25000);
        if (!await pending.moveNext()) return {'seq': params['after']};
        return pending.current;
      });
      final tunnel = DesktopTunnel(pipe: UnixSocketPipe(service.path));
      final lines = <String>[];
      final sub = tunnel.status.receiveBroadcastStream().listen(
        (line) => lines.add(line as String),
      );

      await _until(() => lines.length == 1);
      expect(lines, ['disconnected']);
      changes.add({'seq': 2, 'state': 'connecting'});
      changes.add({'seq': 3, 'state': 'connected'});
      await _until(() => lines.length == 3);
      expect(lines, ['disconnected', 'connecting', 'connected']);
      // Each watch asks for what comes after the last status it saw. The
      // third watch goes out after the third line, so wait until the
      // service has logged it.
      List<Object?> afters() => [
        for (final r in service.requests)
          if (r['method'] == 'watch') (r['params'] as Map)['after'],
      ];
      await _until(() => afters().length >= 3);
      expect(afters().take(3), [1, 2, 3]);

      await sub.cancel();
      await changes.close();
    });

    test('a service that goes away is a disconnect, said once', () async {
      service = await FakeService.start((m, p) => null);
      final tunnel = DesktopTunnel(
        pipe: UnixSocketPipe('${service.path}-missing'),
        retryDelay: const Duration(milliseconds: 20),
      );
      final lines = <String>[];
      final sub = tunnel.status.receiveBroadcastStream().listen(
        (line) => lines.add(line as String),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(lines, ['disconnected']);
      await sub.cancel();
    });

    test('a restarted service is news, though its number went down', () async {
      var restarted = false;
      service = await FakeService.start((method, params) {
        if (method == 'status') return {'seq': 7, 'state': 'connected'};
        if (!restarted) {
          restarted = true;
          return {'seq': 0, 'state': 'disconnected', 'reason': 'killed'};
        }
        return {'seq': params['after']};
      });
      final tunnel = DesktopTunnel(pipe: UnixSocketPipe(service.path));
      final lines = <String>[];
      final sub = tunnel.status.receiveBroadcastStream().listen(
        (line) => lines.add(line as String),
      );
      await _until(() => lines.length == 2);
      expect(lines, ['connected', 'disconnected:killed']);
      await sub.cancel();
    });
  });
}

Future<void> _until(bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
