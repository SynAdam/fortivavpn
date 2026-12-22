import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The dedicated response now carries every door of every server. Old
/// backends carry none, and the app must keep working on them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const uri =
      'vless://u@hel.example.com:443?type=tcp&security=reality#Fortiva%20FI%20Helsinki';

  test('paths are read with their door, label and order', () {
    final parsed = DedicatedConfigs.fromJson({
      'configs': [uri],
      'paths': [
        {
          'server_id': 7,
          'inbound_id': 1,
          'door': 'tcp-reality',
          'label': 'Reality',
          'uri': uri,
          'preferred': true,
        },
        {
          'server_id': 7,
          'inbound_id': 3,
          'door': 'xhttp-reality',
          'label': 'Reality over XHTTP',
          'uri': '$uri-x',
          'preferred': false,
        },
        {'door': '', 'uri': ''}, // unusable, dropped
      ],
      'quota': {},
    });
    expect(parsed.configs, [uri]);
    expect(parsed.paths.map((p) => p.door), ['tcp-reality', 'xhttp-reality']);
    expect(parsed.paths.first.preferred, isTrue);
    expect(parsed.paths.first.serverId, 7);
    expect(parsed.paths[1].inboundId, 3);
  });

  test('a backend without paths yields none, and configs still parse', () {
    final parsed = DedicatedConfigs.fromJson({
      'configs': [uri],
      'quota': {},
    });
    expect(parsed.configs, [uri]);
    expect(parsed.paths, isEmpty);
  });

  // The backend still sends a google block for old builds. The phone does
  // not keep it.
  test('the kept answer leaves out the google block', () async {
    SharedPreferences.setMockInitialValues({});
    final state = DedicatedState(
      fetch: ({bool? viaTunnel}) async => DedicatedConfigs.fromJson({
        'configs': [uri],
        'paths': [
          {
            'server_id': 7,
            'inbound_id': 1,
            'door': 'tcp-reality',
            'label': 'Reality',
            'uri': uri,
            'preferred': true,
          },
        ],
        'quota': {
          'unlimited': false,
          'limit_bytes': 100,
          'used_bytes': 10,
          'remaining_bytes': 90,
          'blocked': false,
        },
        'google': {'linked': true, 'email': null},
      }),
    );
    await state.refresh();
    await pumpEventQueue();

    final prefs = await SharedPreferences.getInstance();
    final kept = jsonDecode(prefs.getString(DedicatedState.prefSaved)!);
    final body = (kept as Map)['body'] as Map;
    expect(body.containsKey('google'), isFalse);
    expect(body['configs'], [uri]);
    expect(body['paths'], isNotEmpty);
    expect((body['quota'] as Map)['limit_bytes'], 100);
  });

  test('a path becomes a server that names its door', () {
    final s = Server.fromDedicatedPath(
      uri: uri,
      door: 'xhttp-reality',
      doorLabel: 'Reality over XHTTP',
      serverId: 7,
    );
    expect(s.isDedicated, isTrue);
    expect(s.door, 'xhttp-reality');
    expect(s.doorLabel, 'Reality over XHTTP');
    expect(s.serverId, 7);
    expect(s.city, 'Helsinki');
    // The id names the server, so the servers screen and the memory
    // agree on what is being chosen.
    expect(s.id, Server.fromDedicatedUri(uri).id);
    expect(s.pathKey, 'hel.example.com:443|xhttp-reality');
  });

  test('the door survives a round trip through json', () {
    final s = Server.fromDedicatedPath(
      uri: uri,
      door: 'ws-tls',
      doorLabel: 'TLS over WebSocket',
      serverId: 8,
    );
    final back = Server.fromJson(s.toJson());
    expect(back.door, 'ws-tls');
    expect(back.doorLabel, 'TLS over WebSocket');
    expect(back.serverId, 8);
  });

  // The backend penalizes a door that answers probes fast and still fails
  // in the middle of sessions. The core adds the penalty to the door's
  // score.
  test('a path carries the penalty the backend sent for its door', () {
    final parsed = DedicatedConfigs.fromJson({
      'configs': [uri],
      'paths': [
        {
          'server_id': 7,
          'door': 'ws-tls',
          'uri': '$uri-cdn',
          'penalty_ms': 1200,
        },
        {'server_id': 7, 'door': 'tcp-reality-v6', 'uri': '$uri-v6'},
        {
          'server_id': 7,
          'door': 'grpc-tls',
          'uri': '$uri-g',
          'penalty_ms': 450.0,
        },
      ],
      'quota': {},
    });
    expect(parsed.paths.map((p) => p.penaltyMs), [1200, 0, 450]);
  });

  test('a penalty that is not a positive number is none', () {
    for (final value in <Object?>[null, 0, -300, '900', true, double.nan]) {
      expect(DedicatedPath.penaltyOf(value), 0, reason: '$value');
    }
    // The core holds a penalty as a 32-bit number.
    expect(DedicatedPath.penaltyOf(1 << 40), DedicatedPath.maxPenaltyMs);

    // A malformed penalty costs that door its penalty, not its place in the
    // list.
    final parsed = DedicatedConfigs.fromJson({
      'configs': [uri],
      'paths': [
        {'door': 'ws-tls', 'uri': '$uri-cdn', 'penalty_ms': '900'},
        {'door': 'tcp-reality', 'uri': uri, 'penalty_ms': 300},
      ],
      'quota': {},
    });
    expect(parsed.paths.map((p) => p.penaltyMs), [0, 300]);
  });

  test('a door keeps its penalty, through json too', () {
    final s = Server.fromDedicatedPath(
      uri: uri,
      door: 'ws-tls',
      doorLabel: 'TLS over WebSocket',
      serverId: 8,
      penaltyMs: 1200,
    );
    expect(s.penaltyMs, 1200);
    expect(Server.fromJson(s.toJson()).penaltyMs, 1200);

    final none = Server.fromDedicatedPath(
      uri: uri,
      door: 'tcp-reality',
      doorLabel: 'Reality',
    );
    expect(none.penaltyMs, 0);
    expect(none.toJson().containsKey('penaltyMs'), isFalse);
  });

  test('the doors a refresh adopts carry their penalties', () async {
    SharedPreferences.setMockInitialValues({});
    final state = DedicatedState();
    await state.adoptForTest(
      [uri],
      const [
        DedicatedPath(
          serverId: 7,
          inboundId: 1,
          door: 'tcp-reality',
          label: 'Reality',
          uri: uri,
        ),
        DedicatedPath(
          serverId: 7,
          inboundId: 2,
          door: 'ws-tls',
          label: 'TLS over WebSocket',
          uri: '$uri-cdn',
          penaltyMs: 1200,
        ),
      ],
    );
    expect(state.paths.map((p) => p.door), ['tcp-reality', 'ws-tls']);
    expect(state.paths.map((p) => p.penaltyMs), [0, 1200]);
  });

  test('a refresh never shows the new pair with the old doors', () async {
    SharedPreferences.setMockInitialValues({});
    // The backend moved the door the pair names.
    const moved =
        'vless://u@hel-moved.example.com:443?type=tcp&security=reality#Moved';
    Map<String, dynamic> answer(String link, {bool pair = false}) => {
      'configs': [link],
      'paths': [
        {
          'server_id': 7,
          'inbound_id': 1,
          'door': 'tcp-reality',
          'label': 'Reality',
          'uri': link,
          'preferred': true,
        },
      ],
      'quota': {},
      if (pair)
        'door_pair': {
          'experiment_id': 44,
          'server_id': 7,
          'door': 'tcp-reality',
          'test_uri':
              'vless://u@hel-moved.example.com:443?type=tcp'
              '&security=reality&fragment=off#Moved',
          'interval_seconds': 1800,
          'gap_ms': 0,
          'timeout_ms': 1000,
        },
    };

    // What a reader such as ConnectFlow._sweepAfter sees, once a microtask
    // while the second refresh adopts its answer.
    final seen = <({bool pair, String? door})>[];
    late final DedicatedState state;
    void sample(int left) {
      seen.add((
        pair: state.doorPair != null,
        door: state.paths.firstOrNull?.connectionUri,
      ));
      if (left > 0) scheduleMicrotask(() => sample(left - 1));
    }

    var second = false;
    state = DedicatedState(
      fetch: ({bool? viaTunnel}) async {
        if (!second) return DedicatedConfigs.fromJson(answer(uri));
        sample(100);
        return DedicatedConfigs.fromJson(answer(moved, pair: true));
      },
    );
    await state.refresh();
    second = true;
    await state.refresh();
    await pumpEventQueue();

    expect(seen.first, (pair: false, door: uri));
    expect(seen.last, (pair: true, door: moved));
    expect(seen.where((s) => s.pair && s.door == uri), isEmpty);
  });

  // The backend marks the doors of a server that holds far more than an
  // even share of the phones online. The connect flow then lets the
  // backend's order decide where a tap starts.
  test('a path is busy only when the backend says true', () {
    final parsed = DedicatedConfigs.fromJson({
      'configs': [uri],
      'paths': [
        {'server_id': 7, 'door': 'tcp-reality', 'uri': uri, 'busy': true},
        {'server_id': 7, 'door': 'ws-tls', 'uri': '$uri-cdn'},
        {'server_id': 7, 'door': 'grpc-tls', 'uri': '$uri-g', 'busy': 'true'},
        {'server_id': 7, 'door': 'xhttp-reality', 'uri': '$uri-x', 'busy': 1},
        {'server_id': 8, 'door': 'tcp-reality', 'uri': '$uri-8', 'busy': false},
      ],
      'quota': {},
    });
    expect(parsed.paths.map((p) => p.busy), [true, false, false, false, false]);
  });

  // The backend marks the doors of a server close to the traffic it may
  // carry this month. The connect flow then leaves them on every tap.
  test('a path is to be emptied only when the backend says true, and is '
      'busy then', () {
    final parsed = DedicatedConfigs.fromJson({
      'configs': [uri],
      'paths': [
        {'server_id': 7, 'door': 'tcp-reality', 'uri': uri, 'drain': true},
        {'server_id': 7, 'door': 'ws-tls', 'uri': '$uri-cdn', 'busy': true},
        {'server_id': 7, 'door': 'grpc-tls', 'uri': '$uri-g', 'drain': 'true'},
        {'server_id': 7, 'door': 'xhttp-reality', 'uri': '$uri-x', 'drain': 1},
        {'server_id': 8, 'door': 'tcp-reality', 'uri': '$uri-8'},
      ],
      'quota': {},
    });
    expect(parsed.paths.map((p) => p.drain), [
      true,
      false,
      false,
      false,
      false,
    ]);
    expect(parsed.paths.map((p) => p.busy), [true, true, false, false, false]);
    expect(parsed.paths.first.notBusy.drain, isFalse);
    expect(parsed.paths.first.notBusy.busy, isFalse);
  });

  test('a door to be emptied is busy, stays so through copyWith, and is '
      'never kept', () {
    final s = Server.fromDedicatedPath(
      uri: uri,
      door: 'tcp-reality',
      doorLabel: 'Reality',
      serverId: 7,
      drain: true,
    );
    expect(s.drain, isTrue);
    expect(s.busy, isTrue);
    expect(s.copyWith(penaltyMs: 300).drain, isTrue);
    expect(s.copyWith(busy: false).busy, isTrue);
    expect(s.toJson().containsKey('drain'), isFalse);
    expect(Server.fromJson(s.toJson()).drain, isFalse);
    expect(
      Server.fromDedicatedPath(
        uri: uri,
        door: 'ws-tls',
        doorLabel: 'TLS',
      ).drain,
      isFalse,
    );
  });

  test('the doors a refresh adopts carry drain', () async {
    SharedPreferences.setMockInitialValues({});
    final state = DedicatedState();
    await state.adoptForTest(
      [uri],
      const [
        DedicatedPath(
          serverId: 7,
          inboundId: 1,
          door: 'tcp-reality',
          label: 'Reality',
          uri: uri,
          drain: true,
        ),
        DedicatedPath(
          serverId: 8,
          inboundId: 2,
          door: 'tcp-reality',
          label: 'Reality',
          uri: '$uri-8',
        ),
      ],
    );
    expect(state.paths.map((p) => p.drain), [true, false]);
    expect(state.paths.map((p) => p.busy), [true, false]);
  });

  // A server an earlier answer held, carried into this one, is not to be
  // emptied: that mark was a reading of the moment the earlier answer came.
  test('a server carried over from an earlier answer is not to be emptied', () {
    final before = DedicatedConfigs.fromJson({
      'configs': [uri],
      'paths': [
        {
          'server_id': 7,
          'door': 'tcp-reality',
          'uri': uri,
          'busy': true,
          'drain': true,
        },
      ],
      'quota': {},
    });
    final now = DedicatedConfigs.fromJson({
      'configs': ['$uri-8'],
      'paths': [
        {'server_id': 8, 'door': 'tcp-reality', 'uri': '$uri-8'},
      ],
      'quota': {},
    });
    final both = now.withServersOf(before, {7});
    expect(both.paths.map((p) => p.serverId), [8, 7]);
    expect(both.paths.map((p) => p.drain), [false, false]);
    expect(both.paths.map((p) => p.busy), [false, false]);
    final kept = DedicatedConfigs.fromJson(
      jsonDecode(jsonEncode(both.raw)) as Map<String, dynamic>,
    );
    expect(kept.paths.map((p) => p.serverId), [8, 7]);
    expect(kept.paths.map((p) => p.drain), [false, false]);
    expect(kept.paths.map((p) => p.busy), [false, false]);
  });

  test('a busy door stays busy through copyWith, and is never kept', () {
    final s = Server.fromDedicatedPath(
      uri: uri,
      door: 'tcp-reality',
      doorLabel: 'Reality',
      serverId: 7,
      busy: true,
    );
    expect(s.busy, isTrue);
    expect(s.copyWith(penaltyMs: 300).busy, isTrue);
    expect(s.copyWith(busy: false).busy, isFalse);
    expect(s.toJson().containsKey('busy'), isFalse);
    expect(Server.fromJson(s.toJson()).busy, isFalse);
    expect(
      Server.fromDedicatedPath(uri: uri, door: 'ws-tls', doorLabel: 'TLS').busy,
      isFalse,
    );
  });

  test('the doors a refresh adopts carry busy', () async {
    SharedPreferences.setMockInitialValues({});
    final state = DedicatedState();
    await state.adoptForTest(
      [uri],
      const [
        DedicatedPath(
          serverId: 7,
          inboundId: 1,
          door: 'tcp-reality',
          label: 'Reality',
          uri: uri,
          busy: true,
        ),
        DedicatedPath(
          serverId: 8,
          inboundId: 2,
          door: 'tcp-reality',
          label: 'Reality',
          uri: '$uri-8',
        ),
      ],
    );
    expect(state.paths.map((p) => p.busy), [true, false]);
  });

  // Which server was busy is a reading of the moment the answer came, and a
  // kept answer can be a day old.
  test(
    'an answer kept from an earlier run is adopted with no door busy',
    () async {
      SharedPreferences.setMockInitialValues({
        DedicatedState.prefSaved: jsonEncode({
          'at': DateTime.now().toUtc().toIso8601String(),
          'body': {
            'configs': [uri],
            'paths': [
              {
                'server_id': 7,
                'inbound_id': 1,
                'door': 'tcp-reality',
                'label': 'Reality',
                'uri': uri,
                'preferred': true,
                'busy': true,
                'drain': true,
              },
            ],
            'quota': {
              'unlimited': false,
              'limit_bytes': 100,
              'used_bytes': 10,
              'remaining_bytes': 90,
              'blocked': false,
            },
          },
        }),
      });
      final state = DedicatedState();
      await state.restoreSaved();
      expect(state.paths.map((p) => p.door), ['tcp-reality']);
      expect(state.paths.single.busy, isFalse);
      expect(state.paths.single.drain, isFalse);
    },
  );
}
