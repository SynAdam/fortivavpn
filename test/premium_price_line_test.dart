import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/form_factor.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/premium_picker.dart';
import 'package:fortiva_vpn/screens/premium_screen.dart';
import 'package:fortiva_vpn/services/play_billing.dart';
import 'package:fortiva_vpn/utils/number_localizer.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/premium_page.dart';

/// The panel of a plan with a first-period offer opens with the price of
/// Premium: "Premium costs $19.99 a month.", the plan's own price as
/// Google Play writes it, in bold and never struck through. Since
/// 2026-12-21 the page says plainly what Premium costs, and that the 90%
/// off is for the first period only.
///
/// The line shows with the savings switch on and off, because it is the
/// price and not a saving. It does not show without an offer, where the
/// large price is the plan's own price already, nor for a Google Play
/// subscriber, who sees no price at all.

/// Play's prices for the four plans, each with an offer for its first
/// period. Test values, in the shape Play sends them.
List<PlayProduct> _offers({
  String currency = 'USD',
  String Function(String amount) write = _dollars,
}) {
  PlayProduct product(
    String base,
    String amount,
    int micros,
    String period,
    String offer,
    int offerMicros,
  ) => PlayProduct(
    productId: 'premium',
    basePlanId: base,
    price: write(amount),
    priceMicros: micros,
    currencyCode: currency,
    renews: true,
    billingPeriod: period,
    intro: PlayIntro(
      price: write(offer),
      priceMicros: offerMicros,
      currencyCode: currency,
      billingPeriod: period,
      // floor(100 x (1 - offer / plan)) from the micros, as
      // GooglePlayBilling works it out: 90 for each plan here.
      savingsPercent: 100 - (offerMicros * 100 / micros).ceil(),
    ),
  );
  return [
    product('p1', '19.99', 19990000, 'P1M', '1.99', 1990000),
    product('p3', '36.99', 36990000, 'P3M', '3.69', 3690000),
    product('p6', '68.99', 68990000, 'P6M', '6.89', 6890000),
    product('p12', '129.99', 129990000, 'P1Y', '12.99', 12990000),
  ];
}

String _dollars(String amount) => '\$$amount';

/// The first line of the panel, as the screen wrote it.
String? _line(WidgetTester tester) {
  final found = find.byKey(PremiumPricePanel.baseKey);
  if (found.evaluate().isEmpty) return null;
  return tester.widget<Text>(found).data;
}

