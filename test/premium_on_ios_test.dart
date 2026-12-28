import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/billing_service.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/core/state/app_config_state.dart';
import 'package:fortiva_vpn/core/state/billing_state.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/core/state/referral_state.dart';
import 'package:fortiva_vpn/core/store_rules.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/my_servers_screen.dart';
import 'package:fortiva_vpn/screens/premium_screen.dart';
import 'package:fortiva_vpn/screens/settings_screen.dart';
import 'package:fortiva_vpn/screens/support_screen.dart';
import 'package:fortiva_vpn/services/play_billing.dart';
import 'package:fortiva_vpn/widgets/premium_offers.dart';
import 'package:fortiva_vpn/widgets/readable_width.dart';
import 'package:fortiva_vpn/widgets/redeem_code_dialog.dart';
import 'package:fortiva_vpn/widgets/settings_premium_card.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The first iOS release is free only (decided 2026-12-01). App Store
/// guideline 3.1.1 asks an iPhone app to sell what it unlocks through
/// in-app purchase, and the iOS app does not sell anything yet. So on iOS
/// nothing offers Premium or takes a code for it: no Premium screen, no
/// Premium pill, no "Enter a code", no offer, no renewal reminder and no
/// support question about getting Premium. Every other platform keeps what
/// it had, which these tests check on Android, the platform `flutter test`
/// runs as.
///
/// One place says this: StoreRules.sellsPremium. The same file holds
/// StoreRules.namesAndroid, which keeps Android and Google Play out of the
/// iOS text (guideline 2.3.10).

/// Android, where every way in stays, and iOS, where none does.
final _both = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});

bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

/// Billing with a fixed answer, in the copy Google Play signed.
class _FixedBilling extends BillingState {
  _FixedBilling(BillingInfo info)
    : super(
        service: BillingService(
          client: ApiClient.forTest(
            direct: MockClient((_) async => throw http.ClientException('no')),
          ),
        ),
        playBilling: () => _IdlePlay(),
        deviceId: () async => 'DEV-1',
      ) {
    adoptForTest(info);
    adoptWorkedForTest();
  }

  @override
  Future<void> refresh() async {}
}

/// A Play that is there and is never used by these tests.
class _IdlePlay implements PlayBilling {
  @override
  Stream<List<PlayPurchase>> get purchases => const Stream.empty();
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<PlayCatalog> products(Set<String> productIds) async =>
      PlayCatalog.empty;
  @override
  Future<bool> buy(PlayProduct product, {required String accountId}) async =>
      true;
  @override
  Future<void> complete(PlayPurchase purchase) async {}
  @override
  Future<List<PlayPurchase>> owned() async => const [];
}

const _playPlan = Plan(
  code: 'unlimited_30d',
  google: PlayProductRef(productId: 'premium', basePlanId: 'p30'),
);

/// Sales on, a plan Google Play sells, the code box, and every offer.
final _on = BillingInfo(
  enabled: true,
  plans: const [_playPlan],
  rails: const Rails(googlePlay: true, codes: true),
  upsell: Upsell(
    surfaces: UpsellSurface.values.toSet(),
    lockedServers: const [
      LockedServer(id: 14, countryCode: 'FI', city: 'Helsinki'),
    ],
  ),
);

/// Sales on with nothing to buy but the code box.
const _codesOnly = BillingInfo(enabled: true, rails: Rails(codes: true));

/// A device that has Premium from a key, with the reminder before it ends
/// due now.
final _premiumEndingSoon = BillingInfo(
  enabled: true,
  premium: Premium(
    active: true,
    source: 'voucher',
    code: 'K7QD-3MWX-9TZB-H2CF',
    until: DateTime.now().add(const Duration(hours: 5)),
  ),
  rails: const Rails(codes: true),
  renewal: Renewal(
    until: DateTime.now().add(const Duration(hours: 5)),
    noticeHours: 48,
  ),
);

class _FakeDedicated extends DedicatedState {
  @override
  QuotaStatus? get quota => QuotaStatus(
    unlimited: false,
    limitBytes: 5 << 30,
    usedBytes: 1 << 30,
    remainingBytes: 4 << 30,
    blocked: false,
  );

