import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/event_gift_service.dart';
import 'package:fortiva_vpn/core/form_factor.dart';
import 'package:fortiva_vpn/widgets/event_gift_card.dart';
import 'package:fortiva_vpn/widgets/power_button.dart';

import 'helpers/gift_home.dart';

/// The gift card on a TV: the remote still starts on the power button, the
/// card never takes the focus by itself, and the remote reaches the card's
/// button and presses it. The card with Premium days works the same.

/// A TV's screen: 1920 by 1080 pixels, 960 by 540 in logical pixels.
void _tvScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
}

void main() {
  setUp(() {
    mockGiftChannels();
    FormFactor.isTvForTest = true;
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
  });

  tearDown(() {
    FormFactor.isTvForTest = false;
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
  });

  /// Whether the remote's focus is on [finder].
  bool focusedOn(WidgetTester tester, Finder finder) {
    final focused = FocusManager.instance.primaryFocus;
    return focused != null &&
        tester.getRect(finder).contains(focused.rect.center);
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
  }

  testWidgets('the remote starts on the power button, and the card fits', (
    tester,
  ) async {
    _tvScreen(tester);
    await pumpGiftHome(
      tester,
      dedicated: GiftDedicated(gift: giftEvent()),
      backend: GiftBackend(),
    );
    expect(tester.takeException(), isNull);
    expect(find.byKey(EventGiftCard.cardKey), findsOneWidget);
    expect(focusedOn(tester, find.byType(PowerButton)), isTrue);
    // The card is beside the button, in the other half, and in view.
    final card = tester.getRect(find.byKey(EventGiftCard.cardKey));
    expect(
      card.left,
      greaterThanOrEqualTo(tester.getRect(find.byType(PowerButton)).right),
    );
    expect(card.bottom, lessThanOrEqualTo(540));
  });

  testWidgets('the remote reaches the gift button from the power button '
      'and presses it', (tester) async {
    _tvScreen(tester);
    final backend = GiftBackend();
    await pumpGiftHome(
      tester,
      dedicated: GiftDedicated(gift: giftEvent()),
      backend: backend,
    );
    final button = find.byKey(EventGiftCard.buttonKey);
    expect(focusedOn(tester, find.byType(PowerButton)), isTrue);

    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedOn(tester, find.byType(PowerButton)), isFalse);
    // Up through the column on the right, at most a few presses.
    for (var i = 0; i < 6 && !focusedOn(tester, button); i++) {
      await press(tester, LogicalKeyboardKey.arrowUp);
    }
    for (var i = 0; i < 6 && !focusedOn(tester, button); i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(focusedOn(tester, button), isTrue);

    await press(tester, LogicalKeyboardKey.select);
    expect(backend.claims, [7]);
    // The focus stays on the button while the claim runs.
    expect(focusedOn(tester, button), isTrue);
    backend.answer(
      GiftClaim(GiftClaimOutcome.added, quota: giftQuota(giftBytes: 3 << 30)),
    );
    await tester.pump();
    await tester.pump(Duration.zero);
    expect(find.byKey(EventGiftCard.cardKey), findsNothing);
    expect(find.textContaining('Gift added:'), findsOneWidget);
    expect(focusedOn(tester, find.byType(PowerButton)), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Premium days: the remote starts on the power button, reaches '
      'the gift button and presses it', (tester) async {
    _tvScreen(tester);
    final backend = GiftBackend();
    await pumpGiftHome(
      tester,
      dedicated: GiftDedicated(gift: premiumGiftEvent(), quota: unlimitedQuota),
      backend: backend,
      billing: GiftBilling(until: DateTime(2027, 2, 7, 12)),
    );
    final button = find.byKey(EventGiftCard.buttonKey);
    expect(focusedOn(tester, find.byType(PowerButton)), isTrue);
    expect(
      tester.getRect(find.byKey(EventGiftCard.cardKey)).bottom,
      lessThanOrEqualTo(540),
    );
    await press(tester, LogicalKeyboardKey.arrowRight);
    for (var i = 0; i < 6 && !focusedOn(tester, button); i++) {
      await press(tester, LogicalKeyboardKey.arrowUp);
    }
    for (var i = 0; i < 6 && !focusedOn(tester, button); i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(focusedOn(tester, button), isTrue);
    await press(tester, LogicalKeyboardKey.select);
    expect(backend.claims, [7]);
    expect(backend.premiumClaims, [true]);
    backend.answer(
      GiftClaim(
        GiftClaimOutcome.added,
        premiumUntil: DateTime(2027, 2, 14, 12).toUtc(),
      ),
    );
    await tester.pump();
    await tester.pump(Duration.zero);
    expect(find.byKey(EventGiftCard.cardKey), findsNothing);
    expect(find.text('Gift added: 7 days of Premium.'), findsOneWidget);
    expect(
      find.text('Your Premium now runs until Feb 14, 2027.'),
      findsOneWidget,
    );
    expect(focusedOn(tester, find.byType(PowerButton)), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Premium days: the remote reaches the close button', (
    tester,
  ) async {
    _tvScreen(tester);
    await pumpGiftHome(
      tester,
      dedicated: GiftDedicated(gift: premiumGiftEvent(), quota: unlimitedQuota),
      backend: GiftBackend(),
      billing: GiftBilling(until: DateTime(2027, 2, 7, 12)),
    );
    final close = find.byKey(EventGiftCard.closeKey);
    await press(tester, LogicalKeyboardKey.arrowRight);
    for (var i = 0; i < 8 && !focusedOn(tester, close); i++) {
      await press(tester, LogicalKeyboardKey.arrowUp);
    }
    for (var i = 0; i < 4 && !focusedOn(tester, close); i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(focusedOn(tester, close), isTrue);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byKey(EventGiftCard.cardKey), findsNothing);
    expect(find.byKey(EventGiftLine.getItKey), findsOneWidget);
    await tester.pump(Duration.zero);
    expect(focusedOn(tester, find.byType(PowerButton)), isTrue);
  });

  testWidgets('the remote reaches the close button, and then the row that '
      'takes the gift', (tester) async {
    _tvScreen(tester);
    final backend = GiftBackend();
    await pumpGiftHome(
      tester,
      dedicated: GiftDedicated(gift: giftEvent()),
      backend: backend,
    );
    final close = find.byKey(EventGiftCard.closeKey);
    await press(tester, LogicalKeyboardKey.arrowRight);
    for (var i = 0; i < 8 && !focusedOn(tester, close); i++) {
      await press(tester, LogicalKeyboardKey.arrowUp);
    }
    for (var i = 0; i < 4 && !focusedOn(tester, close); i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(focusedOn(tester, close), isTrue);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byKey(EventGiftCard.cardKey), findsNothing);
    // The close button went with the card, and the remote is back on the
    // power button.
    await tester.pump(Duration.zero);
    expect(focusedOn(tester, find.byType(PowerButton)), isTrue);

    final getIt = find.byKey(EventGiftLine.getItKey);
    expect(getIt, findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowRight);
    for (var i = 0; i < 10 && !focusedOn(tester, getIt); i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    for (var i = 0; i < 4 && !focusedOn(tester, getIt); i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(focusedOn(tester, getIt), isTrue);
    await press(tester, LogicalKeyboardKey.select);
    expect(backend.claims, [7]);
    backend.answer(
      GiftClaim(GiftClaimOutcome.added, quota: giftQuota(giftBytes: 3 << 30)),
    );
    await tester.pump();
    await tester.pump(Duration.zero);
    // The row's button went with the gift taken; the remote is back on the
    // power button.
    expect(find.byKey(EventGiftLine.getItKey), findsNothing);
    expect(focusedOn(tester, find.byType(PowerButton)), isTrue);
  });
}
