import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/core/state/dial_server.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// This device's servers asked for again once a tunnel is up, when the last
/// ask did not bring them (askOwnServersAgain).
///
/// Found in clients #589: new installs whose first ask came back with a 404,
/// a 503 or an answer with no doors connected through a stand-in link and
/// stayed on it. The app asked again after the tunnel came up only when the
/// last ask had no answer at all.
const _uri =
    'vless://u@198.51.100.204:8443?type=xhttp&security=reality'
    '&sni=www.samsung.com&pbk=key#Row13';

Map<String, dynamic> _answer({bool doors = true, bool blocked = false}) => {
  'configs': doors ? const [_uri] : const <String>[],
  'paths': [
    if (doors)
      {
        'server_id': 13,
        'inbound_id': 2,
        'door': 'xhttp-reality',
        'label': 'xhttp-reality',
        'uri': _uri,
        'preferred': true,
      },
  ],
  'quota': {
    'unlimited': false,
    'limit_bytes': 100,
    'used_bytes': blocked ? 100 : 10,
    'remaining_bytes': blocked ? 0 : 90,
    'blocked': blocked,
  },
};

DedicatedConfigs _doors() => DedicatedConfigs.fromJson(_answer());

ApiException _status(int code) =>
    ApiException(statusCode: code, message: 'Status $code');

class _Vpn extends VpnService {
  _Vpn() : super(events: VpnEventReporter(send: (_, _, _) async {}));

  /// Why each stop was made ([VpnService.stopFor]).
  final stops = <TunnelStop>[];

  @override
  bool get isConnected => true;

  @override
  bool get isConnecting => false;

  @override
  Future<void> stopFor(TunnelStop reason) async => stops.add(reason);
}

/// A [DedicatedState] whose calls give the answers in [answers] in turn,
/// the last one again once they run out. A function throws what it returns
/// when that is an exception.
class _Backend {
  _Backend(this.answers);

  final List<Object Function()> answers;
  int calls = 0;

