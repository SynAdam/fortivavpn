import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/billing_service.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/core/form_factor.dart';
import 'package:fortiva_vpn/core/state/billing_state.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/premium_picker.dart';
import 'package:fortiva_vpn/screens/premium_screen.dart';
import 'package:fortiva_vpn/services/play_billing.dart';
import 'package:fortiva_vpn/widgets/limit_sheet.dart';
import 'package:fortiva_vpn/widgets/premium_offers.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The box for a Premium key, where people look for it (2026-12-08).
///
/// Until then it was only in Settings > Account and at the foot of the
/// Premium screen, and most people who had a key did not find it. Now:
///
/// - a device that takes keys and is not offered Premium there (the
///   channel APK, Windows, macOS, every TV) has a "Premium key" pill in
///   the home screen's top bar, which opens the box;
/// - the sheet that opens when the day's data is used up has "I have a
///   Premium key" wherever a key can be entered, Google Play's copy too;
/// - the Premium screen puts "Enter a code" first, above the plans.
///
/// None of it is an offer: it names no price and no way to pay, so it
/// needs no upsell block. None of it shows while sales are off, while the
/// backend takes no codes, or on a device that has Premium. A TV gets the
/// pill (its remote is tested in tv_test.dart); it never opens the limit
/// sheet.

const _playPlan = Plan(
  code: 'unlimited_30d',
  google: PlayProductRef(productId: 'premium', basePlanId: 'p30'),
);

/// What production answers every copy since 2026-12-07: sales on, a Play
/// plan, codes taken, and the offer block naming the surfaces this file
/// touches. Google Play's copy can buy the plan. The channel APK, Windows
/// and macOS cannot, so they are offered nothing (googleSigned false).
const _on = BillingInfo(
  enabled: true,
  plans: [_playPlan],
  rails: Rails(googlePlay: true, codes: true),
  upsell: Upsell(surfaces: {UpsellSurface.topChip, UpsellSurface.limitSheet}),
);

const _codesOff = BillingInfo(
  enabled: true,
  plans: [_playPlan],
  rails: Rails(googlePlay: true),
);

const _salesOff = BillingInfo(enabled: false, rails: Rails(codes: true));

const _premium = BillingInfo(
  enabled: true,
  premium: Premium(
    active: true,
    source: 'voucher',
    code: 'K7QD-3MWX-9TZB-H2CF',
  ),
  plans: [_playPlan],
  rails: Rails(googlePlay: true, codes: true),
);

final _made = <BillingState>[];

/// Billing with a fixed answer. [googleSigned] is what the signature check
/// said: true for the copy Google Play signed, false for any other, such
/// as the channel APK.
class _FixedBilling extends BillingState {
  _FixedBilling(
    BillingInfo info, {
    bool googleSigned = false,
    List<PlayProduct> products = const [],
  }) : super(
         service: BillingService(
           client: ApiClient.forTest(
             direct: MockClient((_) async => throw http.ClientException('no')),
           ),
         ),
         playBilling: () => _IdlePlay(),
         deviceId: () async => 'DEV-1',
       ) {
    adoptForTest(info, products: products, googleSigned: googleSigned);
    adoptWorkedForTest();
    _made.add(this);
  }

  @override
  Future<void> refresh() async {}
}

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

class _SpentDedicated extends DedicatedState {
  @override
  QuotaStatus? get quota => const QuotaStatus(
    unlimited: false,
    limitBytes: 5 << 30,
    usedBytes: 5 << 30,
    remainingBytes: 0,
    blocked: true,
  );

  @override
  bool get isBlocked => true;

  @override
  bool get isLoading => false;

  @override
  Server? get selectedServer => null;

  @override
  Future<void> refresh({bool? viaTunnel}) async {}
}

Widget _app(BillingState billing, Widget home, {String locale = 'en'}) =>
    MultiProvider(
      providers: [
        ChangeNotifierProvider<BillingState>.value(value: billing),
        ChangeNotifierProvider<DedicatedState>.value(value: _SpentDedicated()),
      ],
      child: MaterialApp(
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        locale: Locale(locale),
        home: home,
      ),
    );

/// The top bar's pill alone, as the home screen places it.
Widget _bar(BillingState billing, {bool calm = true, String locale = 'en'}) =>
    _app(
      billing,
      Scaffold(
        body: SizedBox(width: 200, child: PremiumTopChip(calm: calm)),
      ),
      locale: locale,
    );

/// A button that opens the limit sheet.
Widget _sheetOpener(BillingState billing) => _app(
  billing,
  Scaffold(
    body: Builder(
      builder: (context) => TextButton(
        onPressed: () => showLimitSheet(context),
        child: const Text('open'),
      ),
    ),
  ),
);

/// Take the screen away and dispose every billing state, which stops the
/// wait before offer events are sent. A test that shows an offer ends
/// with this.
Future<void> _done(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  for (final billing in _made) {
    billing.dispose();
  }
  _made.clear();
}

