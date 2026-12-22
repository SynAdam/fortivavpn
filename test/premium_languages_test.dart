import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/form_factor.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/screens/premium_picker.dart';
import 'package:fortiva_vpn/screens/premium_screen.dart';
import 'package:fortiva_vpn/utils/number_localizer.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/premium_page.dart';

/// The Premium page's words in every language on a small phone (360 x
/// 640) and on Android TV (960 x 540): no overflow, no text cut short,
/// nothing past the screen's edge. On the phone each plan is selected in
/// turn, with every switch on (percent, struck price, offer end), with the
/// plans' own prices and no saving, and for a Google Play subscriber. The
/// percent on each chip is never drawn smaller than its floor.
///
/// Each script is drawn in the font the app ships for it (loadPremiumFonts).
/// Chinese, Japanese and Korean use the phone's own font, which a widget
/// test does not have, so their widths here are the test font's.

/// Every line of text on the Premium screen is whole and on the screen.
void _expectWhole(WidgetTester tester, Size screen, String why) {
  expect(tester.takeException(), isNull, reason: why);
  final texts = find.descendant(
    of: find.byType(PremiumScreen),
    matching: find.byType(RichText),
  );
  expect(texts, findsWidgets, reason: why);
  for (final element in texts.evaluate()) {
    final paragraph = element.renderObject! as RenderParagraph;
    final words = paragraph.text.toPlainText();
    expect(
      paragraph.didExceedMaxLines,
      isFalse,
      reason: '$why: "$words" is cut short',
    );
    final rect = tester.getRect(find.byWidget(element.widget));
    expect(
      rect.left,
      greaterThanOrEqualTo(-0.5),
      reason: '$why: "$words" starts past the left edge',
    );
    expect(
      rect.right,
      lessThanOrEqualTo(screen.width + 0.5),
      reason: '$why: "$words" ends past the right edge',
    );
  }
}

/// Every percent tab's words are drawn at least PremiumPercentTab's floor
/// high, times the text size, after any shrinking to fit.
void _expectTabsReadable(WidgetTester tester, String why) {
  final floor =
      tester.platformDispatcher.textScaleFactor * PremiumPercentTab.minFontSize;
  for (final tab in find.byType(PremiumPercentTab).evaluate()) {
    // The words, not the icon, which is drawn as text too.
    final text = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.descendant(
          of: find.byWidget(tab.widget),
          matching: find.byType(Text),
        ),
        matching: find.byType(RichText),
      ),
    );
    final size = text.textScaler.scale(text.text.style!.fontSize!);
    final fitted = tester.renderObject<RenderBox>(
      find.descendant(
        of: find.byWidget(tab.widget),
        matching: find.byType(FittedBox),
      ),
    );
    // The words and the icon, as drawn, against their own width.
    final drawn =
        fitted.size.width / (fitted as RenderProxyBox).child!.size.width;
    expect(
      size * (drawn > 1 ? 1 : drawn),
      greaterThanOrEqualTo(floor - 0.01),
      reason: '$why: "${text.text.toPlainText()}" is drawn too small',
    );
  }
}

/// Selects each plan in turn and checks the page each time.
Future<void> _eachPlan(WidgetTester tester, String lang, Size screen) async {
  for (final count in ['1', '3', '6', '12']) {
    final shown = NumberLocalizer.localizeForLocale(count, lang);
    await tester.tap(premiumChip(shown));
    await tester.pumpAndSettle();
    _expectWhole(tester, screen, '[$lang] the $count month plan');
    _expectTabsReadable(tester, '[$lang] the $count month plan');
  }
}

void main() {
  setUpAll(loadPremiumFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const phone = Size(360, 640);

  for (final lang in premiumLanguages) {
    group('[$lang] on a 360 x 640 phone', () {
      testWidgets('offers with the percent, the struck price and the '
          'offer\'s end', (tester) async {
        premiumScreenSize(tester, phone);
        await tester.pumpWidget(
          premiumApp(
            PremiumTestBilling(
              premiumSale(
                showSavings: true,
                campaignEndsAt: DateTime.now().add(const Duration(days: 9)),
              ),
              products: premiumOffers,
            ),
            locale: lang,
          ),
        );
        await tester.pumpAndSettle();
        await _eachPlan(tester, lang, phone);
      });

      testWidgets('the plans\' own prices, with no saving shown', (
        tester,
      ) async {
        premiumScreenSize(tester, phone);
        await tester.pumpWidget(
          premiumApp(
            PremiumTestBilling(premiumSale(), products: premiumBases),
            locale: lang,
          ),
        );
        await tester.pumpAndSettle();
        await _eachPlan(tester, lang, phone);
      });

      testWidgets('while Google Play\'s prices load', (tester) async {
        premiumScreenSize(tester, phone);
        await tester.pumpWidget(
          premiumApp(
            PremiumTestBilling(premiumSale(), loading: true),
            locale: lang,
          ),
        );
        await tester.pump();
        _expectWhole(tester, phone, '[$lang] loading');
      });

      testWidgets('a Google Play subscriber', (tester) async {
        premiumScreenSize(tester, phone);
        await tester.pumpWidget(
          premiumApp(
            PremiumTestBilling(
              premiumSale(
                showSavings: true,
                premium: const Premium(
                  active: true,
                  plan: 'm12',
                  source: 'google_play',
                  autoRenewing: true,
                ),
              ),
              products: premiumOffers,
            ),
            locale: lang,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(PremiumScreen.currentPlanKey), findsOneWidget);
        _expectWhole(tester, phone, '[$lang] subscriber');
      });
    });
  }

  const tv = Size(960, 540);
  for (final lang in premiumLanguages) {
    group('[$lang] on Android TV', () {
      for (final savings in [true, false]) {
        testWidgets(
          savings
              ? 'with the percent, the struck price and the offer\'s end'
              : 'with no saving shown',
          (tester) async {
            tester.view.physicalSize = tv;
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
                  products: premiumOffers,
                ),
                locale: lang,
              ),
            );
            await tester.pumpAndSettle();
            _expectWhole(tester, tv, '[$lang] TV, savings $savings');
            _expectTabsReadable(tester, '[$lang] TV, savings $savings');
          },
        );
      }
    });
  }
}