  @override
  bool get isBlocked => false;

  @override
  bool get isLoading => false;

  @override
  Server? get selectedServer => null;

  @override
  bool get hasServers => true;

  @override
  List<Server> get servers => const [_own];

  @override
  int? pingFor(String serverId) => null;

  @override
  bool isPinging(String serverId) => false;

  @override
  Future<void> refresh({bool? viaTunnel}) async {}
}

const _own = Server(
  id: 'dedicated-0',
  name: 'Fortiva DE',
  country: 'Germany',
  city: 'Falkenstein',
  connectionUri: 'vless://u@198.51.100.201:443?security=reality#DE',
  flagEmoji: '\u{1F1E9}\u{1F1EA}',
  isDedicated: true,
);

Widget _app(Widget home, {BillingState? billing}) => MultiProvider(
  providers: [
    if (billing != null)
      ChangeNotifierProvider<BillingState>.value(value: billing),
    ChangeNotifierProvider<DedicatedState>(create: (_) => _FakeDedicated()),
    ChangeNotifierProvider<AppConfigState>(
      create: (_) =>
          AppConfigState(fetch: () async => throw StateError('no fetch')),
    ),
    ChangeNotifierProvider<LocaleState>(create: (_) => LocaleState()),
    ChangeNotifierProvider<ReferralState>(create: (_) => ReferralState()),
  ],
  child: MaterialApp(
    localizationsDelegates: S.localizationsDelegates,
    supportedLocales: S.supportedLocales,
    locale: const Locale('en'),
    home: home,
  ),
);

