import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/screens/premium_picker.dart';
import 'package:fortiva_vpn/screens/premium_screen.dart';
import 'package:fortiva_vpn/services/play_billing.dart';
import 'package:fortiva_vpn/utils/number_localizer.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/premium_page.dart';

/// On a small phone (360 x 640 with the status bar and the gesture bar)
/// the plans' chips, the whole price panel and Buy are on the first
/// screen, without scrolling, with the app's own fonts, whichever plan is
/// selected. The panel opens with the price of Premium ("Premium costs
/// $19.99 a month."), which every plan here has, because each has an
/// offer.
///
/// Two settings:
///
/// - Every switch on: four plans, the percent and the struck price, and an
///   offer's end date, so the panel is as tall as it gets. This holds in
///   the languages listed in [_everySwitch]. In Uzbek the percent tabs
///   need the chips in two columns, and the panel does not fit.
/// - The launch setting: the percent on, no end date (the first-period
///   offer has none), and the 1 and 12 month plans, the 12 month one
///   selected on open, as the backend sends them until the 3 and 6 month
///   plans are on. This holds in every language with a font in the test.
///
/// Chinese, Japanese and Korean are left out: their font is the phone's,
/// which a widget test does not have.
const _everySwitch = [
  'ar',
  'bn',
  'de',
  'en',
  'es',
  'fa',
  'fr',
  'hi',
  'id',
  'pt',
  'ru',
  'tr',
  'uk',
  'ur',
  'vi',
];

const _withFonts = [..._everySwitch, 'uz'];

const _nb = '\u00A0';

/// Play's prices in local currencies whose strings are long, as Play writes
/// them, each plan with an offer of about 90% off: (plan, offer) for the 1,
/// 3, 6 and 12 month plans. Test values. At its full size the price of
/// Premium takes two lines on a 360 wide phone for the 3 and 6 month plans
/// in each of these.
const _longPrices = {
  'uk': (
    'UAH',
    [
      ('849,99$_nbгрн', '84,99$_nbгрн'),
      ('2${_nb}199,99$_nbгрн', '219,99$_nbгрн'),
      ('3${_nb}999,99$_nbгрн', '399,99$_nbгрн'),
      ('6${_nb}999,99$_nbгрн', '699,99$_nbгрн'),
    ],
  ),
  'id': (
    'IDR',
    [
      ('Rp${_nb}149.000', 'Rp${_nb}14.900'),
      ('Rp${_nb}899.000', 'Rp${_nb}89.000'),
      ('Rp${_nb}1.699.000', 'Rp${_nb}169.000'),
      ('Rp${_nb}2.499.000', 'Rp${_nb}249.000'),
    ],
  ),
  'ur': (
    'PKR',
    [
      ('Rs${_nb}2,900.00', 'Rs${_nb}290.00'),
      ('Rs${_nb}14,900.00', 'Rs${_nb}1,490.00'),
      ('Rs${_nb}27,900.00', 'Rs${_nb}2,790.00'),
      ('Rs${_nb}29,900.00', 'Rs${_nb}2,990.00'),
    ],
  ),
  'es': (
    'COP',
    [
      ('COP${_nb}39.900,00', 'COP${_nb}3.990,00'),
      ('COP${_nb}219.900,00', 'COP${_nb}21.990,00'),
      ('COP${_nb}399.900,00', 'COP${_nb}39.990,00'),
      ('COP${_nb}499.900,00', 'COP${_nb}49.990,00'),
    ],
  ),
  'ru': (
    'KZT',
    [
      ('3${_nb}990,00$_nb₸', '399,00$_nb₸'),
      ('9${_nb}990,00$_nb₸', '999,00$_nb₸'),
      ('17${_nb}990,00$_nb₸', '1${_nb}799,00$_nb₸'),
      ('29${_nb}990,00$_nb₸', '2${_nb}999,00$_nb₸'),
    ],
  ),
  'pt': (
    'BRL',
    [
      ('R\$${_nb}99,90', 'R\$${_nb}9,99'),
      ('R\$${_nb}189,90', 'R\$${_nb}18,99'),
      ('R\$${_nb}349,90', 'R\$${_nb}34,99'),
      ('R\$${_nb}649,90', 'R\$${_nb}64,99'),
    ],
  ),
};

/// [_longPrices] as Play's products. The micros only set the percent, so
/// each offer is 90% off.
List<PlayProduct> _longOffers(String currency, List<(String, String)> p) => [
  for (final (i, (base, period)) in const [
    ('p1', 'P1M'),
    ('p3', 'P3M'),
    ('p6', 'P6M'),
    ('p12', 'P1Y'),
  ].indexed)
    PlayProduct(
      productId: 'premium',
      basePlanId: base,
      price: p[i].$1,
      priceMicros: 100000000,
      currencyCode: currency,
      renews: true,
      billingPeriod: period,
      intro: PlayIntro(
        price: p[i].$2,
        priceMicros: 10000000,
        currencyCode: currency,
        billingPeriod: period,
        savingsPercent: 90,
      ),
    ),
];

