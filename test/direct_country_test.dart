import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/core/state/app_config_state.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/core/state/referral_state.dart';
import 'package:fortiva_vpn/core/state/server_state.dart';
import 'package:fortiva_vpn/data/country_names.dart';
import 'package:fortiva_vpn/data/models/connection_info.dart';
import 'package:fortiva_vpn/data/models/psiphon_settings.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/direct_country_screen.dart';
import 'package:fortiva_vpn/screens/settings_screen.dart';
import 'package:fortiva_vpn/services/connect_trace.dart';
import 'package:fortiva_vpn/services/direct_country.dart';
import 'package:fortiva_vpn/services/door_sweep.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/path_memory.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/utils/country_order.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/app_theme.dart';

/// The setting "a country's sites without the VPN": off until the person
/// picks a country, kept across restarts, in every connect the platform is
/// asked for, and applied at once to a tunnel that is up. What the tunnel
/// does with it is tested with the tunnels (DirectCountryTest.kt,
/// windows/core/internal/config/direct_test.go).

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

class _FakeDedicated extends DedicatedState {
  @override
  List<Server> get servers => [_a];

  @override
  List<Server> get paths => [_a];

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

/// A tunnel that records the country each dial read.
class _FakeVpn extends VpnService {
  _FakeVpn({VpnStatus at = VpnStatus.connected}) : _fake = at;

  final dials = <String?>[];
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
    dials.add(DirectCountry.of(prefs));
    _go(VpnStatus.connecting);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    _go(VpnStatus.connected);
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

class _NoTraces extends ConnectTraces {
  _NoTraces() : super(enabled: () => false);

  @override
  ConnectTrace? start(String attemptId) => null;

  @override
  Future<void> send(ConnectTrace trace) async {}
}

ConnectFlow _flowFor(_FakeVpn vpn) {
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
    finder: PathFinder(probe: (p) async => 120, internet: () async => true),
    reporter: reporter,
    sweep: DoorSweep(appBypassesTunnel: false, reporter: reporter),
    networkKey: () async => 'mobile:Irancell',
    carrier: () async => 'Irancell',
    attemptTimeout: const Duration(seconds: 2),
    android: () => true,
    tv: () => false,
    traces: _NoTraces(),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('fortiva/tunnel');
  const statusChannel = EventChannel('fortiva/tunnel/status');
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

  test('the app offers the countries every tunnel knows', () {
    // The desktop core's list, which Android's is checked against too
    // (DirectCountryTest.kt).
    final go = File(
      'windows/core/internal/config/direct.go',
    ).readAsStringSync();
    final list = RegExp(
      r'const directCountryCodes = `([^`]*)`',
    ).firstMatch(go)!.group(1)!;
    final codes = list.split(RegExp(r'\s+')).where((c) => c.isNotEmpty);
    expect(DirectCountry.codes.map((c) => c.toLowerCase()), codes.toList());
    expect(DirectCountry.codes, hasLength(250));
  });

  test('the router\'s page offers the same countries, named as the app '
      'names them in English', () {
    final page = File(
      'router/files/www/luci-static/resources/view/fortiva/status.js',
    ).readAsStringSync();
    final block = RegExp(
      r'var DIRECT_COUNTRIES = \{\n(.*?)\n\};',
      dotAll: true,
    ).firstMatch(page)!.group(1)!;
    final offered = {
      for (final m in RegExp(
        r"^\t'([a-z]{2})': '((?:[^'\\]|\\.)*)',?$",
        multiLine: true,
      ).allMatches(block))
        m.group(1)!.toUpperCase(): m.group(2)!.replaceAll(r"\'", "'"),
    };
    expect(block.split('\n'), hasLength(offered.length));
    expect(offered.keys.toList()..sort(), DirectCountry.codes);
    final english = countryNameTables['en']!;
    for (final code in DirectCountry.codes) {
      expect(offered[code], english[code], reason: code);
    }
  });

  test('a code is kept in lower case, and anything else is off', () {
    expect(DirectCountry.normal('IR'), 'ir');
    expect(DirectCountry.normal(' ru '), 'ru');
    expect(DirectCountry.normal('xk'), 'xk');
    for (final bad in [null, '', 'zz', 'iran', '1r', 'EU']) {
      expect(DirectCountry.normal(bad), isNull, reason: '$bad');
    }
  });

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
      expect(argsOf('connect').containsKey('direct_country'), isFalse);
      await vpn.connect(Server.psiphon);
      expect(argsOf('connectPsiphon').containsKey('direct_country'), isFalse);
    });

