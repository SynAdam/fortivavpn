import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/server_state.dart';
import 'package:fortiva_vpn/data/models/ip_info.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/data/place_names.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/ip_info_screen.dart';
import 'package:fortiva_vpn/screens/server_list_screen.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/utils/countries.dart';
import 'package:fortiva_vpn/utils/places.dart';
import 'package:fortiva_vpn/widgets/server_card.dart';
import 'package:fortiva_vpn/widgets/server_title.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/app_theme.dart';
import 'helpers/invite_home.dart';

/// A server's city shows in the app's language, from the table in
/// lib/data/place_names.dart, as its country already did. Before, a Persian
/// home card read "Helsinki, فنلاند".
void main() {
  final languages = [
    for (final f in Directory('lib/l10n').listSync().whereType<File>())
      if (RegExp(r'app_([a-z]+)\.arb$').firstMatch(f.path) case final m?)
        m.group(1)!,
  ]..sort();

  group('the table', () {
    test('every city has a name in each of the 18 app languages', () {
      expect(languages, hasLength(18));
      expect(cityNameTables, isNotEmpty);
      for (final MapEntry(key: city, value: names) in cityNameTables.entries) {
        expect(names.keys.toList()..sort(), languages, reason: city);
        for (final MapEntry(key: language, value: name) in names.entries) {
          expect(name.trim(), isNotEmpty, reason: '$city in $language');
          expect(name, name.trim(), reason: '$city in $language');
        }
      }
    });

    test('a city is keyed by its English name', () {
      for (final MapEntry(key: city, value: names) in cityNameTables.entries) {
        expect(names['en'], city);
      }
    });

    test('no city is listed twice in another case', () {
      final lower = cityNameTables.keys.map((c) => c.toLowerCase()).toSet();
      expect(lower, hasLength(cityNameTables.length));
    });

    test('Persian, Arabic and Urdu names are in their own script', () {
      final latin = RegExp('[A-Za-z]');
      for (final language in ['fa', 'ar', 'ur']) {
        for (final MapEntry(key: city, value: names)
            in cityNameTables.entries) {
          expect(
            latin.hasMatch(names[language]!),
            isFalse,
            reason: '$city in $language',
          );
        }
      }
    });
  });

  group('PlaceNames.cityIn', () {
    test('names a city in the language asked for', () {
      expect(PlaceNames.cityIn('Helsinki', 'fa'), 'هلسینکی');
      expect(PlaceNames.cityIn('Nuremberg', 'de'), 'Nürnberg');
      expect(PlaceNames.cityIn('Vienna', 'ar'), 'فيينا');
      expect(PlaceNames.cityIn('Tokyo', 'ja'), '東京');
      expect(PlaceNames.cityIn('Helsinki', 'en'), 'Helsinki');
    });

    test('reads the table in any case and around spaces', () {
      expect(PlaceNames.cityIn('helsinki', 'fa'), 'هلسینکی');
      expect(PlaceNames.cityIn(' NUREMBERG ', 'de'), 'Nürnberg');
    });

    test('a place the table does not hold stays as it arrived', () {
      expect(PlaceNames.cityIn('Atlantis', 'fa'), 'Atlantis');
      expect(PlaceNames.cityIn('Test server', 'de'), 'Test server');
      expect(PlaceNames.cityIn('', 'fa'), '');
      expect(PlaceNames.isKnownCity('Atlantis'), isFalse);
    });

    test('a language the app does not have gets English', () {
      expect(PlaceNames.cityIn('Nuremberg', 'xx'), 'Nuremberg');
    });
  });

  group('PlaceNames.serverNameIn', () {
    test('a name that is a city is the city in the language', () {
      expect(PlaceNames.serverNameIn('Helsinki', 'ru'), 'Хельсинки');
    });

    test('the brand stays and the city and the number are translated', () {
      expect(
        PlaceNames.serverNameIn('Fortiva Nuremberg 2', 'de'),
        'Fortiva Nürnberg 2',
      );
      expect(PlaceNames.serverNameIn('Fortiva Helsinki', 'zh'), 'Fortiva 赫尔辛基');
      expect(
        PlaceNames.serverNameIn(
          'Fortiva Nuremberg 2',
          'fa',
          digits: (n) => n.replaceAll('2', '۲'),
        ),
        'Fortiva نورنبرگ ۲',
      );
    });

    test('any other name stays as it is', () {
      for (final name in [
        'Fortiva',
        'Fortiva Atlantis',
        'Fortiva Atlantis 2',
        'Server 3',
        'Server',
        'fi.example.com',
        '203.0.113.7',
        '',
      ]) {
        expect(PlaceNames.serverNameIn(name, 'fa'), name, reason: name);
      }
    });
  });

  group('the city and country format', () {
    test('every language has it, with the city first', () {
      for (final language in languages) {
        final text = lookupS(Locale(language)).placeCityCountry('C1', 'C2');
        expect(text.indexOf('C1'), 0, reason: language);
        expect(text.indexOf('C2'), greaterThan(2), reason: language);
      }
    });

    test('Persian, Arabic and Urdu use the Arabic comma', () {
      for (final language in ['fa', 'ar', 'ur']) {
        expect(
          lookupS(Locale(language)).placeCityCountry('C1', 'C2'),
          'C1، C2',
        );
      }
    });
  });

  group('the Locations tile', () {
    const nuremberg = Server(
      id: 'official-7',
      name: 'Fortiva Nuremberg',
      country: 'Germany',
      city: 'Nuremberg',
      connectionUri: 'vless://u@198.51.100.7:443?security=reality#n',
      flagEmoji: '\u{1F1E9}\u{1F1EA}',
    );

    test('says the country and the city in the language', () {
      expect(
        ServerCard.subtitleFor(nuremberg, language: 'de'),
        'Deutschland · Nürnberg',
      );
      expect(
        ServerCard.subtitleFor(nuremberg),
        'Germany · Nuremberg',
        reason: 'English without a language',
      );
    });

    test('an unknown city stays as it arrived', () {
      final atlantis = nuremberg.copyWith(city: 'Atlantis');
      expect(
        ServerCard.subtitleFor(atlantis, language: 'fa'),
        '${CountryNames.nameOf('DE', 'fa')} · Atlantis',
      );
    });
  });

  group('the home card', () {
    setUpAll(() => loadShippedFonts(rtl: true));
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      mockTunnel([]);
    });
    tearDown(unmockTunnel);

    Server own(String city, String code) => Server(
      id: 'dedicated-203.0.113.9:443',
      name: city,
      country: Server.countryName(code),
      city: city,
      connectionUri: 'vless://u@203.0.113.9:443#own',
      flagEmoji: Server.flagFor(code),
      isDedicated: true,
    );

    Future<void> pump(WidgetTester tester, Server server, String locale) {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      return pumpInviteHome(
        tester,
        vpn: FakeVpn(VpnStatus.disconnected),
        dedicated: _Own(server),
        locale: locale,
      );
    }

    for (final language in ['fa', 'ar', 'ur']) {
      testWidgets('[$language] reads right to left, the city first', (
        tester,
      ) async {
        await pump(tester, own('Helsinki', 'FI'), language);
        final city = cityNameTables['Helsinki']![language]!;
        final country = CountryNames.nameOf('FI', language)!;
        final place = '$city، $country';
        expect(find.text(place), findsOneWidget);
        expect(find.textContaining('Helsinki'), findsNothing);

        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.text(place),
            matching: find.byType(RichText),
          ),
        );
        expect(paragraph.textDirection, TextDirection.rtl);
        expect(paragraph.didExceedMaxLines, isFalse);
        // The flag is at the start of the line, which is the right.
        final flag = tester.getRect(find.byType(FlagDisc).first);
        final text = tester.getRect(find.text(place));
        expect(flag.left, greaterThanOrEqualTo(text.right));
        expect(tester.takeException(), isNull);
        await inviteHomeDone(tester);
      });
    }

    testWidgets('an unknown city stays in English beside the translated '
        'country', (tester) async {
      await pump(tester, own('Atlantis', 'FI'), 'fa');
      final country = CountryNames.nameOf('FI', 'fa')!;
      expect(find.text('Atlantis، $country'), findsOneWidget);
      await inviteHomeDone(tester);
    });

    testWidgets('in English nothing changes', (tester) async {
      await pump(tester, own('Helsinki', 'FI'), 'en');
      expect(find.text('Helsinki, Finland'), findsOneWidget);
      await inviteHomeDone(tester);
    });

    testWidgets('a city that is its country is said once', (tester) async {
      await pump(tester, own('Singapore', 'SG'), 'de');
      expect(find.text('Singapur'), findsOneWidget);
      expect(find.textContaining('Singapur,'), findsNothing);
      await inviteHomeDone(tester);
    });
  });

  group('titles', () {
    Future<String> titleIn(
      WidgetTester tester,
      String locale,
      String Function(BuildContext context) read,
    ) async {
      late String out;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: S.localizationsDelegates,
          supportedLocales: S.supportedLocales,
          locale: Locale(locale),
          home: Builder(
            builder: (context) {
              out = read(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      return out;
    }

    const ownHelsinki = Server(
      id: 'dedicated-203.0.113.9:443',
      name: 'Helsinki',
      country: 'Finland',
      city: 'Helsinki',
      connectionUri: 'vless://u@203.0.113.9:443#own',
      flagEmoji: '\u{1F1EB}\u{1F1EE}',
      isDedicated: true,
    );

    testWidgets('Your servers names its own server in the app language', (
      tester,
    ) async {
      expect(
        await titleIn(tester, 'uk', (c) => serverTitle(c, ownHelsinki)),
        'Гельсінкі',
      );
    });

    testWidgets('a shared server keeps the brand and gets its own digits', (
      tester,
    ) async {
      const shared = Server(
        id: 'official-2',
        name: 'Fortiva Nuremberg 2',
        country: 'Germany',
        city: 'Nuremberg',
        connectionUri: 'vless://u@198.51.100.2:443#n',
        flagEmoji: '\u{1F1E9}\u{1F1EA}',
      );
      expect(
        await titleIn(tester, 'fa', (c) => serverTitle(c, shared)),
        'Fortiva نورنبرگ ۲',
      );
    });

    testWidgets('a session saved under a city reads in the app language', (
      tester,
    ) async {
      expect(
        await titleIn(tester, 'ko', (c) => storedServerTitle(c, 'Helsinki')),
        '헬싱키',
      );
      expect(
        await titleIn(tester, 'ko', (c) => storedServerTitle(c, 'Atlantis')),
        'Atlantis',
      );
    });
  });

  group('search', () {
    const nuremberg = Server(
      id: 'official-7',
      name: 'Fortiva Nuremberg',
      country: 'Germany',
      city: 'Nuremberg',
      connectionUri: 'vless://u@198.51.100.7:443?security=reality#n',
      flagEmoji: '\u{1F1E9}\u{1F1EA}',
    );
    const helsinki = Server(
      id: 'official-8',
      name: 'Fortiva Helsinki',
      country: 'Finland',
      city: 'Helsinki',
      connectionUri: 'vless://u@198.51.100.8:443?security=reality#h',
      flagEmoji: '\u{1F1EB}\u{1F1EE}',
    );

    Future<void> pump(WidgetTester tester, String locale) async {
      await tester.pumpWidget(
        ChangeNotifierProvider<ServerState>.value(
          value: _Servers(const [nuremberg, helsinki]),
          child: MaterialApp(
            theme: appThemeFor(null),
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            locale: Locale(locale),
            home: const ServerListScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Finder row(String text) =>
        find.descendant(of: find.byType(ListView), matching: find.text(text));

    testWidgets('finds a city by the name the row shows and by its English '
        'name', (tester) async {
      await pump(tester, 'de');
      expect(row('Fortiva Nürnberg'), findsOneWidget);
      expect(row('Fortiva Helsinki'), findsOneWidget);

      for (final query in ['Nürnberg', 'nuremberg']) {
        await tester.enterText(find.byType(TextField), query);
        await tester.pump();
        expect(row('Fortiva Nürnberg'), findsOneWidget, reason: query);
        expect(row('Fortiva Helsinki'), findsNothing, reason: query);
      }
    });

    testWidgets('finds a city typed in Persian', (tester) async {
      await pump(tester, 'fa');
      await tester.enterText(find.byType(TextField), 'هلسینکی');
      await tester.pump();
      expect(row('Fortiva هلسینکی'), findsOneWidget);
      expect(row('Fortiva نورنبرگ'), findsNothing);
    });
  });

  // The backend reports only the address and the country today
  // (IpInfo.fromBackend), so this row has no city yet. When one comes, the
  // row writes the place as the home card does. It used to read
  // "فنلاند, هلسینکی": the country first and a Latin comma.
  group('Check my IP', () {
    setUp(() => mockTunnel([]));
    tearDown(unmockTunnel);

    IpInfo seen(String city, String code) => IpInfo(
      ip: '203.0.113.9',
      country: Server.countryName(code),
      countryCode: code,
      city: city,
      region: '',
      isp: '',
      org: '',
      lat: 0,
      lon: 0,
      timezone: '',
    );

    Future<void> pump(WidgetTester tester, IpInfo info, String locale) async {
      await tester.pumpWidget(
        ChangeNotifierProvider<VpnService>.value(
          value: FakeVpn(VpnStatus.connected),
          child: MaterialApp(
            theme: appThemeFor(Locale(locale)),
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            locale: Locale(locale),
            home: IpInfoScreen(lookup: () async => info),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // VpnService checks the native status two seconds after it is made.
      // Let that pass, so no timer is left when the test ends.
      await tester.pump(const Duration(seconds: 3));
    }

    testWidgets('the city first, with the comma of the language', (
      tester,
    ) async {
      final cases = {
        'en': 'Helsinki, Finland',
        'de': 'Helsinki, Finnland',
        'fa': 'هلسینکی، فنلاند',
        'zh': '赫尔辛基，芬兰',
      };
      for (final MapEntry(key: language, value: place) in cases.entries) {
        await pump(tester, seen('Helsinki', 'FI'), language);
        expect(find.text(place), findsOneWidget, reason: language);
      }
      for (final language in languages) {
        await pump(tester, seen('Helsinki', 'FI'), language);
        final place = lookupS(Locale(language)).placeCityCountry(
          cityNameTables['Helsinki']![language]!,
          CountryNames.nameOf('FI', language)!,
        );
        expect(find.text(place), findsOneWidget, reason: language);
      }
    });

    testWidgets('a city that is its country is said once', (tester) async {
      await pump(tester, seen('Singapore', 'SG'), 'fa');
      final country = CountryNames.nameOf('SG', 'fa')!;
      expect(find.text(country), findsOneWidget);
      expect(find.textContaining('$country،'), findsNothing);
      expect(find.textContaining('$country,'), findsNothing);
    });

    testWidgets('no city: the country alone', (tester) async {
      await pump(tester, seen('', 'FI'), 'fa');
      expect(find.text(CountryNames.nameOf('FI', 'fa')!), findsOneWidget);
    });
  });
}

/// This device's own server list, with [server] chosen.
class _Own extends FakeDedicated {
  _Own(this.server);

  final Server server;

  @override
  Server? get selectedServer => server;
  @override
  int? pingFor(String serverId) => 42;
}

/// A shared list the test hands the Locations screen.
class _Servers extends ServerState {
  _Servers(this.list);

  final List<Server> list;

  @override
  List<Server> get communityServers => list;
  @override
  bool get isLoading => false;
  @override
  bool get isLoadingCommunity => false;
  @override
  bool get communityLoadFailed => false;
  @override
  Future<void> loadServers({bool forceRefresh = false}) async {}
  @override
  Future<void> refreshServers() async {}
  @override
  int? getPingResult(String serverId) => null;
}
