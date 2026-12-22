import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/design_system.dart';
import 'package:fortiva_vpn/core/form_factor.dart';
import 'package:fortiva_vpn/screens/premium_picker.dart';
import 'package:fortiva_vpn/screens/premium_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/premium_page.dart';

/// The Premium page on Android TV: the chips in the start column, the
/// panel and Buy in the end column, and a remote that can reach every
/// part. Moving onto a chip selects it. OK on a chip goes to Buy and never
/// buys. The arrow toward Buy from a chip at the end of its row goes to
/// Buy, and Up from Buy goes back to the selected chip, which keeps its
/// brand edge while focus is on Buy.

String? _focused() => FocusManager.instance.primaryFocus?.debugLabel;

Color _edgeOf(WidgetTester tester, String count) {
  final ink = tester.widget<Ink>(
    find.ancestor(of: find.text(count), matching: find.byType(Ink)).first,
  );
  return ((ink.decoration! as BoxDecoration).border! as Border).top.color;
}

Future<PremiumTestBilling> _open(
  WidgetTester tester, {
  String locale = 'en',
  bool showSavings = false,
}) async {
  tester.view.physicalSize = const Size(960, 540);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  FormFactor.isTvForTest = true;
  addTearDown(() => FormFactor.isTvForTest = false);
  final billing = PremiumTestBilling(
    premiumSale(showSavings: showSavings),
    products: premiumOffers,
  );
  await tester.pumpWidget(premiumApp(billing, locale: locale));
  await tester.pumpAndSettle();
  return billing;
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('opens with focus on the selected chip, with the chips at the '
      'start and the panel and Buy at the end', (tester) async {
    await _open(tester);
    expect(_focused(), 'plan m1');
    final chips = tester.getRect(find.byType(PremiumTermChips));
    final panel = tester.getRect(find.byKey(PremiumPricePanel.panelKey));
    final buy = tester.getRect(find.byKey(PremiumBuyButton.buttonKey));
    expect(chips.right, lessThan(panel.left));
    expect(buy.top, greaterThan(panel.bottom));
    // Two columns of chips.
    expect(
      tester.getRect(premiumChip('1')).top,
      tester.getRect(premiumChip('3')).top,
    );
    expect(
      tester.getRect(premiumChip('6')).top,
      greaterThan(tester.getRect(premiumChip('1')).bottom),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('focus selects a chip, OK goes to Buy without buying, and Up '
      'comes back to the selected chip', (tester) async {
    final billing = await _open(tester);

    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(), 'plan m3');
    expect(shownBuyLabel(tester), r'Buy 3 months for $7.99');

    await _press(tester, LogicalKeyboardKey.select);
    expect(_focused(), 'premium-buy');
    expect(billing.bought, isEmpty);
    // The plan being bought keeps its brand edge.
    expect(_edgeOf(tester, '3'), AppDesign.brandBright);
    expect(shownBuyLabel(tester), r'Buy 3 months for $7.99');

    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(_focused(), 'plan m3');

    await _press(tester, LogicalKeyboardKey.enter);
    expect(_focused(), 'premium-buy');
    expect(billing.bought, isEmpty);

    // Only OK on Buy buys, the plan selected.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(billing.bought, ['m3']);
  });

  testWidgets('the arrow toward Buy from a chip at the end of its row goes '
      'to Buy; Down on the last row stays; Down from Buy goes to Restore', (
    tester,
  ) async {
    await _open(tester);

    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused(), 'plan m6');
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused(), 'plan m6');

    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(), 'plan m12');
    expect(shownBuyLabel(tester), r'Buy 12 months for $22.99');
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(), 'premium-buy');
    expect(_edgeOf(tester, '12'), AppDesign.brandBright);

    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_focused(), 'plan m12');
    await _press(tester, LogicalKeyboardKey.arrowRight);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused(), 'premium-restore');
  });

  testWidgets('in Persian the columns swap and Left goes to Buy', (
    tester,
  ) async {
    await _open(tester, locale: 'fa');
    expect(_focused(), 'plan m1');
    final chips = tester.getRect(find.byType(PremiumTermChips));
    final panel = tester.getRect(find.byKey(PremiumPricePanel.panelKey));
    expect(chips.left, greaterThan(panel.right));

    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_focused(), 'plan m3');
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_focused(), 'premium-buy');
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(), 'plan m3');
  });

  testWidgets('the percent sits inside the chip, where the focus ring '
      'cannot cut it', (tester) async {
    await _open(tester, showSavings: true);
    final chip = tester.getRect(premiumChip('3'));
    final tab = tester.getRect(
      find.descendant(
        of: premiumChip('3'),
        matching: find.byType(PremiumPercentTab),
      ),
    );
    expect(chip.contains(tab.topLeft), isTrue);
    expect(chip.contains(tab.bottomRight), isTrue);
    expect(
      find.descendant(of: premiumChip('3'), matching: find.text('84% off')),
      findsOneWidget,
    );
  });

  testWidgets('Restore and Manage stay on the page with the TV\'s two '
      'columns', (tester) async {
    await _open(tester);
    expect(find.byKey(PremiumScreen.restoreButtonKey), findsOneWidget);
    expect(find.byKey(PremiumScreen.manageButtonKey), findsOneWidget);
    expect(find.byKey(PremiumScreen.codeButtonKey), findsOneWidget);
  });
}
