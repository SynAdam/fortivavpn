import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/billing_service.dart';
import 'package:fortiva_vpn/core/state/billing_state.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/core/store_rules.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/premium_screen.dart';
import 'package:fortiva_vpn/utils/site_links.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The Windows and Mac apps buy Premium on the website (decided
/// 2026-12-17). They come from our website, not from Google Play or the App
/// Store, and cannot buy inside the app. So their Premium screen shows "Buy
/// on the website", which opens the website's Premium page in the app's
/// language, and the offers the backend turns on lead there as on Android.
/// Android and iOS keep what they had: no copy of the Android app names or
/// links another way to pay (Google Play's payments policy), and iOS sells
/// nothing (guideline 3.1.1).

final _desktops = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
});

const _plan = Plan(
  code: 'unlimited_30d',
  days: 30,
  google: PlayProductRef(productId: 'premium', basePlanId: 'p30'),
);

BillingInfo _info({
  bool enabled = true,
  Rails rails = const Rails(googlePlay: true, codes: true),
  Upsell? upsell,
  Premium premium = Premium.none,
  String? websiteToken,
}) => BillingInfo(
  enabled: enabled,
  websiteToken: websiteToken,
  premium: premium,
  plans: const [_plan],
  rails: rails,
  upsell: upsell,
);

/// Every offer the backend can turn on.
final _offers = Upsell(surfaces: UpsellSurface.values.toSet());

/// Billing with a fixed answer. A computer has no Google Play: no Play
/// billing and no Google signature.
class _FixedBilling extends BillingState {
  _FixedBilling(BillingInfo info, {bool googleSigned = false})
    : super(
        service: BillingService(
          client: ApiClient.forTest(
            direct: MockClient((_) async => throw http.ClientException('no')),
          ),
        ),
        playBilling: () => null,
        deviceId: () async => 'DEV-1',
      ) {
    adoptForTest(info, googleSigned: googleSigned);
    adoptWorkedForTest();
  }

  @override
  Future<void> refresh() async {}
}

class _FakeDedicated extends DedicatedState {
  @override
  Future<void> refresh({bool? viaTunnel}) async {}
}

Widget _app(BillingState billing, {String locale = 'en'}) => MultiProvider(
  providers: [
    ChangeNotifierProvider<BillingState>.value(value: billing),
    ChangeNotifierProvider<DedicatedState>.value(value: _FakeDedicated()),
  ],
  child: MaterialApp(
    localizationsDelegates: S.localizationsDelegates,
    supportedLocales: S.supportedLocales,
    locale: Locale(locale),
    home: const PremiumScreen(),
  ),
);

/// What url_launcher was asked to open, for the duration of a test.
List<String> _recordLaunches() {
  final launched = <String>[];
  const channel = MethodChannel('plugins.flutter.io/url_launcher');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'launch') {
      launched.add((call.arguments as Map)['url'] as String);
    }
    return true;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return launched;
}

