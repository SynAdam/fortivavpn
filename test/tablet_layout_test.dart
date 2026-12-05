import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/design_system.dart';
import 'package:fortiva_vpn/core/form_factor.dart';
import 'package:fortiva_vpn/core/page_transitions.dart';
import 'package:fortiva_vpn/core/state/app_config_state.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/core/state/referral_state.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/settings_screen.dart';
import 'package:fortiva_vpn/widgets/readable_width.dart';
import 'package:fortiva_vpn/widgets/support_ai_notice.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/app_theme.dart';

/// Two things on a screen wider than the ReadableWidth column, as on an
/// iPad or an Android tablet, that must look right there, and stay as they
/// were on a phone, a TV and a computer:
///
/// - A dialog, the support chat's AI notice among them, is no wider than a
///   Material dialog, so its text wraps instead of running as one line
///   across the screen.
/// - The Settings bar fills the whole width once the list scrolls under
///   it, as on a phone, instead of changing tone only over the column.
///   Its back button and title stay over the column.

class _Screen {
  const _Screen(this.name, this.size, this.ratio, this.top);

  final String name;
  final Size size;
  final double ratio;

  /// The status bar, in logical pixels.
  final double top;

  bool get wide => size.width > ReadableWidth.maxWidth;

  /// Where the ReadableWidth column starts and ends.
  double get columnLeft => wide ? (size.width - ReadableWidth.maxWidth) / 2 : 0;
  double get columnRight => size.width - columnLeft;
}

const _iPad = _Screen('an iPad in portrait', Size(1024, 1366), 2, 24);
const _iPadSideways = _Screen('an iPad on its side', Size(1366, 1024), 2, 24);
const _phone = _Screen('a phone', Size(390, 844), 3, 47);
const _tv = _Screen('a TV', Size(960, 540), 2, 0);
const _window = _Screen('a computer window', Size(1000, 700), 1, 0);

/// An iPad or an Android tablet at the tablet sizes, an iPhone or an
/// Android phone at the phone size.
final _phoneOrTablet = TargetPlatformVariant({
  TargetPlatform.iOS,
  TargetPlatform.android,
});

final _computer = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
  TargetPlatform.linux,
});

void _use(WidgetTester tester, _Screen screen) {
  tester.view.physicalSize = screen.size * screen.ratio;
  tester.view.devicePixelRatio = screen.ratio;
  tester.view.padding = FakeViewPadding(top: screen.top * screen.ratio);
  addTearDown(tester.view.reset);
}

/// An Android TV that says it is one.
void _beTv() {
  FormFactor.isTvForTest = true;
  addTearDown(() => FormFactor.isTvForTest = false);
}

/// Material's own space on each side of a dialog.
const _dialogInset = 40.0;

