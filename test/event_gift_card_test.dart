import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/event_gift_service.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/data/models/gift_event.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/widgets/event_gift_card.dart';
import 'package:fortiva_vpn/widgets/event_picture.dart';
import 'package:fortiva_vpn/widgets/power_button.dart';

import 'helpers/app_theme.dart';
import 'helpers/gift_home.dart';

/// Home's gift card during an event: shown only while the event is live,
/// nothing added before the tap, a gift taken once, a failure that keeps
/// the button, a closed card that keeps a way to take the gift, right to
/// left in Persian, Arabic and Urdu, and every language fits. On a device
/// with Premium the gift is Premium days: the same card, with the days in
/// place of the data, and the new end of Premium once it is taken.

final _card = find.byKey(EventGiftCard.cardKey);
final _button = find.byKey(EventGiftCard.buttonKey);
final _line = find.byKey(EventGiftLine.lineKey);

GiftClaim _added(int giftBytes) =>
    GiftClaim(GiftClaimOutcome.added, quota: giftQuota(giftBytes: giftBytes));

/// A phone held upright.
void _phone(WidgetTester tester, {Size size = const Size(390, 844)}) {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  setUp(mockGiftChannels);

  testWidgets('no event: Home has no card and no gift row', (tester) async {
    _phone(tester);
    final backend = GiftBackend();
    await pumpGiftHome(tester, dedicated: GiftDedicated(), backend: backend);
    expect(_card, findsNothing);
    expect(_line, findsNothing);
    expect(backend.seen, isEmpty);
  });

  testWidgets('a live event: the card is under the power button, in the '
      'app\'s words, and nothing is added before the tap', (tester) async {
    _phone(tester);
    final backend = GiftBackend();
    final dedicated = GiftDedicated(gift: giftEvent());
    await pumpGiftHome(tester, dedicated: dedicated, backend: backend);

    expect(_card, findsOneWidget);
    expect(find.text('A gift for you'), findsOneWidget);
    expect(
      find.textContaining('Get 3 GB of extra data every day until'),
      findsOneWidget,
    );
    expect(find.text('Get your gift'), findsOneWidget);
    expect(find.byType(EventPicture), findsOneWidget);
    expect(
      tester.getRect(_card).top,
      greaterThan(tester.getRect(find.byType(PowerButton)).bottom),
    );
    expect(backend.claims, isEmpty);
    expect(dedicated.fixedQuota.eventGiftBytes, 0);
    // Reported as seen once.
    expect(backend.seen, [7]);
    await tester.pump(const Duration(seconds: 1));
    expect(backend.seen, [7]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tap takes the gift once, with progress while it runs, '
      'and the card turns into the added line', (tester) async {
    _phone(tester);
    final backend = GiftBackend();
    final dedicated = GiftDedicated(gift: giftEvent());
    await pumpGiftHome(tester, dedicated: dedicated, backend: backend);
    // Home asks for the servers once at launch.
    final launched = dedicated.refreshes;

    await tester.tap(_button);
    await tester.pump();
    expect(backend.claims, [7]);
    expect(
      find.descendant(
        of: _button,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    // A second tap while the first runs asks nothing.
    await tester.tap(_button);
    await tester.pump();
    expect(backend.claims, [7]);

    backend.answer(_added(3 << 30));
    await tester.pump();
    expect(_card, findsNothing);
    expect(
      find.textContaining('Gift added: 3 GB of extra data a day until'),
      findsOneWidget,
    );
    expect(dedicated.fixedQuota.eventGiftBytes, 3 << 30);
    expect(dedicated.refreshes, launched + 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('already taken: the added line', (tester) async {
    _phone(tester);
    final backend = GiftBackend();
    await pumpGiftHome(
      tester,
      dedicated: GiftDedicated(gift: giftEvent()),
      backend: backend,
    );
    await tester.tap(_button);
    await tester.pump();
    backend.answer(const GiftClaim(GiftClaimOutcome.already));
    await tester.pump();
    expect(_card, findsNothing);
    expect(find.textContaining('Gift added:'), findsOneWidget);
  });

  testWidgets('a gift the backend says is taken shows the line, no card', (
    tester,
  ) async {
    _phone(tester);
    await pumpGiftHome(
      tester,
      dedicated: GiftDedicated(gift: giftEvent(claimed: true)),
      backend: GiftBackend(),
    );
    expect(_card, findsNothing);
    expect(find.textContaining('Gift added:'), findsOneWidget);
  });

  testWidgets('a failure keeps the button and says to try again; the next '
      'tap takes it', (tester) async {
    _phone(tester);
    final backend = GiftBackend();
    await pumpGiftHome(
      tester,
      dedicated: GiftDedicated(gift: giftEvent()),
      backend: backend,
    );
    await tester.tap(_button);
    await tester.pump();
    backend.answer(const GiftClaim(GiftClaimOutcome.failed));
    await tester.pump();
    expect(find.text('The gift was not added. Try again.'), findsOneWidget);
    expect(_button, findsOneWidget);
    expect(
      find.descendant(
        of: _button,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );

    await tester.tap(_button);
    await tester.pump();
    expect(backend.claims, [7, 7]);
    expect(find.text('The gift was not added. Try again.'), findsNothing);
    backend.answer(_added(3 << 30));
    await tester.pump();
    expect(_card, findsNothing);
    expect(find.textContaining('Gift added:'), findsOneWidget);
  });

  for (final outcome in [
    GiftClaimOutcome.ended,
    GiftClaimOutcome.notEligible,
    GiftClaimOutcome.off,
  ]) {
    testWidgets('${outcome.name}: the card goes away', (tester) async {
      _phone(tester);
      final backend = GiftBackend();
      await pumpGiftHome(
        tester,
        dedicated: GiftDedicated(gift: giftEvent()),
        backend: backend,
      );
      await tester.tap(_button);
      await tester.pump();
      backend.answer(GiftClaim(outcome));
      await tester.pump();
      expect(_card, findsNothing);
      expect(_line, findsNothing);
    });
  }

  testWidgets('close leaves a row that takes the gift', (tester) async {
    _phone(tester);
    final backend = GiftBackend();
    await pumpGiftHome(
      tester,
      dedicated: GiftDedicated(gift: giftEvent()),
      backend: backend,
    );
    expect(find.byTooltip('Close'), findsOneWidget);
    await tester.tap(find.byKey(EventGiftCard.closeKey));
    await tester.pump();
    expect(_card, findsNothing);
    expect(find.text('Your gift is waiting'), findsOneWidget);
    expect(backend.claims, isEmpty);

    await tester.tap(find.byKey(EventGiftLine.getItKey));
    await tester.pump();
    expect(backend.claims, [7]);
    backend.answer(_added(3 << 30));
    await tester.pump();
    expect(find.text('Your gift is waiting'), findsNothing);
    expect(find.textContaining('Gift added:'), findsOneWidget);
  });

  testWidgets('on a spent day the card is there, under the data card', (
    tester,
  ) async {
    _phone(tester);
    final backend = GiftBackend();
    final dedicated = GiftDedicated(
      gift: giftEvent(),
      quota: giftQuota(blocked: true),
    );
    await pumpGiftHome(tester, dedicated: dedicated, backend: backend);
    expect(find.text('Daily limit reached'), findsOneWidget);
    expect(_card, findsOneWidget);
    await tester.tap(_button);
    await tester.pump();
    backend.answer(_added(3 << 30));
    await tester.pump();
    expect(dedicated.isBlocked, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the gift is shown apart from the allowance it adds to', (
    tester,
  ) async {
    _phone(tester);
    await pumpGiftHome(
      tester,
      dedicated: GiftDedicated(quota: giftQuota(giftBytes: 3 << 30)),
      backend: GiftBackend(),
    );
    expect(find.text('Includes a 3 GB daily gift'), findsOneWidget);
  });

  testWidgets('a spent day\'s data card shows the gift apart', (tester) async {
    _phone(tester);
    await pumpGiftHome(
      tester,
      dedicated: GiftDedicated(
        quota: giftQuota(blocked: true, giftBytes: 3 << 30),
      ),
      backend: GiftBackend(),
    );
    expect(find.text('Daily limit reached'), findsOneWidget);
    expect(find.text('Includes a 3 GB daily gift'), findsOneWidget);
  });

  testWidgets('the team\'s words replace the app\'s, with the amount filled '
      'in', (tester) async {
    _phone(tester);
    await pumpGiftHome(
      tester,
      dedicated: GiftDedicated(
        gift: giftEvent(
          text: const GiftEventText(
            language: 'en',
            title: 'Happy new year',
            body: '{amount} more every day',
          ),
        ),
      ),
      backend: GiftBackend(),
    );
    expect(find.text('Happy new year'), findsOneWidget);
    expect(find.text('3 GB more every day'), findsOneWidget);
    // The button was left empty, so it has the app's word.
    expect(find.text('Get your gift'), findsOneWidget);
  });

  group('Premium days, on a device with Premium', () {
    final ended = DateTime(2027, 2, 7, 12);
    final extended = DateTime(2027, 2, 14, 12);
    final claimed = GiftClaim(
      GiftClaimOutcome.added,
      // An allowance that must not be taken over: Premium days add no data.
      quota: giftQuota(giftBytes: 3 << 30),
      premiumUntil: extended.toUtc(),
    );

    testWidgets('the card says how many days, and that they start after the '
        'current Premium', (tester) async {
      _phone(tester);
      final backend = GiftBackend();
      await pumpGiftHome(
        tester,
        dedicated: GiftDedicated(
          gift: premiumGiftEvent(),
          quota: unlimitedQuota,
        ),
        backend: backend,
        billing: GiftBilling(until: ended),
      );
      expect(_card, findsOneWidget);
      expect(find.text('A gift for you'), findsOneWidget);
      expect(
        find.textContaining(
          'Get 7 days of Premium, added after your current Premium ends. '
          'Take the gift by ',
        ),
        findsOneWidget,
      );
      expect(find.text('Get your gift'), findsOneWidget);
      // It offers no data, and says no end before the gift is taken.
      expect(
        find.descendant(of: _card, matching: find.textContaining('GB')),
        findsNothing,
      );
      expect(find.textContaining('Your Premium now runs until'), findsNothing);
      expect(backend.claims, isEmpty);
      expect(backend.seen, [7]);
      expect(backend.premiumSeen, [true]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('one day is one day', (tester) async {
      _phone(tester);
      await pumpGiftHome(
        tester,
        dedicated: GiftDedicated(gift: premiumGiftEvent(days: 1)),
        backend: GiftBackend(),
      );
      expect(find.textContaining('Get 1 day of Premium,'), findsOneWidget);
    });

    testWidgets('a tap takes them, and the line says the days and the new '
        'end', (tester) async {
      _phone(tester);
      final backend = GiftBackend();
      final billing = GiftBilling(until: ended);
      final dedicated = GiftDedicated(
        gift: premiumGiftEvent(),
        quota: unlimitedQuota,
      );
      await pumpGiftHome(
        tester,
        dedicated: dedicated,
        backend: backend,
        billing: billing,
      );
      final launched = dedicated.refreshes;
      await tester.tap(_button);
      await tester.pump();
      expect(backend.claims, [7]);
      expect(backend.premiumClaims, [true]);
      backend.answer(claimed);
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(_card, findsNothing);
      expect(find.text('Gift added: 7 days of Premium.'), findsOneWidget);
      expect(
        find.text('Your Premium now runs until Feb 14, 2027.'),
        findsOneWidget,
      );
      // Premium and the servers are asked for again; the data is as before.
      expect(billing.refreshes, 1);
      expect(dedicated.refreshes, launched + 1);
      expect(dedicated.fixedQuota, same(unlimitedQuota));
      expect(tester.takeException(), isNull);
    });

    testWidgets('already taken, or taken before this start: the line with '
        'the end the app knows', (tester) async {
      _phone(tester);
      final backend = GiftBackend();
      final billing = GiftBilling(until: extended);
      await pumpGiftHome(
        tester,
        dedicated: GiftDedicated(gift: premiumGiftEvent()),
        backend: backend,
        billing: billing,
      );
      await tester.tap(_button);
      await tester.pump();
      backend.answer(const GiftClaim(GiftClaimOutcome.already));
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(_card, findsNothing);
      expect(find.text('Gift added: 7 days of Premium.'), findsOneWidget);
      expect(
        find.text('Your Premium now runs until Feb 14, 2027.'),
        findsOneWidget,
      );
      expect(billing.refreshes, 1);

      await pumpGiftHome(
        tester,
        dedicated: GiftDedicated(gift: premiumGiftEvent(claimed: true)),
        backend: GiftBackend(),
        billing: billing,
      );
      expect(_card, findsNothing);
      expect(
        find.text('Your Premium now runs until Feb 14, 2027.'),
        findsOneWidget,
      );
    });

    testWidgets('while the app does not know the end, the line says only the '
        'days', (tester) async {
      _phone(tester);
      await pumpGiftHome(
        tester,
        dedicated: GiftDedicated(gift: premiumGiftEvent(claimed: true)),
        backend: GiftBackend(),
      );
      expect(find.text('Gift added: 7 days of Premium.'), findsOneWidget);
      expect(find.textContaining('Your Premium now runs until'), findsNothing);
    });

    for (final outcome in [
      GiftClaimOutcome.ended,
      GiftClaimOutcome.notEligible,
    ]) {
      testWidgets('${outcome.name}: the card goes away', (tester) async {
        _phone(tester);
        final backend = GiftBackend();
        final billing = GiftBilling(until: ended);
        await pumpGiftHome(
          tester,
          dedicated: GiftDedicated(gift: premiumGiftEvent()),
          backend: backend,
          billing: billing,
        );
        await tester.tap(_button);
        await tester.pump();
        backend.answer(GiftClaim(outcome));
        await tester.pump();
        expect(_card, findsNothing);
        expect(_line, findsNothing);
        expect(billing.premium.until, ended);
        expect(billing.refreshes, 0);
      });
    }

    testWidgets('a failure keeps the button, and close leaves a row that '
        'takes them', (tester) async {
      _phone(tester);
      final backend = GiftBackend();
      await pumpGiftHome(
        tester,
        dedicated: GiftDedicated(gift: premiumGiftEvent()),
        backend: backend,
        billing: GiftBilling(until: ended),
      );
      await tester.tap(_button);
      await tester.pump();
      backend.answer(const GiftClaim(GiftClaimOutcome.failed));
      await tester.pump();
      expect(find.text('The gift was not added. Try again.'), findsOneWidget);

      await tester.tap(find.byKey(EventGiftCard.closeKey));
      await tester.pump();
      expect(_card, findsNothing);
      await tester.tap(find.byKey(EventGiftLine.getItKey));
      await tester.pump();
      expect(backend.premiumClaims, [true, true]);
      backend.answer(claimed);
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(find.text('Gift added: 7 days of Premium.'), findsOneWidget);
    });

    testWidgets('the team\'s words replace the app\'s, with the days and the '
        'date filled in', (tester) async {
      _phone(tester);
      await pumpGiftHome(
        tester,
        dedicated: GiftDedicated(
          gift: premiumGiftEvent(
            text: const GiftEventText(
              language: 'en',
              title: 'Happy new year',
              body: '{days} more of Premium, by {date}',
            ),
          ),
        ),
        backend: GiftBackend(),
      );
      expect(find.text('Happy new year'), findsOneWidget);
      final body = tester.widget<Text>(
        find.textContaining('7 days more of Premium, by '),
      );
      expect(body.data, isNot(contains('{')));
      expect(find.text('Get your gift'), findsOneWidget);
    });

    testWidgets('a gift of data says nothing about Premium\'s end', (
      tester,
    ) async {
      _phone(tester);
      final backend = GiftBackend();
      final billing = GiftBilling(until: ended);
      await pumpGiftHome(
        tester,
        dedicated: GiftDedicated(gift: giftEvent()),
        backend: backend,
        billing: billing,
      );
      expect(backend.premiumSeen, [false]);
      await tester.tap(_button);
      await tester.pump();
      expect(backend.premiumClaims, [false]);
      backend.answer(_added(3 << 30));
      await tester.pump();
      expect(
        find.textContaining('Gift added: 3 GB of extra data a day until'),
        findsOneWidget,
      );
      expect(find.textContaining('Your Premium now runs until'), findsNothing);
      expect(billing.refreshes, 0);
    });

    for (final code in ['fa', 'ar', 'ur']) {
      testWidgets('$code: the card and the line read right to left', (
        tester,
      ) async {
        _phone(tester);
        final backend = GiftBackend();
        await pumpGiftHome(
          tester,
          dedicated: GiftDedicated(gift: premiumGiftEvent()),
          backend: backend,
          billing: GiftBilling(until: ended),
          locale: Locale(code),
        );
        final title = find.text(
          (await S.delegate.load(Locale(code))).eventGiftTitle,
        );
        expect(
          tester.getCenter(find.byType(EventPicture)).dx,
          greaterThan(tester.getCenter(title).dx),
        );
        expect(
          tester.getCenter(find.byKey(EventGiftCard.closeKey)).dx,
          lessThan(tester.getCenter(title).dx),
        );
        final texts = tester
            .widgetList<Text>(
              find.descendant(of: _card, matching: find.byType(Text)),
            )
            .map((t) => t.data ?? '');
        // The days in the language's digits, kept whole in the line.
        expect(
          texts.where(
            (t) => RegExp('\u2068[^\u2069]*[7\u06f7\u0667]').hasMatch(t),
          ),
          hasLength(1),
        );
        await tester.tap(_button);
        await tester.pump();
        backend.answer(claimed);
        await tester.pump();
        await tester.pump(Duration.zero);
        final icon = find.descendant(
          of: _line,
          matching: find.byIcon(Icons.card_giftcard_rounded),
        );
        final rows = find.descendant(of: _line, matching: find.byType(Text));
        expect(rows, findsNWidgets(2));
        for (var i = 0; i < 2; i++) {
          expect(
            tester.getCenter(icon).dx,
            greaterThan(tester.getCenter(rows.at(i)).dx),
          );
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('the Persian words, days and dates', (tester) async {
      _phone(tester);
      final backend = GiftBackend();
      await pumpGiftHome(
        tester,
        dedicated: GiftDedicated(gift: premiumGiftEvent()),
        backend: backend,
        billing: GiftBilling(until: ended),
        locale: const Locale('fa'),
      );
      expect(
        find.textContaining('\u2068۷ روز\u2069 پریمیوم هدیه بگیرید.'),
        findsOneWidget,
      );
      await tester.tap(_button);
      await tester.pump();
      backend.answer(claimed);
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(
        find.text('هدیه اضافه شد: \u2068۷ روز\u2069 پریمیوم.'),
        findsOneWidget,
      );
      expect(
        find.text('پریمیوم شما حالا تا \u2068۲۵ بهمن ۱۴۰۵\u2069 فعال است.'),
        findsOneWidget,
      );
    });
  });

  for (final code in ['fa', 'ar', 'ur']) {
    testWidgets('$code: the card reads right to left', (tester) async {
      _phone(tester);
      await pumpGiftHome(
        tester,
        dedicated: GiftDedicated(gift: giftEvent()),
        backend: GiftBackend(),
        locale: Locale(code),
      );
      final l10n = await S.delegate.load(Locale(code));
      final title = find.text(l10n.eventGiftTitle);
      expect(title, findsOneWidget);
      // The picture is at the start, on the right.
      expect(
        tester.getCenter(find.byType(EventPicture)).dx,
        greaterThan(tester.getCenter(title).dx),
      );
      expect(
        tester.getCenter(find.byKey(EventGiftCard.closeKey)).dx,
        lessThan(tester.getCenter(title).dx),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the team\'s Persian words read right to left in a Persian '
      'app', (tester) async {
    _phone(tester);
    await pumpGiftHome(
      tester,
      dedicated: GiftDedicated(
        gift: giftEvent(
          text: const GiftEventText(language: 'fa', title: 'هدیهٔ یلدا'),
        ),
      ),
      backend: GiftBackend(),
      locale: const Locale('fa'),
    );
    final title = tester.widget<Text>(find.text('هدیهٔ یلدا'));
    expect(title.textDirection, TextDirection.rtl);
    // The parts it left empty are the app's own, also right to left.
    final l10n = await S.delegate.load(const Locale('fa'));
    expect(find.text(l10n.eventGiftButton), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('words in another language than the app\'s are left out: an '
      'English app shows its own words, never Persian', (tester) async {
    _phone(tester);
    final dedicated = GiftDedicated(
      gift: giftEvent(
        text: const GiftEventText(
          language: 'fa',
          title: 'هدیهٔ یلدا',
          body: '{amount} هر روز',
          button: 'بگیر',
          added: 'افزوده شد',
        ),
      ),
    );
    final backend = GiftBackend();
    await pumpGiftHome(tester, dedicated: dedicated, backend: backend);
    expect(find.text('هدیهٔ یلدا'), findsNothing);
    expect(find.text('بگیر'), findsNothing);
    expect(find.text('A gift for you'), findsOneWidget);
    expect(
      find.textContaining('Get 3 GB of extra data every day until'),
      findsOneWidget,
    );
    expect(find.text('Get your gift'), findsOneWidget);
    final title = tester.widget<Text>(find.text('A gift for you'));
    expect(title.textDirection, TextDirection.ltr);

    // The added line too.
    await tester.tap(_button);
    await tester.pump();
    backend.answer(_added(3 << 30));
    await tester.pump();
    expect(find.text('افزوده شد'), findsNothing);
    expect(
      find.textContaining('Gift added: 3 GB of extra data a day until'),
      findsOneWidget,
    );
  });

  group('every language fits with Premium days', () {
    for (final code in LocaleState.supportedLanguages.keys) {
      testWidgets('$code, on a 320 wide phone with larger text', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(320, 640) * 2;
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final locale = Locale(code);
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            locale: locale,
            theme: appThemeFor(locale),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(1.3),
              ),
              child: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (final days in [1, 2, 7, 21, 30])
                        EventGiftCard(
                          event: premiumGiftEvent(id: days, days: days),
                          claiming: false,
                          failed: true,
                          onClaim: () {},
                          onClose: () {},
                          margin: const EdgeInsets.symmetric(horizontal: 20),
                        ),
                      EventGiftLine(
                        kind: EventGiftLineKind.added,
                        event: premiumGiftEvent(days: 30, claimed: true),
                        premiumUntil: DateTime(2027, 9, 30),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        // An overflow is reported as an exception.
        expect(tester.takeException(), isNull);
        final l10n = await S.delegate.load(locale);
        expect(find.text(l10n.eventGiftTitle), findsNWidgets(5));
        final texts = tester
            .widgetList<Text>(find.byType(Text))
            .map((t) => t.data ?? '')
            .toList();
        for (final text in texts) {
          expect(text.trim(), isNotEmpty);
          expect(text, isNot(contains('{')));
        }
        // The line and the end of Premium under it.
        expect(
          find.descendant(of: _line, matching: find.byType(Text)),
          findsNWidgets(2),
        );
      });
    }
  });

  group('every language fits', () {
    for (final code in LocaleState.supportedLanguages.keys) {
      testWidgets('$code, on a 320 wide phone with larger text', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(320, 640) * 2;
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final locale = Locale(code);
        final gift = giftEvent();
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            locale: locale,
            theme: appThemeFor(locale),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(1.3),
              ),
              child: Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: [
                      EventGiftCard(
                        event: gift,
                        claiming: false,
                        failed: true,
                        onClaim: () {},
                        onClose: () {},
                        margin: const EdgeInsets.symmetric(horizontal: 20),
                      ),
                      EventGiftLine(
                        kind: EventGiftLineKind.waiting,
                        event: gift,
                        onClaim: () {},
                      ),
                      EventGiftLine(
                        kind: EventGiftLineKind.added,
                        event: gift.asClaimed,
                      ),
                      const EventGiftLine(
                        kind: EventGiftLineKind.part,
                        bytes: 3 << 30,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        // An overflow is reported as an exception.
        expect(tester.takeException(), isNull);
        final l10n = await S.delegate.load(locale);
        expect(find.text(l10n.eventGiftTitle), findsOneWidget);
        expect(find.text(l10n.eventGiftWaiting), findsOneWidget);
        expect(find.text(l10n.eventGiftGetIt), findsOneWidget);
      });
    }
  });
}
