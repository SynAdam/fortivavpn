import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/core/state/app_config_state.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/core/state/dial_server.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/core/state/referral_state.dart';
import 'package:fortiva_vpn/core/state/server_state.dart';
import 'package:fortiva_vpn/data/models/connection_info.dart';
import 'package:fortiva_vpn/data/models/psiphon_settings.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/settings_screen.dart';
import 'package:fortiva_vpn/services/block_adult.dart';
import 'package:fortiva_vpn/services/connect_trace.dart';
import 'package:fortiva_vpn/services/door_sweep.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/path_memory.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/app_theme.dart';

/// The setting to block adult content (clients #484): off
/// until the user turns it on, kept across restarts, in every connect the
/// platform is asked for, and applied at once to a tunnel that is up. What
/// the tunnel does with it is tested with the tunnels (BlockAdultTest.kt,
/// windows/core).

Server _door(String id, int serverId) => Server(
  id: id,
  name: id,
  country: 'Germany',
  city: 'Nuremberg',
  connectionUri: 'vless://u@$id.example:443?type=tcp#$id',
  flagEmoji: '',
  isDedicated: true,
  door: 'xhttp-reality',
  serverId: serverId,
);

final _a = _door('a', 7);
final _b = _door('b', 8);

class _FakeDedicated extends DedicatedState {
  @override
  List<Server> get servers => [_a, _b];

  @override
  List<Server> get paths => [_a, _b];

  @override
  bool get hasServers => true;

  @override
  bool get isBlocked => false;

  @override
  bool get isLoading => false;

  @override
  QuotaStatus? get quota => null;

  @override
  Server? get selectedServer => _a;

  @override
  bool get selectedByUser => false;

  @override
  void select(Server server, {bool byUser = true}) {}

  @override
  Future<void> refresh({bool? viaTunnel}) async {}
}

class _FakeServers extends ServerState {
  @override
  List<Server> get communityServers => const [];

  @override
  Future<void> loadServers({bool forceRefresh = false}) async {}
}

/// A tunnel that takes a moment to come down, and comes up through the doors
/// in [works]. Each dial records whether the setting was on when it read it.
class _FakeVpn extends VpnService {
  _FakeVpn({VpnStatus at = VpnStatus.connected, Set<String>? works})
    : _fake = at,
      works = works ?? {'a', 'b'};

  final Set<String> works;
  final dials = <(String, bool)>[];
  int stops = 0;
  VpnStatus _fake;

  @override
  VpnStatus get status => _fake;

  @override
  bool get isConnected => _fake == VpnStatus.connected;

  @override
  bool get isConnecting => _fake == VpnStatus.connecting;

  @override
  bool get isVerifying => false;

  @override
  ConnectionInfo? get currentConnection => null;

  @override
  bool get onPsiphon => false;

  void _go(VpnStatus to) {
    _fake = to;
    notifyListeners();
  }

  @override
  Future<void> connect(
    Server server, {
    String? attemptId,
    List<Server> standby = const [],
    LinkSource? source,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    dials.add((server.id, BlockAdult.isOn(prefs)));
    _go(VpnStatus.connecting);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    _go(works.contains(server.id) ? VpnStatus.connected : VpnStatus.error);
  }

  @override
  void clearError() {
    if (_fake == VpnStatus.error) _go(VpnStatus.disconnected);
  }

  @override
  Future<void> disconnect() async {
    stops++;
    if (_fake == VpnStatus.disconnecting) return;
    _go(VpnStatus.disconnecting);
    unawaited(
      Future<void>.delayed(
        const Duration(milliseconds: 40),
        () => _go(VpnStatus.disconnected),
      ),
    );
  }
}

/// Counts the runs the flow started.
class _Runs extends ConnectTraces {
  _Runs() : super(enabled: () => true);

  int started = 0;

  @override
  ConnectTrace? start(String attemptId) {
    started++;
    return null;
  }