    test('carries the country once one is picked, whatever the tunnel goes '
        'through', () async {
      final vpn = service();
      await vpn.setDirectCountry('TR');
      await vpn.connect(_a);
      expect(argsOf('connect')['direct_country'], 'tr');
      await vpn.connect(Server.psiphon);
      expect(argsOf('connectPsiphon')['direct_country'], 'tr');

      await vpn.setDirectCountry(null);
      await vpn.connect(_a);
      expect(argsOf('connect').containsKey('direct_country'), isFalse);
    });

    test('a stored code that is no country is off', () async {
      SharedPreferences.setMockInitialValues({'pref_direct_country': 'zz'});
      final vpn = service();
      await vpn.connect(_a);
      expect(argsOf('connect').containsKey('direct_country'), isFalse);
    });

    for (final (platform, told) in [
      (TargetPlatform.android, true),
      // iOS keeps the connect map in its VPN configuration, which a start
      // from the Settings app reads (TunnelManager.setDirectCountry).
      (TargetPlatform.iOS, true),
      // The desktop core is started by the app alone.
      (TargetPlatform.windows, false),
      (TargetPlatform.macOS, false),
    ]) {
      test('${told ? '' : 'nothing '}tells the platform on $platform, '
          'and the choice is kept', () async {
        debugDefaultTargetPlatformOverride = platform;
        final vpn = service();
        await vpn.setDirectCountry('ir');
        await vpn.setDirectCountry(null);
        debugDefaultTargetPlatformOverride = null;
        expect(
          calls
              .where((c) => c.method == 'setDirectCountry')
              .map((c) => c.arguments),
          told
              ? [
                  {'country': 'ir'},
                  {'country': null},
                ]
              : isEmpty,
        );
        final prefs = await SharedPreferences.getInstance();
        expect(DirectCountry.of(prefs), isNull);
      });
    }

