import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/api/device_service.dart';
import 'package:fortiva_vpn/core/form_factor.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/core/state/dial_server.dart';
import 'package:fortiva_vpn/core/state/server_state.dart';
import 'package:fortiva_vpn/data/models/connection_info.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/my_servers_screen.dart';
import 'package:fortiva_vpn/services/door_sweep.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/path_memory.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/widgets/focus_ring.dart';
import 'package:fortiva_vpn/widgets/outside_link.dart';
import 'package:fortiva_vpn/widgets/server_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Your servers with an answer that marks spare servers and names other
/// places: what is listed, how a pick is marked and given up, and what a tap
/// on a place does. The state behind it is tested in server_offer_test.dart.

const _nuremberg = 1;
const _helsinki = 2;
const _amsterdam = 9;

/// Another server in the same city.
const _amsterdam2 = 10;

const _cities = {
  _nuremberg: ('DE', 'Nuremberg'),
  _helsinki: ('FI', 'Helsinki'),
  _amsterdam: ('NL', 'Amsterdam'),
  _amsterdam2: ('NL', 'Amsterdam'),
};

Map<String, dynamic> _answer(
  List<int> rows, {
  Set<int> spare = const {},
  bool places = false,
  List<(int, String, String)>? named,
  String? pick,
  bool blocked = false,
}) {
  String link(int id) {
    final (country, city) = _cities[id]!;
    return 'vless://u@203.0.113.$id:443?type=tcp&security=reality'
        '#Fortiva%20$country%20$city';
  }

  return {
    'configs': [for (final id in rows) link(id)],
    'paths': [
      for (final id in rows)
        {
          'server_id': id,
          'inbound_id': 1,
          'door': 'tcp-reality',
          'label': 'door',
          'uri': link(id),
          'preferred': false,
          if (spare.contains(id)) 'spare': true,
        },
    ],
    'quota': {
      'unlimited': false,
      'limit_bytes': 100,
      'used_bytes': 10,
      'remaining_bytes': 90,
      'blocked': blocked,
    },
    if (places || named != null)
      'locations': [
        for (final (id, country, city)
            in named ?? const [(_amsterdam, 'NL', 'Amsterdam')])
          {
            'server_id': id,
            'country_code': country,
            'city': city,
            'label': 'Fortiva $country $city',
          },
      ],
    'pick': ?pick,
  };
}

class _Device implements DeviceService {
  @override
  Future<String> getDeviceId() async => 'DEV-1';

  @override
  Future<void> registerFirst() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Answers every call with [answer]. Null is a call that gets no answer.
class _Backend {
  _Backend(this.answer);

  Map<String, dynamic>? answer;
  final asked = <int?>[];

  /// Holds every call back while it is set.
  Completer<void>? hold;

  Future<DedicatedConfigs> provision(
    String _, {
    bool? viaTunnel,
    int? pickedServerId,
  }) async {
    asked.add(pickedServerId);
    await hold?.future;
    final now = answer;
    if (now == null) {
      throw ApiException(statusCode: 0, message: 'No internet connection');
    }
    return DedicatedConfigs.fromJson(
      jsonDecode(jsonEncode(now)) as Map<String, dynamic>,
    );
  }
}

class _Servers extends ServerState {
  @override
  Future<void> loadServers({bool forceRefresh = false}) async {}

  @override
  Future<void> pingServer(Server server) async {}
}

/// A tunnel that comes up on every door whose server is in [works].
class _Vpn extends VpnService {
  _Vpn({this.works = const {_nuremberg, _helsinki, _amsterdam}});

  final Set<int> works;
  final connects = <int?>[];
  int stops = 0;
  VpnStatus _now = VpnStatus.disconnected;
  Server? _on;

  void up(Server server) {
    _on = server;
    _now = VpnStatus.connected;
    notifyListeners();
  }

  @override
  VpnStatus get status => _now;

  @override
  bool get isConnected => _now == VpnStatus.connected;

  @override
  bool get isConnecting => _now == VpnStatus.connecting;

  @override
  bool get isVerifying => false;

  @override
  ConnectionInfo? get currentConnection => null;

  @override
  Server? get activeDoor => _on;