  @override
  Future<void> send(ConnectTrace trace) async {}
}

ConnectFlow _flowFor(_FakeVpn vpn, {ConnectTraces? traces}) {
  final reporter = VpnEventReporter(
    send: (_, _, _) async {},
    sendProbes: (_, _, _) async {},
    deviceId: () async => 'DEV-1',
    appVersion: () async => '2.4.2',
    platform: 'android',
    networkType: () async => 'mobile',
  );
  return ConnectFlow(
    vpn: vpn,
    memory: PathMemory(),
    finder: PathFinder(
      probe: (p) async => vpn.works.contains(p.id) ? 120 : -1,
      internet: () async => true,
    ),
    reporter: reporter,
    sweep: DoorSweep(appBypassesTunnel: false, reporter: reporter),
    networkKey: () async => 'mobile:Irancell',
    carrier: () async => 'Irancell',
    attemptTimeout: const Duration(seconds: 2),
    android: () => true,
    tv: () => false,
    traces: traces,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.vpn.fortivavpn/tunnel');
  const statusChannel = EventChannel('com.vpn.fortivavpn/tunnel/status');
  late List<MethodCall> calls;

  setUpAll(
    () => PackageInfo.setMockInitialValues(
      appName: 'Fortiva',
      packageName: 'com.vpn.fortivavpn',
      version: '2.4.2',
      buildNumber: '90',
      buildSignature: '',
    ),
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls = [];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'getStatus' ? 'disconnected' : null;
    });
    messenger.setMockStreamHandler(
      statusChannel,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
  });