/// The middle of the bar's back button, from the edge it sits on: in the
/// middle of the 56 wide space at the start of the bar.
const _backFromEdge = kToolbarHeight / 2;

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

  group('a dialog', () {
    /// Opens a dialog with [open] from a page in the column, as the chat
    /// opens the AI notice, and returns where the dialog is drawn.
    Future<Rect> show(
      WidgetTester tester,
      Locale locale,
      Future<Object?> Function(BuildContext) open,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          theme: appThemeFor(locale),
          localizationsDelegates: S.localizationsDelegates,
          supportedLocales: S.supportedLocales,
          home: ReadableWidth(
            child: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => open(context),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return tester.getRect(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.byType(Material),
            )
            .first,
      );
    }

    Future<Rect> notice(WidgetTester tester, Locale locale) async {
      final rect = await show(tester, locale, SupportAiNotice.ask);
      expect(find.byType(SupportAiNotice), findsOneWidget);
      return rect;
    }

    /// Any other dialog of text, such as Settings' question before it
    /// deletes the account: the limit is in the app's theme, for every
    /// dialog.
    Future<Rect> other(WidgetTester tester) => show(
      tester,
      const Locale('en'),
      (context) => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('A question'),
          content: Text(List.filled(12, 'A line of words.').join(' ')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );

    for (final screen in [_iPad, _iPadSideways]) {
      for (final language in ['en', 'fa']) {
        testWidgets(
          '[$language] the AI notice on ${screen.name} is no wider than a '
          'Material dialog, in the middle of the screen',
          variant: _phoneOrTablet,
          (tester) async {
            _use(tester, screen);
            final rect = await notice(tester, Locale(language));
            expect(rect.width, AppDesign.dialogMaxWidth);
            expect(rect.width, lessThan(ReadableWidth.maxWidth));
            expect(rect.center.dx, screen.size.width / 2);
            final l10n = lookupS(Locale(language));
            // The privacy policy link sits inside it, at the start of the
            // line under the body: on the right in Persian.
            final body = tester.getRect(find.text(l10n.supportAiNoticeBody));
            final policy = tester.getRect(
              find.byKey(SupportAiNotice.policyKey),
            );
            expect(rect.contains(policy.topLeft), isTrue);
            expect(rect.contains(policy.bottomRight), isTrue);
            expect(policy.top, greaterThanOrEqualTo(body.bottom));
            if (language == 'fa') {
              expect(policy.right, closeTo(body.right, 1));
            } else {
              expect(policy.left, closeTo(body.left, 1));
            }
            // Its buttons still answer.
            await tester.tap(find.text(l10n.supportAiNoticeNotNow));
            await tester.pumpAndSettle();
            expect(find.byType(SupportAiNotice), findsNothing);
          },
        );
      }

      testWidgets(
        'any other dialog on ${screen.name} is no wider either',
        variant: _phoneOrTablet,
        (tester) async {
          _use(tester, screen);
          final rect = await other(tester);
          expect(rect.width, AppDesign.dialogMaxWidth);
          expect(rect.center.dx, screen.size.width / 2);
        },
      );
    }

    /// The text is wider than the screen, so a dialog takes all the room
    /// Material leaves it, as it did with no upper limit.
    double asBefore(_Screen screen) => screen.size.width - 2 * _dialogInset;

    for (final language in ['en', 'fa']) {
      testWidgets(
        '[$language] the AI notice on a phone is as wide as before',
        variant: _phoneOrTablet,
        (tester) async {
          _use(tester, _phone);
          final rect = await notice(tester, Locale(language));
          expect(rect.width, asBefore(_phone));
          expect(rect.center.dx, _phone.size.width / 2);
        },
      );

      testWidgets('[$language] the AI notice on a TV is as wide as before', (
        tester,
      ) async {
        _beTv();
        _use(tester, _tv);
        final rect = await notice(tester, Locale(language));
        expect(rect.width, asBefore(_tv));
        expect(rect.center.dx, _tv.size.width / 2);
      });

      testWidgets(
        '[$language] the AI notice in a computer window is as wide as before',
        variant: _computer,
        (tester) async {
          _use(tester, _window);
          final rect = await notice(tester, Locale(language));
          expect(rect.width, asBefore(_window));
          expect(rect.center.dx, _window.size.width / 2);
        },
      );
    }

    testWidgets('any other dialog on a TV is as wide as before', (
      tester,
    ) async {
      _beTv();
      _use(tester, _tv);
      expect((await other(tester)).width, asBefore(_tv));
    });

    testWidgets(
      'any other dialog in a computer window is as wide as before',
      variant: _computer,
      (tester) async {
        _use(tester, _window);
        expect((await other(tester)).width, asBefore(_window));
      },
    );
  });

  group('the Settings bar', () {
    /// Opens Settings the way home does.
    Future<void> open(WidgetTester tester, Locale locale) async {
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
            ChangeNotifierProvider<ReferralState>(
              create: (_) => ReferralState(),
            ),
          ],
          child: MaterialApp(
            locale: locale,
            theme: appThemeFor(locale),
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => Navigator.push(
                      context,
                      SlideUpFadeTransition(page: const SettingsScreen()),
                    ),
                    child: const Text('settings'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('settings'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
    }

    Finder barFill() => find
        .descendant(of: find.byType(AppBar), matching: find.byType(Material))
        .first;

    Future<void> scrollUnder(WidgetTester tester) async {
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
    }

    /// The back button sits at the start of the column, on the right in
    /// Persian, and a tap on it closes Settings.
    Future<void> checkBack(
      WidgetTester tester,
      _Screen screen,
      String language,
    ) async {
      final back = tester.getCenter(find.byType(BackButton)).dx;
      expect(
        back,
        language == 'fa'
            ? screen.columnRight - _backFromEdge
            : screen.columnLeft + _backFromEdge,
      );
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsNothing);
    }

    for (final screen in [_iPad, _iPadSideways, _phone]) {
      for (final language in ['en', 'fa']) {
        testWidgets(
          '[$language] on ${screen.name} the bar fills the whole width, '
          'and its back button and title stay over the column',
          variant: _phoneOrTablet,
          (tester) async {
            _use(tester, screen);
            await open(tester, Locale(language));

            // The page itself stays in the column.
            final page = tester.getRect(find.byType(ListView));
            expect(page.left, screen.columnLeft);
            expect(page.right, screen.columnRight);

            expect(tester.widget<Material>(barFill()).color, AppDesign.canvas);
            await scrollUnder(tester);
            expect(tester.widget<Material>(barFill()).color, AppDesign.surface);
            final bar = tester.getRect(barFill());
            expect(bar.left, 0);
            expect(bar.right, screen.size.width);
            expect(bar.top, 0);
            expect(bar.height, screen.top + kToolbarHeight);

            final s = lookupS(Locale(language));
            expect(
              tester.getCenter(find.text(s.settings)).dx,
              screen.size.width / 2,
            );
            await checkBack(tester, screen, language);
          },
        );
      }
    }

    /// On a TV and a computer the bar stays over the column, as it was.
    Future<void> checkAsBefore(
      WidgetTester tester,
      _Screen screen,
      String language,
    ) async {
      await open(tester, Locale(language));
      await scrollUnder(tester);
      expect(tester.widget<Material>(barFill()).color, AppDesign.surface);
      final bar = tester.getRect(barFill());
      expect(bar.left, screen.columnLeft);
      expect(bar.right, screen.columnRight);
      await checkBack(tester, screen, language);
    }

    for (final language in ['en', 'fa']) {
      testWidgets('[$language] on a TV the bar stays over the column, as '
          'before', (tester) async {
        _beTv();
        _use(tester, _tv);
        await checkAsBefore(tester, _tv, language);
      });

      testWidgets(
        '[$language] in a computer window the bar stays over the column, '
        'as before',
        variant: _computer,
        (tester) async {
          _use(tester, _window);
          await checkAsBefore(tester, _window, language);
        },
      );
    }

    test('every bar that changes tone under a list fills the whole width', () {
      final tinted = <String>[];
      for (final file in Directory('lib').listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) continue;
        final source = file.readAsStringSync();
        final bars = 'backgroundColor: AppDesign.appBarColor'
            .allMatches(source)
            .length;
        if (bars == 0) continue;
        tinted.add(file.path);
        expect(
          'FullWidthBar('.allMatches(source).length,
          bars,
          reason: '${file.path}: wrap the AppBar in FullWidthBar',
        );
      }
      // Settings and the screens it opens.
      expect(tinted.length, greaterThanOrEqualTo(6));
    });
  });
}