    test('a platform that does not know the call still keeps the '
        'choice', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'setDirectCountry') {
              throw MissingPluginException();
            }
            return call.method == 'getStatus' ? 'disconnected' : null;
          });
      await service().setDirectCountry('ru');
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      expect(prefs.getString('pref_direct_country'), 'ru');
    });
  });

  group('the order of the names', () {
    List<String> sorted(List<String> names, String language) => [...names]
      ..sort(
        (a, b) => CountryOrder.key(
          a,
          language,
        ).compareTo(CountryOrder.key(b, language)),
      );

    test('a letter with a mark sorts with its base letter', () {
      expect(
        sorted(['Zambie', 'Émirats arabes unis', 'Égypte', 'Equateur'], 'fr'),
        ['Égypte', 'Émirats arabes unis', 'Equateur', 'Zambie'],
      );
      expect(sorted(['Zambiya', 'Özbekistan', 'Panama'], 'tr'), [
        'Özbekistan',
        'Panama',
        'Zambiya',
      ]);
    });

    test('Persian letters sort in the Persian alphabet', () {
      expect(
        sorted(['یمن', 'ترکیه', 'پرو', 'بلژیک', 'گرجستان', 'کانادا'], 'fa'),
        ['بلژیک', 'پرو', 'ترکیه', 'کانادا', 'گرجستان', 'یمن'],
      );
    });

    test('a search folds case, marks and the Arabic forms of ی and ک', () {
      expect(CountryOrder.matches('Émirats arabes unis', 'emir'), isTrue);
      expect(CountryOrder.matches('ترکیه', 'تركيه'), isTrue);
      expect(CountryOrder.matches('Germany', 'GERM'), isTrue);
      expect(CountryOrder.matches('Germany', 'france'), isFalse);
      expect(CountryOrder.matches('Germany', '  '), isTrue);
    });
  });

  group('the row in Settings', () {
    Future<S> pump(
      WidgetTester tester, {
      required _FakeVpn vpn,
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
            ChangeNotifierProvider<ConnectFlow>.value(value: _flowFor(vpn)),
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

    testWidgets('is in the first group, off, with what it does under it', (
      tester,
    ) async {
      final s = await pump(tester, vpn: _FakeVpn(at: VpnStatus.disconnected));
      final title = find.text(s.directCountryTitle);
      expect(title, findsOneWidget);
      expect(find.text(s.directCountrySubtitle), findsOneWidget);
      expect(find.text(s.directCountryOff), findsOneWidget);
      // Above the DNS row, the second of the first group.
      expect(
        tester.getTopLeft(title).dy,
        lessThan(tester.getTopLeft(find.text(s.dnsConfiguration)).dy),
      );
      expect(
        tester.getTopLeft(title).dy,
        greaterThan(tester.getTopLeft(find.text(s.myServersTitle)).dy),
      );
    });

    testWidgets('is in every language, Persian among them', (tester) async {
      final s = await pump(
        tester,
        vpn: _FakeVpn(at: VpnStatus.disconnected),
        locale: 'fa',
      );
      expect(find.text(s.directCountryTitle), findsOneWidget);
      expect(s.directCountryTitle, isNot(contains('—')));
    });

    testWidgets('a country picked while connected is kept, shown, and '
        'connects again with it', (tester) async {
      final vpn = _FakeVpn();
      final s = await pump(tester, vpn: vpn);
      await tester.tap(find.text(s.directCountryTitle));
      await tester.pumpAndSettle();
      expect(find.byType(DirectCountryScreen), findsOneWidget);
      // Off first, chosen now.
      expect(find.text(s.directCountryOffDetail), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'türk');
      await tester.pumpAndSettle();
      expect(find.text('Türkiye'), findsOneWidget);
      expect(find.text(s.directCountryOff), findsNothing);
      await tester.tap(find.text('Türkiye'));
      for (var i = 0; i < 40 && vpn.dials.isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();

      expect(find.byType(DirectCountryScreen), findsNothing);
      expect(find.text('Türkiye'), findsOneWidget);
      expect(vpn.stops, 1);
      expect(vpn.dials, ['tr']);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('pref_direct_country'), 'tr');
      vpn.dispose();
    });

    testWidgets('Off turns it off, and going back changes nothing', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'pref_direct_country': 'ru'});
      final vpn = _FakeVpn(at: VpnStatus.disconnected);
      final s = await pump(tester, vpn: vpn);
      expect(find.text('Russia'), findsOneWidget);

      await tester.tap(find.text(s.directCountryTitle));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Russia'), findsOneWidget);

      await tester.tap(find.text(s.directCountryTitle));
      await tester.pumpAndSettle();
      await tester.tap(find.text(s.directCountryOff));
      await tester.pumpAndSettle();
      expect(find.text(s.directCountryOff), findsOneWidget);
      expect(vpn.dials, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('pref_direct_country'), isFalse);
    });
  });

  group('the picker', () {
    Future<S> pump(
      WidgetTester tester, {
      String? selected,
      String? device,
      String locale = 'en',
    }) async {
      tester.view.physicalSize = const Size(400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(locale),
          theme: appThemeFor(Locale(locale)),
          localizationsDelegates: S.localizationsDelegates,
          supportedLocales: S.supportedLocales,
          home: DirectCountryScreen(
            selected: selected,
            deviceCountry: () async => device,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return lookupS(Locale(locale));
    }

    testWidgets('offers Off, then this device\'s country, then every '
        'country', (tester) async {
      final s = await pump(tester, device: 'IR');
      final off = tester.getTopLeft(find.text(s.directCountryOff)).dy;
      final device = find.text(s.directCountryDeviceRegion);
      expect(device, findsOneWidget);
      expect(tester.getTopLeft(device).dy, greaterThan(off));
      // This device's; the list's own row is far below, not built yet.
      expect(find.text('Iran'), findsOneWidget);
      final first = find.text('Afghanistan');
      expect(first, findsOneWidget);
      expect(
        tester.getTopLeft(first).dy,
        greaterThan(tester.getTopLeft(device).dy),
      );
    });

    testWidgets('keeps the country picked near the top', (tester) async {
      final s = await pump(tester, selected: 'zw', device: 'IR');
      expect(find.text('Zimbabwe'), findsOneWidget);
      expect(find.text(s.directCountryDeviceRegion), findsOneWidget);
    });

    testWidgets('a search that finds nothing says so', (tester) async {
      final s = await pump(tester);
      await tester.enterText(find.byType(TextField), 'qqqq');
      await tester.pumpAndSettle();
      expect(find.text(s.directCountryNoMatch), findsOneWidget);
    });

    testWidgets('a search finds a name in the app\'s language and in '
        'English', (tester) async {
      await pump(tester, locale: 'fa');
      final germany = find.descendant(
        of: find.byType(ListView),
        matching: find.text('آلمان'),
      );
      await tester.enterText(find.byType(TextField), 'آلمان');
      await tester.pumpAndSettle();
      expect(germany, findsOneWidget);
      await tester.enterText(find.byType(TextField), 'germany');
      await tester.pumpAndSettle();
      expect(germany, findsOneWidget);
    });
  });
}
