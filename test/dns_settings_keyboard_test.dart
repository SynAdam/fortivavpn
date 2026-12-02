import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/dns_settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/app_theme.dart';

/// The DNS fields' keyboard can be closed on iOS.
///
/// The iPhone's decimal pad has no return key, and a tap outside the field
/// did not close it, so on a small iPhone the pad stayed over Save. On iOS
/// the fields take the keyboard of numbers and punctuation, which has a
/// return key, and a tap outside closes it. Android keeps its number pad.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: appThemeFor(null),
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        locale: const Locale('en'),
        home: const DnsSettingsScreen(),
      ),
    );
    await tester.pumpAndSettle();
  }

  TextField field(WidgetTester tester, int index) =>
      tester.widget<TextField>(find.byType(TextField).at(index));

  bool focused(WidgetTester tester, int index) => tester
      .state<EditableTextState>(find.byType(EditableText).at(index))
      .widget
      .focusNode
      .hasFocus;

  testWidgets(
    'on iOS the fields have a return key: Next, then Done',
    (tester) async {
      await pump(tester);

      const numbersAndPunctuation = TextInputType.numberWithOptions(
        signed: true,
        decimal: true,
      );
      expect(field(tester, 0).keyboardType, numbersAndPunctuation);
      expect(field(tester, 1).keyboardType, numbersAndPunctuation);
      expect(field(tester, 0).textInputAction, TextInputAction.next);
      expect(field(tester, 1).textInputAction, TextInputAction.done);
      final editable = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(editable.autocorrect, isFalse);
      expect(editable.enableSuggestions, isFalse);

      await tester.tap(find.byType(TextField).at(0));
      await tester.pump();
      expect(focused(tester, 0), isTrue);

      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pump();
      expect(focused(tester, 1), isTrue);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(focused(tester, 0), isFalse);
      expect(focused(tester, 1), isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'on iOS a tap outside the fields closes the keyboard',
    (tester) async {
      await pump(tester);

      await tester.tap(find.byType(TextField).at(1));
      await tester.pump();
      expect(focused(tester, 1), isTrue);

      await tester.tap(find.text('What is DNS?'));
      await tester.pump();
      expect(focused(tester, 1), isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'Android keeps its number pad and its own way to close it',
    (tester) async {
      await pump(tester);

      const numberPad = TextInputType.numberWithOptions(decimal: true);
      expect(field(tester, 0).keyboardType, numberPad);
      expect(field(tester, 1).keyboardType, numberPad);
      expect(field(tester, 0).textInputAction, isNull);
      expect(field(tester, 1).textInputAction, isNull);
      final editable = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(editable.autocorrect, isTrue);
      expect(editable.enableSuggestions, isTrue);

      await tester.tap(find.byType(TextField).at(0));
      await tester.pump();
      await tester.tap(find.text('What is DNS?'));
      await tester.pump();
      expect(focused(tester, 0), isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
