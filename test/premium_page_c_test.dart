import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/design_system.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/screens/premium_picker.dart';
import 'package:fortiva_vpn/screens/premium_screen.dart';
import 'package:fortiva_vpn/services/play_billing.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/premium_page.dart';

/// The Premium page on Android: one chip per plan Google Play prices, one
/// panel with the selected plan's terms, and one Buy pinned under the
/// page. Each state of the page, and the backend's switches: which plan
/// is selected on open, whether a percent and a struck price may show, and
/// when the offer ends.

/// The WCAG contrast of two colors.
double _contrast(Color a, Color b) {
  double linear(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  double lum(Color c) =>
      0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b);
  final la = lum(a);
  final lb = lum(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// The border of the chip with [count] on it.
Border _chipBorder(WidgetTester tester, String count) {
  final ink = tester.widget<Ink>(
    find.ancestor(of: find.text(count), matching: find.byType(Ink)).first,
  );
  return (ink.decoration! as BoxDecoration).border! as Border;
}

/// Google Play's answer for the 1 and 12 month plans, each with a
/// first-period offer tagged only `in-app`, as the live offers are: no
/// `show-savings` tag. Test prices.
List<PlayProduct> _playWithInAppOffers() {
  PricingPhaseWrapper phase(
    String price,
    int micros,
    String period, {
    RecurrenceMode mode = RecurrenceMode.infiniteRecurring,
    int cycles = 0,
  }) => PricingPhaseWrapper(
    billingCycleCount: cycles,
    billingPeriod: period,
    formattedPrice: price,
    priceAmountMicros: micros,
    priceCurrencyCode: 'USD',
    recurrenceMode: mode,
  );
  SubscriptionOfferDetailsWrapper base(String id, PricingPhaseWrapper p) =>
      SubscriptionOfferDetailsWrapper(
        basePlanId: id,
        offerTags: const [],
        offerIdToken: 'token-$id',
        pricingPhases: [p],
      );
  SubscriptionOfferDetailsWrapper offer(
    String id,
    PricingPhaseWrapper first,
    PricingPhaseWrapper plan,
  ) => SubscriptionOfferDetailsWrapper(
    basePlanId: id,
    offerId: 'first-period',
    offerTags: const [PlayIntro.appTag],
    offerIdToken: 'token-$id-first',
    pricingPhases: [first, plan],
  );
  final monthly = phase(r'$19.99', 19990000, 'P1M');
  final yearly = phase(r'$129.99', 129990000, 'P1Y');
  return GooglePlayBilling.productsFrom(
    GooglePlayProductDetails.fromProductDetails(
      ProductDetailsWrapper(
        description: 'Premium',
        name: 'Premium',
        productId: 'premium',
        productType: ProductType.subs,
        title: 'Premium',
        subscriptionOfferDetails: [
          base('p1', monthly),
          offer(
            'p1',
            phase(
              r'$1.99',
              1990000,
              'P1M',
              mode: RecurrenceMode.finiteRecurring,
              cycles: 1,
            ),
            monthly,
          ),
          base('p12', yearly),
          offer(
            'p12',
            phase(
              r'$12.99',
              12990000,
              'P1Y',
              mode: RecurrenceMode.finiteRecurring,
              cycles: 1,
            ),
            yearly,
          ),
        ],
      ),
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('offers with the savings switch on', () {
    testWidgets('each chip and the panel show the percent with its word, '
        'the plan\'s own price struck through, and the price a month '
        'rounded up', (tester) async {
      premiumScreenSize(tester, const Size(412, 915));
      final billing = PremiumTestBilling(
        premiumSale(
          plans: [
            premiumPlan1,
            premiumPlan3,
            premiumPlan6,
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
      await tester.pumpWidget(premiumApp(billing));
      await tester.pumpAndSettle();

      expect(premiumChipCounts(tester), ['1', '3', '6', '12']);
      // The backend marks the 12 month plan: it is selected on open.
      expect(shownBuyLabel(tester), r'Buy 12 months for $22.99');
      expect(find.text('90% off'), findsOneWidget);
      expect(find.text('83% off'), findsOneWidget);
      // On the 3 and 12 month chips, and the panel's badge.
      expect(find.text('84% off'), findsNWidgets(3));
      expect(find.textContaining('%'), findsNWidgets(5));
      expect(find.text('First year only'), findsOneWidget);
      final struck = tester.widget<Text>(
        find.byKey(PremiumPricePanel.struckKey),
      );
      expect(struck.data, r'$149.99');
      expect(struck.style!.decoration, TextDecoration.lineThrough);
      // 22.99 / 12 = 1.9158, rounded up.
      expect(find.text(r'$1.92 per month'), findsOneWidget);
      // From the plans' own prices: 149.99 / 12 is the lowest a month.
      expect(find.byKey(const Key('premium-lowest-per-month')), findsOneWidget);
      expect(find.text('First year'), findsOneWidget);
      expect(find.text('After that, every year'), findsOneWidget);
      expect(find.text('Until you cancel'), findsOneWidget);
      expect(
        find.text(
          r'Then $149.99 every year. Renews automatically. '
          'Cancel anytime in Google Play.',
        ),
        findsOneWidget,
      );

      await tester.tap(premiumChip('3'));
      await tester.pumpAndSettle();
      expect(shownBuyLabel(tester), r'Buy 3 months for $7.99');
      // 7.99 / 3 = 2.6633, rounded up.
      expect(find.text(r'$2.67 per month'), findsOneWidget);
      // Not the plan with the lowest price a month.
      expect(find.byKey(const Key('premium-lowest-per-month')), findsNothing);

      await tester.tap(premiumChip('1'));
      await tester.pumpAndSettle();
      expect(shownBuyLabel(tester), r'Buy 1 month for $1.99');
      expect(find.byKey(PremiumPricePanel.perMonthKey), findsNothing);
      expect(find.text('First month only'), findsOneWidget);
    });

    testWidgets('the offer\'s end shows next to the percent', (tester) async {
      premiumScreenSize(tester, const Size(412, 915));
      final ends = DateTime.now().add(const Duration(days: 9));
      await tester.pumpWidget(
        premiumApp(
          PremiumTestBilling(
            premiumSale(showSavings: true, campaignEndsAt: ends),
            products: premiumOffers,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Offer ends '), findsOneWidget);
    });
  });

  group('Play\'s offers with only the in-app tag', () {
    // The offers on Google Play carry no show-savings tag. The percent is
    // worked out from Play's micros, and the backend's switch alone
    // decides whether it shows.
    testWidgets('with the savings switch on: the percent and the struck '
        'renewal price', (tester) async {
      premiumScreenSize(tester, const Size(412, 915));
      await tester.pumpWidget(
        premiumApp(
          PremiumTestBilling(
            premiumSale(
              plans: [premiumPlan1, premiumPlan12],
              showSavings: true,
            ),
            products: _playWithInAppOffers(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1.99 of 19.99 and 12.99 of 129.99 are both 90% off, rounded down:
      // on each chip's tab and on the panel's badge.
      expect(find.text('90% off'), findsNWidgets(3));
      final struck = tester.widget<Text>(
        find.byKey(PremiumPricePanel.struckKey),
      );
      expect(struck.data, r'$19.99');
      expect(struck.style!.decoration, TextDecoration.lineThrough);

      await tester.tap(premiumChip('12'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(PremiumPricePanel.struckKey)).data,
        r'$129.99',
      );
      expect(shownBuyLabel(tester), r'Buy 12 months for $12.99');
    });

    testWidgets('with the savings switch off: no percent and nothing struck '
        'through', (tester) async {
      premiumScreenSize(tester, const Size(412, 915));
      await tester.pumpWidget(
        premiumApp(
          PremiumTestBilling(
            premiumSale(plans: [premiumPlan1, premiumPlan12]),
            products: _playWithInAppOffers(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('%'), findsNothing);
      expect(find.byKey(PremiumPricePanel.struckKey), findsNothing);
      expect(find.byType(PremiumPercentTab), findsNothing);
      expect(find.text('First month only'), findsOneWidget);
      expect(
        find.text(
          r'Then $19.99 every month. Renews automatically. '
          'Cancel anytime in Google Play.',
        ),
        findsOneWidget,
      );
    });
  });

  group('offers with the savings switch off', () {
    testWidgets('no percent and nothing struck through, but the first '
        'period\'s words, the price and the timeline', (tester) async {
      premiumScreenSize(tester, const Size(412, 915));
      await tester.pumpWidget(
        premiumApp(
          PremiumTestBilling(
            premiumSale(
              campaignEndsAt: DateTime.now().add(const Duration(days: 9)),
            ),
            products: premiumOffers,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('%'), findsNothing);
      expect(find.textContaining('Offer ends'), findsNothing);
      expect(find.byKey(PremiumPricePanel.struckKey), findsNothing);
      expect(find.byType(PremiumPercentTab), findsNothing);
      // The shortest plan is selected: its length and today's price.
      expect(shownBuyLabel(tester), r'Buy 1 month for $1.99');
      expect(find.text('First month only'), findsOneWidget);
      expect(find.text('First month'), findsOneWidget);
      expect(find.text('After that, every month'), findsOneWidget);
      // The chip, the panel's price and the timeline's first row.
      expect(find.text(r'$1.99'), findsNWidgets(3));
      expect(
        find.text(
          r'Then $19.99 every month. Renews automatically. '
          'Cancel anytime in Google Play.',
        ),
        findsOneWidget,
      );
    });
  });

  group('no offers', () {
    testWidgets('each plan at its own price, how often it bills, the price '
        'a month, and the saving against monthly only with the switch on', (
      tester,
    ) async {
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
      expect(shownBuyLabel(tester), r'Buy 1 month for $4.99');
      expect(
        find.text('Billed every month. Renews automatically until you cancel.'),
        findsOneWidget,
      );
      expect(
        find.text('Renews every month. Cancel anytime in Google Play.'),
        findsOneWidget,
      );

      await tester.tap(premiumChip('6'));
      await tester.pumpAndSettle();
      // 6 x 4.99 = 29.94 against 23.99: 19.87% less.
      expect(find.text('19% less than paying monthly'), findsOneWidget);
      // 23.99 / 6 = 3.9983, rounded up.
      expect(find.text(r'$4.00 per month'), findsOneWidget);
      expect(find.byKey(PremiumPricePanel.struckKey), findsNothing);
      expect(find.byKey(const Key('premium-lowest-per-month')), findsNothing);

      await tester.tap(premiumChip('12'));
      await tester.pumpAndSettle();
      expect(find.text('33% less than paying monthly'), findsOneWidget);
      expect(find.text(r'$3.34 per month'), findsOneWidget);
      expect(find.byKey(const Key('premium-lowest-per-month')), findsOneWidget);

      await tester.pumpWidget(
        premiumApp(PremiumTestBilling(premiumSale(), products: premiumBases)),
      );
      await tester.pumpAndSettle();
      await tester.tap(premiumChip('12'));
      await tester.pumpAndSettle();
      expect(find.textContaining('%'), findsNothing);
      // The price a month is not a saving: it stays.
      expect(find.text(r'$3.34 per month'), findsOneWidget);
    });

    testWidgets('two plans with the same price a month: no lowest tag', (
      tester,
    ) async {
      premiumScreenSize(tester, const Size(412, 915));
      await tester.pumpWidget(
        premiumApp(
          PremiumTestBilling(
            premiumSale(),
            products: [
              premiumProduct('p1', r'$4.99', 4990000, 'P1M'),
              premiumProduct('p6', r'$23.94', 23940000, 'P6M'),
              premiumProduct('p12', r'$47.88', 47880000, 'P1Y'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final count in ['6', '12']) {
        await tester.tap(premiumChip(count));
        await tester.pumpAndSettle();
        expect(find.text(r'$3.99 per month'), findsOneWidget);
        expect(find.byKey(const Key('premium-lowest-per-month')), findsNothing);
      }
    });
  });

  group('how many plans', () {
    testWidgets('two plans share one row, at equal widths', (tester) async {
      premiumScreenSize(tester, const Size(360, 800));
      await tester.pumpWidget(
        premiumApp(
          PremiumTestBilling(
            premiumSale(plans: [premiumPlan1, premiumPlan12]),
            products: premiumOffers,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(premiumChipCounts(tester), ['1', '12']);
      final one = tester.getRect(premiumChip('1'));
      final twelve = tester.getRect(premiumChip('12'));
      expect(one.top, twelve.top);
      expect(one.height, twelve.height);
      expect(one.width, closeTo(twelve.width, 0.5));
      expect(one.width, closeTo((360 - 32 - 8) / 2, 0.5));
      expect(find.byKey(PremiumPricePanel.panelKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('four plans in order of length, whatever the backend\'s '
        'order, in one row', (tester) async {
      premiumScreenSize(tester, const Size(412, 915));
      await tester.pumpWidget(
        premiumApp(
          PremiumTestBilling(
            premiumSale(
              plans: [premiumPlan12, premiumPlan1, premiumPlan6, premiumPlan3],
            ),
            products: premiumOffers,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(premiumChipCounts(tester), ['1', '3', '6', '12']);
      final tops = {
        for (final c in ['1', '3', '6', '12'])
          tester.getRect(premiumChip(c)).top,
      };
      expect(tops, hasLength(1));
      final lefts = [
        for (final c in ['1', '3', '6', '12'])
          tester.getRect(premiumChip(c)).left,
      ];
      expect(lefts, orderedEquals([...lefts]..sort()));
    });

    testWidgets('with large text the chips wrap into two columns', (
      tester,
    ) async {
      premiumScreenSize(tester, const Size(360, 800), textScale: 2);
      await tester.pumpWidget(
        premiumApp(PremiumTestBilling(premiumSale(), products: premiumOffers)),
      );
      await tester.pumpAndSettle();
      final one = tester.getRect(premiumChip('1'));
      final three = tester.getRect(premiumChip('3'));
      final six = tester.getRect(premiumChip('6'));
      expect(one.top, three.top);
      expect(six.top, greaterThan(one.bottom));
      expect(tester.takeException(), isNull);
    });
  });

  group('the chips', () {
    testWidgets('an unselected chip\'s edge is at least 3 to 1 against the '
        'page, and the selected one is the brand\'s', (tester) async {
      premiumScreenSize(tester, const Size(412, 915));
      await tester.pumpWidget(
        premiumApp(PremiumTestBilling(premiumSale(), products: premiumOffers)),
      );
      await tester.pumpAndSettle();
      final unselected = _chipBorder(tester, '3').top;
      expect(
        _contrast(unselected.color, AppDesign.canvas),
        greaterThanOrEqualTo(3),
      );
      final selected = _chipBorder(tester, '1').top;
      expect(selected.color, AppDesign.brandBright);
      expect(selected.width, 2);
    });

    testWidgets('a tap selects a chip and buys nothing', (tester) async {
      premiumScreenSize(tester, const Size(412, 915));
      final billing = PremiumTestBilling(
        premiumSale(),
        products: premiumOffers,
      );
      await tester.pumpWidget(premiumApp(billing));
      await tester.pumpAndSettle();
      await tester.tap(premiumChip('6'));
      await tester.pumpAndSettle();
      expect(billing.bought, isEmpty);
      expect(shownBuyLabel(tester), r'Buy 6 months for $14.99');
      expect(_chipBorder(tester, '6').top.color, AppDesign.brandBright);
    });

    testWidgets('a screen reader hears each chip as one selectable node in '
        'one group', (tester) async {
      final handle = tester.ensureSemantics();
      premiumScreenSize(tester, const Size(412, 915));
      await tester.pumpWidget(
        premiumApp(
          PremiumTestBilling(
            premiumSale(showSavings: true),
            products: premiumOffers,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Choose a plan'), findsOneWidget);
      expect(
        tester.getSemantics(premiumChip('3')),
        isSemantics(
          label: '3 months\n\$7.99 for the first 3 months\n84% off',
          isButton: true,
          hasSelectedState: true,
          isSelected: false,
          isInMutuallyExclusiveGroup: true,
          hasTapAction: true,
        ),
      );
      expect(
        tester.getSemantics(premiumChip('1')),
        isSemantics(isSelected: true),
      );
      handle.dispose();
    });
  });

  group('the panel', () {
    testWidgets('is one screen reader node that is announced when the '
        'selection changes', (tester) async {
      final handle = tester.ensureSemantics();
      premiumScreenSize(tester, const Size(412, 915));
      await tester.pumpWidget(
        premiumApp(
          PremiumTestBilling(
            premiumSale(showSavings: true),
            products: premiumOffers,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final node = tester.getSemantics(find.byKey(PremiumPricePanel.panelKey));
      expect(node, isSemantics(isLiveRegion: true));
      expect(node.childrenCount, 0);
      final label = node.getSemanticsData().label;
      // The price of Premium first, as on screen. The first period's words
      // are read with today's price, as one item.
      expect(
        label,
        startsWith(
          'Premium costs \$19.99 a month.\n90% off\nFirst month only, \$1.99\n',
        ),
      );
      expect(label, contains('After that, every month, \$19.99'));
      // The struck price is not read: the first line and the timeline say
      // it in words.
      expect('\$19.99'.allMatches(label), hasLength(2));
      handle.dispose();
    });

    testWidgets('cross-fades when the selection changes, and changes at '
        'once with less motion', (tester) async {
      premiumScreenSize(tester, const Size(412, 915));
      await tester.pumpWidget(
        premiumApp(PremiumTestBilling(premiumSale(), products: premiumOffers)),
      );
      await tester.pumpAndSettle();
      await tester.tap(premiumChip('3'));
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byKey(PremiumPricePanel.panelKey), findsNWidgets(2));
      await tester.pumpAndSettle();
      expect(find.byKey(PremiumPricePanel.panelKey), findsOneWidget);

      // The phone asks for less motion before the page opens.
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        premiumApp(PremiumTestBilling(premiumSale(), products: premiumOffers)),
      );
      await tester.pumpAndSettle();
      await tester.tap(premiumChip('3'));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(PremiumPricePanel.panelKey), findsOneWidget);
      await tester.tap(premiumChip('6'));
      // One frame for the change, one for the old panel to go: no fade.
      await tester.pump();
      await tester.pump();
      expect(find.byKey(PremiumPricePanel.panelKey), findsOneWidget);
      expect(shownBuyLabel(tester), r'Buy 6 months for $14.99');
    });
  });

  group('Premium on', () {
    testWidgets('through Google Play: the current plan with no price, no '
        'chips and no Buy, with Restore and Manage', (tester) async {
      premiumScreenSize(tester, const Size(412, 915));
      await tester.pumpWidget(
        premiumApp(
          PremiumTestBilling(
            premiumSale(
              showSavings: true,
              premium: const Premium(
                active: true,
                plan: 'm3',
                source: 'google_play',
                autoRenewing: true,
              ),
            ),
            products: premiumOffers,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final row = find.byKey(PremiumScreen.currentPlanKey);
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.text('3 months')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text('Current plan')),
        findsOneWidget,
      );
      expect(
        find.text(
          'Billed every 3 months. Renews automatically until you cancel.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining(r'$'), findsNothing);
      expect(find.textContaining('%'), findsNothing);
      expect(find.byType(PremiumTermChips), findsNothing);
      expect(find.byKey(PremiumBuyButton.buttonKey), findsNothing);
      expect(find.text('Restore purchases'), findsOneWidget);
      expect(find.text('Manage or cancel subscription'), findsOneWidget);
      expect(
        find.text('The free plan keeps working without Premium.'),
        findsNothing,
      );
    });

    testWidgets('through a code: the status and the key on top, and the '
        'plans as for everyone', (tester) async {
      premiumScreenSize(tester, const Size(412, 915));
      await tester.pumpWidget(
        premiumApp(
          PremiumTestBilling(
            premiumSale(
              premium: const Premium(
                active: true,
                source: 'voucher',
                code: 'ABCD-EFGH-JKMN-PQRS',
              ),
            ),
            products: premiumOffers,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Premium is on'), findsOneWidget);
      expect(find.text('ABCD-EFGH-JKMN-PQRS'), findsOneWidget);
      expect(find.byType(PremiumTermChips), findsOneWidget);
      expect(find.byKey(PremiumBuyButton.buttonKey), findsOneWidget);
      expect(
        tester.getRect(find.text('ABCD-EFGH-JKMN-PQRS')).bottom,
        lessThan(tester.getRect(find.byType(PremiumTermChips)).top),
      );
    });
  });

  group('Enter a code', () {
    testWidgets('sits in the app bar, with its words, where it fits', (
      tester,
    ) async {
      // The test font draws every letter as a square, so the app bar needs
      // more room here than with the app's fonts (premium_fit_test.dart
      // has it in the app bar at 360 wide).
      premiumScreenSize(tester, const Size(600, 915));
      await tester.pumpWidget(
        premiumApp(PremiumTestBilling(premiumSale(), products: premiumOffers)),
      );
      await tester.pumpAndSettle();
      final code = find.byKey(PremiumScreen.codeButtonKey);
      expect(
        find.ancestor(of: code, matching: find.byType(AppBar)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: code, matching: find.text('Enter a code')),
        findsOneWidget,
      );
      expect(tester.getSize(code).height, greaterThanOrEqualTo(48));
    });

    testWidgets('is a full-width button first under the app bar where it '
        'does not fit there, never a key icon alone', (tester) async {
      premiumScreenSize(tester, const Size(360, 800), textScale: 2);
      await tester.pumpWidget(
        premiumApp(PremiumTestBilling(premiumSale(), products: premiumOffers)),
      );
      await tester.pumpAndSettle();
      final code = find.byKey(PremiumScreen.codeButtonKey);
      expect(code, findsOneWidget);
      expect(
        find.ancestor(of: code, matching: find.byType(AppBar)),
        findsNothing,
      );
      expect(
        find.descendant(of: code, matching: find.text('Enter a code')),
        findsOneWidget,
      );
      expect(tester.getSize(code).width, closeTo(360 - 32, 0.5));
      expect(
        tester.getRect(code).bottom,
        lessThan(tester.getRect(find.text('Get unlimited data')).top),
      );
    });
  });

  group('right to left', () {
    testWidgets('in Persian the page mirrors, the struck price sits left of '
        'today\'s price, and prices in sentences are isolated', (tester) async {
      premiumScreenSize(tester, const Size(412, 915));
      await tester.pumpWidget(
        premiumApp(
          PremiumTestBilling(
            premiumSale(showSavings: true),
            products: premiumOffers,
          ),
          locale: 'fa',
        ),
      );
      await tester.pumpAndSettle();
      expect(premiumChipCounts(tester), ['۱', '۳', '۶', '۱۲']);
      // The shortest plan at the right.
      expect(
        tester.getRect(premiumChip('۱')).left,
        greaterThan(tester.getRect(premiumChip('۱۲')).right),
      );
      final price = tester.getRect(find.byKey(PremiumPricePanel.priceKey));
      final struck = tester.getRect(find.byKey(PremiumPricePanel.struckKey));
      expect(struck.right, lessThanOrEqualTo(price.left));
      // Play's price inside the Buy sentence, left to right on its own.
      expect(shownBuyLabel(tester), contains('\u2066\$1.99\u2069'));
      // The percent in Persian digits.
      expect(find.textContaining('۹۰'), findsWidgets);
      expect(find.textContaining('90'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('the pinned Buy bar', () {
    testWidgets('the list ends above it, so the last line is never under '
        'it', (tester) async {
      premiumScreenSize(tester, const Size(360, 640));
      await tester.pumpWidget(
        premiumApp(PremiumTestBilling(premiumSale(), products: premiumOffers)),
      );
      await tester.pumpAndSettle();
      final last = find.text('The free plan keeps working without Premium.');
      await tester.scrollUntilVisible(last, 200);
      await tester.pumpAndSettle();
      final buy = tester.getRect(find.byKey(PremiumBuyButton.buttonKey));
      expect(tester.getRect(last).bottom, lessThanOrEqualTo(buy.top - 12));
    });
  });
}
