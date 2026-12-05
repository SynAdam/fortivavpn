import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/core/state/app_config_state.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/core/state/referral_state.dart';
import 'package:fortiva_vpn/core/state/server_state.dart';
import 'package:fortiva_vpn/core/state/support_state.dart';
import 'package:fortiva_vpn/core/store_rules.dart';
import 'package:fortiva_vpn/data/models/app_config.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/my_servers_screen.dart';
import 'package:fortiva_vpn/screens/settings_screen.dart';
import 'package:fortiva_vpn/screens/support_screen.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/widgets/server_card.dart';
import 'package:fortiva_vpn/widgets/ui/signal_bars.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/invite_home.dart' show FakeVpn;

/// Two App Store decisions of 2026-12-05, both in StoreRules. Every other
/// platform keeps what it had, which these tests check on Android, the
/// platform `flutter test` runs as.
///
/// Copy link: on iPhone and iPad, Your servers has no Copy link, so the
/// app never puts this device's connection link on the clipboard
/// (StoreRules.exportsLinks). A build made with
/// `--dart-define=FORTIVA_TEST_COPY_LINK=true` has it, for the device
/// tests. Run this file once more with that define to check such a build:
/// every expectation here follows it.
///
/// Contact Us: on iPhone and iPad, while the support chat is off, Contact
/// Us in Settings and the chat's own button write an email to
/// admin@fortivavpn.com and show that address, instead of opening the
/// Telegram channel (StoreRules.contactsOnTelegram).

final _both = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});

bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

/// Whether this run is a test build's (see the top of the file).
const _testBuild = bool.fromEnvironment('FORTIVA_TEST_COPY_LINK');

const _mail = 'mailto:admin@fortivavpn.com';
const _support = 'https://t.me/fortiva_vpn';

const _own = Server(
  id: 'dedicated-1',
  name: 'Nuremberg',
  country: 'Germany',
  city: 'Nuremberg',
  connectionUri: 'vless://u@203.0.113.9:443?security=reality#DE',
  flagEmoji: '\u{1F1E9}\u{1F1EA}',
  isDedicated: true,
);

class _FakeDedicated extends DedicatedState {
  @override
  List<Server> get servers => const [_own];

  @override
  bool get hasServers => true;

  @override
  bool get isBlocked => false;

  @override
  bool get isLoading => false;

  @override
  QuotaStatus? get quota => null;

  @override
  Server? get selectedServer => _own;

  @override
  Future<void> refresh({bool? viaTunnel}) async {}

  @override
  int? pingFor(String serverId) => 258;

  @override
  bool isPinging(String serverId) => false;

  @override
  Future<void> pingServer(Server server) async {}
}

class _FakeServers extends ServerState {
  @override
  bool get isLoading => false;

  @override
  Future<void> loadServers({bool forceRefresh = false}) async {}

  @override
  Future<void> pingServer(Server server) async {}
}

/// The support chat, on.
class _ChatOn extends SupportState {
  _ChatOn() : super(deviceId: () async => 'DEV-1', register: () async {});

  @override
  bool get enabled => true;

  @override
  int get unseenReplies => 0;
}

