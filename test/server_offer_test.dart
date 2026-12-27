import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/account_service.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/api/device_service.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/data/models/server_location.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Which of this device's servers the screens list, which server the user
/// picked by hand, and the other places a device may pick. The answer marks
/// spare servers and names places only for a build that sends `offers`.

const _nuremberg = 1;
const _helsinki = 2;
const _falkenstein = 3;
const _amsterdam = 9;

/// Another server in the same city.
const _amsterdam2 = 10;
const _paris = 11;

/// One server's links: a first door, and a second one at another address.
String _link(int id, String name, {int at = 0}) =>
    'vless://u@203.0.113.${id * 10 + at}:443?type=xhttp&security=reality'
    '&sni=www.samsung.com&pbk=key#Fortiva%20$name';

const _names = {
  _nuremberg: 'DE%20Nuremberg',
  _helsinki: 'FI%20Helsinki',
  _falkenstein: 'DE%20Falkenstein',
  _amsterdam: 'NL%20Amsterdam',
  _amsterdam2: 'NL%20Amsterdam',
  _paris: 'FR%20Paris',
};

/// The backend's answer with [rows], two doors each, as it arrives. [moved]
/// are the rows whose first door is at another address than before.
Map<String, dynamic> _answer(
  List<int> rows, {
  Set<int> spare = const {},
  List<Object?>? locations,
  String? pick,
  Set<int> moved = const {},
  bool blocked = false,
  bool unlimited = false,
  Set<int> busy = const {},
}) {
  String link(int id, int door) =>
      _link(id, _names[id]!, at: door + (moved.contains(id) ? 5 : 0));
  return {
    'configs': [for (final id in rows) link(id, 0)],
    'paths': [
      for (final id in rows)
        for (final door in [0, 1])
          {
            'server_id': id,
            'inbound_id': door + 1,
            'door': door == 0 ? 'xhttp-reality' : 'tcp-reality',
            'label': 'door $door',
            'uri': link(id, door),
            'preferred': false,
            if (spare.contains(id)) 'spare': true,
            if (busy.contains(id)) 'busy': true,
          },
    ],
    'quota': {
      'unlimited': unlimited,
      'limit_bytes': 100,
      'used_bytes': 10,
      'remaining_bytes': 90,
      'blocked': blocked,
    },
    'locations': ?locations,
    'pick': ?pick,
  };
}

Map<String, Object> _place(int id, String country, String city) => {
  'server_id': id,
  'country_code': country,
  'city': city,
  'label': 'Fortiva $country $city',
};

final _places = [
  _place(_paris, 'FR', 'Paris'),
  _place(_amsterdam, 'NL', 'Amsterdam'),
];

class _Device implements DeviceService {
  @override
  Future<String> getDeviceId() async => 'DEV-1';

  @override
  Future<void> registerFirst() async {}

  @override
  int get registersAnswered => 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A backend that gives [answers] in turn, and then the last one again. A
/// null is a call that got no answer. [asked] are the picks the calls named.
class _Backend {
  _Backend(this.answers);

  final List<Map<String, dynamic>?> answers;
  final asked = <int?>[];

  /// Holds every call back while it is set.
  Completer<void>? hold;

