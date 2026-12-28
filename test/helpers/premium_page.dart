import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/billing_service.dart';
import 'package:fortiva_vpn/core/state/billing_state.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/premium_picker.dart';
import 'package:fortiva_vpn/screens/premium_screen.dart';
import 'package:fortiva_vpn/services/play_billing.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'app_theme.dart';

// What the Premium page tests share: four plans of one Play subscription,
// Play's prices for them with and without an offer, billing that never
// loads anything, and the app around the screen. Every price, percent and
// length is a test value, as Play and the backend would send them.

/// The fonts the app ships, for tests that measure text: Inter, Vazirmatn
/// for Persian, Arabic and Urdu, Noto Sans Devanagari for Hindi and Noto
/// Sans Bengali for Bengali.
/// Chinese, Japanese and Korean use the phone's own font, which a widget
/// test does not have, so their widths are the test font's.
Future<void> loadPremiumFonts() async {
  Future<ByteData> bytes(String path) async =>
      ByteData.sublistView(await File(path).readAsBytes());
  for (final (family, weights) in [
    ('Inter', ['Regular', 'Medium', 'SemiBold', 'Bold']),
    ('Vazirmatn', ['Regular', 'Medium', 'SemiBold', 'Bold']),
    ('NotoSansDevanagari', ['Variable']),
    ('NotoSansBengali', ['Variable']),
  ]) {
    final loader = FontLoader(family);
    for (final weight in weights) {
      loader.addFont(bytes('assets/fonts/$family/$family-$weight.ttf'));
    }
    await loader.load();
  }
}

/// The 19 languages of the app.
const premiumLanguages = [
  'ar',
  'bn',
  'de',
  'en',
  'es',
  'fa',
  'fr',
  'hi',
  'id',
  'ja',
  'ko',
  'pt',
  'ru',
  'tr',
  'uk',
  'ur',
  'uz',
  'vi',
  'zh',
];

Plan premiumTestPlan(String code, int days, String base) => Plan(
  code: code,
  days: days,
  google: PlayProductRef(productId: 'premium', basePlanId: base),
);

final premiumPlan1 = premiumTestPlan('m1', 30, 'p1');
final premiumPlan3 = premiumTestPlan('m3', 90, 'p3');
final premiumPlan6 = premiumTestPlan('m6', 180, 'p6');
final premiumPlan12 = premiumTestPlan('m12', 365, 'p12');
final premiumPlans = [premiumPlan1, premiumPlan3, premiumPlan6, premiumPlan12];

PlayProduct premiumProduct(
  String base,
  String price,
  int micros,
  String period, {
  PlayIntro? intro,
}) => PlayProduct(
  productId: 'premium',
  basePlanId: base,
  price: price,
  priceMicros: micros,
  currencyCode: 'USD',
  renews: true,
  billingPeriod: period,
  intro: intro,
);

PlayIntro premiumIntro(
  String price,
  int micros,
  String period, {
  int? savings,
  int cycles = 1,
}) => PlayIntro(
  price: price,
  priceMicros: micros,
  currencyCode: 'USD',
  billingPeriod: period,
  cycles: cycles,
  savingsPercent: savings,
);

/// Each plan with an offer for its first period, tagged to show its
/// saving: the percent is floor(100 x (1 - offer / plan)) from the micros,
/// as GooglePlayBilling works it out.
final premiumOffers = [
  premiumProduct(
    'p1',
    r'$19.99',
    19990000,
    'P1M',
    intro: premiumIntro(r'$1.99', 1990000, 'P1M', savings: 90),
  ),
  premiumProduct(
    'p3',
    r'$49.99',
    49990000,
    'P3M',
    intro: premiumIntro(r'$7.99', 7990000, 'P3M', savings: 84),
  ),
  premiumProduct(
    'p6',
    r'$89.99',
    89990000,
    'P6M',
    intro: premiumIntro(r'$14.99', 14990000, 'P6M', savings: 83),
  ),
  premiumProduct(
    'p12',
    r'$149.99',
    149990000,
    'P1Y',
    intro: premiumIntro(r'$22.99', 22990000, 'P1Y', savings: 84),
  ),
];

