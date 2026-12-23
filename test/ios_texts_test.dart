import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/app_config_state.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/core/state/referral_state.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/peer_receive_screen.dart';
import 'package:fortiva_vpn/screens/peer_share_screen.dart';
import 'package:fortiva_vpn/screens/settings_screen.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/tunnel_notices.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/widgets/path_checklist.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Three places where the iOS app says something of its own (decided
/// 2026-12-03), and every other platform keeps what it had:
///
/// - Settings > Open source licence opens the licences page itself, with
///   the iOS tunnel's notices on it. The other platforms show the written
///   source offer.
/// - The second stage of the connect search holds only Fortiva's own shared
///   servers on iOS (StoreRules.usesCommunityLinks), and its name and lines
///   say so.
/// - Get help from a friend says that the friend's Fortiva must be on
///   Android or a computer, because iOS has no Help a friend connect. So
///   does the home screen's note that leads to it.
///
/// Every name and address here is made up.

/// The platforms whose app has a Settings screen and the connect search.
final _platforms = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
  TargetPlatform.windows,
  TargetPlatform.macOS,
});

bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

Map<String, dynamic> _arb(String lang) =>
    jsonDecode(File('lib/l10n/app_$lang.arb').readAsStringSync())
        as Map<String, dynamic>;

final _langs = [
  for (final f in Directory('lib/l10n').listSync().whereType<File>())
    if (RegExp(r'app_([a-z]+)\.arb$').firstMatch(f.path) case final m?)
      m.group(1)!,
]..sort();

/// The marks the app's text does not use: the en and em dash, curly
/// quotes and the ellipsis.
const _marks = [
  '\u2013',
  '\u2014',
  '\u2018',
  '\u2019',
  '\u201C',
  '\u201D',
  '\u2026',
];

/// One of Fortiva's own shared servers, as the official list sends it.
const _shared = Server(
  id: '7',
  name: 'Fortiva Frankfurt',
  country: 'Germany',
  city: 'Frankfurt',
  connectionUri: 'vless://u@203.0.113.7:443?type=ws&security=tls#Frankfurt',
  flagEmoji: '',
);

/// A flow held where a test puts it, with every stage on screen.
class _Held extends ConnectFlow {
  _Held({
    this.fixed = ConnectStage.diagnosing,
    this.running,
    this.states = const {},
    this.rows = const [],
    this.next,
    this.at,
  }) : super(
         vpn: VpnService(events: VpnEventReporter(send: (_, _, _) async {})),
       );

  final ConnectStage fixed;
  final RouteKind? running;
  final Map<RouteKind, StageState> states;
  final List<PathCheck> rows;
  final RouteKind? next;
  final DateTime? at;

  @override
  ConnectStage get stage => fixed;

  @override
  List<PathCheck> get checks => rows;

  @override
  bool? get internet => true;

  @override
  RouteKind? get route => running;

  @override
  StageState stageState(RouteKind kind) => states[kind] ?? StageState.pending;

  @override
  bool stageAvailable(RouteKind kind) => kind != RouteKind.backup;

  @override
  ({int number, int count})? get stageProgress =>
      running == null ? null : (number: running!.index + 1, count: 2);

  @override
  RouteKind? get nextTryFrom => next;

  @override
  DateTime? get retryAt => at;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final en = lookupS(const Locale('en'));

  setUpAll(
    () => PackageInfo.setMockInitialValues(
      appName: 'Fortiva',
      packageName: 'com.example.fortiva',
      version: '2.4.2',
      buildNumber: '83',
      buildSignature: '',
    ),
  );
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('there are 19 languages', () => expect(_langs, hasLength(19)));

