import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/screens/premium_picker.dart';
import 'package:fortiva_vpn/screens/premium_screen.dart';
import 'package:fortiva_vpn/utils/number_localizer.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/premium_page.dart';

/// Nothing on the Premium page jumps: not when Google Play's prices
/// arrive, and not when another plan is selected. Measured with the app's
/// own fonts, because the sizes are what is tested.
void main() {
  setUpAll(loadPremiumFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('while prices load, Buy says Loading prices, keeps a spinner '
      'and does nothing, and stays where it is when they arrive', (
    tester,
  ) async {
    premiumScreenSize(tester, const Size(412, 915));
    final billing = PremiumTestBilling(premiumSale(), loading: true);
    await tester.pumpWidget(premiumApp(billing));
    await tester.pump();

    expect(find.byKey(PremiumPickerSkeleton.skeletonKey), findsOneWidget);
    expect(find.byType(PremiumTermChips), findsNothing);
    expect(shownBuyLabel(tester), 'Loading prices');
    final buy = find.byKey(PremiumBuyButton.buttonKey);
    expect(
      find.descendant(
        of: buy,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    final barWhileLoading = tester.getRect(buy);
    await tester.tap(buy);
    await tester.pump();
    expect(billing.bought, isEmpty);
    expect(find.text('Restore purchases'), findsOneWidget);

    // The prices arrive: the bar keeps its place.
    billing
      ..loading = false
      ..adoptForTest(premiumSale(), products: premiumOffers);
    await tester.pumpAndSettle();
    expect(find.byKey(PremiumPickerSkeleton.skeletonKey), findsNothing);
    expect(find.byType(PremiumTermChips), findsOneWidget);
    expect(tester.getRect(buy), barWhileLoading);
  });

  // Each way the backend can set the page up: the percent, an end date,
  // and a plan longer than a month selected on open.
  for (final size in const [Size(412, 915), Size(360, 640)]) {
    for (final savings in [false, true]) {
      for (final ends in [false, true]) {
        for (final yearly in [false, true]) {
          testWidgets('the skeleton is the size of the chips and panel that '
              'replace it (${size.width.round()} wide, savings $savings, '
              'end date $ends, 12 months on open $yearly)', (tester) async {
            premiumScreenSize(tester, size);
            final info = premiumSale(
              plans: [
                premiumPlan1,
                premiumPlan3,
                premiumPlan6,
                Plan(
                  code: 'm12',
                  days: 365,
                  google: const PlayProductRef(
                    productId: 'premium',
                    basePlanId: 'p12',
                  ),
                  highlight: yearly,
                ),
              ],
              showSavings: savings,
              campaignEndsAt: ends
                  ? DateTime.now().add(const Duration(days: 9))
                  : null,
            );
            final billing = PremiumTestBilling(info, loading: true);
            await tester.pumpWidget(premiumApp(billing));
            await tester.pump();
            final skeleton = tester.getRect(
              find.byKey(PremiumPickerSkeleton.skeletonKey),
            );
            final restoreBefore = tester
                .getRect(find.byKey(PremiumScreen.restoreButtonKey))
                .top;

            billing
              ..loading = false
              ..adoptForTest(info, products: premiumOffers);
            await tester.pumpAndSettle();
            final chips = tester.getRect(find.byType(PremiumTermChips));
            final panel = tester.getRect(
              find.byKey(PremiumPricePanel.panelKey),
            );
            expect(chips.top, skeleton.top);
            expect(
              (panel.bottom - chips.top) - skeleton.height,
              inInclusiveRange(-3, 3),
              reason:
                  'skeleton ${skeleton.height}, '
                  'chips and panel ${panel.bottom - chips.top}',
            );
            final restoreAfter = tester
                .getRect(find.byKey(PremiumScreen.restoreButtonKey))
                .top;
            expect(restoreAfter - restoreBefore, inInclusiveRange(-3, 3));
          });
        }
      }
    }
  }

  testWidgets('the Buy bar keeps its height when the selected plan\'s line '
      'needs more lines than another\'s', (tester) async {
    premiumScreenSize(tester, const Size(360, 640));
    await tester.pumpWidget(
      premiumApp(
        PremiumTestBilling(premiumSale(), products: premiumOffers),
        locale: 'ru',
      ),
    );
    await tester.pumpAndSettle();
    final bar = tester.getRect(find.byType(PremiumBuyBar));
    final lines = <int>{};
    for (final count in ['1', '3', '6', '12']) {
      await tester.tap(
        premiumChip(NumberLocalizer.localizeForLocale(count, 'ru')),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(PremiumBuyBar)), bar, reason: count);
      final line = tester.widget<Text>(
        find.descendant(
          of: find.byType(PremiumBuyBar),
          matching: find.textContaining('Google Play'),
        ),
      );
      final painter = TextPainter(
        text: TextSpan(text: line.data, style: line.style),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: 360 - 32);
      lines.add(painter.computeLineMetrics().length);
      painter.dispose();
    }
    // Lines of different lengths, so the test means something.
    expect(lines.length, greaterThan(1), reason: '$lines');
  });
}