  Future<DedicatedConfigs> provision(
    String _, {
    bool? viaTunnel,
    int? pickedServerId,
  }) async {
    asked.add(pickedServerId);
    final answer = answers.length > 1 ? answers.removeAt(0) : answers.first;
    await hold?.future;
    if (answer == null) {
      throw ApiException(statusCode: 0, message: 'No internet connection');
    }
    // Through JSON, as it arrives.
    return DedicatedConfigs.fromJson(
      jsonDecode(jsonEncode(answer)) as Map<String, dynamic>,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime.utc(2026, 12, 19, 12);

  setUp(() => SharedPreferences.setMockInitialValues({}));

  DedicatedState launch(
    _Backend backend, {
    Future<SharedPreferences> Function()? prefs,
  }) {
    final state = DedicatedState(
      prefs: prefs,
      now: () => now,
      provision: backend.provision,
      deviceService: _Device(),
    );
    addTearDown(state.dispose);
    return state;
  }

  Future<DedicatedState> after(_Backend backend) async {
    final state = launch(backend);
    await state.refresh();
    return state;
  }

  List<int?> ids(List<Server> servers) => [for (final s in servers) s.serverId];
  Server row(DedicatedState s, int id) =>
      s.servers.firstWhere((e) => e.serverId == id);
  Server door(DedicatedState s, int id) =>
      s.paths.lastWhere((p) => p.serverId == id);

  ServerLocation place(DedicatedState s, int id) =>
      s.locations.firstWhere((l) => l.serverId == id);
  List<int> places(DedicatedState s) => [
    for (final l in s.locations) l.serverId,
  ];

  Future<void> written(DedicatedState state) async {
    await state.selectionWritten;
    await pumpEventQueue();
  }

  group('the answer', () {
    test('one without the new fields reads as before', () {
      final a = DedicatedConfigs.fromJson(_answer([_nuremberg, _helsinki]));
      expect(a.paths.any((p) => p.spare), isFalse);
      expect(a.locations, isEmpty);
      expect(a.pick, isNull);
      expect(a.hasOffer, isFalse);
    });

    test('a spare mark, the places and a word on the pick are read', () {
      final a = DedicatedConfigs.fromJson(
        _answer(
          [_nuremberg, _helsinki],
          spare: {_helsinki},
          locations: _places,
          pick: 'later',
        ),
      );
      expect([for (final p in a.paths) p.spare], [false, false, true, true]);
      expect([for (final l in a.locations) l.serverId], [_paris, _amsterdam]);
      expect(a.locations.last.countryCode, 'NL');
      expect(a.locations.last.city, 'Amsterdam');
      expect(a.locations.last.label, 'Fortiva NL Amsterdam');
      expect(a.pick, PickAnswer.later);
      expect(a.hasOffer, isTrue);
    });

    test('only a true is a spare mark', () {
      for (final odd in [1, 'true', null, false]) {
        final path = DedicatedPath.fromJson({
          'server_id': 1,
          'door': 'ws-tls',
          'uri': 'vless://u@203.0.113.1:443',
          'spare': odd,
        });
        expect(path.spare, isFalse, reason: '$odd');
      }
    });

    test('places that are not well formed cost only themselves', () {
      final a = DedicatedConfigs.fromJson(
        _answer(
          [_nuremberg],
          locations: [
            'Amsterdam',
            null,
            {'server_id': 'nine', 'country_code': 'NL', 'city': 'Amsterdam'},
            {'server_id': 0, 'country_code': 'NL', 'city': 'Amsterdam'},
            {'server_id': 1 << 40, 'country_code': 'NL', 'city': 'Amsterdam'},
            {'server_id': 12, 'country_code': 'NLD', 'city': 'Amsterdam'},
            {'server_id': 12, 'country_code': 'NL', 'city': ' '},
            {'server_id': 12, 'country_code': 'NL'},
            {
              'server_id': _amsterdam,
              'country_code': 'nl',
              'city': 'Amsterdam',
            },
            // The same server, and the same place, once more.
            _place(_amsterdam, 'NL', 'Rotterdam'),
            _place(13, 'NL', 'amsterdam'),
          ],
        ),
      );
      expect(a.paths, hasLength(2));
      expect(a.locations.single.serverId, _amsterdam);
      expect(a.locations.single.countryCode, 'NL');
      expect(a.locations.single.label, isEmpty);
    });

    test('places that are not a list are none, and the servers stay', () {
      for (final odd in ['soon', 3, true, _place(_amsterdam, 'NL', 'A')]) {
        final a = DedicatedConfigs.fromJson({
          ..._answer([_nuremberg]),
          'locations': odd,
          'pick': odd,
        });
        expect(a.locations, isEmpty, reason: '$odd');
        expect(a.pick, isNull, reason: '$odd');
        expect(a.configs, hasLength(1));
      }
    });
  });

  group('the call', () {
    late List<Map<String, dynamic>> bodies;

    ConfigService service() {
      bodies = [];
      return ConfigService.forTest(
        deviceId: () => 'DEV-1',
        client: ApiClient.forTest(
          direct: MockClient((request) async {
            expect(request.url.path, '/api/v1/configs/dedicated');
            bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
            return http.Response(
              jsonEncode(_answer([_nuremberg])),
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
        ),
      );
    }

    test(
      'says this build reads offers, and names no pick without one',
      () async {
        await service().getDedicatedConfigs('DEV-1');
        expect(bodies.single, {
          'device_id': 'DEV-1',
          'door_pairs': true,
          'offers': true,
          'event_gifts': true,
          'event_gifts_premium': true,
        });
      },
    );

    test('names the pick', () async {
      await service().getDedicatedConfigs(
        'DEV-1',
        viaTunnel: false,
        pickedServerId: _helsinki,
      );
      expect(bodies.single, {
        'device_id': 'DEV-1',
        'via_tunnel': false,
        'door_pairs': true,
        'offers': true,
        'picked_server_id': _helsinki,
        'event_gifts': true,
        'event_gifts_premium': true,
      });
    });

    test('never names a pick the backend could not read', () async {
      final s = service();
      await s.getDedicatedConfigs('DEV-1', pickedServerId: 0);
      await s.getDedicatedConfigs('DEV-1', pickedServerId: 1 << 31);
      for (final body in bodies) {
        expect(body, isNot(contains('picked_server_id')));
      }
    });
  });

  group('the servers the screens list', () {
    final three = [_nuremberg, _helsinki, _falkenstein];

    test('are all of them while none is marked', () async {
      final s = await after(_Backend([_answer(three)]));
      expect(ids(s.shownServers), three);
    });

    test('leave out a spare, which is still dialled', () async {
      final s = await after(
        _Backend([
          _answer(three, spare: {_helsinki}),
        ]),
      );
      expect(ids(s.shownServers), [_nuremberg, _falkenstein]);
      expect(ids(s.servers), three);
      expect(ids(s.paths), [
        for (final id in three) ...[id, id],
      ]);
    });

    test('hold the spare a tap landed on', () async {
      final s = await after(
        _Backend([
          _answer(three, spare: {_helsinki, _falkenstein}),
        ]),
      );
      s.select(door(s, _falkenstein), byUser: false);
      expect(ids(s.shownServers), [_nuremberg, _falkenstein]);
    });

    test('hold the spare the tunnel is on, also when the selection names '
        'another', () async {
      final s = await after(
        _Backend([
          _answer(three, spare: {_helsinki, _falkenstein}),
        ]),
      );
      s.tunnelServerId = () => _helsinki;
      expect(ids(s.shownServers), [_nuremberg, _helsinki]);
    });

    test('hold the picked spare, also after a tap landed elsewhere', () async {
      final s = await after(
        _Backend([
          _answer(three, spare: {_helsinki, _falkenstein}),
        ]),
      );
      s.select(row(s, _helsinki));
      s.select(door(s, _nuremberg), byUser: false);
      expect(s.selectedServer?.serverId, _nuremberg);
      expect(ids(s.shownServers), [_nuremberg, _helsinki]);
    });

    test(
      'are all of them when every one is marked and none is selected',
      () async {
        final s = _NothingSelected(
          now: () => now,
          provision: _Backend([_answer(three, spare: three.toSet())]).provision,
          deviceService: _Device(),
        );
        addTearDown(s.dispose);
        await s.refresh();
        expect(ids(s.shownServers), three);
      },
    );

    test('hold a server of which only some doors are marked', () async {
      final answer = _answer(three, spare: {_helsinki});
      ((answer['paths'] as List)[2] as Map).remove('spare');
      final s = await after(_Backend([answer]));
      expect(ids(s.shownServers), three);
    });

    test('are the ones Test all measures', () async {
      final s = await after(
        _Backend([
          _answer(three, spare: {_helsinki}),
        ]),
      );
      await s.pingAll();
      expect(
        [
          for (final e in s.servers)
            if (s.pingFor(e.id) != null) e.serverId,
        ],
        [_nuremberg, _falkenstein],
      );
    });

    test('are the same at a launch without the backend', () async {
      final first = await after(
        _Backend([
          _answer(three, spare: {_helsinki}, locations: _places),
        ]),
      );
      await written(first);

      final s = await after(_Backend([null]));
      expect(s.fromSaved, isTrue);
      expect(ids(s.shownServers), [_nuremberg, _falkenstein]);
      expect([for (final l in s.locations) l.serverId], [_paris, _amsterdam]);
    });
  });

  group('the pick', () {
    final two = [_nuremberg, _helsinki];

    test('is named on every call once the user picked', () async {
      final backend = _Backend([_answer(two)]);
      final s = await after(backend);
      await s.refresh();
      s.select(row(s, _helsinki));
      await s.refresh();
      await s.refresh();
      expect(backend.asked, [null, null, _helsinki, _helsinki]);
    });

    test('a server a tap landed on is never named', () async {
      final backend = _Backend([_answer(two)]);
      final s = await after(backend);
      s.select(door(s, _helsinki), byUser: false);
      await s.refresh();
      expect(backend.asked, [null, null]);
      expect(s.pickedServerId, isNull);
    });

    test(
      'stays after a tap that landed elsewhere, and after a relaunch',
      () async {
        final s = await after(_Backend([_answer(two)]));
        s.select(row(s, _helsinki));
        s.select(door(s, _nuremberg), byUser: false);
        expect(s.selectedByUser, isFalse);
        expect(s.pickedServerId, _helsinki);
        await written(s);

        final backend = _Backend([_answer(two)]);
        final next = await after(backend);
        expect(backend.asked, [_helsinki]);
        // The selection is where the tap landed, as before.
        expect(next.selectedServer?.serverId, _nuremberg);
        expect(next.selectedByUser, isFalse);
      },
    );

    test(
      'is named by the first call of a launch, with no servers kept',
      () async {
        SharedPreferences.setMockInitialValues({
          DedicatedState.prefPickedId: _helsinki,
        });
        final backend = _Backend([_answer(two)]);
        await after(backend);
        expect(backend.asked, [_helsinki]);
      },
    );

    test(
      'made by 2.8.0 is matched to its server before the first call',
      () async {
        SharedPreferences.setMockInitialValues({
          'fortiva_dedicated_server_id': Server.fromDedicatedUri(
            _link(_helsinki, _names[_helsinki]!),
          ).id,
          'fortiva_dedicated_server_by_user': true,
          DedicatedState.prefSaved: jsonEncode({
            'at': now.toIso8601String(),
            'body': _answer(two),
          }),
        });
        final backend = _Backend([
          _answer(two, spare: {_helsinki}),
        ]);
        final s = await after(backend);

        expect(backend.asked, [_helsinki]);
        expect(ids(s.shownServers), two);
        expect(s.selectedByUser, isTrue);
        await written(s);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getInt(DedicatedState.prefPickedId), _helsinki);
      },
    );

    test(
      'made by 2.8.0 with no servers kept is known from the first answer',
      () async {
        SharedPreferences.setMockInitialValues({
          'fortiva_dedicated_server_id': Server.fromDedicatedUri(
            _link(_helsinki, _names[_helsinki]!),
          ).id,
          'fortiva_dedicated_server_by_user': true,
        });
        final backend = _Backend([
          _answer(two, spare: {_helsinki}),
        ]);
        final s = await after(backend);
        expect(ids(s.shownServers), two);
        await s.refresh();
        expect(backend.asked, [null, _helsinki]);
      },
    );

    test('a selection 2.8.0 saved as a move of the flow is none', () async {
      SharedPreferences.setMockInitialValues({
        'fortiva_dedicated_server_id': Server.fromDedicatedUri(
          _link(_helsinki, _names[_helsinki]!),
        ).id,
        'fortiva_dedicated_server_by_user': false,
        DedicatedState.prefSaved: jsonEncode({
          'at': now.toIso8601String(),
          'body': _answer(two),
        }),
      });
      final backend = _Backend([_answer(two)]);
      await after(backend);
      expect(backend.asked, [null]);
    });

    test('is still named while the allowance is spent', () async {
      final backend = _Backend([
        _answer(two),
        _answer(const [], blocked: true),
        _answer(two),
      ]);
      final s = await after(backend);
      s.select(row(s, _helsinki));
      await written(s);
      await s.refresh();
      // Not one link outlasts the allowance.
      expect(s.servers, isEmpty);
      expect(s.paths, isEmpty);
      await s.refresh();
      expect(backend.asked, [null, _helsinki, _helsinki]);
      expect(s.selectedServer?.serverId, _helsinki);
      expect(s.selectedByUser, isTrue);
    });

    test('follows its server to another address', () async {
      final s = await after(
        _Backend([
          _answer(two),
          _answer(two, moved: {_helsinki}),
        ]),
      );
      s.select(row(s, _helsinki));
      final before = s.selectedServer!.id;
      await s.refresh();
      expect(s.selectedServer?.serverId, _helsinki);
      expect(s.selectedServer?.id, isNot(before));
      expect(s.selectedByUser, isTrue);
    });

    test('a server that only a tap chose does not follow', () async {
      final s = await after(
        _Backend([
          _answer(two),
          _answer(two, moved: {_helsinki}),
        ]),
      );
      s.select(door(s, _helsinki), byUser: false);
      await s.refresh();
      // As before: the first server stands in for one that is gone.
      expect(s.selectedServer?.serverId, _nuremberg);
    });

    test('is marked only once an answer had something of an offer', () async {
      final s = await after(
        _Backend([
          _answer(two),
          _answer(two, locations: _places),
          _answer(two),
        ]),
      );
      s.select(row(s, _helsinki));
      expect(s.isPicked(row(s, _helsinki)), isFalse);
      await s.refresh();
      expect(s.isPicked(row(s, _helsinki)), isTrue);
      expect(s.isPicked(row(s, _nuremberg)), isFalse);
      await s.refresh();
      expect(s.isPicked(row(s, _helsinki)), isTrue);
    });

    test('goes with the account', () async {
      expect(
        AccountService.accountPrefKeys,
        containsAll([
          DedicatedState.prefPickedId,
          DedicatedState.prefPickWaits,
        ]),
      );
      final backend = _Backend([
        _answer(two, spare: {_helsinki}, locations: _places),
      ]);
      final s = await after(backend);
      s.select(row(s, _helsinki));
      s.reset();
      expect(s.pickedServerId, isNull);
      expect(s.locations, isEmpty);
      await s.refresh();
      expect(backend.asked, [null, null]);
    });

    test('and so do its links, whatever the tunnel is on', () async {
      final s = await after(
        _Backend([
          _answer(two, locations: _places),
          // The next account's servers.
          _answer([_nuremberg], locations: _places),
        ]),
      );
      s.select(row(s, _helsinki));
      s.reset();
      s.tunnelServerId = () => _helsinki;
      await s.refresh();
      expect(ids(s.servers), [_nuremberg]);
      expect(ids(s.paths), [_nuremberg, _nuremberg]);
    });

    test('and the place it was waiting for', () async {
      final s = await after(
        _Backend([
          _answer(two, locations: _places),
          _answer(two, locations: [_places.first]),
        ]),
      );
      await s.pickLocation(place(s, _amsterdam));
      expect(places(s), [_paris, _amsterdam]);
      s.reset();
      for (var i = 0; i < 2; i++) {
        await s.refresh();
        expect(places(s), [_paris]);
      }

      // Nothing waits for a pick any more either. These servers have no id,
      // as from a backend without doors.
      await s.adoptForTest([
        for (final id in two) _link(id, _names[id]!),
      ], const []);
      s.select(s.servers.last, byUser: false);
      expect(s.selectedByUser, isFalse);
    });

    test('and the pin, until an answer has something of an offer', () async {
      final s = await after(
        _Backend([_answer(two, locations: _places), _answer(two)]),
      );
      s.reset();
      await s.refresh();
      s.select(row(s, _nuremberg));
      expect(s.isPicked(row(s, _nuremberg)), isFalse);
    });

    test('the spare marks go with the account at once', () async {
      final s = await after(
        _Backend([
          _answer(two, spare: {_helsinki}),
        ]),
      );
      s.reset();
      // What a kept list of the next account shows before any answer.
      await s.adoptForTest(
        [for (final id in two) _link(id, _names[id]!)],
        [
          for (final id in two)
            DedicatedPath(
              serverId: id,
              inboundId: 1,
              door: 'xhttp-reality',
              label: 'door 0',
              uri: _link(id, _names[id]!),
            ),
        ],
      );
      expect(ids(s.shownServers), two);
    });

    test('made while the saved one is read wins', () async {
      SharedPreferences.setMockInitialValues({
        DedicatedState.prefPickedId: _helsinki,
        DedicatedState.prefPickWaits: true,
      });
      final read = Completer<void>();
      final prefs = await SharedPreferences.getInstance();
      final backend = _Backend([_answer(two)]);
      final s = launch(
        backend,
        prefs: () async {
          await read.future;
          return prefs;
        },
      );
      final running = s.refresh();
      await pumpEventQueue();
      s.select(
        Server.fromDedicatedUri(
          _link(_nuremberg, _names[_nuremberg]!),
        ).copyWith(serverId: _nuremberg),
      );
      read.complete();
      await running;
      expect(backend.asked, [_nuremberg]);
      expect(s.pickedServerId, _nuremberg);
      expect(s.selectedServer?.serverId, _nuremberg);
    });
  });

  group('an answer without the picked server', () {
    final two = [_nuremberg, _helsinki];

    test('from a backend that knows no offers works as before, and the pick '
        'is still named', () async {
      final backend = _Backend([
        _answer(two),
        _answer([_nuremberg]),
      ]);
      final s = await after(backend);
      s.select(row(s, _helsinki));
      await s.refresh();
      expect(ids(s.servers), [_nuremberg]);
      expect(ids(s.paths), [_nuremberg, _nuremberg]);
      expect(s.selectedServer?.serverId, _nuremberg);
      expect(s.selectedByUser, isFalse);
      await s.refresh();
      expect(backend.asked.last, _helsinki);
    });

    test('that says later keeps the server as the phone had it', () async {
      final backend = _Backend([
        _answer([..._twoAnd(_amsterdam)], locations: [_places.first]),
        _answer(two, locations: _places, pick: 'later'),
      ]);
      final s = await after(backend);
      s.select(row(s, _amsterdam));
      await s.refresh();
      expect(ids(s.servers), [..._twoAnd(_amsterdam)]);
      expect(s.paths.where((p) => p.serverId == _amsterdam), hasLength(2));
      expect(s.selectedServer?.serverId, _amsterdam);
      expect(s.selectedByUser, isTrue);
      // It is on the list, so it is not another place too.
      expect([for (final l in s.locations) l.serverId], [_paris]);

      // And again at the next one, and at a launch without the backend.
      await s.refresh();
      expect(s.selectedServer?.serverId, _amsterdam);
      expect(s.servers, hasLength(3));
      await written(s);
      final offline = await after(_Backend([null]));
      expect(offline.selectedServer?.serverId, _amsterdam);
      expect(offline.selectedByUser, isTrue);
      expect(offline.paths, hasLength(6));
    });

    test('and without a word on it, once an answer had something of an '
        'offer, keeps the server, after a relaunch too', () async {
      final s = await after(
        _Backend([
          _answer([..._twoAnd(_amsterdam)], locations: [_places.first]),
          _answer(two),
          _answer(two, locations: _places, pick: 'later'),
          _answer(two),
        ]),
      );
      s.select(row(s, _amsterdam));
      s.tunnelServerId = () => _amsterdam;
      for (var i = 0; i < 3; i++) {
        await s.refresh();
        expect(ids(s.servers), [..._twoAnd(_amsterdam)], reason: 'answer $i');
        expect(s.paths.where((p) => p.serverId == _amsterdam), hasLength(2));
        expect(s.selectedServer?.serverId, _amsterdam);
        expect(s.selectedByUser, isTrue);
      }
      await written(s);

      // The last answer kept has no field of an offer, and the next one has
      // none either.
      final backend = _Backend([_answer(two)]);
      final next = await after(backend);
      expect(backend.asked, [_amsterdam]);
      expect(ids(next.servers), [..._twoAnd(_amsterdam)]);
      expect(next.selectedServer?.serverId, _amsterdam);
      expect(next.selectedByUser, isTrue);
      expect(next.isPicked(row(next, _amsterdam)), isTrue);
    });

    test('is kept on the phone without what it said about the pick', () async {
      final s = await after(
        _Backend([
          _answer([..._twoAnd(_amsterdam)], locations: [_places.first]),
          _answer(two, locations: _places, pick: 'later'),
        ]),
      );
      s.select(row(s, _amsterdam));
      await s.refresh();
      await written(s);
      final prefs = await SharedPreferences.getInstance();
      final kept = jsonDecode(prefs.getString(DedicatedState.prefSaved)!);
      expect(kept['body'], isNot(contains('pick')));
      expect(kept['body']['paths'], hasLength(6));
    });

    test('keeps it without its busy mark', () async {
      final s = await after(
        _Backend([
          _answer(
            [..._twoAnd(_amsterdam)],
            locations: [_places.first],
            busy: {_helsinki, _amsterdam},
          ),
          _answer(two, locations: _places, pick: 'later', busy: {_helsinki}),
        ]),
      );
      expect(door(s, _amsterdam).busy, isTrue);
      s.select(row(s, _amsterdam));
      await s.refresh();
      expect(door(s, _helsinki).busy, isTrue);
      expect(s.paths.where((p) => p.serverId == _amsterdam), hasLength(2));
      expect(door(s, _amsterdam).busy, isFalse);
    });

    test('that says no keeps the server for as long as the tunnel is on '
        'it', () async {
      final backend = _Backend([
        _answer([..._twoAnd(_amsterdam)], locations: [_places.first]),
        _answer(two, locations: [_places.first], pick: 'no'),
        _answer(two, locations: [_places.first]),
      ]);
      final s = await after(backend);
      s.select(row(s, _amsterdam));
      int? tunnel = _amsterdam;
      s.tunnelServerId = () => tunnel;
      for (var i = 0; i < 2; i++) {
        await s.refresh();
        expect(s.pickedServerId, isNull);
        // The home card and the list name the selected server.
        expect(s.selectedServer?.serverId, _amsterdam);
        expect(s.selectedByUser, isFalse);
        expect(ids(s.servers), [..._twoAnd(_amsterdam)]);
      }
      expect(backend.asked, [null, _amsterdam, null]);

      tunnel = null;
      await s.refresh();
      expect(ids(s.servers), two);
      expect(s.selectedServer?.serverId, _nuremberg);
    });

    test('that says no forgets the pick', () async {
      final backend = _Backend([
        _answer([..._twoAnd(_amsterdam)], locations: [_places.first]),
        _answer(two, locations: [_places.first], pick: 'no'),
      ]);
      final s = await after(backend);
      s.select(row(s, _amsterdam));
      await s.refresh();
      expect(ids(s.servers), two);
      expect(s.pickedServerId, isNull);
      expect(s.selectedServer?.serverId, _nuremberg);
      await s.refresh();
      expect(backend.asked, [null, _amsterdam, null]);
      await written(s);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(DedicatedState.prefPickedId), isFalse);
    });

    test('that says no to an earlier pick leaves the newer one', () async {
      final backend = _Backend([
        _answer([..._twoAnd(_amsterdam)]),
        _answer(two, pick: 'no'),
      ]);
      final s = await after(backend);
      s.select(row(s, _amsterdam));
      backend.hold = Completer<void>();
      final running = s.refresh();
      await pumpEventQueue();
      s.select(row(s, _helsinki));
      backend.hold!.complete();
      await running;
      expect(s.pickedServerId, _helsinki);
      expect(s.selectedServer?.serverId, _helsinki);
      expect(s.selectedByUser, isTrue);
    });

    test('a no to a call that named no pick changes nothing', () async {
      final s = await after(_Backend([_answer(two, pick: 'no')]));
      s.select(row(s, _helsinki));
      expect(s.pickedServerId, _helsinki);
    });

    test('keeps the server the tunnel is on', () async {
      final s = await after(
        _Backend([
          _answer([..._twoAnd(_amsterdam)], locations: [_places.first]),
          _answer(two, locations: _places),
        ]),
      );
      // Where a tap landed, and no pick of the user's.
      s.select(row(s, _amsterdam), byUser: false);
      expect(s.pickedServerId, isNull);
      int? tunnel = _amsterdam;
      s.tunnelServerId = () => tunnel;
      await s.refresh();
      expect(s.selectedServer?.serverId, _amsterdam);
      expect(ids(s.servers), contains(_amsterdam));

      tunnel = null;
      await s.refresh();
      expect(ids(s.servers), two);
      expect([for (final l in s.locations) l.serverId], [_paris, _amsterdam]);
    });

    test('from a backend that knows no offers keeps the server the tunnel '
        'is on, and nothing else', () async {
      // A server lent to the phone leaves its list while the tunnel is on
      // it. The home card names the selection, so it must stay.
      final s = await after(
        _Backend([
          _answer([..._twoAnd(_amsterdam)]),
          _answer(two),
        ]),
      );
      s.select(row(s, _amsterdam), byUser: false);
      int? tunnel = _amsterdam;
      s.tunnelServerId = () => tunnel;
      await s.refresh();
      expect(ids(s.servers), [..._twoAnd(_amsterdam)]);
      expect(s.paths.where((p) => p.serverId == _amsterdam), hasLength(2));
      expect(s.selectedServer?.serverId, _amsterdam);
      expect(s.shownServers.map((e) => e.serverId), contains(_amsterdam));

      // Once the tunnel is off it, the answer is the list again.
      tunnel = null;
      await s.refresh();
      expect(ids(s.servers), two);
      expect(s.selectedServer?.serverId, _nuremberg);
    });

    test('from a backend that knows no offers keeps nothing once the '
        'allowance is spent', () async {
      final s = await after(
        _Backend([
          _answer([..._twoAnd(_amsterdam)]),
          _answer(const [], blocked: true),
        ]),
      );
      s.select(row(s, _amsterdam));
      s.tunnelServerId = () => _amsterdam;
      await s.refresh();
      expect(s.servers, isEmpty);
      expect(s.paths, isEmpty);
    });

    test('keeps nothing once the allowance is spent', () async {
      final s = await after(
        _Backend([
          _answer([..._twoAnd(_amsterdam)]),
          _answer(const [], blocked: true, pick: 'later'),
        ]),
      );
      s.select(row(s, _amsterdam));
      s.tunnelServerId = () => _amsterdam;
      await s.refresh();
      expect(s.servers, isEmpty);
      expect(s.paths, isEmpty);
    });
  });

  group('a pick whose server comes with a later answer', () {
    final two = [_nuremberg, _helsinki];
    final later = _answer(two, locations: _places, pick: 'later');
    final here = _answer([..._twoAnd(_amsterdam)], locations: [_places.first]);

    /// Amsterdam was picked, and the allowance was spent since, so the phone
    /// has no links for it.
    Future<(DedicatedState, _Backend)> waiting([
      List<Map<String, dynamic>>? next,
    ]) async {
      final backend = _Backend([
        here,
        _answer(const [], blocked: true),
        later,
        ...next ?? [here],
      ]);
      final s = await after(backend);
      s.select(row(s, _amsterdam));
      await written(s);
      await s.refresh();
      await s.refresh();
      expect(s.selectedServer?.serverId, _nuremberg);
      expect(s.selectedByUser, isFalse);
      expect(s.pickedServerId, _amsterdam);
      return (s, backend);
    }

    test('is selected then', () async {
      final (s, _) = await waiting();
      await s.refresh();
      expect(s.selectedServer?.serverId, _amsterdam);
      expect(s.selectedByUser, isTrue);
      expect(s.isPicked(row(s, _amsterdam)), isTrue);
    });

    test('also at a launch with no servers kept', () async {
      SharedPreferences.setMockInitialValues({
        DedicatedState.prefPickedId: _amsterdam,
        'fortiva_dedicated_server_id': Server.fromDedicatedUri(
          _link(_amsterdam, _names[_amsterdam]!),
        ).id,
        'fortiva_dedicated_server_by_user': true,
      });
      final s = await after(_Backend([later, here]));
      expect(s.selectedServer?.serverId, _nuremberg);
      await s.refresh();
      expect(s.selectedServer?.serverId, _amsterdam);
      expect(s.selectedByUser, isTrue);
    });

    test('but not once a connect has landed on another server', () async {
      final (s, _) = await waiting();
      s.select(door(s, _helsinki), byUser: false);
      await written(s);
      await s.refresh();
      expect(s.selectedServer?.serverId, _helsinki);
      expect(s.selectedByUser, isFalse);
      expect(s.isPicked(row(s, _amsterdam)), isTrue);

      // Nor after a relaunch.
      final next = await after(_Backend([here]));
      expect(next.selectedServer?.serverId, _helsinki);
      expect(next.pickedServerId, _amsterdam);
    });

    test('nor once the user has picked another one', () async {
      final (s, backend) = await waiting();
      s.select(row(s, _helsinki));
      await s.refresh();
      expect(backend.asked.last, _helsinki);
      expect(s.selectedServer?.serverId, _helsinki);
      expect(s.pickedServerId, _helsinki);
    });

    test('and not while the tunnel is on another server', () async {
      final (s, _) = await waiting();
      int? tunnel = _nuremberg;
      s.tunnelServerId = () => tunnel;
      await s.refresh();
      // The home card names the selection, and the tunnel is here.
      expect(s.selectedServer?.serverId, _nuremberg);
      expect(s.isPicked(row(s, _amsterdam)), isTrue);
      tunnel = null;
      await s.refresh();
      expect(s.selectedServer?.serverId, _amsterdam);
      expect(s.selectedByUser, isTrue);
    });

    test('is the pick also when a connect lands on it first', () async {
      final (s, _) = await waiting();
      s.tunnelServerId = () => _nuremberg;
      await s.refresh();
      expect(s.selectedByUser, isFalse);
      s.select(door(s, _amsterdam), byUser: false);
      expect(s.selectedServer?.serverId, _amsterdam);
      expect(s.selectedByUser, isTrue);
      expect(s.pickedServerId, _amsterdam);
      // As any pick, until a tap lands on another server.
      s.select(door(s, _nuremberg), byUser: false);
      expect(s.selectedByUser, isFalse);
      s.select(door(s, _amsterdam), byUser: false);
      expect(s.selectedByUser, isFalse);
    });

    test('works for a place too, after a relaunch as well', () async {
      final backend = _Backend([_answer(two, locations: _places), later]);
      final s = await after(backend);
      s.select(row(s, _helsinki));
      await s.pickLocation(place(s, _amsterdam));
      expect(s.selectedServer?.serverId, _helsinki);
      await written(s);

      final again = _Backend([later, here]);
      final next = await after(again);
      expect(again.asked, [_amsterdam]);
      expect(next.selectedServer?.serverId, _helsinki);
      await next.refresh();
      expect(next.selectedServer?.serverId, _amsterdam);
      expect(next.selectedByUser, isTrue);
      await written(next);

      // Selected for good: a tap that lands elsewhere moves it as always.
      final last = await after(_Backend([here]));
      expect(last.selectedServer?.serverId, _amsterdam);
      last.select(door(last, _nuremberg), byUser: false);
      await last.refresh();
      expect(last.selectedServer?.serverId, _nuremberg);
    });

    test('from a backend that knows no offers works as before', () async {
      final s = await after(
        _Backend([
          _answer(two),
          _answer([_nuremberg]),
          _answer(two),
        ]),
      );
      s.select(row(s, _helsinki));
      await s.refresh();
      await s.refresh();
      expect(s.selectedServer?.serverId, _nuremberg);
      expect(s.selectedByUser, isFalse);
    });
  });

  group('another place', () {
    final two = [_nuremberg, _helsinki];

    test('is not in the list, and is never dialled', () async {
      final s = await after(_Backend([_answer(two, locations: _places)]));
      expect([for (final l in s.locations) l.city], ['Paris', 'Amsterdam']);
      expect(ids(s.servers), two);
      expect(ids(s.paths).toSet(), two.toSet());
    });

    test('that is in the list already is not named twice', () async {
      final s = await after(
        _Backend([
          _answer([..._twoAnd(_amsterdam)], locations: _places),
        ]),
      );
      expect([for (final l in s.locations) l.serverId], [_paris]);
    });

    test(
      'a pick of one brings its link, and moves nothing by itself',
      () async {
        final backend = _Backend([
          _answer(two, locations: _places),
          _answer([..._twoAnd(_amsterdam)], locations: [_places.first]),
        ]);
        final s = await after(backend);
        backend.hold = Completer<void>();
        final amsterdam = place(s, _amsterdam);
        final running = s.pickLocation(amsterdam);
        await pumpEventQueue();
        expect(s.isAskingFor(amsterdam), isTrue);
        expect(s.couldNotLoad(amsterdam), isFalse);
        expect(s.selectedServer?.serverId, _nuremberg);

        backend.hold!.complete();
        final pick = await running;
        expect(backend.asked, [null, _amsterdam]);
        expect(pick.server?.serverId, _amsterdam);
        expect(pick.replaced, isFalse);
        expect(s.isAskingFor(amsterdam), isFalse);
        expect(s.couldNotLoad(amsterdam), isFalse);
        expect(s.selectedServer?.serverId, _nuremberg);

        s.select(pick.server!);
        expect(s.selectedByUser, isTrue);
        await s.refresh();
        expect(backend.asked.last, _amsterdam);
        expect(s.selectedServer?.serverId, _amsterdam);
      },
    );

    test('waits for a call on its way, and then asks again', () async {
      final backend = _Backend([
        _answer(two, locations: _places),
        _answer(two, locations: _places),
        _answer([..._twoAnd(_amsterdam)], locations: [_places.first]),
      ]);
      final s = await after(backend);
      backend.hold = Completer<void>();
      final routine = s.refresh();
      await pumpEventQueue();
      final running = s.pickLocation(place(s, _amsterdam));
      await pumpEventQueue();
      expect(backend.asked, [null, null]);
      backend.hold!.complete();
      await routine;
      expect((await running).server?.serverId, _amsterdam);
      expect(backend.asked, [null, null, _amsterdam]);
    });

    for (final (what, answer) in [
      ('later', _answer(two, locations: _places, pick: 'later')),
      ('nothing about it', _answer(two, locations: _places)),
      ('nothing at all', null),
    ]) {
      test('an answer that says $what keeps the pick and the server that '
          'works', () async {
        final backend = _Backend([_answer(two, locations: _places), answer]);
        final s = await after(backend);
        s.select(row(s, _helsinki));
        final amsterdam = place(s, _amsterdam);

        final pick = await s.pickLocation(amsterdam);

        expect(pick.server, isNull);
        expect(pick.replaced, isFalse);
        expect(s.isAskingFor(amsterdam), isFalse);
        expect(s.couldNotLoad(amsterdam), isTrue);
        expect(s.pickedServerId, _amsterdam);
        expect(s.selectedServer?.serverId, _helsinki);
        expect(s.selectedByUser, isTrue);
        expect(ids(s.servers), two);
        await s.refresh();
        expect(backend.asked.last, _amsterdam);
      });
    }

    test(
      'a place that does not load never takes away the one in use',
      () async {
        final backend = _Backend([
          _answer([..._twoAnd(_amsterdam)], locations: [_places.first]),
          // Asked for Paris, the backend has no reason to give Amsterdam.
          _answer(two, locations: _places, pick: 'later'),
          _answer([..._twoAnd(_paris)], locations: [_places.last]),
        ]);
        final s = await after(backend);
        s.select(row(s, _amsterdam));

        await s.pickLocation(place(s, _paris));
        expect(s.selectedServer?.serverId, _amsterdam);
        expect(s.selectedByUser, isTrue);
        expect(ids(s.paths), contains(_amsterdam));
        expect(s.pickedServerId, _paris);

        // Once Paris is here and Amsterdam is gone, the pick is Paris.
        await s.refresh();
        expect(s.selectedServer?.serverId, _paris);
        expect(s.selectedByUser, isTrue);
      },
    );

    test('a server the user picked before leaves with the next answer once '
        'the place is asked for', () async {
      final s = await after(
        _Backend([
          _answer([..._twoAnd(_falkenstein)], locations: _places),
          _answer(two, locations: _places, pick: 'later'),
        ]),
      );
      s.select(row(s, _falkenstein));
      await s.pickLocation(place(s, _amsterdam));
      expect(s.selectedServer?.serverId, _falkenstein);
      expect(s.selectedByUser, isTrue);

      await s.refresh();
      expect(ids(s.servers), two);
      expect(ids(s.paths).toSet(), two.toSet());
      expect(s.selectedServer?.serverId, _nuremberg);
      expect(s.pickedServerId, _amsterdam);
    });

    test('one that was only selected does too', () async {
      final s = await after(
        _Backend([
          _answer([..._twoAnd(_falkenstein)], locations: _places),
          _answer(two, locations: _places, pick: 'later'),
        ]),
      );
      s.select(door(s, _falkenstein), byUser: false);
      await s.pickLocation(place(s, _amsterdam));
      expect(ids(s.servers), contains(_falkenstein));
      await s.refresh();
      expect(ids(s.servers), two);
    });

    for (final (what, answer, shown) in [
      ('later, and names no place', _answer(two, pick: 'later'), [_amsterdam]),
      (
        'later, and names only others',
        _answer(
          two,
          locations: [
            _place(12, 'AT', 'Vienna'),
            _places.first,
            _place(14, 'NL', 'Rotterdam'),
            _place(13, 'PL', 'Warsaw'),
          ],
          pick: 'later',
        ),
        // Where the backend's order has it, so no other row moves.
        [12, _paris, _amsterdam, 14, 13],
      ),
      (
        'later, and names the city with another server',
        _answer(
          two,
          locations: [
            _places.first,
            _place(_amsterdam2, 'NL', 'Amsterdam'),
            _place(13, 'PL', 'Warsaw'),
          ],
          pick: 'later',
        ),
        [_paris, _amsterdam2, 13],
      ),
      ('nothing, and names no place', _answer(two), [_amsterdam]),
    ]) {
      test('an answer that says $what keeps the tile that says so', () async {
        final backend = _Backend([_answer(two, locations: _places), answer]);
        final s = await after(backend);
        final pick = await s.pickLocation(place(s, _amsterdam));
        expect(pick.server, isNull);
        expect(pick.refused, isFalse);
        for (var i = 0; i < 2; i++) {
          expect(places(s), shown);
          expect(
            [
              for (final l in s.locations)
                if (s.couldNotLoad(l)) l.city,
            ],
            ['Amsterdam'],
          );
          expect(s.pickedServerId, _amsterdam);
          await s.refresh();
        }

        // A tap asks for the server the list names by now.
        final tile = s.locations.firstWhere(s.couldNotLoad);
        await s.pickLocation(tile);
        expect(backend.asked.last, tile.serverId);
      });
    }

    test('a tap on the message asks for the server the list names by '
        'now', () async {
      final backend = _Backend([
        _answer(two, locations: _places),
        _answer(two, locations: [_place(_amsterdam2, 'NL', 'Amsterdam')]),
        _answer([..._twoAnd(_amsterdam2)]),
      ]);
      final s = await after(backend);
      final amsterdam = place(s, _amsterdam);
      await s.pickLocation(amsterdam);
      final pick = await s.pickLocation(amsterdam);
      expect(backend.asked, [null, _amsterdam, _amsterdam2]);
      expect(pick.server?.serverId, _amsterdam2);
    });

    test('the tile is still there after a relaunch', () async {
      final s = await after(
        _Backend([_answer(two, locations: _places), _answer(two)]),
      );
      await s.pickLocation(place(s, _amsterdam));
      await written(s);
      final backend = _Backend([null, _answer(two)]);
      final next = await after(backend);
      expect(backend.asked, [_amsterdam]);
      for (final answer in ['none', 'one without it']) {
        expect(places(next), [_amsterdam], reason: answer);
        expect(next.couldNotLoad(place(next, _amsterdam)), isTrue);
        await next.refresh();
      }
    });

    test('a no to the server before it, on a call that was on its way, takes '
        'that server away', () async {
      final backend = _Backend([
        _answer([..._twoAnd(_amsterdam)], locations: [_places.first]),
        _answer(two, locations: [_places.first], pick: 'no'),
        _answer(two, locations: [_places.first], pick: 'later'),
      ]);
      final s = await after(backend);
      s.select(row(s, _amsterdam));
      backend.hold = Completer<void>();
      final routine = s.refresh();
      await pumpEventQueue();
      final running = s.pickLocation(place(s, _paris));
      backend.hold!.complete();
      await routine;
      expect(ids(s.servers), two);
      expect((await running).refused, isFalse);
      expect(backend.asked, [null, _amsterdam, _paris]);
      expect(s.pickedServerId, _paris);
    });

    test('that has a server in the list under another id is not named '
        'twice', () async {
      final s = await after(
        _Backend([
          _answer([..._twoAnd(_amsterdam)], locations: [_places.first]),
          _answer(
            two,
            locations: [_places.first, _place(_amsterdam2, 'NL', 'Amsterdam')],
            pick: 'later',
          ),
        ]),
      );
      s.select(row(s, _amsterdam));
      await s.refresh();
      expect(ids(s.servers), [..._twoAnd(_amsterdam)]);
      expect(places(s), [_paris]);
    });

    test('is being asked for while any call that names it runs', () async {
      final backend = _Backend([
        _answer(two, locations: _places),
        null,
        _answer(two, locations: _places, pick: 'later'),
      ]);
      final s = await after(backend);
      final amsterdam = place(s, _amsterdam);
      await s.pickLocation(amsterdam);
      expect(s.couldNotLoad(amsterdam), isTrue);

      backend.hold = Completer<void>();
      var told = 0;
      s.addListener(() => told += s.isAskingFor(amsterdam) ? 1 : 0);
      final routine = s.refresh();
      await pumpEventQueue();
      expect(s.isAskingFor(amsterdam), isTrue);
      expect(s.couldNotLoad(amsterdam), isFalse);
      expect(s.isAskingFor(place(s, _paris)), isFalse);
      expect(told, greaterThan(0));

      // A tap meanwhile waits for that call's answer, and asks for no more.
      final tap = s.pickLocation(amsterdam);
      backend.hold!.complete();
      await routine;
      final pick = await tap;
      expect(pick.server, isNull);
      expect(pick.replaced, isFalse);
      expect(backend.asked, [null, _amsterdam, _amsterdam]);
      expect(s.couldNotLoad(amsterdam), isTrue);
    });

    test('a pick of one is saved, and the one before it again after a '
        'no', () async {
      final backend = _Backend([
        _answer(two, locations: _places),
        _answer(two, locations: _places, pick: 'later'),
        _answer(two, pick: 'no'),
      ]);
      final s = await after(backend);
      s.select(row(s, _helsinki));
      await s.pickLocation(place(s, _amsterdam));
      await written(s);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(DedicatedState.prefPickedId), _amsterdam);

      await s.refresh();
      expect(s.pickedServerId, _helsinki);
      await written(s);
      expect(prefs.getInt(DedicatedState.prefPickedId), _helsinki);
      expect(prefs.containsKey(DedicatedState.prefPickWaits), isFalse);
    });

    test('a no forgets the place, and the pick before it stands', () async {
      final backend = _Backend([
        _answer([..._twoAnd(_amsterdam)], locations: [_places.first]),
        _answer(two, locations: [_places.last], pick: 'no'),
      ]);
      final s = await after(backend);
      s.select(row(s, _amsterdam));
      final paris = place(s, _paris);

      final pick = await s.pickLocation(paris);

      expect(pick.server, isNull);
      expect(pick.refused, isTrue);
      expect(s.couldNotLoad(paris), isFalse);
      expect(s.pickedServerId, _amsterdam);
      expect(s.selectedServer?.serverId, _amsterdam);
      expect(ids(s.paths), contains(_amsterdam));
    });

    test('a no with no pick before it leaves none', () async {
      final backend = _Backend([
        _answer(two, locations: _places),
        _answer(two, locations: [_places.last], pick: 'no'),
      ]);
      final s = await after(backend);
      final pick = await s.pickLocation(place(s, _paris));
      expect(pick.server, isNull);
      expect(pick.refused, isTrue);
      expect(s.pickedServerId, isNull);
      expect(s.selectedServer?.serverId, _nuremberg);
    });

    test('a pick of a server meanwhile wins', () async {
      final backend = _Backend([
        _answer(two, locations: _places),
        _answer([..._twoAnd(_amsterdam)], locations: [_places.first]),
      ]);
      final s = await after(backend);
      backend.hold = Completer<void>();
      final running = s.pickLocation(place(s, _amsterdam));
      await pumpEventQueue();
      s.select(row(s, _helsinki));
      backend.hold!.complete();
      expect((await running).replaced, isTrue);
      expect(s.pickedServerId, _helsinki);
      expect(s.selectedServer?.serverId, _helsinki);
    });

    test('a no to a place the user has replaced is not told', () async {
      final backend = _Backend([
        _answer(two, locations: _places),
        _answer(two, locations: [_places.first], pick: 'no'),
      ]);
      final s = await after(backend);
      backend.hold = Completer<void>();
      final running = s.pickLocation(place(s, _amsterdam));
      await pumpEventQueue();
      s.select(row(s, _helsinki));
      backend.hold!.complete();
      final pick = await running;
      expect(pick.replaced, isTrue);
      expect(pick.refused, isFalse);
      expect(s.pickedServerId, _helsinki);
    });

    test('a pick of a server ends the wait, and a new pick of the place '
        'counts', () async {
      final backend = _Backend([
        _answer(two, locations: _places),
        _answer([..._twoAnd(_amsterdam)], locations: [_places.first]),
      ]);
      final s = await after(backend);
      final amsterdam = place(s, _amsterdam);
      backend.hold = Completer<void>();
      final first = s.pickLocation(amsterdam);
      await pumpEventQueue();
      s.select(row(s, _helsinki));
      expect(s.isAskingFor(amsterdam), isFalse);
      final second = s.pickLocation(amsterdam);
      await pumpEventQueue();
      expect(s.isAskingFor(amsterdam), isTrue);

      backend.hold!.complete();
      expect((await first).replaced, isTrue);
      expect((await second).server?.serverId, _amsterdam);
      expect(s.pickedServerId, _amsterdam);
      // The call on its way named the place already.
      expect(backend.asked, [null, _amsterdam]);
    });

    test('of two places picked in a row the last one is asked for', () async {
      final backend = _Backend([
        _answer(two, locations: _places),
        _answer([..._twoAnd(_amsterdam)], locations: [_places.first]),
        _answer([..._twoAnd(_paris)], locations: [_places.last]),
      ]);
      final s = await after(backend);
      final paris = place(s, _paris);
      backend.hold = Completer<void>();
      final first = s.pickLocation(place(s, _amsterdam));
      await pumpEventQueue();
      final second = s.pickLocation(paris);
      await pumpEventQueue();
      expect(s.isAskingFor(paris), isTrue);
      backend.hold!.complete();
      expect((await first).replaced, isTrue);
      expect((await second).server?.serverId, _paris);
      expect(backend.asked, [null, _amsterdam, _paris]);
    });

    test('an account deletion ends the wait', () async {
      final backend = _Backend([
        _answer(two, locations: _places),
        _answer([..._twoAnd(_amsterdam)]),
      ]);
      final s = await after(backend);
      backend.hold = Completer<void>();
      final running = s.pickLocation(place(s, _amsterdam));
      await pumpEventQueue();
      s.forgetAccount();
      s.reset();
      backend.hold!.complete();
      expect((await running).replaced, isTrue);
      expect(s.servers, isEmpty);
      expect(s.pickedServerId, isNull);
    });
  });
}

List<int> _twoAnd(int id) => [_nuremberg, _helsinki, id];

class _NothingSelected extends DedicatedState {
  _NothingSelected({super.now, super.provision, super.deviceService});

  @override
  Server? get selectedServer => null;
}