  group('Open source licence', () {
    const notices = MethodChannel('test/ios_texts/notices');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() {
      messenger.setMockMethodCallHandler(notices, null);
      TunnelNotices.resetForTest();
    });

    Future<void> pumpSettings(WidgetTester tester) async {
      tester.view.physicalSize = const Size(400, 3400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MultiProvider(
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
          ],
          child: MaterialApp(
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            locale: const Locale('en'),
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('opens the licences page on iOS, with no dialog; the source '
        'offer elsewhere', (tester) async {
      messenger.setMockMethodCallHandler(notices, (call) async {
        return call.method == 'notices' ? 'the iOS tunnel notices' : null;
      });
      TunnelNotices.register(channel: notices);
      await pumpSettings(tester);

      await tester.tap(find.text(en.openSourceLicence));
      await tester.pumpAndSettle();

      expect(find.byType(LicensePage), _ios ? findsOneWidget : findsNothing);
      expect(find.byType(AlertDialog), _ios ? findsNothing : findsOneWidget);
      expect(
        find.text(en.sourceOfferBody),
        _ios ? findsNothing : findsOneWidget,
      );
      // The dialog has one way out, and no button to the licences page.
      final label = MaterialLocalizations.of(
        tester.element(find.byType(Navigator).first),
      ).viewLicensesButtonLabel;
      expect(find.text(label), findsNothing);

      if (_ios) {
        // The page lists the tunnel's notices, as the dialog's button did.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pumpAndSettle();
        expect(find.text(TunnelNotices.package), findsOneWidget);
      } else {
        await tester.tap(find.text(en.close));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
      }
    }, variant: _platforms);
  });

  group('the second stage of the search', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('is Fortiva shared servers on iOS, community servers elsewhere', () {
      for (final platform in TargetPlatform.values) {
        debugDefaultTargetPlatformOverride = platform;
        expect(
          PathChecklist.stageName(en, RouteKind.community),
          platform == TargetPlatform.iOS
              ? 'Fortiva shared servers'
              : 'Community servers',
          reason: '$platform',
        );
        // The other stages keep their names everywhere.
        expect(PathChecklist.stageName(en, RouteKind.own), 'Fortiva servers');
        expect(
          PathChecklist.stageName(en, RouteKind.backup),
          en.backupNetworkTitle,
        );
      }
    });

    Widget wrap(ConnectFlow flow, {DateTime Function()? clock}) => MaterialApp(
      localizationsDelegates: S.localizationsDelegates,
      supportedLocales: S.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(
        body: PathChecklist(flow: flow, clock: clock),
      ),
    );

    Future<void> done(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    }

    testWidgets('the checklist names it so while it runs', (tester) async {
      await tester.pumpWidget(
        wrap(
          _Held(
            running: RouteKind.community,
            states: const {
              RouteKind.own: StageState.failed,
              RouteKind.community: StageState.running,
            },
            rows: [PathCheck(_shared, state: PathCheckState.running)],
          ),
        ),
      );

      expect(find.text('Fortiva servers'), findsOneWidget);
      expect(
        find.text('Fortiva shared servers'),
        _ios ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Community servers'),
        _ios ? findsNothing : findsOneWidget,
      );
      expect(find.text('Stage 2 of 2'), findsOneWidget);
      await done(tester);
    }, variant: _platforms);

    testWidgets('the wait for the next try names it so', (tester) async {
      final now = DateTime(2026, 12, 3, 12);
      await tester.pumpWidget(
        wrap(
          _Held(
            fixed: ConnectStage.waiting,
            states: const {
              RouteKind.own: StageState.skipped,
              RouteKind.community: StageState.failed,
            },
            next: RouteKind.community,
            at: now.add(const Duration(seconds: 30)),
          ),
          clock: () => now,
        ),
      );

      expect(
        find.text(
          _ios
              ? 'Next try starts with Fortiva shared servers in 0:30'
              : 'Next try starts with Community servers in 0:30',
        ),
        findsOneWidget,
      );
      await done(tester);
    }, variant: _platforms);

    group('in every language', () {
      const keys = [
        'stageCommunityIos',
        'stageTryingCommunityIos',
        'stageOwnFailedTryingCommunityIos',
      ];

      /// The words of [a] that [b] does not have, three letters or more.
      Set<String> wordsOnlyIn(String a, String b) {
        final theirs = b.toLowerCase().split(RegExp(r'\s+')).toSet();
        return {
          for (final w in a.toLowerCase().split(RegExp(r'\s+')))
            if (w.length >= 3 && !theirs.contains(w)) w,
        };
      }

      for (final lang in _langs) {
        test('[$lang] names Fortiva as the first stage does, never the '
            'community, and is translated', () {
          final arb = _arb(lang);
          final english = _arb('en');
          final own = arb['stageOwn'] as String;
          final brand = own.contains('Fortiva') ? 'Fortiva' : 'فورتیوا';
          expect(own, contains(brand), reason: lang);
          // The language's word for community servers: what its name for
          // the community stage has that the name of the first stage has
          // not.
          final community = wordsOnlyIn(arb['stageCommunity'] as String, own);
          expect(community, isNotEmpty, reason: lang);
          for (final key in keys) {
            final value = arb[key] as String;
            if (lang != 'en') {
              expect(value, isNot(english[key]), reason: '$lang $key');
            }
            expect(value, contains(brand), reason: '$lang $key');
            for (final word in community) {
              expect(
                value.toLowerCase(),
                isNot(contains(word)),
                reason: '$lang $key: $word',
              );
            }
            for (final mark in _marks) {
              expect(value, isNot(contains(mark)), reason: '$lang $key');
            }
          }
          // The line after the device's own servers says it was them, by
          // the name of the screen that lists them.
          expect(
            (arb['stageOwnFailedTryingCommunityIos'] as String).toLowerCase(),
            contains((arb['myServersTitle'] as String).toLowerCase()),
            reason: lang,
          );
        });
      }
    });
  });

  group('Get help from a friend', () {
    Future<void> pumpReceive(WidgetTester tester, {String locale = 'en'}) =>
        tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            locale: Locale(locale),
            home: const PeerReceiveScreen(canPick: false),
          ),
        );

    testWidgets('on iOS asks for a friend with Fortiva on Android or a '
        'computer; elsewhere as before', (tester) async {
      await pumpReceive(tester);
      await tester.pump();

      expect(PeerShareScreen.offered, !_ios);
      final iphone = peerSteps(
        en.peerReceiveBodyIos(en.peerShareTitle, en.peerShareCopy),
      )!;
      final other = peerSteps(en.peerReceiveBody(en.peerShareTitle))!;
      for (final step in iphone) {
        expect(find.text(step), _ios ? findsOneWidget : findsNothing);
      }
      for (final step in other) {
        expect(find.text(step), _ios ? findsNothing : findsOneWidget);
      }
      expect(
        find.textContaining(
          'Ask a friend who has Fortiva on Android or a computer to open '
          'Settings in Fortiva and tap Help a friend connect.',
        ),
        _ios ? findsOneWidget : findsNothing,
      );
      // iOS shows only the paste button, and the second step says how the
      // text gets to it.
      expect(
        find.text(
          'Then ask them to tap Copy and send you the text in a message, '
          'and paste it here when it arrives.',
        ),
        _ios ? findsOneWidget : findsNothing,
      );
      expect(find.text(en.peerReceivePaste), findsOneWidget);
    }, variant: _platforms);

    testWidgets('in Persian on iOS', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await pumpReceive(tester, locale: 'fa');
      await tester.pump();
      expect(
        find.textContaining('از دوستی که Fortiva را روی اندروید یا کامپیوتر'),
        findsOneWidget,
      );
      debugDefaultTargetPlatformOverride = null;
    });