  late final dedicated = DedicatedState(
    fetch: ({bool? viaTunnel}) async {
      final answer =
          answers[calls < answers.length ? calls : answers.length - 1]();
      calls++;
      if (answer is Exception) throw answer;
      return answer as DedicatedConfigs;
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('lastRefreshMissed', () {
    Future<DedicatedState> after(Object Function() answer) async {
      final backend = _Backend([answer]);
      await backend.dedicated.refresh();
      return backend.dedicated;
    }

    test('no answer misses the doors', () async {
      final s = await after(() => _status(0));
      expect(s.lastRefreshMissed, isTrue);
      expect(s.lastRefreshFailed, isTrue);
    });

    test('an error that is no ApiException misses them too', () async {
      final s = await after(() => const FormatException('cut off'));
      expect(s.lastRefreshMissed, isTrue);
    });

    test('a 404 from a backend that does not know the device yet misses '
        'them, and is no failed refresh', () async {
      final s = await after(() => _status(404));
      expect(s.lastRefreshMissed, isTrue);
      expect(s.lastRefreshFailed, isFalse);
    });

    test('a 503 from a call that waited on another one misses them, and so '
        'does any other server error', () async {
      expect((await after(() => _status(503))).lastRefreshMissed, isTrue);
      expect((await after(() => _status(502))).lastRefreshMissed, isTrue);
      expect((await after(() => _status(500))).lastRefreshMissed, isTrue);
    });

    test('a refusal such as a 429 is not asked again at once', () async {
      expect((await after(() => _status(429))).lastRefreshMissed, isFalse);
      expect((await after(() => _status(409))).lastRefreshMissed, isFalse);
    });

    test('a 404 or server error does not miss the doors the phone still '
        'holds', () async {
      for (final code in [404, 500, 502, 503]) {
        final backend = _Backend([_doors, () => _status(code)]);
        await backend.dedicated.refresh();
        await backend.dedicated.refresh();
        expect(backend.dedicated.hasServers, isTrue, reason: '$code');
        expect(backend.dedicated.lastRefreshMissed, isFalse, reason: '$code');
      }
    });

    test('no answer still misses them while the phone holds doors', () async {
      final backend = _Backend([_doors, () => _status(0)]);
      await backend.dedicated.refresh();
      await backend.dedicated.refresh();
      expect(backend.dedicated.hasServers, isTrue);
      expect(backend.dedicated.lastRefreshMissed, isTrue);
    });

    test('an answer with no doors misses them', () async {
      final s = await after(
        () => DedicatedConfigs.fromJson(_answer(doors: false)),
      );
      expect(s.lastRefreshMissed, isTrue);
      expect(s.lastRefreshErred, isFalse);
    });

    test(
      'an answer with no doors because the allowance is spent does not',
      () async {
        final s = await after(
          () => DedicatedConfigs.fromJson(_answer(doors: false, blocked: true)),
        );
        expect(s.isBlocked, isTrue);
        expect(s.lastRefreshMissed, isFalse);
      },
    );

    test('an answer with doors clears it', () async {
      final backend = _Backend([() => _status(503), _doors]);
      await backend.dedicated.refresh();
      expect(backend.dedicated.lastRefreshMissed, isTrue);

      await backend.dedicated.refresh();

      expect(backend.dedicated.lastRefreshMissed, isFalse);
      expect(backend.dedicated.hasServers, isTrue);
    });

    test('a deleted account starts with nothing missed', () async {
      final s = await after(() => _status(404));
      s.reset();
      expect(s.lastRefreshMissed, isFalse);
    });
  });

  group('askOwnServersAgain', () {
    for (final (name, missed) in <(String, Object Function())>[
      ('no answer', () => _status(0)),
      ('a 404', () => _status(404)),
      ('a 503', () => _status(503)),
      (
        'an answer with no doors',
        () => DedicatedConfigs.fromJson(_answer(doors: false)),
      ),
    ]) {
      test('a tunnel up after $name asks again and gets the doors', () async {
        final backend = _Backend([missed, _doors]);
        final s = backend.dedicated;
        await s.refresh();
        expect(s.hasServers, isFalse);

        await askOwnServersAgain(vpn: _Vpn(), dedicated: s);

        expect(backend.calls, 2);
        expect(s.hasServers, isTrue);
        expect(s.lastRefreshMissed, isFalse);
      });
    }

    test('nothing is asked when the last ask brought the doors', () async {
      final backend = _Backend([_doors]);
      await backend.dedicated.refresh();

      await askOwnServersAgain(vpn: _Vpn(), dedicated: backend.dedicated);

      expect(backend.calls, 1);
    });

    test('a phone that kept its doors from an earlier run is not asked '
        'again after a server error', () async {
      final earlier = _Backend([_doors]);
      await earlier.dedicated.refresh();
      await pumpEventQueue();

      // This launch: the backend is busy, and the kept doors stay.
      final backend = _Backend([() => _status(503), _doors]);
      await backend.dedicated.refresh();
      expect(backend.dedicated.fromSaved, isTrue);

      await askOwnServersAgain(vpn: _Vpn(), dedicated: backend.dedicated);

      expect(backend.calls, 1);
    });

    test('a phone that kept its doors is asked again after no answer, as '
        'before', () async {
      final earlier = _Backend([_doors]);
      await earlier.dedicated.refresh();
      await pumpEventQueue();

      final backend = _Backend([() => _status(0), _doors]);
      await backend.dedicated.refresh();
      expect(backend.dedicated.fromSaved, isTrue);

      await askOwnServersAgain(vpn: _Vpn(), dedicated: backend.dedicated);

      expect(backend.calls, 2);
      expect(backend.dedicated.fromSaved, isFalse);
    });

    for (final (name, missed) in <(String, Object Function())>[
      ('no answer', () => _status(0)),
      ('a 503', () => _status(503)),
      (
        'an answer with no doors',
        () => DedicatedConfigs.fromJson(_answer(doors: false)),
      ),
    ]) {
      test(
        'an ask again that gets $name too is not repeated at once',
        () async {
          final backend = _Backend([missed, missed, _doors]);
          await backend.dedicated.refresh();

          await askOwnServersAgain(vpn: _Vpn(), dedicated: backend.dedicated);

          expect(backend.calls, 2);
          expect(backend.dedicated.hasServers, isFalse);
        },
      );
    }

    test('nothing is asked after a refusal such as a 429', () async {
      final backend = _Backend([() => _status(429), _doors]);
      await backend.dedicated.refresh();

      await askOwnServersAgain(vpn: _Vpn(), dedicated: backend.dedicated);

      expect(backend.calls, 1);
      expect(backend.dedicated.hasServers, isFalse);
    });

    test('an ask still on its way is waited for, and asked again when it '
        'brought no doors', () async {
      final first = Completer<DedicatedConfigs>();
      var calls = 0;
      final s = DedicatedState(
        fetch: ({bool? viaTunnel}) {
          calls++;
          return calls == 1 ? first.future : Future.value(_doors());
        },
      );
      final launch = s.refresh();
      await pumpEventQueue();
      expect(s.isLoading, isTrue);

      final catchUp = askOwnServersAgain(vpn: _Vpn(), dedicated: s);
      await pumpEventQueue();
      // The tunnel did not start a second call beside the one on its way.
      expect(calls, 1);

      first.completeError(_status(503));
      await launch;
      await catchUp;

      expect(calls, 2);
      expect(s.hasServers, isTrue);
    });

    test(
      'an ask still on its way that brings the doors is not repeated',
      () async {
        final first = Completer<DedicatedConfigs>();
        var calls = 0;
        final s = DedicatedState(
          fetch: ({bool? viaTunnel}) {
            calls++;
            return first.future;
          },
        );
        final launch = s.refresh();
        await pumpEventQueue();

        final catchUp = askOwnServersAgain(vpn: _Vpn(), dedicated: s);
        first.complete(_doors());
        await launch;
        await catchUp;

        expect(calls, 1);
        expect(s.hasServers, isTrue);
      },
    );

    test('an ask again that finds the allowance spent takes the tunnel '
        'down', () async {
      final backend = _Backend([
        () => _status(503),
        () => DedicatedConfigs.fromJson(_answer(doors: false, blocked: true)),
      ]);
      final vpn = _Vpn();
      await backend.dedicated.refresh();

      await askOwnServersAgain(vpn: vpn, dedicated: backend.dedicated);

      expect(backend.calls, 2);
      expect(vpn.stops, [TunnelStop.allowance]);
    });

    test('an ask still on its way that finds the allowance spent takes the '
        'tunnel down', () async {
      final first = Completer<DedicatedConfigs>();
      var calls = 0;
      final s = DedicatedState(
        fetch: ({bool? viaTunnel}) {
          calls++;
          return first.future;
        },
      );
      final vpn = _Vpn();
      final launch = s.refresh();
      await pumpEventQueue();

      final catchUp = askOwnServersAgain(vpn: vpn, dedicated: s);
      first.complete(
        DedicatedConfigs.fromJson(_answer(doors: false, blocked: true)),
      );
      await launch;
      await catchUp;

      expect(calls, 1);
      expect(vpn.stops, [TunnelStop.allowance]);
    });
  });
}
