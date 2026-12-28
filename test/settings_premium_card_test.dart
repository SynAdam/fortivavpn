import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/billing_service.dart';
import 'package:fortiva_vpn/core/design_system.dart';
import 'package:fortiva_vpn/core/form_factor.dart';
import 'package:fortiva_vpn/core/state/app_config_state.dart';
import 'package:fortiva_vpn/core/state/billing_state.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/core/state/referral_state.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/premium_screen.dart';
import 'package:fortiva_vpn/screens/settings_screen.dart';
import 'package:fortiva_vpn/services/play_billing.dart';
import 'package:fortiva_vpn/utils/app_date.dart';
import 'package:fortiva_vpn/widgets/settings_premium_card.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/app_theme.dart';

/// Premium in Settings is its own card, the first thing on the screen
/// (lib/widgets/settings_premium_card.dart). It used to be a plain row in
/// Account, the fourth group, right above Delete account.
///
/// The card follows BillingState.tile, so where Premium shows at all is
/// pinned in premium_entry_points_test and premium_on_ios_test. These tests
/// pin where the card is, what each state says and opens, that Account has
/// no Premium row, and that it lays out in every direction, at a large text
/// size and with a TV remote.

/// Billing with a fixed answer.
class _FixedBilling extends BillingState {
  _FixedBilling(BillingInfo info, {bool googleSigned = true})
    : super(
        service: BillingService(
          client: ApiClient.forTest(
            direct: MockClient((_) async => throw http.ClientException('no')),
          ),
        ),
        playBilling: () => _IdlePlay(),
        deviceId: () async => 'DEV-1',
      ) {
    adoptForTest(info, googleSigned: googleSigned);
    adoptWorkedForTest();
  }

  @override
  Future<void> refresh() async {}
}

/// A Play that is there and is never used by these tests.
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

const _playPlan = Plan(
  code: 'unlimited_30d',
  google: PlayProductRef(productId: 'premium', basePlanId: 'p30'),
);

/// Sales on, a plan to buy and the offer block: the offer card.
const _offer = BillingInfo(
  enabled: true,
  plans: [_playPlan],
  rails: Rails(googlePlay: true, codes: true),
  upsell: Upsell(),
);

final _until = DateTime.utc(2027, 3, 14, 12);

/// A Premium device whose end the backend sends.
final _activeUntil = BillingInfo(
  enabled: true,
  premium: Premium(active: true, until: _until, source: 'voucher'),
  rails: const Rails(codes: true),
);

/// A Premium device with no end date.
const _activeNoDate = BillingInfo(
  enabled: true,
  premium: Premium(active: true),
  rails: Rails(codes: true),
);

/// Sales on, nothing to buy, the code box: the Enter a code card.
const _codesOnly = BillingInfo(enabled: true, rails: Rails(codes: true));

/// Sales off: no card.
const _off = BillingInfo(enabled: false);

/// The states that draw a card, by name.
final _visible = <String, BillingInfo>{
  'offer': _offer,
  'Premium on with a date': _activeUntil,
  'Premium on with no date': _activeNoDate,
  'enter a code': _codesOnly,
};

final _card = find.byType(SettingsPremiumCard);

Finder _inCard(String text) =>
    find.descendant(of: _card, matching: find.text(text));

/// The Settings row titled [title], as the remote and a tap see it.
Finder _row(String title) =>
    find.ancestor(of: find.text(title), matching: find.byType(InkWell)).first;

/// The card's own control.
Finder get _cardInk =>
    find.descendant(of: _card, matching: find.byType(InkWell)).first;

/// The layer the control [ink] paints its ripple and focus highlight on:
/// that of the nearest Material above it.
RenderObject _inkLayer(WidgetTester tester, Finder ink) =>
    Material.of(tester.element(ink)) as RenderObject;

/// A focus highlight as InkWell paints it under [context]: a box in the
/// theme's focus color, which a Settings row also uses.
PaintPattern _focusHighlight(BuildContext context) {
  final color = Theme.of(context).focusColor;
  return paints..rect(color: color.withAlpha((color.a * 255).round()));
}

/// The focus node of the control [ink].
FocusNode _focusOf(WidgetTester tester, Finder ink) => Focus.of(
  tester.element(
    find.descendant(of: ink, matching: find.byType(Padding)).first,
  ),
);