    test('the iOS sentence cuts into two steps in every language, names '
        'the friend\'s buttons and Android, and is translated', () {
      final english = _arb('en');
      for (final locale in S.supportedLocales) {
        final lang = locale.languageCode;
        final l10n = lookupS(locale);
        final text = l10n.peerReceiveBodyIos(
          l10n.peerShareTitle,
          l10n.peerShareCopy,
        );
        final steps = peerSteps(text);
        expect(steps, hasLength(2), reason: '$lang: $text');
        String bare(String t) => t.replaceAll(RegExp(r'\s'), '');
        expect(bare(steps!.join()), bare(text), reason: lang);
        expect(steps.first, contains(l10n.peerShareTitle), reason: lang);
        // The second step names the friend's Copy button, and is not the
        // Android step, which points at buttons iOS does not show.
        expect(steps.last, contains(l10n.peerShareCopy), reason: lang);
        final androidSteps = peerSteps(
          l10n.peerReceiveBody(l10n.peerShareTitle),
        )!;
        expect(steps.last, isNot(androidSteps.last), reason: lang);

        final arb = _arb(lang);
        final value = arb['peerReceiveBodyIos'] as String;
        expect(value, contains('{action}'), reason: lang);
        expect(value, contains('{copy}'), reason: lang);
        if (lang != 'en') {
          expect(value, isNot(english['peerReceiveBodyIos']), reason: lang);
        }
        expect(value, isNot(arb['peerReceiveBody']), reason: lang);
        // Android, in the word the language's Android text uses for it.
        final android = RegExp(
          r'(Android|أندرويد|اندروید|اینڈرائیڈ)',
        ).firstMatch(arb['vpnPermissionDenied'] as String)![0]!;
        expect(value, contains(android), reason: lang);
        for (final mark in _marks) {
          expect(value, isNot(contains(mark)), reason: lang);
        }
      }
    });