final _keyPill = find.byKey(PremiumTopChip.keyPillKey);
final _haveKey = find.byKey(const Key('limit-sheet-have-key'));
final _dialog = find.text('A Premium key or a gift code');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  tearDown(() {
    FormFactor.isTvForTest = false;
    for (final billing in _made) {
      billing.dispose();
    }
    _made.clear();
  });

  group('the top bar', () {
    testWidgets('a copy offered nothing gets "Premium key", which opens '
        'the code box', (tester) async {
      await tester.pumpWidget(_bar(_FixedBilling(_on)));
      await tester.pump();

      expect(_keyPill, findsOneWidget);
      expect(find.text('Premium key'), findsOneWidget);
      await tester.tap(_keyPill);
      await tester.pumpAndSettle();
      expect(_dialog, findsOneWidget);
    });

    testWidgets('it shows while a connect is under way too: it is not an '
        'offer', (tester) async {
      await tester.pumpWidget(_bar(_FixedBilling(_on), calm: false));
      await tester.pump();
      expect(_keyPill, findsOneWidget);
    });

    testWidgets('it says it in every language without overflowing', (
      tester,
    ) async {
      for (final locale in S.supportedLocales) {
        await tester.pumpWidget(
          _bar(_FixedBilling(_on), locale: locale.languageCode),
        );
        await tester.pump();
        expect(_keyPill, findsOneWidget, reason: locale.languageCode);
        expect(tester.takeException(), isNull, reason: locale.languageCode);
      }
    });

    testWidgets("Google Play's copy with offers on keeps the Premium pill", (
      tester,
    ) async {
      await tester.pumpWidget(_bar(_FixedBilling(_on, googleSigned: true)));
      await tester.pump();
      expect(_keyPill, findsNothing);
      expect(find.text('Premium'), findsOneWidget);
      await _done(tester);
    });

    for (final (name, info) in [
      ('sales are off', _salesOff),
      ('the backend takes no codes', _codesOff),
      ('the device has Premium', _premium),
    ]) {
      testWidgets('no key pill when $name', (tester) async {
        await tester.pumpWidget(_bar(_FixedBilling(info)));
        await tester.pump();
        expect(_keyPill, findsNothing);
      });
    }

    testWidgets('a TV gets the key pill, the copy from Google Play too, '
        'which is offered nothing on a TV', (tester) async {
      FormFactor.isTvForTest = true;
      for (final signed in [false, true]) {
        await tester.pumpWidget(_bar(_FixedBilling(_on, googleSigned: signed)));
        await tester.pump();
        expect(_keyPill, findsOneWidget, reason: 'signed: $signed');
        expect(find.text('Premium'), findsNothing);
      }
    });

    testWidgets('no pill on a TV that takes no codes', (tester) async {
      FormFactor.isTvForTest = true;
      await tester.pumpWidget(_bar(_FixedBilling(_codesOff)));
      await tester.pump();
      expect(_keyPill, findsNothing);
    });

    testWidgets("Google Play's copy gets the key pill when the backend "
        'turns the Premium pill off', (tester) async {
      const noChip = BillingInfo(
        enabled: true,
        plans: [_playPlan],
        rails: Rails(googlePlay: true, codes: true),
        upsell: Upsell(surfaces: {UpsellSurface.limitSheet}),
      );
      await tester.pumpWidget(_bar(_FixedBilling(noChip, googleSigned: true)));
      await tester.pump();
      expect(_keyPill, findsOneWidget);
    });
  });

  group('the limit sheet', () {
    Future<void> open(WidgetTester tester, BillingState billing) async {
      await tester.pumpWidget(_sheetOpener(billing));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('a copy offered nothing gets "I have a Premium key", which '
        'opens the code box', (tester) async {
      await open(tester, _FixedBilling(_on));

      expect(_haveKey, findsOneWidget);
      expect(find.text('I have a Premium key'), findsOneWidget);
      expect(find.byKey(const Key('limit-sheet-premium')), findsNothing);
      await tester.tap(_haveKey);
      await tester.pumpAndSettle();
      expect(find.text("Today's data is used up"), findsNothing);
      expect(_dialog, findsOneWidget);
    });

    testWidgets("Google Play's copy gets it under Get unlimited", (
      tester,
    ) async {
      await open(tester, _FixedBilling(_on, googleSigned: true));

      final premium = find.text('Get unlimited');
      expect(premium, findsOneWidget);
      expect(_haveKey, findsOneWidget);
      expect(
        tester.getTopLeft(premium).dy,
        lessThan(tester.getTopLeft(_haveKey).dy),
      );
      await _done(tester);
    });

    testWidgets('no key row when the backend takes no codes', (tester) async {
      await open(tester, _FixedBilling(_codesOff));
      expect(find.text("Today's data is used up"), findsOneWidget);
      expect(_haveKey, findsNothing);
    });

    testWidgets('no key row while sales are off', (tester) async {
      await open(tester, _FixedBilling(_salesOff));
      expect(_haveKey, findsNothing);
    });
  });

  group('the Premium screen', () {
    testWidgets('puts Enter a code first, above the plans', (tester) async {
      await tester.pumpWidget(
        _app(
          _FixedBilling(
            _on,
            googleSigned: true,
            products: const [
              PlayProduct(
                productId: 'premium',
                basePlanId: 'p30',
                price: 'EUR 4,99',
              ),
            ],
          ),
          const PremiumScreen(),
        ),
      );
      await tester.pump();

      final code = find.byKey(PremiumScreen.codeButtonKey);
      expect(code, findsOneWidget);
      expect(find.text('Enter a code'), findsOneWidget);
      expect(
        tester.getTopLeft(code).dy,
        lessThan(tester.getTopLeft(find.byType(PremiumTermChips)).dy),
      );
    });
  });
}