Future<void> _select(WidgetTester tester, String count, String lang) async {
  await tester.tap(premiumChip(NumberLocalizer.localizeForLocale(count, lang)));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadPremiumFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // Each plan: the line, the offer's words and today's price under it.
  const english = [
    ('1', r'Premium costs $19.99 a month.', 'First month only', r'$1.99'),
    (
      '3',
      r'Premium costs $36.99 every 3 months.',
      'First 3 months only',
      r'$3.69',
    ),
    (
      '6',
      r'Premium costs $68.99 every 6 months.',
      'First 6 months only',
      r'$6.89',
    ),
    ('12', r'Premium costs $129.99 a year.', 'First year only', r'$12.99'),
  ];

  for (final savings in [true, false]) {
    testWidgets('each plan\'s panel opens with Play\'s own price of that '
        'plan as the price of Premium, bold and not struck (savings '
        '${savings ? 'on' : 'off'})', (tester) async {
      premiumScreenSize(tester, const Size(412, 915));
      await tester.pumpWidget(
        premiumApp(
          PremiumTestBilling(
            premiumSale(showSavings: savings),
            products: _offers(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final (count, line, only, today) in english) {
        await _select(tester, count, 'en');
        expect(_line(tester), line, reason: count);
        final text = tester.widget<Text>(find.byKey(PremiumPricePanel.baseKey));
        expect(text.style!.fontWeight, FontWeight.w700, reason: count);
        expect(
          text.style!.decoration ?? TextDecoration.none,
          TextDecoration.none,
          reason: count,
        );
        // The first thing in the panel, above the offer's words and the
        // large price, which stays the offer's.
        final top = tester.getRect(find.byKey(PremiumPricePanel.baseKey));
        final panel = tester.getRect(find.byKey(PremiumPricePanel.panelKey));
        expect(top.top - panel.top, lessThan(20), reason: count);
        expect(
          top.bottom,
          lessThanOrEqualTo(tester.getRect(find.text(only)).top),
          reason: count,
        );
        expect(
          tester.widget<Text>(find.byKey(PremiumPricePanel.priceKey)).data,
          today,
          reason: count,
        );
        // The struck price and the percent follow the switch, as before.
        expect(
          find.byKey(PremiumPricePanel.struckKey),
          savings ? findsOneWidget : findsNothing,
          reason: count,
        );
        expect(
          find.textContaining('% off'),
          savings ? findsWidgets : findsNothing,
          reason: count,
        );
      }
    });
  }

  testWidgets('with the savings switch off there is no badge: the first '
      'period\'s words sit right under the large price and are read with it, '
      'not as the end of the price of Premium', (tester) async {
    final handle = tester.ensureSemantics();
    premiumScreenSize(tester, const Size(412, 915));
    await tester.pumpWidget(
      premiumApp(PremiumTestBilling(premiumSale(), products: _offers())),
    );
    await tester.pumpAndSettle();

    for (final (count, line, only, today) in english) {
      await _select(tester, count, 'en');
      final base = tester.getRect(find.byKey(PremiumPricePanel.baseKey));
      final words = tester.getRect(find.byKey(PremiumPricePanel.onlyKey));
      final price = tester.getRect(find.byKey(PremiumPricePanel.priceKey));
      expect(
        tester.widget<Text>(find.byKey(PremiumPricePanel.onlyKey)).data,
        only,
        reason: count,
      );
      // Right under the large price, at its start, with the large price
      // between them and the price of Premium.
      expect(price.top, greaterThan(base.bottom), reason: count);
      expect(words.top - price.bottom, inInclusiveRange(-1, 4), reason: count);
      expect(words.left, closeTo(price.left, 1), reason: count);
      expect(words.top - base.bottom, greaterThan(price.height), reason: count);

      final label = tester
          .getSemantics(find.byKey(PremiumPricePanel.panelKey))
          .getSemanticsData()
          .label;
      expect(label, startsWith('$line\n$only, $today\n'), reason: count);
    }
    handle.dispose();
  });

  testWidgets('with the savings switch on the first period\'s words stay '
      'beside the badge, above the large price', (tester) async {
    premiumScreenSize(tester, const Size(412, 915));
    await tester.pumpWidget(
      premiumApp(
        PremiumTestBilling(premiumSale(showSavings: true), products: _offers()),
      ),
    );
    await tester.pumpAndSettle();
    for (final (count, _, _, _) in english) {
      await _select(tester, count, 'en');
      final words = tester.getRect(find.byKey(PremiumPricePanel.onlyKey));
      final badge = tester.getRect(
        find.descendant(
          of: find.byKey(PremiumPricePanel.panelKey),
          matching: find.text('90% off'),
        ),
      );
      final price = tester.getRect(find.byKey(PremiumPricePanel.priceKey));
      expect(words.bottom, lessThanOrEqualTo(price.top), reason: count);
      expect(words.left, greaterThan(badge.right), reason: count);
    }
  });

  test('the line says the price, never "from", "only" or "regular"', () {
    final l10n = lookupS(const Locale('en'));
    for (final text in [
      for (final n in [1, 2, 3, 6, 12]) ...[
        l10n.premiumCostsDays(n, 'X'),
        l10n.premiumCostsWeeks(n, 'X'),
        l10n.premiumCostsMonths(n, 'X'),
        l10n.premiumCostsYears(n, 'X'),
      ],
    ]) {
      expect(text, startsWith('Premium costs X '));
      expect(text, isNot(matches(RegExp('from|only|regular|usual'))));
    }
  });

  testWidgets('no line without an offer: the large price is the plan\'s '
      'own price already', (tester) async {
    premiumScreenSize(tester, const Size(412, 915));
    await tester.pumpWidget(
      premiumApp(
        PremiumTestBilling(
          premiumSale(showSavings: true),
          products: premiumBases,
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final count in ['1', '3', '6', '12']) {
      await _select(tester, count, 'en');
      expect(_line(tester), isNull, reason: count);
      expect(find.textContaining('Premium costs'), findsNothing);
    }
  });

  testWidgets('a plan this buyer has no offer on shows no line, and the '
      'next plan with one does', (tester) async {
    premiumScreenSize(tester, const Size(412, 915));
    final offers = _offers();
    await tester.pumpWidget(
      premiumApp(
        PremiumTestBilling(
          premiumSale(plans: [premiumPlan1, premiumPlan12]),
          products: [
            offers.first,
            premiumProduct('p12', r'$129.99', 129990000, 'P1Y'),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_line(tester), r'Premium costs $19.99 a month.');
    await _select(tester, '12', 'en');
    expect(_line(tester), isNull);
    expect(
      tester.widget<Text>(find.byKey(PremiumPricePanel.priceKey)).data,
      r'$129.99',
    );
  });

  testWidgets('Premium on through Google Play: no line and no price', (
    tester,
  ) async {
    premiumScreenSize(tester, const Size(412, 915));
    await tester.pumpWidget(
      premiumApp(
        PremiumTestBilling(
          premiumSale(
            showSavings: true,
            premium: const Premium(
              active: true,
              plan: 'm1',
              source: 'google_play',
              autoRenewing: true,
            ),
          ),
          products: _offers(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(PremiumScreen.currentPlanKey), findsOneWidget);
    expect(find.byKey(PremiumPricePanel.baseKey), findsNothing);
    expect(find.textContaining('Premium costs'), findsNothing);
    expect(find.textContaining(r'$'), findsNothing);
  });

  testWidgets('the price is Play\'s, as Play writes it, in another '
      'currency and language', (tester) async {
    premiumScreenSize(tester, const Size(412, 915));
    String euros(String amount) => '${amount.replaceAll('.', ',')} €';
    await tester.pumpWidget(
      premiumApp(
        PremiumTestBilling(
          premiumSale(showSavings: true),
          products: _offers(currency: 'EUR', write: euros),
        ),
        locale: 'de',
      ),
    );
    await tester.pumpAndSettle();
    expect(_line(tester), 'Premium kostet 19,99 € pro Monat.');
    await _select(tester, '3', 'de');
    expect(_line(tester), 'Premium kostet 36,99 € alle 3 Monate.');
    await _select(tester, '12', 'de');
    expect(_line(tester), 'Premium kostet 129,99 € pro Jahr.');
  });

  testWidgets('another price from Play gives another line: the app holds '
      'no number of its own', (tester) async {
    premiumScreenSize(tester, const Size(412, 915));
    await tester.pumpWidget(
      premiumApp(
        PremiumTestBilling(
          premiumSale(plans: [premiumPlan1]),
          products: [
            PlayProduct(
              productId: 'premium',
              basePlanId: 'p1',
              price: 'TRY 449,99',
              priceMicros: 449990000,
              currencyCode: 'TRY',
              renews: true,
              billingPeriod: 'P1M',
              intro: const PlayIntro(
                price: 'TRY 44,99',
                priceMicros: 44990000,
                currencyCode: 'TRY',
                billingPeriod: 'P1M',
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_line(tester), 'Premium costs TRY 449,99 a month.');
  });

  testWidgets('a weekly plan and a free first week: the line still names '
      'the plan\'s own price and period', (tester) async {
    premiumScreenSize(tester, const Size(412, 915));
    await tester.pumpWidget(
      premiumApp(
        PremiumTestBilling(
          premiumSale(
            plans: [premiumTestPlan('w1', 7, 'pw')],
            showSavings: true,
          ),
          products: [
            premiumProduct(
              'pw',
              r'$4.99',
              4990000,
              'P1W',
              intro: const PlayIntro(
                price: 'Free',
                priceMicros: 0,
                billingPeriod: 'P1W',
                free: true,
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_line(tester), r'Premium costs $4.99 a week.');
    // A free week has no percent, so no badge: its words sit right under
    // "Free".
    final words = tester.getRect(find.byKey(PremiumPricePanel.onlyKey));
    final price = tester.getRect(find.byKey(PremiumPricePanel.priceKey));
    expect(words.top - price.bottom, inInclusiveRange(-1, 4));
  });

  for (final lang in ['fa', 'ar', 'ur']) {
    testWidgets('[$lang] right to left, the price stays in one piece, left '
        'to right, and the count takes the language\'s digits', (tester) async {
      premiumScreenSize(tester, const Size(412, 915));
      await tester.pumpWidget(
        premiumApp(
          PremiumTestBilling(premiumSale(), products: _offers()),
          locale: lang,
        ),
      );
      await tester.pumpAndSettle();
      for (final (count, price) in [('1', r'$19.99'), ('3', r'$36.99')]) {
        await _select(tester, count, lang);
        final line = _line(tester)!;
        expect(line, contains('\u2066$price\u2069'), reason: count);
        expect(price.allMatches(line), hasLength(1), reason: count);
        expect(
          line,
          contains(lookupS(Locale(lang)).premiumTitle),
          reason: 'the word for Premium the other texts use',
        );
        if (count == '3') {
          expect(line, contains(NumberLocalizer.localizeForLocale('3', lang)));
          expect(line.replaceAll(price, ''), isNot(contains('3')));
        }

        // As drawn: each character of the price right of the one before
        // it, on one line, with nothing between them.
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.byKey(PremiumPricePanel.baseKey),
            matching: find.byType(RichText),
          ),
        );
        final start = line.indexOf(price);
        final boxes = [
          for (var i = start; i < start + price.length; i++)
            paragraph
                .getBoxesForSelection(
                  TextSelection(baseOffset: i, extentOffset: i + 1),
                )
                .single,
        ];
        for (var i = 1; i < boxes.length; i++) {
          expect(boxes[i].top, boxes[0].top, reason: '$count: one line');
          expect(
            boxes[i].left,
            closeTo(boxes[i - 1].right, 0.5),
            reason: '$count: "${price[i]}" follows "${price[i - 1]}"',
          );
        }
      }
    });
  }

  for (final lang in ['en', 'de', 'ru']) {
    for (final savings in [true, false]) {
      testWidgets('[$lang] on Android TV the line opens the panel, whole, '
          'and Buy stays on the 960 x 540 screen for every plan (savings '
          '${savings ? 'on' : 'off'})', (tester) async {
        tester.view.physicalSize = const Size(960, 540);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        FormFactor.isTvForTest = true;
        addTearDown(() => FormFactor.isTvForTest = false);
        await tester.pumpWidget(
          premiumApp(
            PremiumTestBilling(
              premiumSale(
                showSavings: savings,
                campaignEndsAt: savings
                    ? DateTime.now().add(const Duration(days: 9))
                    : null,
              ),
              products: _offers(),
            ),
            locale: lang,
          ),
        );
        await tester.pumpAndSettle();
        for (final count in ['1', '3', '6', '12']) {
          await _select(tester, count, lang);
          expect(tester.takeException(), isNull);
          final why = '[$lang] $count';
          final line = find.byKey(PremiumPricePanel.baseKey);
          expect(line, findsOneWidget, reason: why);
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: line, matching: find.byType(RichText)),
          );
          expect(paragraph.didExceedMaxLines, isFalse, reason: why);
          final rect = tester.getRect(line);
          final panel = tester.getRect(find.byKey(PremiumPricePanel.panelKey));
          expect(rect.left, greaterThanOrEqualTo(panel.left), reason: why);
          expect(rect.right, lessThanOrEqualTo(panel.right), reason: why);
          expect(
            rect.bottom,
            lessThanOrEqualTo(
              tester.getRect(find.byKey(PremiumPricePanel.priceKey)).top,
            ),
            reason: why,
          );
          final buy = tester.getRect(find.byKey(PremiumBuyButton.buttonKey));
          expect(buy.top, greaterThan(panel.bottom), reason: why);
          expect(buy.bottom, lessThanOrEqualTo(540), reason: why);
          // Nothing was scrolled to get there.
          for (final scrollable in tester.stateList<ScrollableState>(
            find.byType(Scrollable),
          )) {
            expect(scrollable.position.pixels, 0, reason: why);
          }
        }
      });
    }
  }

  test('every language says it with Play\'s price and Play\'s count, and '
      'no number, dash or other word of its own', () {
    final digit = RegExp(r'\p{Nd}', unicode: true);
    for (final lang in premiumLanguages) {
      final l10n = lookupS(Locale(lang));
      for (final n in [1, 2, 3, 4, 6, 11, 12]) {
        for (final text in [
          l10n.premiumCostsDays(n, 'X'),
          l10n.premiumCostsWeeks(n, 'X'),
          l10n.premiumCostsMonths(n, 'X'),
          l10n.premiumCostsYears(n, 'X'),
        ]) {
          final why = '[$lang] $n: $text';
          expect(text, contains('X'), reason: why);
          expect(text, contains(l10n.premiumTitle), reason: why);
          expect(
            digit.hasMatch(text.replaceAll('$n', '')),
            isFalse,
            reason: why,
          );
          expect(text, isNot(matches(RegExp('[\u2013\u2014]|--'))));
        }
      }
    }
  });
}