/// Scroll Settings down to its last section.
Future<void> _toEnd(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.text('Delete account'),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

/// [shown] on Android, nothing on iOS.
Matcher _onlyOffIos(Matcher shown) => _ios ? findsNothing : shown;

void main() {
  final en = lookupS(const Locale('en'));

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the gate', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('sells Premium and names Android everywhere but iOS', () {
      for (final platform in TargetPlatform.values) {
        debugDefaultTargetPlatformOverride = platform;
        final ios = platform == TargetPlatform.iOS;
        expect(StoreRules.sellsPremium, !ios, reason: '$platform');
        expect(StoreRules.namesAndroid, !ios, reason: '$platform');
      }
    });

    test('BillingState offers nothing on iOS, and everything on Android', () {
      for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
        debugDefaultTargetPlatformOverride = platform;
        final ios = platform == TargetPlatform.iOS;
        final billing = _FixedBilling(_on);
        expect(billing.canBuy, !ios, reason: '$platform');
        expect(billing.offersAllowed, !ios, reason: '$platform');
        for (final surface in UpsellSurface.values) {
          expect(billing.upsellOn(surface), !ios, reason: '$surface');
        }
        expect(
          billing.tile,
          ios ? PremiumTile.hidden : PremiumTile.premium,
          reason: '$platform',
        );
        expect(
          _FixedBilling(_codesOnly).tile,
          ios ? PremiumTile.hidden : PremiumTile.enterCode,
          reason: '$platform',
        );
        final ending = _FixedBilling(_premiumEndingSoon);
        expect(
          ending.tile,
          ios ? PremiumTile.hidden : PremiumTile.premium,
          reason: '$platform',
        );
        expect(ending.renewal, ios ? isNull : isNotNull, reason: '$platform');
        // Premium itself stays: the backend's allowance follows it.
        expect(ending.premium.active, isTrue, reason: '$platform');
      }
    });

    test('the support chat asks about Premium everywhere but iOS', () {
      for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
        debugDefaultTargetPlatformOverride = platform;
        expect(
          SupportScreen.suggestions(en),
          platform == TargetPlatform.iOS
              ? isNot(contains(en.supportSuggestPremium))
              : contains(en.supportSuggestPremium),
          reason: '$platform',
        );
      }
    });
  });

  group('Settings', () {
    /// Settings shows [text] at the top, in the Premium card, only off iOS,
    /// and never in Account at the end, where the Premium row used to be.
    Future<void> expectCardOnlyOffIos(WidgetTester tester, String text) async {
      expect(
        find.descendant(
          of: find.byType(SettingsPremiumCard),
          matching: find.text(text),
        ),
        _onlyOffIos(findsOneWidget),
      );
      expect(find.byType(SettingsPremiumCard), _onlyOffIos(findsOneWidget));
      await _toEnd(tester);
      expect(find.text(text).hitTestable(), findsNothing);
    }

    testWidgets('has the Premium card only off iOS', (tester) async {
      await tester.pumpWidget(
        _app(const SettingsScreen(), billing: _FixedBilling(_on)),
      );
      await tester.pumpAndSettle();

      expect(find.text(en.premiumEnterCode), findsNothing);
      await expectCardOnlyOffIos(tester, en.premiumTitle);
    }, variant: _both);

    testWidgets('has Enter a code only off iOS', (tester) async {
      await tester.pumpWidget(
        _app(const SettingsScreen(), billing: _FixedBilling(_codesOnly)),
      );
      await tester.pumpAndSettle();

      await expectCardOnlyOffIos(tester, en.premiumEnterCode);
    }, variant: _both);

    testWidgets('shows a Premium device no card on iOS', (tester) async {
      await tester.pumpWidget(
        _app(
          const SettingsScreen(),
          billing: _FixedBilling(_premiumEndingSoon),
        ),
      );
      await tester.pumpAndSettle();

      await expectCardOnlyOffIos(tester, en.premiumTileActive);
    }, variant: _both);
  });

  group('offers', () {
    testWidgets('My servers offers Get unlimited and locked locations only '
        'off iOS', (tester) async {
      final billing = _FixedBilling(_on);
      await tester.pumpWidget(_app(const MyServersScreen(), billing: billing));
      await tester.pump();

      expect(find.text(en.premiumGetUnlimited), _onlyOffIos(findsWidgets));
      expect(find.byType(LockedServerTile), _onlyOffIos(findsOneWidget));
      // An offer shown on Android waits to be sent; this ends the wait.
      await tester.pumpWidget(const SizedBox());
      billing.dispose();
    }, variant: _both);

    testWidgets('the top bar has a Premium pill only off iOS', (tester) async {
      final offering = _FixedBilling(_on);
      await tester.pumpWidget(
        _app(
          const Scaffold(body: PremiumTopChip(calm: true)),
          billing: offering,
        ),
      );
      await tester.pump();
      expect(find.text(en.premiumTitle), _onlyOffIos(findsOneWidget));
      await tester.pumpWidget(const SizedBox());
      offering.dispose();

      // The Premium-on pill opens the Premium screen too.
      await tester.pumpWidget(
        _app(
          const Scaffold(body: PremiumTopChip(calm: true)),
          billing: _FixedBilling(_premiumEndingSoon),
        ),
      );
      await tester.pump();
      expect(find.text(en.premiumTitle), _onlyOffIos(findsOneWidget));
    }, variant: _both);

    testWidgets('the reminder before Premium ends shows only off iOS', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          const Scaffold(body: RenewalCard(calm: true)),
          billing: _FixedBilling(_premiumEndingSoon),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining(en.premiumEndsOn('').trim()),
        _onlyOffIos(findsOneWidget),
      );
    }, variant: _both);
  });

  group('the ways in', () {
    testWidgets('PremiumScreen.open opens nothing on iOS', (tester) async {
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => PremiumScreen.open(context),
              child: const Text('open'),
            ),
          ),
          billing: _FixedBilling(_on),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.byType(PremiumScreen), _onlyOffIos(findsOneWidget));
    }, variant: _both);

    testWidgets('the code dialog opens nothing on iOS', (tester) async {
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showRedeemCodeDialog(context),
              child: const Text('open'),
            ),
          ),
          billing: _FixedBilling(_codesOnly),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), _onlyOffIos(findsOneWidget));
    }, variant: _both);
  });

  group('Settings text and rows on iOS', () {
    testWidgets('the diagnostics text names no Android or Google Play', (
      tester,
    ) async {
      await tester.pumpWidget(_app(const SettingsScreen()));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text(en.shareDiagnosticsTitle),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(
        find.text(en.shareDiagnosticsBodyIos),
        _ios ? findsOneWidget : findsNothing,
      );
      expect(find.text(en.shareDiagnosticsBody), _onlyOffIos(findsOneWidget));
      if (_ios) {
        expect(find.textContaining('Android'), findsNothing);
        expect(find.textContaining('Google Play'), findsNothing);
      }
    }, variant: _both);

    testWidgets('Help a friend connect, whose codes iOS cannot draw yet, '
        'shows only off iOS', (tester) async {
      await tester.pumpWidget(_app(const SettingsScreen()));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text(en.peerReceiveTitle),
        200,
        scrollable: find.byType(Scrollable).first,
      );

      expect(find.text(en.peerShareTitle), _onlyOffIos(findsOneWidget));
      // Pasting what a friend sent works on iOS.
      expect(find.text(en.peerReceiveTitle), findsOneWidget);
    }, variant: _both);
  });

  group('the iOS strings', () {
    Map<String, dynamic> read(String lang) =>
        jsonDecode(File('lib/l10n/app_$lang.arb').readAsStringSync())
            as Map<String, dynamic>;
    final langs = [
      for (final f in Directory('lib/l10n').listSync().whereType<File>())
        if (RegExp(r'app_([a-z]+)\.arb$').firstMatch(f.path) case final m?)
          m.group(1)!,
    ]..sort();

    test('name no Android, Google Play or always-on VPN in any language', () {
      expect(langs, hasLength(19));
      final english = read('en');
      for (final lang in langs) {
        final arb = read(lang);
        // The words each language uses for them in the Android strings.
        final android = <String>{
          'Android',
          'Google Play',
          for (final key in ['shareDiagnosticsBody', 'vpnPermissionDenied'])
            ...RegExp(
              r'(Android|Google Play|اندروید|گوگل پلی|أندرويد|اینڈرائیڈ)',
            ).allMatches(arb[key] as String).map((m) => m[0]!),
        };
        for (final key in [
          'shareDiagnosticsBodyIos',
          'diagVerdictNeedsPermissionIos',
        ]) {
          final value = arb[key] as String;
          if (lang != 'en') expect(value, isNot(english[key]), reason: key);
          for (final word in android) {
            expect(value.contains(word), isFalse, reason: '$lang $key $word');
          }
          expect(value, isNot(matches(RegExp('[\u2013\u2014]'))));
        }
      }
      expect(
        (english['diagVerdictNeedsPermissionIos'] as String).toLowerCase(),
        isNot(contains('always')),
      );
    });

    test('no string names paying with crypto, USDT or Telegram Stars', () {
      // They were never shown, yet they were compiled into every app, the
      // iOS one included.
      for (final lang in langs) {
        for (final MapEntry(:key, :value) in read(lang).entries) {
          if (key.startsWith('@') || value is! String) continue;
          expect(key, isNot(startsWith('checkout')), reason: '$lang $key');
          expect(value, isNot(contains('USDT')), reason: '$lang $key');
          expect(
            value,
            isNot(contains('Telegram Stars')),
            reason: '$lang $key',
          );
        }
      }
      expect(
        read('en').values.whereType<String>().where(
          (v) => v.toLowerCase().contains('crypto'),
        ),
        isEmpty,
      );
    });
  });

  group('the page width on a tablet held upright', () {
    for (final (name, size, width) in [
      ('a phone', const Size(412, 915), 412.0),
      ('an iPad in portrait', const Size(820, 1180), ReadableWidth.maxWidth),
      ('an iPad on its side', const Size(1180, 820), ReadableWidth.maxWidth),
    ]) {
      testWidgets('on $name is ${width.round()} wide and centred', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        const page = Key('page');
        await tester.pumpWidget(
          const MaterialApp(
            home: ReadableWidth(child: SizedBox.expand(key: page)),
          ),
        );

        final rect = tester.getRect(find.byKey(page));
        expect(rect.width, width);
        expect(rect.center.dx, size.width / 2);
      });
    }
  });
}
