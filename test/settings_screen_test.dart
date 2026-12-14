import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/design_system.dart';
import 'package:fortiva_vpn/core/desktop_core.dart';
import 'package:fortiva_vpn/core/form_factor.dart';
import 'package:fortiva_vpn/core/state/app_config_state.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/core/state/referral_state.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/settings_screen.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/app_theme.dart';
import 'helpers/invite_home.dart';

/// The look of Settings (lib/screens/settings_screen.dart) that the
/// redesign set: sentence case headings, rows with a visible ripple, the
/// diagnostics disclosure read with its switch, and the version in the
/// language's own digits, and the website pages the About rows open. What
/// the other rows do is pinned elsewhere (premium_entry_points_test,
/// channel_link_test).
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

  Future<S> pump(WidgetTester tester, {String locale = 'en'}) async {
    // Tall enough to build every row, the footer included.
    tester.view.physicalSize = const Size(400, 3800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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

  for (final locale in ['en', 'fa', 'de']) {
    testWidgets('[$locale] section headings are in sentence case and are '
        'headings', (tester) async {
      final s = await pump(tester, locale: locale);
      for (final title in [
        s.connection,
        s.tools,
        s.settingsGeneral,
        s.account,
        s.about,
      ]) {
        expect(find.text(title), findsOneWidget, reason: title);
        // Scripts with no capitals read the same either way.
        if (title != title.toUpperCase()) {
          expect(find.text(title.toUpperCase()), findsNothing, reason: title);
        }
        final style = tester.widget<Text>(find.text(title)).style;
        expect(style?.fontFamily, isNot('monospace'), reason: title);
      }
      final handle = tester.ensureSemantics();
      expect(
        tester.getSemantics(find.text(s.connection)),
        isSemantics(label: s.connection, isHeader: true),
      );
      handle.dispose();
    });
  }

  testWidgets('the diagnostics disclosure is read with its switch', (
    tester,
  ) async {
    final s = await pump(tester);
    // The switch beside the disclosure; the one that blocks adult content
    // has tests of its own (block_adult_test).
    final share = find.descendant(
      of: find.ancestor(
        of: find.text(s.shareDiagnosticsTitle),
        matching: find.byType(MergeSemantics),
      ),
      matching: find.byType(Switch),
    );
    expect(share, findsOneWidget);
    final handle = tester.ensureSemantics();
    final node = tester.getSemantics(share);
    expect(node.label, contains(s.shareDiagnosticsTitle));
    expect(node.label, contains(s.shareDiagnosticsBody));
    handle.dispose();

    // The text sits beside the switch, on the same row.
    final body = tester.getRect(find.text(s.shareDiagnosticsBody));
    final toggle = tester.getRect(share);
    expect(toggle.left, greaterThan(body.right));
    expect(toggle.center.dy, inInclusiveRange(body.top, body.bottom));
  });

  testWidgets('the diagnostics icon stands beside its title', (tester) async {
    final s = await pump(tester);
    // Not beside the middle of the disclosure under the title, which is
    // eight lines long. The switch stays beside the disclosure (above).
    // The test font is wide enough to wrap the title, so this is its
    // first line.
    final icon = tester.getCenter(find.byIcon(Icons.troubleshoot_outlined));
    final title = find.text(s.shareDiagnosticsTitle);
    final style = tester.widget<Text>(title).style!;
    final firstLine = style.fontSize! * style.height!;
    expect(icon.dy, closeTo(tester.getTopLeft(title).dy + firstLine / 2, 1));
    // The disclosure is set at the reading size, not as fine print.
    final body = tester.widget<Text>(find.text(s.shareDiagnosticsBody));
    expect(body.style?.fontSize, AppDesign.textTheme.bodyMedium?.fontSize);
    expect(body.style?.color, AppDesign.textSecondary);
  });

  testWidgets('the bar takes a tone once the groups scroll under it', (
    tester,
  ) async {
    await pump(tester);
    tester.view.physicalSize = const Size(400, 700);
    await tester.pumpAndSettle();
    Color? bar() => tester
        .widget<Material>(
          find
              .descendant(
                of: find.byType(AppBar),
                matching: find.byType(Material),
              )
              .first,
        )
        .color;
    expect(bar(), AppDesign.canvas);
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(bar(), AppDesign.surface);
  });

  testWidgets('rows are tall enough and show their ripple on the group', (
    tester,
  ) async {
    final s = await pump(tester);
    for (final title in [
      s.myServersTitle,
      s.dnsConfiguration,
      s.speedTest,
      s.language,
      s.deleteAccount,
      s.privacyPolicy,
      s.website,
    ]) {
      final row = find.ancestor(
        of: find.text(title),
        matching: find.byType(InkWell),
      );
      expect(row, findsOneWidget, reason: title);
      expect(
        tester.getSize(row).height,
        greaterThanOrEqualTo(SettingsScreen.rowMinHeight),
        reason: title,
      );
      // The ink paints on the nearest Material, which must be the group's
      // fill and not something under it.
      final material = tester.widget<Material>(
        find.ancestor(of: row, matching: find.byType(Material)).first,
      );
      expect(material.color, AppDesign.surfaceLow, reason: title);
    }
  });

  testWidgets('links that leave the app say so, and Delete account has no '
      'arrow', (tester) async {
    final s = await pump(tester);
    Finder inRow(String title, IconData icon) => find.descendant(
      of: find.ancestor(of: find.text(title), matching: find.byType(InkWell)),
      matching: find.byIcon(icon),
    );

    for (final title in [s.privacyPolicy, s.website, s.contactUs]) {
      expect(
        inRow(title, Icons.open_in_new_rounded),
        findsOneWidget,
        reason: title,
      );
    }
    expect(inRow(s.dnsConfiguration, Icons.chevron_right_rounded), findsOne);
    expect(inRow(s.deleteAccount, Icons.chevron_right_rounded), findsNothing);
    expect(
      tester.widget<Text>(find.text(s.deleteAccount)).style?.color,
      AppDesign.error,
    );
  });

  // The site names Arabic by region, ar-ae, and has German and Japanese
  // too. site_links_test checks every language.
  for (final (locale, prefix) in [
    ('en', ''),
    ('ar', '/ar-ae'),
    ('de', '/de'),
    ('ja', '/ja'),
  ]) {
    testWidgets('[$locale] Privacy Policy and Website open the site in the '
        'app\'s language', (tester) async {
      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final launched = <String>[];
      messenger.setMockMethodCallHandler(launcher, (call) async {
        if (call.method == 'launch') {
          launched.add((call.arguments as Map)['url'] as String);
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));

      final s = await pump(tester, locale: locale);
      await tester.tap(find.text(s.privacyPolicy));
      await tester.pump();
      await tester.tap(find.text(s.website));
      await tester.pump();
      expect(launched, [
        'https://fortivavpn.com$prefix/privacy',
        'https://fortivavpn.com$prefix/',
      ]);
    });
  }

  testWidgets('Endpoint Analysis says what its screen shows and claims no '
      'leak monitoring', (tester) async {
    // The screen shows an IP address and where it is. It runs no leak
    // test and watches nothing on its own, and the row's old subtitle,
    // "IP transparency & leak monitoring", is in a store image.
    final s = await pump(tester);
    expect(s.privacyDashboardSubtitle, 'Your IP address and its location');
    expect(find.text(s.privacyDashboardSubtitle), findsOneWidget);
    expect(
      find.textContaining(RegExp('leak|monitor', caseSensitive: false)),
      findsNothing,
    );
  });

  testWidgets('the version is in the language\'s own digits', (tester) async {
    await pump(tester, locale: 'fa');
    expect(find.textContaining('۱.۱۱.۰'), findsOneWidget);
    expect(find.textContaining('1.11.0'), findsNothing);
  });

  for (final locale in ['fa', 'ar', 'ur']) {
    testWidgets('[$locale] the footer\'s words keep the 12.5sp floor', (
      tester,
    ) async {
      final s = await pump(tester, locale: locale);
      for (final words in [s.copyright, s.openSourceLicence]) {
        final style = tester.widget<Text>(find.text(words)).style;
        expect(style?.fontSize, greaterThanOrEqualTo(12.5), reason: words);
        expect(style?.color, AppDesign.textTertiary, reason: words);
      }
    });
  }

  testWidgets('the delete confirmation starts on Keep my account', (
    tester,
  ) async {
    final s = await pump(tester);
    await tester.tap(find.text(s.deleteAccount));
    await tester.pumpAndSettle();
    final keep = find.ancestor(
      of: find.text(s.deleteAccountCancel),
      matching: find.byType(TextButton),
    );
    expect(tester.widget<TextButton>(keep).autofocus, isTrue);
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(
      focused?.findAncestorWidgetOfExactType<TextButton>(),
      tester.widget<TextButton>(keep),
    );
    await tester.tap(keep);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  group('the invite row', () {
    Future<void> pumpWith(WidgetTester tester, AppConfigState config) async {
      tester.view.physicalSize = const Size(400, 3400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppConfigState>.value(value: config),
            ChangeNotifierProvider<LocaleState>(create: (_) => LocaleState()),
            ChangeNotifierProvider<ReferralState>(
              create: (_) => ReferralState(),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            theme: appThemeFor(const Locale('en')),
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
    }

    testWidgets('under the tree rule says friends add data, never earn', (
      tester,
    ) async {
      await pumpWith(tester, await inviteConfig(referralRules: 'tree'));
      expect(find.text('Invite friends'), findsOneWidget);
      expect(find.text('Friends add to your daily data'), findsOneWidget);
      expect(find.text('Earn extra daily data'), findsNothing);
    });

    testWidgets('under today\'s rule is as it was', (tester) async {
      await pumpWith(tester, await inviteConfig(referralRules: 'flat'));
      expect(find.text('Earn extra daily data'), findsOneWidget);
      expect(find.text('Friends add to your daily data'), findsNothing);
    });

    testWidgets('while the rule is not known, says the line that is true '
        'under both rules', (tester) async {
      // An older backend names no rule, and no referral answer is loaded:
      // the tree may be on, so the row never says earn.
      await pumpWith(tester, await inviteConfig());
      expect(find.text('Friends add to your daily data'), findsOneWidget);
      expect(find.text('Earn extra daily data'), findsNothing);
    });
  });
  group('the diagnostics text on each platform', () {
    tearDown(() {
      FormFactor.isTvForTest = false;
      DesktopCore.macOSForTest = null;
    });

    /// The three texts the switch can have, and which one this platform
    /// shows.
    void expectOnly(S s, String text) {
      for (final body in [
        s.shareDiagnosticsBody,
        s.shareDiagnosticsBodyIos,
        s.shareDiagnosticsBodyDesktop,
      ]) {
        expect(find.text(body), body == text ? findsOneWidget : findsNothing);
      }
    }

    testWidgets('an Android phone keeps the Android text', (tester) async {
      final s = await pump(tester);
      expectOnly(s, s.shareDiagnosticsBody);
    });

    testWidgets('an Android TV keeps the Android text', (tester) async {
      FormFactor.isTvForTest = true;
      final s = await pump(tester);
      expectOnly(s, s.shareDiagnosticsBody);
    });

    testWidgets('iOS keeps the iOS text, which names no carrier', (
      tester,
    ) async {
      final s = await pump(tester);
      expectOnly(s, s.shareDiagnosticsBodyIos);
      expect(find.textContaining('carrier'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    // DesktopCore.active is what Windows and macOS share. A test can only
    // set it through macOSForTest, because Platform.isWindows reads the
    // machine the test runs on.
    testWidgets(
      'Windows and macOS show the computer text, as the first-run '
      'screen does',
      (tester) async {
        DesktopCore.macOSForTest = true;
        final s = await pump(tester);
        expectOnly(s, s.shareDiagnosticsBodyDesktop);
        final body = s.shareDiagnosticsBodyDesktop;
        for (final word in ['Android', 'Google Play', 'phone', 'carrier']) {
          expect(body, isNot(contains(word)), reason: word);
        }
      },
      variant: TargetPlatformVariant({
        TargetPlatform.windows,
        TargetPlatform.macOS,
      }),
    );

    testWidgets('the computer text is in the language of the app', (
      tester,
    ) async {
      DesktopCore.macOSForTest = true;
      final s = await pump(tester, locale: 'fa');
      expectOnly(s, s.shareDiagnosticsBodyDesktop);
      expect(s.shareDiagnosticsBodyDesktop, isNot(contains('Sends')));
    });
  });
}
