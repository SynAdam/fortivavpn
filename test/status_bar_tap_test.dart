import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/core/status_bar_tap.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/widgets/language_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// iOS's status bar tap does not close a sheet.
///
/// The engine sends a status bar tap as a touch down and up at (0, 0), with
/// 0 as their device. On the iOS 27.2 iPad simulator a tap on the language
/// button in the home header also counted as one, and that touch, landing on
/// the new sheet's barrier, closed the language sheet at once.
void main() {
  ui.PointerDataPacket statusBar(ui.PointerChange change) =>
      ui.PointerDataPacket(
        data: [
          ui.PointerData(change: change, kind: ui.PointerDeviceKind.touch),
        ],
      );

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('only the engine status bar touch is one', () {
    ui.PointerData touch({
      int device = 0,
      double x = 0,
      double y = 0,
      ui.PointerChange change = ui.PointerChange.down,
      ui.PointerDeviceKind kind = ui.PointerDeviceKind.touch,
    }) => ui.PointerData(
      device: device,
      physicalX: x,
      physicalY: y,
      change: change,
      kind: kind,
    );

    expect(StatusBarTap.isStatusBarTouch(touch()), isTrue);
    expect(
      StatusBarTap.isStatusBarTouch(touch(change: ui.PointerChange.up)),
      isTrue,
    );
    // A real touch has a device of its own, and is somewhere on the page.
    expect(StatusBarTap.isStatusBarTouch(touch(device: 4471)), isFalse);
    expect(StatusBarTap.isStatusBarTouch(touch(y: 120)), isFalse);
    expect(
      StatusBarTap.isStatusBarTouch(touch(kind: ui.PointerDeviceKind.mouse)),
      isFalse,
    );
    expect(
      StatusBarTap.isStatusBarTouch(touch(change: ui.PointerChange.add)),
      isFalse,
    );
  });

  /// The home header's language button, under a status bar.
  Future<void> pump(WidgetTester tester, {required bool install}) async {
    tester.view.padding = const FakeViewPadding(top: 48);
    addTearDown(tester.view.reset);
    final dispatcher = tester.binding.platformDispatcher;
    final handler = dispatcher.onPointerDataPacket;
    addTearDown(() => dispatcher.onPointerDataPacket = handler);
    if (install) StatusBarTap.install(dispatcher);

    final locale = LocaleState();
    addTearDown(locale.dispose);
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [StatusBarTap.observer],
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

  /// The language button's tap, and right after it the status bar touch
  /// iOS sent for the same tap.
  Future<void> tapLanguageNearTheTop(WidgetTester tester) async {
    await tester.tap(find.byType(LanguageButton));
    await tester.pump();
    final dispatcher = tester.binding.platformDispatcher;
    dispatcher.onPointerDataPacket!(statusBar(ui.PointerChange.down));
    dispatcher.onPointerDataPacket!(statusBar(ui.PointerChange.up));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'without the filter the status bar touch closes the language sheet',
    (tester) async {
      await pump(tester, install: false);
      await tapLanguageNearTheTop(tester);
      expect(find.byType(BottomSheet), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'the language sheet stays open through the status bar touch',
    (tester) async {
      await pump(tester, install: true);
      await tapLanguageNearTheTop(tester);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text('Deutsch'), findsOneWidget);

      // A tap on the barrier still closes it.
      await tester.tapAt(const Offset(20, 200));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'with no sheet open the status bar tap still scrolls the page to the top',
    (tester) async {
      await pump(tester, install: true);
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      final list = tester.state<ScrollableState>(find.byType(Scrollable));
      expect(list.position.pixels, greaterThan(0));

      final dispatcher = tester.binding.platformDispatcher;
      dispatcher.onPointerDataPacket!(statusBar(ui.PointerChange.down));
      dispatcher.onPointerDataPacket!(statusBar(ui.PointerChange.up));
      await tester.pumpAndSettle();
      expect(list.position.pixels, 0);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'Android gets no filter',
    (tester) async {
      final dispatcher = tester.binding.platformDispatcher;
      final handler = dispatcher.onPointerDataPacket;
      StatusBarTap.install(dispatcher);
      expect(dispatcher.onPointerDataPacket, same(handler));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