/// Each plan at its own price, with no offer.
final premiumBases = [
  premiumProduct('p1', r'$4.99', 4990000, 'P1M'),
  premiumProduct('p3', r'$12.99', 12990000, 'P3M'),
  premiumProduct('p6', r'$23.99', 23990000, 'P6M'),
  premiumProduct('p12', r'$39.99', 39990000, 'P1Y'),
];

BillingInfo premiumSale({
  List<Plan>? plans,
  bool showSavings = false,
  DateTime? campaignEndsAt,
  Premium premium = Premium.none,
  Rails rails = const Rails(googlePlay: true, codes: true),
}) => BillingInfo(
  enabled: true,
  premium: premium,
  plans: plans ?? premiumPlans,
  rails: rails,
  showSavings: showSavings,
  campaignEndsAt: campaignEndsAt,
);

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

/// Billing with a fixed answer that never loads anything. A Buy tap is
/// recorded in [bought] and starts a purchase that runs until [setBusy]
/// ends it. With [loading], Play's prices are on their way.
class PremiumTestBilling extends BillingState {
  PremiumTestBilling(
    BillingInfo info, {
    List<PlayProduct> products = const [],
    Set<String> owned = const {},
    bool googleSigned = true,
    this.loading = false,
  }) : super(
         service: BillingService(
           client: ApiClient.forTest(
             direct: MockClient((_) async => throw http.ClientException('no')),
           ),
         ),
         playBilling: () => _IdlePlay(),
         deviceId: () async => 'DEV-1',
       ) {
    adoptForTest(
      info,
      products: products,
      owned: owned,
      googleSigned: googleSigned,
    );
    adoptWorkedForTest();
  }

  bool loading;
  bool _busy = false;
  final bought = <String>[];

  @override
  bool get playLoading => loading;

  @override
  bool get playBusy => _busy;

  @override
  Future<bool> buyOnPlay(Plan plan) async {
    if (_busy) return false;
    bought.add(plan.code);
    setBusy(true);
    return true;
  }

  void setBusy(bool busy) {
    _busy = busy;
    notifyListeners();
  }

  @override
  Future<void> refresh() async {}
}

class _FakeDedicated extends DedicatedState {
  @override
  Future<void> refresh({bool? viaTunnel}) async {}
}

/// The Premium screen in the app's theme for [locale], opened over another
/// page so it has a back button, as in the app.
Widget premiumApp(
  BillingState billing, {
  String locale = 'en',
  PremiumSource source = PremiumSource.settings,
}) => MultiProvider(
  providers: [
    ChangeNotifierProvider<BillingState>.value(value: billing),
    ChangeNotifierProvider<DedicatedState>.value(value: _FakeDedicated()),
  ],
  child: MaterialApp(
    localizationsDelegates: S.localizationsDelegates,
    supportedLocales: S.supportedLocales,
    locale: Locale(locale),
    theme: appThemeFor(Locale(locale)),
    initialRoute: '/premium',
    routes: {
      '/': (_) => const Scaffold(),
      '/premium': (_) => PremiumScreen(source: source),
    },
  ),
);

/// A phone screen of [size] with the system bars' room.
void premiumScreenSize(
  WidgetTester tester,
  Size size, {
  double top = 24,
  double bottom = 24,
  double textScale = 1,
}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = FakeViewPadding(top: top, bottom: bottom);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

/// The numbers on the plans' chips, in the order they are built.
List<String> premiumChipCounts(WidgetTester tester) => [
  for (final w in tester.widgetList<Text>(
    find.byKey(PremiumTermChipKeys.count),
  ))
    w.data!,
];

/// The words on Buy.
String shownBuyLabel(WidgetTester tester) => tester
    .widget<Text>(
      find.descendant(
        of: find.byKey(PremiumBuyButton.buttonKey),
        matching: find.byType(Text),
      ),
    )
    .data!;

/// The chip with [count] on it, edge included.
Finder premiumChip(String count) =>
    find.ancestor(of: find.text(count), matching: find.byType(Material)).first;