Future<AppConfig> _unreachable() async => throw Exception('no route');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the rules', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('Copy link and the Telegram channel everywhere but iOS', () {
      for (final platform in TargetPlatform.values) {
        debugDefaultTargetPlatformOverride = platform;
        final ios = platform == TargetPlatform.iOS;
        expect(
          StoreRules.exportsLinks,
          !ios || _testBuild,
          reason: '$platform',
        );
        expect(StoreRules.contactsOnTelegram, !ios, reason: '$platform');
      }
    });

    test('a test build has Copy link on iOS too, and only a test build', () {
      for (final platform in TargetPlatform.values) {
        final ios = platform == TargetPlatform.iOS;
        expect(
          StoreRules.exportsLinksOn(platform, testBuild: false),
          !ios,
          reason: '$platform',
        );
        expect(
          StoreRules.exportsLinksOn(platform, testBuild: true),
          isTrue,
          reason: '$platform',
        );
      }
    });

    test('the address is the one the source offer names', () {
      expect(StoreRules.supportEmail, 'admin@fortivavpn.com');
      expect(StoreRules.supportMail, Uri.parse(_mail));
      expect(
        lookupS(const Locale('en')).sourceOfferBody,
        contains(StoreRules.supportEmail),
      );
    });
  });

  group('Your servers', () {
    Future<void> pumpMyServers(WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<DedicatedState>.value(
              value: _FakeDedicated(),
            ),
            ChangeNotifierProvider<ServerState>.value(value: _FakeServers()),
            ChangeNotifierProvider<VpnService>.value(
              value: FakeVpn(VpnStatus.connected),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            locale: const Locale('en'),
            home: const MyServersScreen(),
          ),
        ),
      );
      await tester.pump();
    }

    /// VpnService polls its native side once, 2 s after it is made.
    Future<void> done(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    }

    testWidgets('has Copy link only off iOS', (tester) async {
      await pumpMyServers(tester);

      final shown = !_ios || _testBuild;
      expect(
        find.byTooltip('Copy link'),
        shown ? findsOneWidget : findsNothing,
      );
      expect(
        find.byIcon(Icons.copy_rounded),
        shown ? findsOneWidget : findsNothing,
      );
      // The row is still there, with its latency.
      expect(find.byType(ServerRow), findsOneWidget);
      expect(find.byType(LatencyChip), findsOneWidget);
      await done(tester);
    }, variant: _both);

    testWidgets('without Copy link the row keeps its own end space', (
      tester,
    ) async {
      await pumpMyServers(tester);

      final row = tester.widget<ServerRow>(find.byType(ServerRow));
      final shown = !_ios || _testBuild;
      // The IconButton carries its own space; without it the row's own
      // 12 stays, as on the community list.
      expect(row.endPadding, shown ? 4 : 12);
      if (!shown) {
        final edge = tester.getRect(find.byType(ServerRow)).right;
        final chip = tester.getRect(find.byType(LatencyChip)).right;
        expect(edge - chip, moreOrLessEquals(12, epsilon: 0.5));
      }
      expect(tester.takeException(), isNull);
      await done(tester);
    }, variant: _both);
  });

  group('Contact Us in Settings', () {
    late List<String> launched;

    setUp(() {
      launched = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/url_launcher'),
            (call) async {
              if (call.method == 'launch') {
                launched.add((call.arguments as Map)['url'] as String);
              }
              return true;
            },
          );
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/url_launcher'),
            null,
          );
    });

    Future<void> pumpSettings(
      WidgetTester tester, {
      SupportState? support,
    }) async {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppConfigState>(
              create: (_) =>
                  AppConfigState(fetch: _unreachable, retryGaps: const []),
            ),
            ChangeNotifierProvider<DedicatedState>.value(
              value: _FakeDedicated(),
            ),
            ChangeNotifierProvider<LocaleState>(create: (_) => LocaleState()),
            ChangeNotifierProvider<ReferralState>(
              create: (_) => ReferralState(),
            ),
            if (support != null)
              ChangeNotifierProvider<SupportState>.value(value: support),
          ],
          child: MaterialApp(
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            locale: const Locale('en'),
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final tile = find.text('Contact Us');
      await tester.scrollUntilVisible(
        tile,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      // The list builds tiles a little past the bottom edge, so the tile
      // can be found and still be off the screen.
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
    }

    testWidgets('with the chat off: the address and an email on iOS, the '
        'channel elsewhere', (tester) async {
      await pumpSettings(tester);

      if (_ios) {
        expect(find.text('admin@fortivavpn.com'), findsOneWidget);
        expect(find.textContaining('Telegram'), findsNothing);
        expect(find.byIcon(Icons.mail_outline_rounded), findsOneWidget);
      } else {
        expect(find.text('Telegram · @fortiva_vpn'), findsOneWidget);
        expect(find.text('admin@fortivavpn.com'), findsNothing);
      }

      await tester.tap(find.text('Contact Us'));
      await tester.pump();
      expect(launched, [_ios ? _mail : _support]);
    }, variant: _both);

    testWidgets('with the chat on, it opens the chat on iOS too', (
      tester,
    ) async {
      final support = _ChatOn();
      addTearDown(support.dispose);
      await pumpSettings(tester, support: support);

      expect(find.text('Chat with us in the app'), findsOneWidget);
      expect(find.text('admin@fortivavpn.com'), findsNothing);
      expect(find.textContaining('Telegram'), findsNothing);
    }, variant: _both);
  });

  group('the support chat, while it is off', () {
    testWidgets('offers an email on iOS and the channel elsewhere', (
      tester,
    ) async {
      final opened = <Uri>[];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: S.localizationsDelegates,
          supportedLocales: S.supportedLocales,
          locale: const Locale('en'),
          home: SupportScreen(open: (url) async => opened.add(url)),
        ),
      );
      await tester.pump();

      expect(find.text('Chat is not available right now.'), findsOneWidget);
      final button = _ios ? 'admin@fortivavpn.com' : 'Message us on Telegram';
      expect(
        find.text(_ios ? 'Message us on Telegram' : 'admin@fortivavpn.com'),
        findsNothing,
      );
      await tester.tap(find.widgetWithText(TextButton, button));
      await tester.pump();
      expect(opened, [Uri.parse(_ios ? _mail : _support)]);
    }, variant: _both);
  });
}
