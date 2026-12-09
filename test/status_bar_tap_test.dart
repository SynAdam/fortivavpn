import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/widgets/language_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// iOS's status bar tap does not close a sheet, and still scrolls a page to
/// the top.
///
/// Up to Flutter 3.38 the engine sent a status bar tap as a touch down and up
/// at (0, 0). On the iOS 27.2 iPad simulator a tap on the language button in
/// the home header also counted as one, and that touch, landing on the new
/// sheet's barrier, closed the language sheet at once; the app dropped that
/// touch while a sheet was open (StatusBarTap, removed with the move to
/// 3.47). Since Flutter 3.47 the engine sends no touch: it sends
/// `handleScrollToTop` on the `flutter/status_bar` channel
/// (FlutterEngine.onStatusBarTap), and a Scaffold scrolls only when nothing
/// covers the top of the page. These tests send that message.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// The home header's language button, under a status bar.
  Future<void> pump(WidgetTester tester) async {
    tester.view.padding = const FakeViewPadding(top: 48);
    addTearDown(tester.view.reset);
    final locale = LocaleState();
    addTearDown(locale.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          appBar: AppBar(actions: [LanguageButton(localeState: locale)]),
          body: ListView(
            children: [
              for (var i = 0; i < 60; i++)
                SizedBox(height: 48, child: Text('row $i')),
            ],
          ),
        ),
      ),
    );
  }

  /// What the engine sends when iOS reads a touch as a status bar tap.
  Future<void> statusBarTap(WidgetTester tester) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.statusBar.name,
      SystemChannels.statusBar.codec.encodeMethodCall(
        const MethodCall('handleScrollToTop'),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the language sheet stays open through the status bar tap', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byType(LanguageButton));
    await tester.pump();
    await statusBarTap(tester);
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('Deutsch'), findsOneWidget);

    // A tap on the barrier still closes it.
    await tester.tapAt(const Offset(20, 200));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets(
    'with no sheet open the status bar tap scrolls the page to the top',
    (tester) async {
      await pump(tester);
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      final list = tester.state<ScrollableState>(find.byType(Scrollable));
      expect(list.position.pixels, greaterThan(0));

      await statusBarTap(tester);
      expect(list.position.pixels, 0);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