  @override
  Future<void> connect(
    Server server, {
    String? attemptId,
    List<Server> standby = const [],
    LinkSource? source,
  }) async {
    connects.add(server.serverId);
    _now = VpnStatus.connecting;
    notifyListeners();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (works.contains(server.serverId)) {
      up(server);
    } else {
      _now = VpnStatus.error;
      notifyListeners();
    }
  }

  @override
  void clearError() {
    if (_now == VpnStatus.error) _now = VpnStatus.disconnected;
    notifyListeners();
  }

  @override
  Future<void> disconnect() async {
    stops++;
    _on = null;
    _now = VpnStatus.disconnected;
    notifyListeners();
  }
}

ConnectFlow _flowFor(_Vpn vpn) {
  final reporter = VpnEventReporter(
    send: (_, _, _) async {},
    sendProbes: (_, _, _) async {},
    deviceId: () async => 'DEV-1',
    appVersion: () async => '2.9.0',
    platform: 'android',
    networkType: () async => 'mobile',
  );
  return ConnectFlow(
    vpn: vpn,
    memory: PathMemory(),
    finder: PathFinder(
      probe: (p) async => vpn.works.contains(p.serverId) ? 120 : -1,
      internet: () async => true,
    ),
    reporter: reporter,
    sweep: DoorSweep(appBypassesTunnel: false, reporter: reporter),
    networkKey: () async => 'mobile:Irancell',
    carrier: () async => 'Irancell',
    attemptTimeout: const Duration(seconds: 2),
    android: () => true,
    tv: () => false,
  );
}

void main() {
  const tunnel = MethodChannel('fortiva/tunnel');
  const statusChannel = EventChannel('fortiva/tunnel/status');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      tunnel,
      (call) async => call.method == 'getStatus' ? 'disconnected' : null,
    );
    messenger.setMockStreamHandler(
      statusChannel,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
  });

  tearDown(() {
    FormFactor.isTvForTest = false;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tunnel, null);
    messenger.setMockStreamHandler(statusChannel, null);
  });

  /// Lets routes, the flow and the toasts run. Not pumpAndSettle, because a
  /// row that waits for its link turns without end.
  Future<void> settle(WidgetTester tester, [int tenths = 10]) async {
    for (var i = 0; i < tenths; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// A home screen that opens Your servers, as the card on the real one
  /// does, with this device's servers loaded.
  Future<DedicatedState> open(
    WidgetTester tester,
    _Backend backend,
    _Vpn vpn, {
    void Function(DedicatedState state)? before,
  }) async {
    final dedicated = DedicatedState(
      provision: backend.provision,
      deviceService: _Device(),
    )..tunnelServerId = () => vpn.tunnelServerId;
    addTearDown(dedicated.dispose);
    final first = dedicated.refresh();
    await tester.pump();
    await first;
    before?.call(dedicated);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<DedicatedState>.value(value: dedicated),
          ChangeNotifierProvider<ServerState>(create: (_) => _Servers()),
          ChangeNotifierProvider<VpnService>.value(value: vpn),
          ChangeNotifierProvider<ConnectFlow>(create: (_) => _flowFor(vpn)),
        ],
        child: MaterialApp(
          localizationsDelegates: S.localizationsDelegates,
          supportedLocales: S.supportedLocales,
          locale: const Locale('en'),
          navigatorKey: appNavigatorKey,
          builder: (context, child) => FocusRing(child: child!),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const MyServersScreen(),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await settle(tester);
    expect(find.byType(MyServersScreen), findsOneWidget);
    return dedicated;
  }

  /// Down, and the toasts and the flow run out, so no timer is left.
  Future<void> end(WidgetTester tester, _Vpn vpn) async {
    if (vpn.isConnected) await vpn.disconnect();
    await settle(tester, 60);
  }

  Server row(DedicatedState s, int id) =>
      s.servers.firstWhere((e) => e.serverId == id);

  final screen = find.byType(MyServersScreen);
  final nuremberg = find.text('Nuremberg');
  final helsinki = find.text('Helsinki');
  final amsterdam = find.byKey(const ValueKey('place-$_amsterdam'));
  final pin = find.byIcon(Icons.push_pin_rounded);
  final two = [_nuremberg, _helsinki];
  final notLoaded = find.text('Could not load this list');
  final tryAgain = find.text('Try again');
  Finder inPlace(Finder what, {Finder? place}) =>
      find.descendant(of: place ?? amsterdam, matching: what);

  group('the list', () {
    testWidgets('leaves out a spare server', (tester) async {
      final vpn = _Vpn();
      await open(tester, _Backend(_answer(two, spare: {_helsinki})), vpn);
      expect(nuremberg, findsOneWidget);
      expect(helsinki, findsNothing);
      await end(tester, vpn);
    });

    testWidgets('holds a spare server for as long as it is in use', (
      tester,
    ) async {
      final vpn = _Vpn();
      final s = await open(
        tester,
        _Backend(_answer(two, spare: {_helsinki})),
        vpn,
        before: (s) {
          s.select(row(s, _helsinki), byUser: false);
          vpn.up(row(s, _helsinki));
        },
      );
      expect(nuremberg, findsOneWidget);
      expect(helsinki, findsOneWidget);

      s.select(row(s, _nuremberg), byUser: false);
      await tester.pump();
      expect(helsinki, findsOneWidget, reason: 'the tunnel is still on it');
      vpn.up(row(s, _nuremberg));
      s.select(row(s, _nuremberg), byUser: false);
      await tester.pump();
      expect(helsinki, findsNothing);
      await end(tester, vpn);
    });

    testWidgets('names no place while the allowance is spent', (tester) async {
      final vpn = _Vpn();
      await open(
        tester,
        _Backend(_answer(const [], places: true, blocked: true)),
        vpn,
      );
      expect(amsterdam, findsNothing);
      await end(tester, vpn);
    });
  });

  group('a second tap on the picked server', () {
    testWidgets('gives the pick up, and nothing moves', (tester) async {
      final vpn = _Vpn();
      final backend = _Backend(_answer(two, places: true));
      final s = await open(
        tester,
        backend,
        vpn,
        before: (s) {
          s.select(row(s, _helsinki));
          vpn.up(row(s, _helsinki));
        },
      );
      expect(pin, findsOneWidget);
      expect(s.pickedServerId, _helsinki);

      await tester.tap(helsinki);
      await settle(tester);
      expect(screen, findsOneWidget);
      expect(pin, findsNothing);
      expect(s.pickedServerId, isNull);
      expect(s.selectedByUser, isFalse);
      expect(s.selectedServer?.serverId, _helsinki);
      expect(vpn.connects, isEmpty);
      expect(vpn.isConnected, isTrue);

      // It is a row like any other again: a tap picks it.
      await tester.tap(helsinki);
      await settle(tester);
      expect(screen, findsNothing);
      expect(s.pickedServerId, _helsinki);
      await end(tester, vpn);
    });

    testWidgets('gives it up also when a connect was the last to move '
        'there', (tester) async {
      final vpn = _Vpn();
      final s = await open(
        tester,
        _Backend(_answer(two, places: true)),
        vpn,
        before: (s) {
          s.select(row(s, _helsinki));
          s.select(row(s, _nuremberg), byUser: false);
          s.select(row(s, _helsinki), byUser: false);
          vpn.up(row(s, _helsinki));
        },
      );
      expect(pin, findsOneWidget);
      expect(s.selectedByUser, isFalse);

      await tester.tap(helsinki);
      await settle(tester);
      expect(screen, findsOneWidget);
      expect(pin, findsNothing);
      expect(s.pickedServerId, isNull);
      expect(vpn.connects, isEmpty);
      expect(vpn.isConnected, isTrue);
      await end(tester, vpn);
    });

    testWidgets('picks it again, as before, with an answer without the new '
        'fields', (tester) async {
      final vpn = _Vpn();
      final s = await open(
        tester,
        _Backend(_answer(two)),
        vpn,
        before: (s) => s.select(row(s, _helsinki)),
      );
      expect(pin, findsNothing);

      await tester.tap(helsinki);
      await settle(tester);
      expect(screen, findsNothing);
      expect(s.pickedServerId, _helsinki);
      expect(s.selectedByUser, isTrue);
      expect(find.text('Now using Helsinki'), findsOneWidget);
      await end(tester, vpn);
    });
  });

  group('a server this device cannot have any more', () {
    testWidgets('is still the one in use while the tunnel is on it', (
      tester,
    ) async {
      final vpn = _Vpn();
      final backend = _Backend(
        _answer([_nuremberg, _helsinki, _amsterdam], named: const []),
      );
      final s = await open(
        tester,
        backend,
        vpn,
        before: (s) {
          s.select(row(s, _amsterdam));
          vpn.up(row(s, _amsterdam));
        },
      );
      backend.answer = _answer(two, pick: 'no');
      await s.refresh();
      await tester.pump();
      expect(s.pickedServerId, isNull);
      expect(pin, findsNothing);
      final servers = tester.element(screen).read<ServerState>();
      expect(serverInUse(vpn, s, servers)?.serverId, _amsterdam);
      expect(
        find.ancestor(
          of: find.text('Amsterdam'),
          matching: find.byWidgetPredicate(
            (w) => w is ServerRow && w.isSelected,
          ),
        ),
        findsOneWidget,
      );
      await end(tester, vpn);
    });
  });

  group('a place', () {
    final withAmsterdam = _answer([_nuremberg, _helsinki, _amsterdam]);
    final shared = Server.fromConnectionUri(
      'vless://u@198.51.100.7:443?type=tcp&security=tls#Shared',
    );

    testWidgets('loads its link on a tap, and then a live tunnel moves onto '
        'it', (tester) async {
      final vpn = _Vpn();
      final backend = _Backend(_answer(two, places: true));
      final s = await open(
        tester,
        backend,
        vpn,
        before: (s) => vpn.up(row(s, _nuremberg)),
      );
      expect(
        find.descendant(of: amsterdam, matching: find.text('Amsterdam')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: amsterdam, matching: find.text('Netherlands')),
        findsOneWidget,
      );

      backend
        ..hold = Completer<void>()
        ..answer = withAmsterdam;
      await tester.tap(amsterdam);
      await settle(tester, 3);
      expect(
        find.descendant(
          of: amsterdam,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(vpn.connects, isEmpty);
      expect(vpn.stops, 0);
      expect(vpn.isConnected, isTrue);
      // A second tap meanwhile asks for nothing more, and moves nothing
      // twice.
      final asked = backend.asked.length;
      await tester.tap(amsterdam);
      await tester.pump();
      expect(backend.asked, hasLength(asked));

      backend.hold!.complete();
      backend.hold = null;
      await settle(tester, 20);
      expect(backend.asked.last, _amsterdam);
      expect(backend.asked, hasLength(asked));
      expect(screen, findsNothing);
      expect(find.text('Open'), findsOneWidget);
      expect(vpn.connects, [_amsterdam]);
      expect(s.selectedServer?.serverId, _amsterdam);
      expect(s.selectedByUser, isTrue);
      await end(tester, vpn);
    });

    testWidgets('whose link does not come says so, leaves the tunnel as it '
        'is, and asks again on a tap', (tester) async {
      final vpn = _Vpn();
      final backend = _Backend(_answer(two, places: true));
      final s = await open(
        tester,
        backend,
        vpn,
        before: (s) => vpn.up(row(s, _nuremberg)),
      );

      backend.answer = _answer(two, places: true, pick: 'later');
      await tester.tap(amsterdam);
      await settle(tester);
      expect(screen, findsOneWidget);
      Finder on(String text) =>
          find.descendant(of: amsterdam, matching: find.text(text));
      expect(on('Could not load this list'), findsOneWidget);
      expect(on('Try again'), findsOneWidget);
      expect(vpn.connects, isEmpty);
      expect(vpn.stops, 0);
      expect(vpn.isConnected, isTrue);
      expect(s.selectedServer?.serverId, _nuremberg);
      expect(s.pickedServerId, _amsterdam);

      // No answer at all leaves the same.
      backend.answer = null;
      await tester.tap(amsterdam);
      await settle(tester);
      expect(on('Try again'), findsOneWidget);
      expect(vpn.isConnected, isTrue);
      expect(nuremberg, findsOneWidget);

      backend.answer = withAmsterdam;
      await tester.tap(amsterdam);
      await settle(tester, 20);
      expect(screen, findsNothing);
      expect(vpn.connects, [_amsterdam]);
      await end(tester, vpn);
    });

    for (final (what, answer, at) in [
      ('later, and names no place', _answer(two, pick: 'later'), _amsterdam),
      (
        'later, and names only another',
        _answer(two, named: [(11, 'FR', 'Paris')], pick: 'later'),
        _amsterdam,
      ),
      (
        'later, and names the city with another server',
        _answer(two, named: [(_amsterdam2, 'NL', 'Amsterdam')], pick: 'later'),
        _amsterdam2,
      ),
      ('nothing, and names no place', _answer(two), _amsterdam),
    ]) {
      testWidgets('says so on its tile when the answer says $what', (
        tester,
      ) async {
        final vpn = _Vpn();
        final backend = _Backend(_answer(two, places: true));
        final s = await open(tester, backend, vpn);
        backend.answer = answer;
        await tester.tap(amsterdam);
        await settle(tester);
        final place = find.byKey(ValueKey('place-$at'));
        expect(screen, findsOneWidget);
        expect(inPlace(find.text('Amsterdam'), place: place), findsOneWidget);
        expect(inPlace(notLoaded, place: place), findsOneWidget);
        expect(inPlace(tryAgain, place: place), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);

        backend.answer = _answer([_nuremberg, _helsinki, at]);
        await tester.tap(tryAgain);
        await settle(tester);
        expect(screen, findsNothing);
        expect(backend.asked.last, at);
        expect(s.selectedServer?.serverId, at);
        expect(s.selectedByUser, isTrue);
        await end(tester, vpn);
      });
    }

    testWidgets('that leaves the list says so in a message, with a way to '
        'try again', (tester) async {
      final vpn = _Vpn();
      final backend = _Backend(_answer(two, places: true));
      final s = await open(tester, backend, vpn);
      // The city has a server on the list now, and it is not the pick.
      backend.answer = _answer([
        _nuremberg,
        _helsinki,
        _amsterdam2,
      ], pick: 'later');
      await tester.tap(amsterdam);
      await settle(tester);
      expect(screen, findsOneWidget);
      expect(amsterdam, findsNothing);
      expect(find.widgetWithText(SnackBar, 'Try again'), findsOneWidget);
      expect(notLoaded, findsOneWidget);

      backend.answer = withAmsterdam;
      await tester.tap(tryAgain);
      await settle(tester);
      expect(s.selectedServer?.serverId, _amsterdam);
      await end(tester, vpn);
    });

    testWidgets('that did not load shows its progress while another call '
        'asks for it', (tester) async {
      final vpn = _Vpn();
      final backend = _Backend(_answer(two, places: true));
      final s = await open(tester, backend, vpn);
      backend.answer = null;
      await tester.tap(amsterdam);
      await settle(tester);
      expect(inPlace(notLoaded), findsOneWidget);
      appNavigatorKey.currentState!.pop();
      await settle(tester);

      // Opening the screen asks for the servers, and names the pick.
      backend
        ..hold = Completer<void>()
        ..answer = withAmsterdam;
      await tester.tap(find.text('Open'));
      await settle(tester, 20);
      expect(backend.asked.last, _amsterdam);
      expect(notLoaded, findsNothing);
      expect(inPlace(find.byType(CircularProgressIndicator)), findsOneWidget);

      backend.hold!.complete();
      backend.hold = null;
      await settle(tester);
      expect(amsterdam, findsNothing);
      expect(pin, findsOneWidget);
      expect(s.selectedServer?.serverId, _amsterdam);
      await end(tester, vpn);
    });

    testWidgets('this device cannot have says so once, and is not the pick', (
      tester,
    ) async {
      final vpn = _Vpn();
      final backend = _Backend(_answer(two, places: true));
      final s = await open(tester, backend, vpn);
      backend.answer = _answer(two, pick: 'no');
      await tester.tap(amsterdam);
      await settle(tester);
      expect(screen, findsOneWidget);
      expect(amsterdam, findsNothing);
      expect(find.text('Could not load this list'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      expect(s.pickedServerId, isNull);
      await end(tester, vpn);
    });

    testWidgets('still counts when the screen has closed meanwhile', (
      tester,
    ) async {
      final vpn = _Vpn();
      final backend = _Backend(_answer(two, places: true));
      final s = await open(tester, backend, vpn);
      backend
        ..hold = Completer<void>()
        ..answer = withAmsterdam;
      await tester.tap(amsterdam);
      await tester.pump();
      appNavigatorKey.currentState!.pop();
      await settle(tester);
      expect(screen, findsNothing);
      expect(s.selectedServer?.serverId, _nuremberg);

      backend.hold!.complete();
      backend.hold = null;
      await settle(tester);
      expect(s.selectedServer?.serverId, _amsterdam);
      expect(find.text('Now using Amsterdam'), findsOneWidget);
      expect(find.text('Open'), findsOneWidget);
      // Disconnected: a pick does not dial.
      expect(vpn.connects, isEmpty);
      await end(tester, vpn);
    });

    testWidgets('whose link does not come after the screen has closed says '
        'so there, and asks again', (tester) async {
      final vpn = _Vpn();
      final backend = _Backend(_answer(two, places: true));
      final s = await open(tester, backend, vpn);
      backend
        ..hold = Completer<void>()
        ..answer = _answer(two, places: true, pick: 'later');
      await tester.tap(amsterdam);
      await tester.pump();
      appNavigatorKey.currentState!.pop();
      await settle(tester);
      backend.hold!.complete();
      backend.hold = null;
      await settle(tester);
      expect(find.text('Could not load this list'), findsOneWidget);

      backend.answer = withAmsterdam;
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(s.selectedServer?.serverId, _amsterdam);
      expect(find.text('Now using Amsterdam'), findsOneWidget);
      await end(tester, vpn);
    });

    testWidgets('says so there for some seconds, and not until it is '
        'tapped', (tester) async {
      final vpn = _Vpn();
      final backend = _Backend(_answer(two, places: true));
      await open(tester, backend, vpn);
      backend
        ..hold = Completer<void>()
        ..answer = null;
      await tester.tap(amsterdam);
      await tester.pump();
      appNavigatorKey.currentState!.pop();
      await settle(tester);
      backend.hold!.complete();
      backend.hold = null;
      await settle(tester, 40);
      expect(notLoaded, findsOneWidget);
      expect(tryAgain, findsOneWidget);
      await settle(tester, 40);
      expect(find.byType(SnackBar), findsNothing);
      await end(tester, vpn);
    });

    testWidgets('gives way to another pick made while its link loads', (
      tester,
    ) async {
      final vpn = _Vpn();
      final backend = _Backend(_answer(two, places: true));
      final s = await open(tester, backend, vpn);
      backend
        ..hold = Completer<void>()
        ..answer = withAmsterdam;
      await tester.tap(amsterdam);
      await tester.pump();
      await tester.tap(helsinki);
      await settle(tester);
      backend.hold!.complete();
      backend.hold = null;
      await settle(tester);
      expect(s.selectedServer?.serverId, _helsinki);
      expect(s.pickedServerId, _helsinki);
      expect(find.text('Could not load this list'), findsNothing);
      await end(tester, vpn);
    });

    testWidgets('that the device cannot have says nothing once another '
        'server is picked', (tester) async {
      final vpn = _Vpn();
      final backend = _Backend(_answer(two, places: true));
      final s = await open(tester, backend, vpn);
      backend
        ..hold = Completer<void>()
        ..answer = _answer(two, pick: 'no');
      await tester.tap(amsterdam);
      await tester.pump();
      await tester.tap(helsinki);
      await settle(tester, 40);
      backend.hold!.complete();
      backend.hold = null;
      await settle(tester);
      expect(s.pickedServerId, _helsinki);
      expect(s.selectedServer?.serverId, _helsinki);
      expect(find.byType(SnackBar), findsNothing);
      await end(tester, vpn);
    });

    testWidgets('picked again after another server counts, though its link '
        'was asked for before', (tester) async {
      final vpn = _Vpn();
      final backend = _Backend(_answer(two, places: true));
      final s = await open(tester, backend, vpn);
      backend
        ..hold = Completer<void>()
        ..answer = withAmsterdam;
      await tester.tap(amsterdam);
      await tester.pump();
      await tester.tap(helsinki);
      await settle(tester);
      await tester.tap(find.text('Open'));
      await settle(tester);
      expect(inPlace(find.byType(CircularProgressIndicator)), findsNothing);
      await tester.tap(amsterdam);
      await settle(tester, 3);
      expect(inPlace(find.byType(CircularProgressIndicator)), findsOneWidget);

      final asked = backend.asked.length;
      backend.hold!.complete();
      backend.hold = null;
      await settle(tester);
      expect(s.selectedServer?.serverId, _amsterdam);
      expect(s.pickedServerId, _amsterdam);
      expect(backend.asked, hasLength(asked));
      expect(screen, findsNothing);
      await end(tester, vpn);
    });

    testWidgets('gives way to a shared link picked while its link loads', (
      tester,
    ) async {
      final vpn = _Vpn();
      final backend = _Backend(_answer(two, places: true));
      final s = await open(tester, backend, vpn);
      final servers = tester.element(screen).read<ServerState>();
      backend
        ..hold = Completer<void>()
        ..answer = withAmsterdam;
      await tester.tap(amsterdam);
      await tester.pump();
      servers.selectServer(shared);
      backend.hold!.complete();
      backend.hold = null;
      await settle(tester);
      expect(servers.isChosen, isTrue);
      expect(s.selectedServer?.serverId, _nuremberg);
      expect(screen, findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      await end(tester, vpn);
    });

    testWidgets('still counts when a shared link picked before fails '
        'meanwhile', (tester) async {
      final vpn = _Vpn();
      final backend = _Backend(_answer(two, places: true));
      final s = await open(tester, backend, vpn);
      final element = tester.element(screen);
      final servers = element.read<ServerState>()..selectServer(shared);
      unawaited(
        dialServer(
          shared,
          vpn: vpn,
          flow: element.read<ConnectFlow>(),
          dedicated: s,
          servers: servers,
        ),
      );
      await tester.pump();
      backend
        ..hold = Completer<void>()
        ..answer = withAmsterdam;
      await tester.tap(amsterdam);
      await settle(tester, 60);
      // The search has landed on one of ours, so the shared link is no pick
      // any more.
      expect(vpn.tunnelServerId, _nuremberg);
      expect(servers.isChosen, isFalse);

      backend.hold!.complete();
      backend.hold = null;
      await settle(tester, 20);
      expect(screen, findsNothing);
      expect(vpn.connects.last, _amsterdam);
      expect(s.selectedServer?.serverId, _amsterdam);
      await end(tester, vpn);
    });

    testWidgets('a TV remote reaches it and presses it, and stays on it '
        'while the link loads', (tester) async {
      FormFactor.isTvForTest = true;
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final vpn = _Vpn();
      final backend = _Backend(_answer(two, places: true));
      final s = await open(tester, backend, vpn);

      bool onPlace() {
        final focus = FocusManager.instance.primaryFocus;
        return focus != null &&
            amsterdam.evaluate().isNotEmpty &&
            tester.getRect(amsterdam).contains(focus.rect.center);
      }

      for (var i = 0; i < 12 && !onPlace(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await settle(tester, 3);
      }
      expect(onPlace(), isTrue);

      backend
        ..hold = Completer<void>()
        ..answer = withAmsterdam;
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(tester, 3);
      expect(backend.asked.last, _amsterdam);
      expect(onPlace(), isTrue);

      backend.hold!.complete();
      backend.hold = null;
      await settle(tester);
      expect(screen, findsNothing);
      expect(s.selectedServer?.serverId, _amsterdam);
      await end(tester, vpn);
    });
  });

  test('a spare server is dialled when no other opens', () async {
    final vpn = _Vpn(works: const {_helsinki});
    final s = DedicatedState(
      provision: _Backend(_answer(two, spare: {_helsinki})).provision,
      deviceService: _Device(),
    );
    addTearDown(s.dispose);
    addTearDown(vpn.dispose);
    await s.refresh();
    expect([for (final e in s.shownServers) e.serverId], [_nuremberg]);
    final flow = _flowFor(vpn);
    addTearDown(flow.dispose);

    await dialServer(
      s.selectedServer!,
      vpn: vpn,
      flow: flow,
      dedicated: s,
      servers: _Servers(),
    );
    expect(vpn.connects, [_helsinki]);
    expect(s.selectedServer?.serverId, _helsinki);
    expect(s.pickedServerId, isNull);
    // In use now, so it is listed.
    expect(
      [for (final e in s.shownServers) e.serverId],
      [_nuremberg, _helsinki],
    );
    await vpn.disconnect();
  });
}