void main() {
  setUpAll(
    () => PackageInfo.setMockInitialValues(
      appName: 'Fortiva',
      packageName: 'com.vpn.fortivavpn',
      version: '1.11.0',
      buildNumber: '71',
      buildSignature: '',
    ),
  );
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// Settings in [locale] on a screen [size] big, with [billing] as the
  /// billing state, or with no billing state at all when it is null.
  Future<S> pumpWith(
    WidgetTester tester,
    BillingState? billing, {
    String locale = 'en',
    Size size = const Size(400, 3800),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppConfigState>(
            create: (_) => AppConfigState(
              fetch: () async => throw StateError('no fetch in tests'),
              retryGaps: const [],
            ),
          ),
          ChangeNotifierProvider<LocaleState>(create: (_) => LocaleState()),
          ChangeNotifierProvider<ReferralState>(create: (_) => ReferralState()),
          if (billing != null)
            ChangeNotifierProvider<BillingState>.value(value: billing),
        ],
        child: MaterialApp(
          locale: Locale(locale),
          theme: appThemeFor(Locale(locale)),
          localizationsDelegates: S.localizationsDelegates,
          supportedLocales: S.supportedLocales,
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pumpAndSettle();
    return lookupS(Locale(locale));
  }

  /// Settings with [info] as the billing answer, or with no billing state
  /// at all when it is null.
  Future<S> pump(
    WidgetTester tester,
    BillingInfo? info, {
    String locale = 'en',
    Size size = const Size(400, 3800),
    double textScale = 1,
  }) => pumpWith(
    tester,
    info == null ? null : _FixedBilling(info),
    locale: locale,
    size: size,
    textScale: textScale,
  );

  group('where the card is', () {
    for (final MapEntry(key: name, value: info) in _visible.entries) {
      testWidgets('$name: the card is first, above the Connection group, '
          'on a phone without a scroll', (tester) async {
        // A small phone held upright.
        final s = await pump(tester, info, size: const Size(360, 640));
        expect(_card, findsOneWidget);
        final card = tester.getRect(_card);
        final connection = tester.getRect(find.text(s.connection));
        final firstRow = tester.getRect(_row(s.myServersTitle));
        expect(card.bottom, lessThan(connection.top));
        expect(card.bottom, lessThan(firstRow.top));
        // On screen, below the bar, with nothing to scroll.
        expect(card.top, greaterThanOrEqualTo(kToolbarHeight));
        expect(card.bottom, lessThanOrEqualTo(640));
        expect(_card.hitTestable(), findsOneWidget);
      });
    }

    for (final MapEntry(key: name, value: info) in _visible.entries) {
      testWidgets('$name: Account has no Premium row, so Premium shows once', (
        tester,
      ) async {
        final s = await pump(tester, info);
        for (final text in [
          s.premiumTitle,
          s.premiumTileActive,
          s.premiumEnterCode,
          s.premiumTileSubtitle,
          s.redeemSubtitle,
        ]) {
          // Each text is in the card or nowhere.
          expect(
            find.text(text).evaluate().length,
            _inCard(text).evaluate().length,
            reason: text,
          );
        }
        // Account keeps Delete account, and nothing of Premium lies
        // between its heading and the end of the list.
        final account = tester.getRect(find.text(s.account)).top;
        expect(find.text(s.deleteAccount), findsOneWidget);
        expect(tester.getRect(_card).bottom, lessThan(account));
      });
    }

    testWidgets('the card sits in the same width as the groups', (
      tester,
    ) async {
      final s = await pump(tester, _offer, size: const Size(1280, 2400));
      final group = tester.getRect(
        find
            .ancestor(
              of: _row(s.myServersTitle),
              matching: find.byType(Material),
            )
            .first,
      );
      final card = tester.getRect(_card);
      expect(card.left, group.left);
      expect(card.right, group.right);
    });

    testWidgets('with no card, the Connection group keeps the first group\'s '
        'spacing', (tester) async {
      Future<double> connectionTop(BillingInfo? info) async {
        final s = await pump(tester, info);
        final top = tester.getRect(find.text(s.connection)).top;
        await tester.pumpWidget(const SizedBox());
        return top;
      }

      // Sales off, and a build with no billing state: today's layout.
      final off = await connectionTop(_off);
      final none = await connectionTop(null);
      expect(off, none);
      // The bar, the list's own 8 and the first group's 16.
      expect(off, kToolbarHeight + 8 + AppDesign.space16);
    });

    testWidgets('sales off draws nothing of Premium', (tester) async {
      final s = await pump(tester, _off);
      expect(_card, findsNothing);
      for (final text in [
        s.premiumTitle,
        s.premiumTileActive,
        s.premiumEnterCode,
        s.premiumGetUnlimited,
      ]) {
        expect(find.text(text), findsNothing, reason: text);
      }
    });
  });

  group('what each state says and opens', () {
    testWidgets('the offer names Premium, the line and Get unlimited, in the '
        'crest\'s color, and opens the Premium screen', (tester) async {
      final s = await pump(tester, _offer);
      expect(_inCard(s.premiumTitle), findsOneWidget);
      expect(_inCard(s.premiumTileSubtitle), findsOneWidget);
      expect(_inCard(s.premiumGetUnlimited), findsOneWidget);
      expect(
        find.descendant(
          of: _card,
          matching: find.byIcon(Icons.workspace_premium_outlined),
        ),
        findsOneWidget,
      );
      final icon = tester.widget<Icon>(
        find.descendant(
          of: _card,
          matching: find.byIcon(Icons.workspace_premium_outlined),
        ),
      );
      expect(icon.color, AppDesign.brandBright);
      // A thin border in the crest's color.
      final material = tester.widget<Material>(
        find.descendant(of: _card, matching: find.byType(Material)).first,
      );
      final side = (material.shape! as RoundedRectangleBorder).side;
      expect(side.color.r, AppDesign.brandBright.r);
      expect(side.color.a, lessThan(1));
      // Get unlimited has the fill and corners of the app's filled button,
      // as on the quota card.
      final button = tester.widget<DecoratedBox>(
        find
            .ancestor(
              of: _inCard(s.premiumGetUnlimited),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final buttonStyle = Theme.of(
        tester.element(_card),
      ).filledButtonTheme.style!;
      final buttonShape =
          buttonStyle.shape!.resolve(const {})! as RoundedRectangleBorder;
      final decoration = button.decoration as BoxDecoration;
      expect(decoration.color, buttonStyle.backgroundColor!.resolve(const {}));
      expect(decoration.borderRadius, buttonShape.borderRadius);
      // No price and no number.
      final digit = RegExp(r'\p{Nd}', unicode: true);
      for (final text in tester.widgetList<Text>(
        find.descendant(of: _card, matching: find.byType(Text)),
      )) {
        expect(digit.hasMatch(text.data ?? ''), isFalse, reason: text.data);
      }

      // The button is part of the card: one control, one tap target.
      expect(
        find.descendant(of: _card, matching: find.byType(InkWell)),
        findsOneWidget,
      );
      await tester.tap(_inCard(s.premiumGetUnlimited));
      await tester.pumpAndSettle();
      expect(find.byType(PremiumScreen), findsOneWidget);
      expect(
        tester.widget<PremiumScreen>(find.byType(PremiumScreen)).source,
        PremiumSource.settings,
      );
    });

    testWidgets('Premium on says so with its end date, in protected green, '
        'and opens the Premium screen', (tester) async {
      final s = await pump(tester, _activeUntil);
      final context = tester.element(_card);
      final line = s.premiumActiveUntil(appDate(context, _until));
      expect(_inCard(s.premiumTileActive), findsOneWidget);
      expect(_inCard(line), findsOneWidget);
      expect(find.text(s.premiumGetUnlimited), findsNothing);
      expect(find.text(s.premiumTitle), findsNothing);
      final material = tester.widget<Material>(
        find.descendant(of: _card, matching: find.byType(Material)).first,
      );
      expect(material.color, AppDesign.protectedContainer);
      final icon = tester.widget<Icon>(
        find.descendant(
          of: _card,
          matching: find.byIcon(Icons.all_inclusive_rounded),
        ),
      );
      expect(icon.color, AppDesign.accentTeal);
      expect(
        find.descendant(
          of: _card,
          matching: find.byIcon(Icons.chevron_right_rounded),
        ),
        findsOneWidget,
      );

      await tester.tap(_card);
      await tester.pumpAndSettle();
      expect(find.byType(PremiumScreen), findsOneWidget);
    });

    testWidgets('Premium on with no end date says unlimited data', (
      tester,
    ) async {
      final s = await pump(tester, _activeNoDate);
      expect(_inCard(s.premiumTileActive), findsOneWidget);
      expect(_inCard(s.premiumActiveNoDate), findsOneWidget);

      await tester.tap(_card);
      await tester.pumpAndSettle();
      expect(find.byType(PremiumScreen), findsOneWidget);
    });

    testWidgets('Enter a code opens the code box, and names no price and no '
        'way to buy', (tester) async {
      final s = await pump(tester, _codesOnly);
      expect(_inCard(s.premiumEnterCode), findsOneWidget);
      expect(_inCard(s.redeemSubtitle), findsOneWidget);
      final icon = tester.widget<Icon>(
        find.descendant(
          of: _card,
          matching: find.byIcon(Icons.vpn_key_outlined),
        ),
      );
      expect(icon.color, AppDesign.brandBright);
      for (final text in [
        s.premiumTitle,
        s.premiumGetUnlimited,
        s.premiumTileSubtitle,
        s.premiumBuy,
      ]) {
        expect(find.text(text), findsNothing, reason: text);
      }
      // Neutral: the groups' fill, and no border.
      final material = tester.widget<Material>(
        find.descendant(of: _card, matching: find.byType(Material)).first,
      );
      expect(material.color, AppDesign.surfaceLow);
      expect((material.shape! as RoundedRectangleBorder).side, BorderSide.none);

      await tester.tap(_card);
      await tester.pumpAndSettle();
      expect(find.byType(PremiumScreen), findsNothing);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a screen reader hears the card as one button', (tester) async {
      final s = await pump(tester, _offer);
      final handle = tester.ensureSemantics();
      final node = tester.getSemantics(_inCard(s.premiumTitle));
      expect(node.label, contains(s.premiumTitle));
      expect(node.label, contains(s.premiumTileSubtitle));
      expect(node.label, contains(s.premiumGetUnlimited));
      expect(node, isSemantics(isButton: true));
      handle.dispose();
    });
  });

  group('layout', () {
    for (final locale in ['fa', 'ar', 'ur']) {
      testWidgets('[$locale] the card reads right to left', (tester) async {
        final s = await pump(tester, _activeUntil, locale: locale);
        expect(tester.takeException(), isNull);
        final badge = tester.getRect(
          find.descendant(
            of: _card,
            matching: find.byIcon(Icons.all_inclusive_rounded),
          ),
        );
        final title = tester.getRect(_inCard(s.premiumTileActive));
        final chevron = find.descendant(
          of: _card,
          matching: find.byIcon(Icons.chevron_right_rounded),
        );
        // The badge at the start, on the right; the arrow at the end, on
        // the left, pointing the way the line reads.
        expect(badge.left, greaterThan(title.right));
        expect(tester.getRect(chevron).right, lessThan(title.left));
        expect(Directionality.of(tester.element(chevron)), TextDirection.rtl);
        expect(Icons.chevron_right_rounded.matchTextDirection, isTrue);
      });
    }

    testWidgets('[fa] the offer puts its button on the left', (tester) async {
      final s = await pump(tester, _offer, locale: 'fa');
      expect(tester.takeException(), isNull);
      final button = tester.getRect(_inCard(s.premiumGetUnlimited));
      final badge = tester.getRect(
        find.descendant(
          of: _card,
          matching: find.byIcon(Icons.workspace_premium_outlined),
        ),
      );
      expect(button.center.dx, lessThan(badge.center.dx));
    });

    // Long words, three scripts, and the narrowest phone at twice the text
    // size. An overflow anywhere fails the test.
    for (final locale in ['en', 'de', 'ru', 'fa', 'ar', 'uz', 'ja']) {
      for (final MapEntry(key: name, value: info) in _visible.entries) {
        testWidgets('[$locale] $name: no overflow at 320 wide and text '
            'twice the size', (tester) async {
          await pump(
            tester,
            info,
            locale: locale,
            size: const Size(320, 4000),
            textScale: 2,
          );
          expect(tester.takeException(), isNull);
          final card = tester.getRect(_card);
          expect(card.width, lessThanOrEqualTo(320));
          for (final text in tester.widgetList<Text>(
            find.descendant(of: _card, matching: find.byType(Text)),
          )) {
            final rect = tester.getRect(find.byWidget(text));
            expect(rect.left, greaterThanOrEqualTo(card.left), reason: name);
            expect(rect.right, lessThanOrEqualTo(card.right), reason: name);
          }
        });
      }
    }

    testWidgets('on a wide screen the button sits beside the text', (
      tester,
    ) async {
      final s = await pump(tester, _offer, size: const Size(1280, 2400));
      final button = tester.getRect(_inCard(s.premiumGetUnlimited));
      final title = tester.getRect(_inCard(s.premiumTitle));
      final line = tester.getRect(_inCard(s.premiumTileSubtitle));
      expect(button.left, greaterThan(title.right));
      expect(button.left, greaterThan(line.right));
      expect(button.top, lessThan(line.bottom));
    });

    testWidgets('on a narrow phone at a large text size the button moves '
        'under the text', (tester) async {
      final s = await pump(
        tester,
        _offer,
        size: const Size(320, 4000),
        textScale: 2,
      );
      final button = tester.getRect(_inCard(s.premiumGetUnlimited));
      final line = tester.getRect(_inCard(s.premiumTileSubtitle));
      expect(button.top, greaterThan(line.bottom));
    });
  });

  group('on a TV', () {
    setUp(() {
      FormFactor.isTvForTest = true;
      // As main does on a TV: the remote's focus is drawn from the start.
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
    });
    tearDown(() {
      FormFactor.isTvForTest = false;
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic;
    });

    for (final MapEntry(key: name, value: info) in _visible.entries) {
      testWidgets('$name: the card takes focus with a row\'s highlight, and '
          'down reaches the first Connection row', (tester) async {
        final s = await pump(tester, info, size: const Size(960, 2400));
        final card = _focusOf(tester, _cardInk);
        final highlight = _focusHighlight(tester.element(_cardInk));
        // The card's own rounded fill holds its ripple and highlight, as
        // a group's fill holds its rows'.
        expect(
          find.descendant(
            of: _card,
            matching: find
                .ancestor(of: _cardInk, matching: find.byType(Material))
                .first,
          ),
          findsOneWidget,
        );
        expect(_inkLayer(tester, _cardInk), isNot(highlight));

        expect(card.canRequestFocus, isTrue);
        card.requestFocus();
        await tester.pumpAndSettle();
        expect(card.hasPrimaryFocus, isTrue);
        expect(_inkLayer(tester, _cardInk), highlight);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(
          _focusOf(tester, _row(s.myServersTitle)).hasPrimaryFocus,
          isTrue,
        );
        // The row's highlight is the same one, and the card's is gone.
        expect(_inkLayer(tester, _row(s.myServersTitle)), highlight);
        expect(_inkLayer(tester, _cardInk), isNot(highlight));

        // And up comes back to the card.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(card.hasPrimaryFocus, isTrue);
      });
    }

    for (final key in [LogicalKeyboardKey.select, LogicalKeyboardKey.enter]) {
      testWidgets('${key.keyLabel} on the offer opens the Premium screen', (
        tester,
      ) async {
        await pump(tester, _offer, size: const Size(960, 2400));
        _focusOf(tester, _cardInk).requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(find.byType(PremiumScreen), findsOneWidget);
      });

      testWidgets('${key.keyLabel} on Enter a code opens the code box', (
        tester,
      ) async {
        await pump(tester, _codesOnly, size: const Size(960, 2400));
        _focusOf(tester, _cardInk).requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.byType(PremiumScreen), findsNothing);
      });
    }

    // The billing answer can come while Settings is open: it starts with
    // no card until the backend answers, which on a slow network can be
    // after the remote has moved down the list.
    for (final (from, to, change) in [
      (_off, _offer, 'shows'),
      (_offer, _off, 'goes'),
      (_off, _codesOnly, 'shows Enter a code'),
      (_activeUntil, _off, 'goes from Premium on'),
    ]) {
      testWidgets('a row keeps the remote when the card $change', (
        tester,
      ) async {
        final billing = _FixedBilling(from);
        final s = await pumpWith(tester, billing, size: const Size(960, 3000));
        // One row in each of the first three groups.
        for (final title in [s.dnsConfiguration, s.speedTest, s.language]) {
          billing.adoptForTest(from);
          await tester.pumpAndSettle();
          final row = _focusOf(tester, _row(title));
          row.requestFocus();
          await tester.pumpAndSettle();
          expect(row.hasPrimaryFocus, isTrue, reason: title);

          billing.adoptForTest(to);
          await tester.pumpAndSettle();
          expect(row.hasPrimaryFocus, isTrue, reason: title);
          expect(_focusOf(tester, _row(title)), same(row), reason: title);
        }
      });
    }

    testWidgets('the card keeps the remote when Premium turns on', (
      tester,
    ) async {
      final billing = _FixedBilling(_offer);
      final s = await pumpWith(tester, billing, size: const Size(960, 2400));
      final card = _focusOf(tester, _cardInk);
      card.requestFocus();
      await tester.pumpAndSettle();

      billing.adoptForTest(_activeUntil);
      await tester.pumpAndSettle();
      expect(_inCard(s.premiumTileActive), findsOneWidget);
      expect(card.hasPrimaryFocus, isTrue);
    });

    testWidgets('the card asks for no focus of its own when Settings opens', (
      tester,
    ) async {
      // Settings' first focus is what it was before the card: nothing in
      // the list asks for it.
      await pump(tester, _offer, size: const Size(960, 2400));
      expect(_focusOf(tester, _cardInk).hasFocus, isFalse);
    });
  });
}
