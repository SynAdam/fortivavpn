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
/// left in Persian, Arabic and Urdu, and every language fits.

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
