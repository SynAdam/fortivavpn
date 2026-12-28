import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/desktop_core.dart';
import 'package:fortiva_vpn/core/form_factor.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/data_notice_screen.dart';
import 'package:fortiva_vpn/screens/first_run.dart';
import 'package:fortiva_vpn/screens/language_setup_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/app_theme.dart';

/// The first-run screen that says what the app collects
/// (lib/screens/data_notice_screen.dart) and the first run it is part of
/// (lib/screens/first_run.dart): shown once after the language list on a
/// new install, on every platform, with the text true for that platform; a
/// privacy policy link; a line that continuing agrees to the terms, which
/// opens them; one Continue button that always moves on and is kept; and
/// never shown to an install that finished its first run before.
void main() {
  final en = lookupS(const Locale('en'));

  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    FormFactor.isTvForTest = false;
    DesktopCore.macOSForTest = null;
    LanguageSetupScreen.shownThisRunForTest = false;
    DataNoticeScreen.shownThisRunForTest = false;
  });

  void screen(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  /// A LocaleState as main() has it, from what an earlier run saved. The
  /// country lookup never reaches a network.
  Future<LocaleState> loadedLocale() async {
    final state = LocaleState(backendCountry: () async => null);
    await state.loadLocale();
    return state;
  }

  /// What main() resolves during the splash, for a widget test. The
  /// language suggestion asks the platform with a timeout, which runs on
  /// the real clock, not the test's.
  Future<({LocaleState locale, FirstRunSteps steps})> resolveIn(
    WidgetTester tester,
  ) async {
    final result = await tester.runAsync(() async {
      final state = await loadedLocale();
      return (locale: state, steps: await FirstRunSteps.resolve(state));
    });
    return result!;
  }

  Widget app(
    Widget home, {
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) => MaterialApp(
    locale: locale,
    theme: appThemeFor(locale),
    localizationsDelegates: S.localizationsDelegates,
    supportedLocales: S.supportedLocales,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: home,
  );

  /// The first run as the app shows it, with the steps [prefs] give.
  Future<
    ({
      LocaleState locale,
      List<int> done,
      List<Uri> opened,
      FirstRunSteps steps,
    })
  >
  pumpFirstRun(
    WidgetTester tester, {
    Map<String, Object> prefs = const {},
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) async {
    SharedPreferences.setMockInitialValues(prefs);
    final (locale: state, :steps) = await resolveIn(tester);
    final done = <int>[];
    final opened = <Uri>[];
    await tester.pumpWidget(
      app(
        FirstRun(
          steps: steps,
          localeState: state,
          onDone: () => done.add(1),
          openLink: (url) async {
            opened.add(url);
            return true;
          },
        ),
        locale: locale,
        textScale: textScale,
      ),
    );
    await tester.pumpAndSettle();
    return (locale: state, done: done, opened: opened, steps: steps);
  }

  /// What a closed run left: the notice is due, the language chosen.
  const closedOnNotice = {'pref_locale': 'en', DataNotice.prefKey: 'due'};

  /// The text's scroll, and the one the two links have under it.
  final textScroll = find.byType(Scrollable).first;
  final linksScroll = find.byType(Scrollable).last;

  /// The terms line as it reads, with its linked words in place.
  String termsLine(S l10n) =>
      l10n.firstRunDataTerms(l10n.firstRunDataTermsLink);

  /// The terms line's text on screen.
  RenderParagraph termsParagraph(WidgetTester tester, S l10n) =>
      tester.renderObject<RenderParagraph>(find.text(termsLine(l10n)));

  /// Where the linked words of the terms line are on screen, from the text
  /// before them in the sentence.
  Rect termsLinkRect(WidgetTester tester, S l10n) {
    final paragraph = termsParagraph(tester, l10n);
    final start = l10n.firstRunDataTerms('\uE000').indexOf('\uE000');
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(
        baseOffset: start,
        extentOffset: start + l10n.firstRunDataTermsLink.length,
      ),
    );
    expect(boxes, isNotEmpty);
    final rect = boxes.first.toRect();
    return MatrixUtils.transformRect(paragraph.getTransformTo(null), rect);
  }

  group('who sees it', () {
    test('an install that finished its first run before this screen does '
        'not see it', () async {
      SharedPreferences.setMockInitialValues({'pref_locale': 'fa'});
      final steps = await FirstRunSteps.resolve(await loadedLocale());
      expect(steps.askLanguage, isFalse);
      expect(steps.showNotice, isFalse);
      expect(steps.any, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(DataNotice.prefKey), isNull);
    });

    test('a new install sees the language list, then the screen, and the '
        'screen is kept as due from the start', () async {
      final steps = await FirstRunSteps.resolve(await loadedLocale());
      expect(steps.askLanguage, isTrue);
      expect(steps.showNotice, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(DataNotice.prefKey), 'due');
    });

    test('a person who closed the app on the screen sees it again', () async {
      SharedPreferences.setMockInitialValues(closedOnNotice);
      final steps = await FirstRunSteps.resolve(await loadedLocale());
      expect(steps.askLanguage, isFalse);
      expect(steps.showNotice, isTrue);
    });

    test('after Continue it never shows again, even if the language is '
        'asked once more', () async {
      SharedPreferences.setMockInitialValues({DataNotice.prefKey: 'seen'});
      final steps = await FirstRunSteps.resolve(await loadedLocale());
      expect(steps.askLanguage, isTrue);
      expect(steps.showNotice, isFalse);
    });
  });

  group('the flow', () {
    testWidgets('a new install: language list, then the screen, then home, '
        'and Continue is kept', (tester) async {
      screen(tester, const Size(360, 800));
      final run = await pumpFirstRun(tester);

      expect(find.byType(LanguageSetupScreen), findsOneWidget);
      expect(find.byType(DataNoticeScreen), findsNothing);
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      // Nothing that leads to the home screen has run yet.
      expect(run.done, isEmpty);
      expect(find.byType(DataNoticeScreen), findsOneWidget);
      expect(find.text(en.firstRunDataTitle), findsOneWidget);

      await tester.tap(find.text(en.firstRunDataContinue));
      await tester.pump();
      expect(run.done, [1]);

      // The next launch has nothing to show.
      final next = await resolveIn(tester);
      expect(next.steps.any, isFalse);
    });

    testWidgets('the language chosen on the list is the screen\'s language', (
      tester,
    ) async {
      screen(tester, const Size(360, 2000));
      SharedPreferences.setMockInitialValues({});
      final (locale: state, :steps) = await resolveIn(tester);
      await tester.pumpWidget(
        ListenableBuilder(
          listenable: state,
          builder: (_, _) => app(
            FirstRun(steps: steps, localeState: state, onDone: () {}),
            locale: state.locale ?? const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Deutsch'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      final de = lookupS(const Locale('de'));
      expect(find.text(de.firstRunDataTitle), findsOneWidget);
      expect(find.text(de.firstRunDataContinue), findsOneWidget);
    });

    testWidgets('a person who closed the app on the screen gets the screen '
        'alone', (tester) async {
      screen(tester, const Size(360, 800));
      final run = await pumpFirstRun(tester, prefs: closedOnNotice);
      expect(find.byType(LanguageSetupScreen), findsNothing);
      expect(find.byType(DataNoticeScreen), findsOneWidget);
      await tester.tap(find.text(en.firstRunDataContinue));
      await tester.pump();
      expect(run.done, [1]);
    });

    testWidgets('Continue moves on at once, and a second press does nothing '
        'more', (tester) async {
      screen(tester, const Size(360, 800));
      final run = await pumpFirstRun(tester, prefs: closedOnNotice);
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, en.firstRunDataContinue),
      );
      // The button is always enabled: nothing can leave the person on a
      // Continue that does nothing.
      expect(button.onPressed, isNotNull);
      button.onPressed!();
      button.onPressed!();
      expect(run.done, [1]);
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(DataNotice.prefKey), 'seen');
    });

    testWidgets('the privacy policy opens in the reader\'s language', (
      tester,
    ) async {
      screen(tester, const Size(360, 800));
      final run = await pumpFirstRun(tester, prefs: closedOnNotice);
      await tester.tap(find.text(en.privacyPolicy));
      await tester.pump();
      expect(run.opened, [Uri.parse('https://fortivavpn.com/privacy')]);
      // Opening the policy does not leave the screen.
      expect(run.done, isEmpty);
      expect(find.byType(DataNoticeScreen), findsOneWidget);

      // The site names Chinese by its script, zh-hans. site_links_test
      // checks every language.
      for (final (language, page) in [
        ('fa', 'https://fortivavpn.com/fa/privacy'),
        ('ru', 'https://fortivavpn.com/ru/privacy'),
        ('zh', 'https://fortivavpn.com/zh-hans/privacy'),
      ]) {
        final locale = Locale(language);
        final run = await pumpFirstRun(
          tester,
          prefs: {...closedOnNotice, 'pref_locale': language},
          locale: locale,
        );
        await tester.tap(find.text(lookupS(locale).privacyPolicy));
        await tester.pump();
        expect(run.opened, [Uri.parse(page)], reason: language);
      }
    });

    testWidgets('a tap on the linked words opens the terms in the reader\'s '
        'language, and stays on the screen', (tester) async {
      screen(tester, const Size(360, 800));
      // The site names Arabic by its region, ar-ae. site_links_test checks
      // every language.
      for (final (language, page) in [
        ('en', 'https://fortivavpn.com/terms'),
        ('fa', 'https://fortivavpn.com/fa/terms'),
        ('ar', 'https://fortivavpn.com/ar-ae/terms'),
      ]) {
        final locale = Locale(language);
        final run = await pumpFirstRun(
          tester,
          prefs: {...closedOnNotice, 'pref_locale': language},
          locale: locale,
        );
        await tester.tapAt(termsLinkRect(tester, lookupS(locale)).center);
        await tester.pump();
        expect(run.opened, [Uri.parse(page)], reason: language);
        expect(run.done, isEmpty, reason: language);
        expect(find.byType(DataNoticeScreen), findsOneWidget);
      }
    });

    testWidgets('a screen reader reads the terms line as one link it can '
        'open', (tester) async {
      final semantics = tester.ensureSemantics();
      screen(tester, const Size(360, 800));
      final run = await pumpFirstRun(tester, prefs: closedOnNotice);
      final node = tester.getSemantics(find.text(termsLine(en)));
      expect(
        node,
        matchesSemantics(
          label: termsLine(en),
          isLink: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
        ),
      );
      tester.semantics.tap(find.semantics.byLabel(termsLine(en)));
      await tester.pump();
      expect(run.opened, [Uri.parse('https://fortivavpn.com/terms')]);
      semantics.dispose();
    });
  });

  group('after the splash', () {
    final home = find.byKey(const Key('home-stand-in'));

    /// What main() shows once the splash is gone, with a stand-in for the
    /// home screen.
    Future<void> pumpGate(
      WidgetTester tester, {
      Map<String, Object> prefs = const {},
    }) async {
      SharedPreferences.setMockInitialValues(prefs);
      final (locale: state, :steps) = await resolveIn(tester);
      await tester.pumpWidget(
        app(
          FirstRunGate(
            steps: steps,
            localeState: state,
            home: const Text('home', key: Key('home-stand-in')),
            openLink: (_) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a new install reaches home only after the language list '
        'and Continue', (tester) async {
      screen(tester, const Size(360, 800));
      await pumpGate(tester);
      expect(find.byType(LanguageSetupScreen), findsOneWidget);
      expect(home, findsNothing);

      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(find.byType(DataNoticeScreen), findsOneWidget);
      expect(home, findsNothing);

      await tester.tap(find.text(en.firstRunDataContinue));
      await tester.pumpAndSettle();
      expect(home, findsOneWidget);
      expect(find.byType(FirstRun), findsNothing);
    });

    testWidgets('a run closed on the screen shows it, then home', (
      tester,
    ) async {
      screen(tester, const Size(360, 800));
      await pumpGate(tester, prefs: closedOnNotice);
      expect(find.byType(LanguageSetupScreen), findsNothing);
      expect(find.byType(DataNoticeScreen), findsOneWidget);
      expect(home, findsNothing);

      await tester.tap(find.text(en.firstRunDataContinue));
      await tester.pumpAndSettle();
      expect(home, findsOneWidget);
    });

    testWidgets('an install from before the screen, and one that pressed '
        'Continue, go straight home', (tester) async {
      screen(tester, const Size(360, 800));
      for (final prefs in [
        {'pref_locale': 'en'},
        {'pref_locale': 'en', DataNotice.prefKey: 'seen'},
      ]) {
        await pumpGate(tester, prefs: prefs);
        expect(home, findsOneWidget, reason: '$prefs');
        expect(find.byType(FirstRun), findsNothing, reason: '$prefs');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('the screen notes that this run showed it, also without '
        'the language list', (tester) async {
      screen(tester, const Size(360, 800));
      expect(DataNoticeScreen.shownThisRun, isFalse);
      await pumpGate(tester, prefs: closedOnNotice);
      expect(LanguageSetupScreen.shownThisRun, isFalse);
      expect(DataNoticeScreen.shownThisRun, isTrue);
    });
  });

  group('what it says on each platform', () {
    /// Every line of the screen, for [find.textContaining] checks.
    List<String> shown(WidgetTester tester) => [
      for (final text in tester.widgetList<Text>(find.byType(Text)))
        text.data ?? text.textSpan?.toPlainText() ?? '',
    ];

    void expectCommon(WidgetTester tester) {
      for (final line in [
        en.firstRunDataTitle,
        en.firstRunDataIntro,
        en.firstRunDataDevice,
        en.firstRunDataPlace,
        en.firstRunDataUsage,
        en.firstRunDataTyped,
        en.shareDiagnosticsTitle,
        en.firstRunDataDiagnosticsOn,
        en.privacyPolicy,
        termsLine(en),
        en.firstRunDataContinue,
      ]) {
        expect(find.text(line), findsOneWidget, reason: line);
      }
      // The terms line sits between the privacy policy and Continue.
      final terms = tester.getRect(find.text(termsLine(en)));
      expect(
        terms.top,
        greaterThanOrEqualTo(
          tester.getRect(find.text(en.privacyPolicy)).bottom,
        ),
      );
      expect(
        terms.bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(FilledButton)).top),
      );
      expect(find.byType(FilledButton), findsOneWidget);
    }

    testWidgets('an Android phone says what Android sends', (tester) async {
      screen(tester, const Size(360, 1400));
      await pumpFirstRun(tester, prefs: closedOnNotice);
      expectCommon(tester);
      expect(find.text(en.shareDiagnosticsBody), findsOneWidget);
      expect(find.text(en.shareDiagnosticsBodyIos), findsNothing);
      expect(find.text(en.shareDiagnosticsBodyDesktop), findsNothing);
      // Premium is bought in the Android app, so the list names purchases.
      expect(find.text(en.firstRunDataPurchases), findsOneWidget);
    });

    testWidgets('iOS says what iOS sends, and names no Android or Google '
        'Play', (tester) async {
      screen(tester, const Size(390, 1400));
      await pumpFirstRun(tester, prefs: closedOnNotice);
      expectCommon(tester);
      expect(find.text(en.shareDiagnosticsBodyIos), findsOneWidget);
      expect(find.text(en.shareDiagnosticsBody), findsNothing);
      // The iOS app sells nothing.
      expect(find.text(en.firstRunDataPurchases), findsNothing);
      for (final line in shown(tester)) {
        expect(line, isNot(contains('Android')));
        expect(line, isNot(contains('Google Play')));
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Windows and macOS say what a computer sends: no phone, '
        'carrier, Android or Google Play', (tester) async {
      DesktopCore.macOSForTest = true;
      screen(tester, const Size(1000, 900));
      await pumpFirstRun(tester, prefs: closedOnNotice);
      expectCommon(tester);
      expect(find.text(en.shareDiagnosticsBodyDesktop), findsOneWidget);
      expect(find.text(en.shareDiagnosticsBody), findsNothing);
      // A computer takes a code, which the common lines name, and sells
      // nothing in the app.
      expect(find.text(en.firstRunDataPurchases), findsNothing);
      for (final line in shown(tester)) {
        for (final word in ['Android', 'Google Play', 'phone', 'carrier']) {
          expect(line, isNot(contains(word)), reason: word);
        }
      }
      // A wide window keeps the screen to a readable column.
      expect(tester.getSize(find.byType(DataNoticeScreen)).width, 720);
    });

    test('the text follows the platform the app runs on', () {
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(DataNotice.diagnosticsText(en), en.shareDiagnosticsBody);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(DataNotice.diagnosticsText(en), en.shareDiagnosticsBodyIos);
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      DesktopCore.macOSForTest = true;
      expect(DataNotice.diagnosticsText(en), en.shareDiagnosticsBodyDesktop);
    });

    test('the list names purchases only where the app sells Premium: '
        'Android, not iOS or a computer', () {
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final common = [
        en.firstRunDataDevice,
        en.firstRunDataPlace,
        en.firstRunDataUsage,
        en.firstRunDataTyped,
      ];
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(DataNotice.collected(en), [...common, en.firstRunDataPurchases]);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(DataNotice.collected(en), common);
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      DesktopCore.macOSForTest = true;
      expect(DataNotice.collected(en), common);
    });
  });

  group('on a TV with a remote', () {
    String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

    double offset(WidgetTester tester) =>
        tester.state<ScrollableState>(textScroll).position.pixels;

    testWidgets('the remote reads the text first, then reaches the privacy '
        'policy, the terms and Continue, and the centre key continues', (
      tester,
    ) async {
      FormFactor.isTvForTest = true;
      screen(tester, const Size(960, 540));
      final run = await pumpFirstRun(tester, prefs: closedOnNotice);

      // More text than fits: the remote starts on it.
      final position = tester.state<ScrollableState>(textScroll).position;
      expect(position.maxScrollExtent, greaterThan(0));
      expect(focused(), 'data notice text');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(offset(tester), greaterThan(0));
      expect(focused(), 'data notice text');

      // At the end of the text the arrow moves on.
      for (var i = 0; i < 10 && focused() == 'data notice text'; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      expect(offset(tester), position.maxScrollExtent);
      // The privacy policy link comes after the text.
      expect(focused(), 'data notice policy');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(focused(), 'data notice terms');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(focused(), 'data notice continue');
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(run.done, [1]);
    });

    testWidgets('up from Continue goes back through the terms and the '
        'privacy policy to the text, which scrolls back up', (tester) async {
      FormFactor.isTvForTest = true;
      screen(tester, const Size(960, 540));
      final run = await pumpFirstRun(tester, prefs: closedOnNotice);
      for (var i = 0; i < 12 && focused() != 'data notice continue'; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      expect(focused(), 'data notice continue');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(focused(), 'data notice terms');
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(run.opened, [Uri.parse('https://fortivavpn.com/terms')]);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(focused(), 'data notice policy');
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(run.opened, [
        Uri.parse('https://fortivavpn.com/terms'),
        Uri.parse('https://fortivavpn.com/privacy'),
      ]);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(focused(), 'data notice text');
      for (var i = 0; i < 10 && offset(tester) > 0; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
      }
      expect(offset(tester), 0);
      expect(run.done, isEmpty);
    });

    testWidgets('when all of it fits, the remote starts on Continue', (
      tester,
    ) async {
      FormFactor.isTvForTest = true;
      screen(tester, const Size(960, 1000));
      final run = await pumpFirstRun(tester, prefs: closedOnNotice);
      expect(
        tester.state<ScrollableState>(textScroll).position.maxScrollExtent,
        0,
      );
      expect(focused(), 'data notice continue');
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(run.done, [1]);
    });

    testWidgets('a phone puts no focus on the text', (tester) async {
      screen(tester, const Size(360, 640));
      await pumpFirstRun(tester, prefs: closedOnNotice);
      expect(focused(), isNot('data notice text'));
      expect(focused(), isNot('data notice continue'));
    });
  });

  group('layout', () {
    testWidgets('right to left: the lines start at the right edge, with the '
        'dot on their right', (tester) async {
      screen(tester, const Size(360, 1400));
      await pumpFirstRun(
        tester,
        prefs: {...closedOnNotice, 'pref_locale': 'fa'},
        locale: const Locale('fa'),
      );
      final fa = lookupS(const Locale('fa'));
      final title = tester.getRect(find.text(fa.firstRunDataTitle));
      final point = tester.getRect(find.text(fa.firstRunDataDevice));
      final body = tester.getRect(find.text(fa.shareDiagnosticsBody));
      expect(title.right, moreOrLessEquals(360 - 24, epsilon: 1));
      expect(body.right, moreOrLessEquals(360 - 24, epsilon: 1));
      // The dot is the start of the line, so it sits right of the text.
      final dot = tester.getRect(
        find
            .ancestor(
              of: find.text(fa.firstRunDataDevice),
              matching: find.byType(Row),
            )
            .first,
      );
      expect(dot.right, moreOrLessEquals(360 - 24, epsilon: 1));
      expect(point.right, lessThan(dot.right - 12));
      expect(
        Directionality.of(tester.element(find.text(fa.firstRunDataTitle))),
        TextDirection.rtl,
      );
    });

    for (final code in ['ar', 'fa', 'ur']) {
      testWidgets('[$code] the terms line reads from the right, with the '
          'linked words where the sentence puts them', (tester) async {
        // Wide enough, and the text small enough, for the line to be one
        // line, so every part of it can be placed against the linked words.
        // The test font draws every letter as wide as it is high.
        screen(tester, const Size(700, 1400));
        final locale = Locale(code);
        await pumpFirstRun(
          tester,
          prefs: {...closedOnNotice, 'pref_locale': code},
          locale: locale,
          textScale: 0.75,
        );
        final l10n = lookupS(locale);
        final paragraph = termsParagraph(tester, l10n);
        expect(paragraph.textDirection, TextDirection.rtl);
        final line = tester.getRect(find.text(termsLine(l10n)));
        final link = termsLinkRect(tester, l10n);
        final whole = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: termsLine(l10n).length),
        );
        expect(whole.map((box) => box.top).toSet(), hasLength(1));
        // The line starts at the right edge, where the privacy policy's
        // icon does.
        expect(line.right, moreOrLessEquals(700 - 16 - 12, epsilon: 1));

        // What comes before the linked words is right of them, and what
        // comes after is left of them.
        final parts = l10n.firstRunDataTerms('\uE000').split('\uE000');
        expect(parts, hasLength(2));
        Rect partRect(int start, int end) => MatrixUtils.transformRect(
          paragraph.getTransformTo(null),
          paragraph
              .getBoxesForSelection(
                TextSelection(baseOffset: start, extentOffset: end),
              )
              .map((box) => box.toRect())
              .reduce((a, b) => a.expandToInclude(b)),
        );
        final before = parts.first.trim();
        if (before.isNotEmpty) {
          final rect = partRect(0, parts.first.trimRight().length);
          expect(rect.left, greaterThanOrEqualTo(link.right - 1));
        }
        final after = parts.last.trim();
        if (after.isNotEmpty) {
          final start =
              parts.first.length +
              l10n.firstRunDataTermsLink.length +
              (parts.last.length - parts.last.trimLeft().length);
          final rect = partRect(start, start + after.length);
          expect(rect.right, lessThanOrEqualTo(link.left + 1));
        }
        expect(before.isNotEmpty || after.isNotEmpty, isTrue);
      });
    }

    for (final code in LocaleState.supportedLanguages.keys) {
      testWidgets('[$code] a small phone at twice the text size: nothing '
          'overflows, Continue stays on screen and every line can be '
          'scrolled to', (tester) async {
        screen(tester, const Size(320, 568));
        final locale = Locale(code);
        await pumpFirstRun(
          tester,
          prefs: {...closedOnNotice, 'pref_locale': code},
          locale: locale,
          textScale: 2,
        );
        final l10n = lookupS(locale);
        final button = tester.getRect(find.byType(FilledButton));
        expect(button.bottom, lessThanOrEqualTo(568));
        expect(
          tester.getRect(find.text(l10n.privacyPolicy)).top,
          lessThan(568),
        );
        // The terms line comes after the privacy policy, and the links'
        // own scroll brings all of it above Continue.
        expect(
          tester.getRect(find.text(termsLine(l10n))).top,
          greaterThanOrEqualTo(
            tester.getRect(find.text(l10n.privacyPolicy)).bottom,
          ),
        );
        final links = tester.state<ScrollableState>(linksScroll).position;
        links.jumpTo(links.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(
          tester.getRect(find.text(termsLine(l10n))).bottom,
          lessThanOrEqualTo(button.top),
        );
        links.jumpTo(0);
        await tester.pumpAndSettle();

        // The text keeps room to be read between the title bar and the
        // two buttons.
        final position = tester.state<ScrollableState>(textScroll).position;
        expect(position.viewportDimension, greaterThan(200));
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        final last = tester.getRect(find.text(l10n.shareDiagnosticsBody));
        final link = tester.getRect(find.text(l10n.privacyPolicy));
        expect(last.bottom, lessThanOrEqualTo(link.top));
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('the strings', () {
    Map<String, dynamic> read(String lang) =>
        jsonDecode(File('lib/l10n/app_$lang.arb').readAsStringSync())
            as Map<String, dynamic>;
    const keys = [
      'shareDiagnosticsBodyDesktop',
      'firstRunDataTitle',
      'firstRunDataIntro',
      'firstRunDataDevice',
      'firstRunDataPlace',
      'firstRunDataUsage',
      'firstRunDataTyped',
      'firstRunDataPurchases',
      'firstRunDataDiagnosticsOn',
      'firstRunDataContinue',
      'firstRunDataTerms',
      'firstRunDataTermsLink',
    ];
    final english = read('en');

    test('are in all 19 languages, translated, with none of the marks the '
        'app does not use, and name no Android or Google Play', () {
      expect(LocaleState.supportedLanguages, hasLength(19));
      for (final lang in LocaleState.supportedLanguages.keys) {
        final arb = read(lang);
        // How each language writes Android and Google Play in its own
        // Android text.
        final android = <String>{
          'Android',
          'Google Play',
          ...RegExp(
            r'(Android|Google Play|اندروید|گوگل پلی|أندرويد|اینڈرائیڈ)',
          ).allMatches(arb['shareDiagnosticsBody'] as String).map((m) => m[0]!),
        };
        for (final key in keys) {
          final value = arb[key];
          expect(value, isA<String>(), reason: '$lang $key');
          value as String;
          if (lang != 'en') {
            expect(value, isNot(english[key]), reason: '$lang $key');
          }
          expect(
            value,
            isNot(matches(RegExp('[–—‘’“”…]'))),
            reason: '$lang $key',
          );
          for (final word in android) {
            expect(value.contains(word), isFalse, reason: '$lang $key $word');
          }
        }
      }
    });

    test('the English terms line is the one approved on 2026-12-21', () {
      expect(termsLine(en), 'By continuing you agree to the Terms');
    });

    // The title of the website's terms page in each language, as the site
    // had it on 2026-12-22 (terms.heading in the backend's src/locales).
    // English shortens Terms of Service to Terms, as approved. Bengali came
    // later: the site's Bengali terms page takes this title. Until the site
    // has it, the Bengali link opens the English page (site_links.dart).
    const termsTitle = {
      'ar': 'شروط الخدمة',
      'bn': 'সেবার শর্তাবলি',
      'de': 'Nutzungsbedingungen',
      'en': 'Terms',
      'es': 'Términos de servicio',
      'fa': 'شرایط استفاده از خدمات',
      'fr': "Conditions d'utilisation",
      'hi': 'सेवा की शर्तें',
      'id': 'Ketentuan Layanan',
      'ja': '利用規約',
      'ko': '이용약관',
      'pt': 'Termos de Uso',
      'ru': 'Условия использования',
      'tr': 'Hizmet Koşulları',
      'uk': 'Умови використання',
      'ur': 'سروس کی شرائط',
      'uz': 'Foydalanish shartlari',
      'vi': 'Điều khoản dịch vụ',
      'zh': '服务条款',
    };

    test('in every language the terms line has its linked words once, and '
        'they are the title of the page they open', () {
      expect(
        termsTitle.keys.toSet(),
        LocaleState.supportedLanguages.keys.toSet(),
      );
      for (final lang in LocaleState.supportedLanguages.keys) {
        final arb = read(lang);
        final line = arb['firstRunDataTerms'] as String;
        expect('{terms}'.allMatches(line), hasLength(1), reason: lang);
        expect(arb['firstRunDataTermsLink'], termsTitle[lang], reason: lang);
        // Persian and Urdu write ی and ک, never the Arabic letters.
        if (lang == 'fa' || lang == 'ur') {
          expect(line, isNot(matches(RegExp('[يك]'))), reason: lang);
        }
      }
    });

    test('the computer text keeps the background tests and the last line of '
        'the Android text', () {
      for (final lang in LocaleState.supportedLanguages.keys) {
        final arb = read(lang);
        final desktop = arb['shareDiagnosticsBodyDesktop'] as String;
        final android = arb['shareDiagnosticsBody'] as String;
        // The sentence about what is never seen ends both texts.
        final lastSentence = android
            .split(RegExp(r'(?<=[.。।۔])\s*'))
            .lastWhere((s) => s.trim().isNotEmpty);
        expect(desktop, endsWith(lastSentence.trim()), reason: lang);
      }
      final desktop = english['shareDiagnosticsBodyDesktop'] as String;
      expect(desktop, startsWith('Sends connection reports'));
      expect(desktop, contains('in the background'));
      expect(desktop, contains('public servers shared by others'));
      expect(desktop, contains('Turning it off stops these tests'));
      for (final word in ['carrier', 'model', 'version', 'rating', 'tapped']) {
        expect(desktop, isNot(contains(word)), reason: word);
      }
    });

    // iOS gives apps no carrier, so the iOS app sends none, and its text
    // says so in every language. This text shows on the first-run screen
    // and in Settings on iOS.
    test('the English iOS text names no carrier', () {
      final ios = english['shareDiagnosticsBodyIos'] as String;
      expect(
        ios,
        startsWith(
          'Sends connection reports, your country, device model and system '
          'version, and whether you saw or tapped our messages and invite '
          'card.',
        ),
      );
      for (final word in ['carrier', 'operator', 'network provider']) {
        expect(ios.toLowerCase(), isNot(contains(word)), reason: word);
      }
    });

    // The word each language's Android text uses for the carrier.
    const carrier = {
      'ar': 'شركة الاتصالات',
      'bn': 'অপারেটর',
      'de': 'Netzbetreiber',
      'en': 'carrier',
      'es': 'operador',
      'fa': 'اپراتور',
      'fr': 'opérateur',
      'hi': 'ऑपरेटर',
      'id': 'operator',
      'ja': '通信事業者',
      'ko': '통신사',
      'pt': 'operadora',
      'ru': 'оператор',
      'tr': 'operatör',
      'uk': 'оператор',
      'ur': 'آپریٹر',
      'uz': 'operator',
      'vi': 'nhà mạng',
      'zh': '运营商',
    };

    test('there is a carrier word for each of the 19 languages', () {
      expect(carrier.keys.toSet(), LocaleState.supportedLanguages.keys.toSet());
    });

    for (final lang in carrier.keys) {
      test('[$lang] the iOS text drops the carrier word of the Android text '
          'and keeps the rest', () {
        final arb = read(lang);
        final word = carrier[lang]!.toLowerCase();
        final android = (arb['shareDiagnosticsBody'] as String).toLowerCase();
        final ios = (arb['shareDiagnosticsBodyIos'] as String).toLowerCase();
        final desktop = (arb['shareDiagnosticsBodyDesktop'] as String)
            .toLowerCase();
        // The word is the one this language's Android text uses, so the
        // check below looks for the right thing.
        expect(android, contains(word));
        expect(ios, isNot(contains(word)));
        expect(desktop, isNot(contains(word)));
        // The sentence about what is never seen still ends the iOS text.
        final lastSentence = android
            .split(RegExp(r'(?<=[.。।۔])\s*'))
            .lastWhere((s) => s.trim().isNotEmpty);
        expect(ios, endsWith(lastSentence.trim()));
      });
    }
  });
}