    group('the home screen note on iOS', () {
      /// Each language's word for a computer, as peerReceiveBodyIos has it.
      const computer = {
        'ar': 'كمبيوتر',
        'bn': 'কম্পিউটার',
        'de': 'Computer',
        'en': 'computer',
        'es': 'computadora',
        'fa': 'کامپیوتر',
        'fr': 'ordinateur',
        'hi': 'कंप्यूटर',
        'id': 'komputer',
        'ja': 'パソコン',
        'ko': '컴퓨터',
        'pt': 'computador',
        'ru': 'компьютер',
        'tr': 'bilgisayar',
        'uk': "комп'ютер",
        'ur': 'کمپیوٹر',
        'uz': 'kompyuter',
        'vi': 'máy tính',
        'zh': '电脑',
      };

      /// The longest run of characters [a] and [b] both have.
      String sharedRun(String a, String b) {
        var best = '';
        var row = List<int>.filled(b.length + 1, 0);
        for (var i = 1; i <= a.length; i++) {
          final next = List<int>.filled(b.length + 1, 0);
          for (var j = 1; j <= b.length; j++) {
            if (a[i - 1] != b[j - 1]) continue;
            next[j] = row[j - 1] + 1;
            if (next[j] > best.length) {
              best = a.substring(i - next[j], i);
            }
          }
          row = next;
        }
        return best;
      }

      /// The question the note opens with, up to its question mark.
      String question(String text) =>
          RegExp(r'^[^?？؟]*[?？؟]').firstMatch(text)![0]!;

      test('every language has a word for a computer here', () {
        expect(computer.keys.toList()..sort(), _langs);
      });

      for (final lang in _langs) {
        test('[$lang] opens as the note elsewhere does, names Fortiva on '
            'Android or a computer in the words of Get help from a friend, '
            'and is translated', () {
          final arb = _arb(lang);
          final english = _arb('en');
          final value = (arb['peerOfferBodyIos'] ?? '') as String;
          expect(value, isNotEmpty, reason: lang);
          expect(lookupS(Locale(lang)).peerOfferBodyIos, value, reason: lang);
          final others = arb['peerOfferBody'] as String;
          expect(value, isNot(others), reason: lang);
          if (lang != 'en') {
            expect(value, isNot(english['peerOfferBodyIos']), reason: lang);
          }
          expect(question(value), question(others), reason: lang);
          expect(value, contains('Fortiva'), reason: lang);

          // Android and a computer, side by side as Get help from a friend
          // says them.
          final android = RegExp(
            r'(Android|أندرويد|اندروید|اینڈرائیڈ)',
          ).firstMatch(arb['vpnPermissionDenied'] as String)![0]!;
          final run = sharedRun(value, arb['peerReceiveBodyIos'] as String);
          expect(run, contains(android), reason: '$lang: "$run"');
          expect(run, contains(computer[lang]), reason: '$lang: "$run"');
          for (final mark in _marks) {
            expect(value, isNot(contains(mark)), reason: lang);
          }
        });
      }

      test('[zh] the note and Get help from a friend say 您, as the rest '
          'of the app does', () {
        final arb = _arb('zh');
        for (final key in ['peerOfferBodyIos', 'peerReceiveBodyIos']) {
          final value = arb[key] as String;
          expect(value, contains('您'), reason: key);
          expect(value, isNot(contains('你')), reason: key);
        }
      });
    });
  });
}