const _needsPlayVersion =
    'To buy through Google Play, you need the Google Play version of Fortiva.';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('only the Windows and Mac apps buy on the website', () {
    final buys = <TargetPlatform, bool>{};
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      buys[platform] = StoreRules.buysOnWebsite;
    }
    debugDefaultTargetPlatformOverride = null;
    expect(buys, {
      TargetPlatform.android: false,
      TargetPlatform.fuchsia: false,
      TargetPlatform.iOS: false,
      TargetPlatform.linux: false,
      TargetPlatform.macOS: true,
      TargetPlatform.windows: true,
    });
  });

  test('the Premium page opens in the app\'s language', () {
    expect(
      sitePage('/premium', 'fa').toString(),
      'https://fortivavpn.com/fa/premium',
    );
    expect(
      sitePage('/premium', 'ar').toString(),
      'https://fortivavpn.com/ar-ae/premium',
    );
    expect(
      sitePage('/premium', 'en').toString(),
      'https://fortivavpn.com/premium',
    );
  });

  group('on a computer', () {
    testWidgets('the screen shows Buy on the website under Enter a code', (
      tester,
    ) async {
      final launched = _recordLaunches();
      await tester.pumpWidget(_app(_FixedBilling(_info())));
      await tester.pump();

      final code = find.byKey(PremiumScreen.codeButtonKey);
      final website = find.byKey(PremiumScreen.websiteButtonKey);
      expect(code, findsOneWidget);
      expect(website, findsOneWidget);
      expect(find.text('Buy on the website'), findsOneWidget);
      expect(
        find.text(
          'Pay on our website to get a Premium key, then enter it here.',
        ),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(code).dy,
        lessThan(tester.getTopLeft(website).dy),
      );
      // No word about Google Play on a computer, and no Play plan.
      expect(find.text(_needsPlayVersion), findsNothing);
      expect(find.textContaining('Google Play'), findsNothing);
      expect(find.text('Buy'), findsNothing);
      // The screen names no way to pay and no price: the page shows them.
      for (final word in ['Telegram', 'Stars', 'crypto', 'USDT', 'bot']) {
        expect(find.textContaining(word), findsNothing, reason: word);
      }

      await tester.tap(website);
      await tester.pump();
      expect(launched, ['https://fortivavpn.com/premium']);
    }, variant: _desktops);

    testWidgets('the page opens in the app\'s language', (tester) async {
      final launched = _recordLaunches();
      await tester.pumpWidget(_app(_FixedBilling(_info()), locale: 'fa'));
      await tester.pump();

      expect(find.text('خرید از سایت'), findsOneWidget);
      await tester.tap(find.byKey(PremiumScreen.websiteButtonKey));
      await tester.pump();
      expect(launched, ['https://fortivavpn.com/fa/premium']);
    }, variant: _desktops);

    testWidgets('with a creator\'s discount the page opens with the token', (
      tester,
    ) async {
      final launched = _recordLaunches();
      final billing = _FixedBilling(
        _info(websiteToken: 'a_test-token_1234567'),
      );
      await tester.pumpWidget(_app(billing, locale: 'fa'));
      await tester.pump();
      await tester.tap(find.byKey(PremiumScreen.websiteButtonKey));
      await tester.pump();
      expect(launched, [
        'https://fortivavpn.com/fa/premium#link=a_test-token_1234567',
      ]);
    }, variant: _desktops);

    testWidgets('no button while sales are off or no code is taken', (
      tester,
    ) async {
      for (final info in [
        _info(enabled: false),
        _info(rails: const Rails(googlePlay: true)),
      ]) {
        await tester.pumpWidget(_app(_FixedBilling(info)));
        await tester.pump();
        expect(find.byKey(PremiumScreen.websiteButtonKey), findsNothing);
        expect(find.text('Buy on the website'), findsNothing);
      }
    }, variant: _desktops);

    testWidgets('it can buy, so the backend\'s offers show as on Android', (
      tester,
    ) async {
      final offered = _FixedBilling(_info(upsell: _offers));
      expect(offered.buysOnWebsite, isTrue);
      expect(offered.canBuy, isTrue);
      expect(offered.offersAllowed, isTrue);
      expect(offered.upsellOn(UpsellSurface.limitSheet), isTrue);
      // Settings shows Premium, which opens the screen with the button.
      expect(offered.tile, PremiumTile.premium);

      // Without the backend's offer block (the holdout), as on Android:
      // no offer, and Settings shows Enter a code alone.
      final held = _FixedBilling(_info());
      expect(held.canBuy, isTrue);
      expect(held.offersAllowed, isFalse);
      expect(held.tile, PremiumTile.enterCode);

      // Sales off: nothing to buy.
      final off = _FixedBilling(_info(enabled: false, upsell: _offers));
      expect(off.buysOnWebsite, isFalse);
      expect(off.canBuy, isFalse);
      expect(off.tile, PremiumTile.hidden);
    }, variant: _desktops);
  });

  group('on Android', () {
    testWidgets('a copy that cannot use Google Play is never sent to the '
        'website', (tester) async {
      final billing = _FixedBilling(_info(upsell: _offers));
      await tester.pumpWidget(_app(billing));
      await tester.pump();

      expect(billing.buysOnWebsite, isFalse);
      expect(billing.canBuy, isFalse);
      expect(billing.tile, PremiumTile.enterCode);
      expect(find.byKey(PremiumScreen.websiteButtonKey), findsNothing);
      expect(find.text('Buy on the website'), findsNothing);
      expect(find.textContaining('website'), findsNothing);
      expect(find.text(_needsPlayVersion), findsOneWidget);
    });
  });

  group('on iOS', () {
    testWidgets('nothing is sold and nothing is linked', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final billing = _FixedBilling(_info(upsell: _offers));
      expect(billing.buysOnWebsite, isFalse);
      expect(billing.canBuy, isFalse);
      expect(billing.tile, PremiumTile.hidden);
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