Future<void> _expectFits(
  WidgetTester tester,
  String lang,
  List<String> counts,
) async {
  expect(tester.takeException(), isNull);
  const screen = Rect.fromLTWH(0, 0, 360, 640);
  for (final count in counts) {
    await tester.tap(
      premiumChip(NumberLocalizer.localizeForLocale(count, lang)),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final buy = tester.getRect(find.byKey(PremiumBuyButton.buttonKey));
    // The bar's solid part starts under its fade.
    final barTop =
        tester.getRect(find.byType(PremiumBuyBar)).top + PremiumBuyBar.fade;
    expect(buy.bottom, lessThanOrEqualTo(640 - 24), reason: count);
    final chips = tester.getRect(find.byType(PremiumTermChips));
    expect(chips.top, greaterThanOrEqualTo(24 + 56), reason: count);
    expect(chips.bottom, lessThanOrEqualTo(barTop), reason: count);
    final panel = tester.getRect(find.byKey(PremiumPricePanel.panelKey));
    expect(screen.contains(panel.topLeft), isTrue, reason: count);
    // Measured with the price of Premium at the top of the panel.
    expect(find.byKey(PremiumPricePanel.baseKey), findsOneWidget);
    expect(
      panel.bottom,
      lessThanOrEqualTo(barTop),
      reason:
          '[$lang] the $count month panel ends at ${panel.bottom}, '
          'the bar starts at $barTop',
    );
    // Nothing was scrolled to get here.
    final list = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(PremiumScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(list.position.pixels, 0);
  }
}

void main() {
  setUpAll(loadPremiumFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final lang in _everySwitch) {
    testWidgets('[$lang] chips, panel and Buy fit on 360 x 640 with every '
        'switch on', (tester) async {
      premiumScreenSize(tester, const Size(360, 640));
      final billing = PremiumTestBilling(
        premiumSale(
          showSavings: true,
          campaignEndsAt: DateTime.now().add(const Duration(days: 9)),
        ),
        products: premiumOffers,
      );
      await tester.pumpWidget(premiumApp(billing, locale: lang));
      await tester.pumpAndSettle();
      await _expectFits(tester, lang, ['1', '3', '6', '12']);
    });
  }

  for (final MapEntry(key: lang, value: (currency, prices))
      in _longPrices.entries) {
    testWidgets('[$lang] with a long local price the price of Premium stays '
        'whole on one line on 360 x 640, so it costs the panel no more than '
        'with dollars', (tester) async {
      premiumScreenSize(tester, const Size(360, 640));
      await tester.pumpWidget(
        premiumApp(
          PremiumTestBilling(
            premiumSale(showSavings: true),
            products: _longOffers(currency, prices),
          ),
          locale: lang,
        ),
      );
      await tester.pumpAndSettle();
      for (final (i, count) in ['1', '3', '6', '12'].indexed) {
        await tester.tap(
          premiumChip(NumberLocalizer.localizeForLocale(count, lang)),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final found = find.byKey(PremiumPricePanel.baseKey);
        final line = tester.widget<Text>(found).data!;
        expect(line, contains(prices[i].$1), reason: count);
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: found, matching: find.byType(RichText)),
        );
        expect(paragraph.didExceedMaxLines, isFalse, reason: count);
        // Every character on the first line.
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: line.length),
        );
        expect(
          boxes.map((b) => b.top).toSet(),
          hasLength(1),
          reason: '[$lang] $count: "$line" takes more than one line',
        );
        // Drawn whole inside the panel, and never smaller than the floor.
        final drawn = tester.getRect(found);
        final panel = tester.getRect(find.byKey(PremiumPricePanel.panelKey));
        expect(drawn.left, greaterThanOrEqualTo(panel.left), reason: count);
        expect(drawn.right, lessThanOrEqualTo(panel.right), reason: count);
        expect(
          drawn.width / paragraph.size.width,
          greaterThanOrEqualTo(PremiumPricePanel.baseMinScale - 0.001),
          reason: count,
        );
      }
    });
  }

  // Where Buy fits with these prices, the line does not push the panel
  // under it: the launch setting in every language above, and every plan
  // in Portuguese. With the 3 and 6 month plans, the struck price and the
  // first period's words of the other currencies take a row of their own
  // and the panel ends under the bar with or without the line.
  for (final MapEntry(key: lang, value: (currency, prices))
      in _longPrices.entries) {
    testWidgets('[$lang] with a long local price, chips, panel and Buy fit '
        'on 360 x 640 with the launch setting', (tester) async {
      premiumScreenSize(tester, const Size(360, 640));
      final billing = PremiumTestBilling(
        premiumSale(
          plans: [
            premiumPlan1,
            const Plan(
              code: 'm12',
              days: 365,
              google: PlayProductRef(productId: 'premium', basePlanId: 'p12'),
              highlight: true,
            ),
          ],
          showSavings: true,
        ),
        products: _longOffers(currency, prices),
      );
      await tester.pumpWidget(premiumApp(billing, locale: lang));
      await tester.pumpAndSettle();
      await _expectFits(tester, lang, ['12', '1']);
    });
  }

  testWidgets('[pt] with a long local price, chips, panel and Buy fit on '
      '360 x 640 for every plan', (tester) async {
    premiumScreenSize(tester, const Size(360, 640));
    final (currency, prices) = _longPrices['pt']!;
    await tester.pumpWidget(
      premiumApp(
        PremiumTestBilling(
          premiumSale(showSavings: true),
          products: _longOffers(currency, prices),
        ),
        locale: 'pt',
      ),
    );
    await tester.pumpAndSettle();
    await _expectFits(tester, 'pt', ['1', '3', '6', '12']);
  });

  for (final lang in _withFonts) {
    testWidgets('[$lang] chips, panel and Buy fit on 360 x 640 with the '
        'launch setting', (tester) async {
      premiumScreenSize(tester, const Size(360, 640));
      final billing = PremiumTestBilling(
        premiumSale(
          plans: [
            premiumPlan1,
            const Plan(
              code: 'm12',
              days: 365,
              google: PlayProductRef(productId: 'premium', basePlanId: 'p12'),
              highlight: true,
            ),
          ],
          showSavings: true,
        ),
        products: premiumOffers,
      );
      await tester.pumpWidget(premiumApp(billing, locale: lang));
      await tester.pumpAndSettle();
      await _expectFits(tester, lang, ['12', '1']);
    });
  }
}