  tearDown(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockStreamHandler(statusChannel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  Map<Object?, Object?> argsOf(String method) =>
      calls.lastWhere((c) => c.method == method).arguments as Map;

  group('every connect the platform is asked for', () {
    VpnService service() {
      final vpn = VpnService(
        events: VpnEventReporter(send: (_, _, _) async {}, queues: const []),
        psiphon: () => PsiphonSettings(
          network: const {'SponsorId': '0123456789ABCDEF'},
          enabled: true,
        ),
        psiphonEntries: (_) async => null,
      );
      addTearDown(vpn.dispose);
      return vpn;
    }

    test('says nothing of the setting while it is off', () async {
      final vpn = service();
      await vpn.connect(_a);
      expect(argsOf('connect').containsKey('block_adult'), isFalse);
      await vpn.connect(Server.psiphon);
      expect(argsOf('connectPsiphon').containsKey('block_adult'), isFalse);
    });

    test(
      'carries it once it is on, whatever the tunnel goes through',
      () async {
        final vpn = service();
        await vpn.setBlockAdult(true);
        await vpn.connect(_a, standby: [_b]);
        expect(argsOf('connect')['block_adult'], isTrue);
        await vpn.connect(
          Server.fromConnectionUri(
            'vless://u@community.example:443#c',
            index: 0,
          ),
        );
        expect(argsOf('connect')['block_adult'], isTrue);
        await vpn.connect(Server.psiphon);
        expect(argsOf('connectPsiphon')['block_adult'], isTrue);

        await vpn.setBlockAdult(false);
        await vpn.connect(_a);
        expect(argsOf('connect').containsKey('block_adult'), isFalse);
      },
    );

    test('the choice is kept, and Android is told for a start without the '
        'app', () async {
      final vpn = service();
      await vpn.setBlockAdult(true);
      expect(argsOf('setBlockAdult'), {'on': true});
      // What the next run of the app reads.
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      expect(prefs.getBool('pref_block_adult'), isTrue);
      expect(BlockAdult.isOn(prefs), isTrue);

      await vpn.setBlockAdult(false);
      expect(argsOf('setBlockAdult'), {'on': false});
      expect(BlockAdult.isOn(prefs), isFalse);
    });

    for (final (platform, told) in [
      (TargetPlatform.android, true),
      // iOS keeps the connect map in its VPN configuration, which a start
      // from the Settings app reads (TunnelManager.setBlockAdult).
      (TargetPlatform.iOS, true),
      // The desktop core is started by the app alone.
      (TargetPlatform.windows, false),
      (TargetPlatform.macOS, false),
    ]) {
      test('${told ? '' : 'nothing '}tells the platform on $platform, '
          'and the choice is kept', () async {
        debugDefaultTargetPlatformOverride = platform;
        final vpn = service();
        await vpn.setBlockAdult(true);
        debugDefaultTargetPlatformOverride = null;
        expect(
          calls
              .where((c) => c.method == 'setBlockAdult')
              .map((c) => c.arguments),
          told
              ? [
                  {'on': true},
                ]
              : isEmpty,
        );
        final prefs = await SharedPreferences.getInstance();
        expect(BlockAdult.isOn(prefs), isTrue);
      });
    }

    test('a platform that does not know the call still keeps the '
        'choice', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'setBlockAdult') throw MissingPluginException();
            return call.method == 'getStatus' ? 'disconnected' : null;
          });
      await service().setBlockAdult(true);
      final prefs = await SharedPreferences.getInstance();
      expect(BlockAdult.isOn(prefs), isTrue);
    });
  });

  group('reconnect', () {
    Future<void> run(_FakeVpn vpn, ConnectFlow flow) => reconnect(
      vpn: vpn,
      flow: flow,
      dedicated: _FakeDedicated(),
      servers: _FakeServers(),
    );

    test('takes a tunnel that is up down, and connects again with the '
        'setting', () async {
      final vpn = _FakeVpn();
      await vpn.setBlockAdult(true);
      await run(vpn, _flowFor(vpn));
      expect(vpn.stops, 1);
      expect(vpn.dials, [('a', true)]);
      expect(vpn.isConnected, isTrue);
    });

    test('starts a connect that is under way again', () async {
      final vpn = _FakeVpn(at: VpnStatus.connecting);
      await run(vpn, _flowFor(vpn));
      expect(vpn.stops, 1);
      expect(vpn.dials, [('a', false)]);
    });

    test('does nothing while no tunnel is up', () async {
      for (final at in [VpnStatus.disconnected, VpnStatus.error]) {
        final vpn = _FakeVpn(at: at);
        await run(vpn, _flowFor(vpn));
        expect(vpn.stops, 0, reason: '$at');
        expect(vpn.dials, isEmpty, reason: '$at');
      }
    });

    test('leaves a tunnel the user is taking down alone', () async {
      final vpn = _FakeVpn();
      unawaited(vpn.disconnect());
      await run(vpn, _flowFor(vpn));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(vpn.dials, isEmpty);
      expect(vpn.status, VpnStatus.disconnected);
    });

    test('a switch turned on and off at once connects once, with the last '
        'choice', () async {
      final vpn = _FakeVpn();
      final runs = _Runs();
      final flow = _flowFor(vpn, traces: runs);
      await vpn.setBlockAdult(true);
      final first = run(vpn, flow);
      await vpn.setBlockAdult(false);
      final second = run(vpn, flow);
      await Future.wait([first, second]);
      expect(vpn.dials, [('a', false)]);
      expect(runs.started, 1);
      expect(vpn.isConnected, isTrue);
    });

    test('a search that finds nothing leaves no tunnel without the '
        'setting up', () async {
      final vpn = _FakeVpn(works: {});
      await vpn.setBlockAdult(true);
      final flow = _flowFor(vpn);
      await run(vpn, flow);
      expect(vpn.isConnected, isFalse);
      flow.stop();
    });
  });

  group('the switch in Settings', () {
    Future<S> pump(
      WidgetTester tester, {
      required _FakeVpn vpn,
      ConnectFlow? flow,
      String locale = 'en',
    }) async {
      tester.view.physicalSize = const Size(400, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MultiProvider(
          key: UniqueKey(),
          providers: [
            ChangeNotifierProvider<AppConfigState>(
              create: (_) => AppConfigState(
                fetch: () async => throw StateError('no fetch in tests'),
                retryGaps: const [],
              ),
            ),
            ChangeNotifierProvider<LocaleState>(create: (_) => LocaleState()),
            ChangeNotifierProvider<ReferralState>(
              create: (_) => ReferralState(),
            ),
            ChangeNotifierProvider<VpnService>.value(value: vpn),
            ChangeNotifierProvider<ConnectFlow>.value(
              value: flow ?? _flowFor(vpn),
            ),
            ChangeNotifierProvider<DedicatedState>.value(
              value: _FakeDedicated(),
            ),
            ChangeNotifierProvider<ServerState>.value(value: _FakeServers()),
          ],
          child: MaterialApp(
            locale: Locale(locale),
            theme: appThemeFor(Locale(locale)),
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // VpnService reads the platform's status a moment after it is made.
      await tester.pump(const Duration(seconds: 3));
      return lookupS(Locale(locale));
    }

    Finder toggle(S s) => find.descendant(
      of: find
          .ancestor(
            of: find.text(s.blockAdultTitle),
            matching: find.byType(MergeSemantics),
          )
          .first,
      matching: find.byType(Switch),
    );

    testWidgets('is off at first, and a screen reader hears what it does', (
      tester,
    ) async {
      final s = await pump(tester, vpn: _FakeVpn(at: VpnStatus.disconnected));
      expect(tester.widget<Switch>(toggle(s)).value, isFalse);
      final handle = tester.ensureSemantics();
      final node = tester.getSemantics(toggle(s));
      expect(node.label, contains(s.blockAdultTitle));
      expect(node.label, contains(s.blockAdultSubtitle));
      handle.dispose();
    });

    testWidgets('a tap keeps the choice for the next run and dials nothing '
        'while no tunnel is up', (tester) async {
      final vpn = _FakeVpn(at: VpnStatus.disconnected);
      final s = await pump(tester, vpn: vpn);
      await tester.tap(toggle(s));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(toggle(s)).value, isTrue);
      expect(vpn.dials, isEmpty);

      final again = _FakeVpn(at: VpnStatus.disconnected);
      await pump(tester, vpn: again);
      expect(tester.widget<Switch>(toggle(s)).value, isTrue);
    });

    testWidgets('a tap while connected connects again at once, also when the '
        'screen closes right after', (tester) async {
      final vpn = _FakeVpn();
      final s = await pump(tester, vpn: vpn);
      await tester.tap(toggle(s));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 40 && !vpn.isConnected; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(vpn.stops, 1);
      expect(vpn.dials, [('a', true)]);
      expect(vpn.isConnected, isTrue);
      await tester.pump(const Duration(seconds: 5));
      vpn.dispose();
    });

    for (final (platform, shown) in [
      (TargetPlatform.android, true),
      (TargetPlatform.windows, true),
      (TargetPlatform.macOS, true),
      // The iOS extension runs the desktop core, which blocks.
      (TargetPlatform.iOS, true),
      // No client runs there, and a switch must not do nothing.
      (TargetPlatform.linux, false),
    ]) {
      testWidgets('is ${shown ? '' : 'not '}on $platform', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        final s = await pump(tester, vpn: _FakeVpn(at: VpnStatus.disconnected));
        expect(
          find.text(s.blockAdultTitle),
          shown ? findsOneWidget : findsNothing,
        );
        debugDefaultTargetPlatformOverride = null;
      });
    }

    for (final locale in S.supportedLocales) {
      testWidgets('reads in ${locale.languageCode}', (tester) async {
        final vpn = _FakeVpn(at: VpnStatus.disconnected);
        final s = await pump(tester, vpn: vpn, locale: locale.languageCode);
        expect(find.text(s.blockAdultTitle), findsOneWidget);
        expect(find.text(s.blockAdultSubtitle), findsOneWidget);
        expect(tester.takeException(), isNull);
        if (locale.languageCode != 'en') {
          final en = lookupS(const Locale('en'));
          expect(s.blockAdultTitle, isNot(en.blockAdultTitle));
          expect(s.blockAdultSubtitle, isNot(en.blockAdultSubtitle));
        }
        for (final text in [s.blockAdultTitle, s.blockAdultSubtitle]) {
          expect(text, isNot(matches(RegExp('[–—]'))));
        }
      });
    }
  });
}
