import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/language_setup_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/app_theme.dart';

/// The first-run language question's heading, "Language" in six scripts
/// with a dot between them, on a screen 320 points wide, such as a small
/// phone or an iPad window in Slide Over. Where the heading wraps, each dot
/// stays on the line of the word after it, so no line ends with a dot.

/// Inter and Vazirmatn under the names the app declares, so the heading
/// wraps where it does on a phone.
Future<void> _loadFonts() async {
  for (final family in ['Inter', 'Vazirmatn']) {
    final loader = FontLoader(family);
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final file = File('assets/fonts/$family/$family-$weight.ttf');
      loader.addFont(
        file.readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
      );
    }
    await loader.load();
  }
}

const _dot = '·';

/// Space between the words, whether a line may break there or not.
bool _space(String c) => c == ' ' || c == ' ';

void main() {
  setUpAll(_loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<RenderParagraph> heading(
    WidgetTester tester,
    Locale locale,
    double textScale, {
    Size size = const Size(320, 640),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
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
        home: LanguageSetupScreen(
          localeState: LocaleState(),
          suggested: locale.languageCode,
          onDone: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    return tester.renderObject<RenderParagraph>(
      find.byWidgetPredicate(
        (w) => w is Text && (w.data ?? '').contains('Язык'),
      ),
    );
  }

  /// Where the characters from [start] to [end] are drawn: more than one
  /// box when they run over two lines.
  List<TextBox> boxesOf(RenderParagraph paragraph, int start, int end) =>
      paragraph.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
      );

  /// Whether two boxes are on one line. Letters from different fonts on
  /// one line have boxes of slightly different heights, so this asks
  /// whether the boxes overlap rather than whether their tops match.
  bool sameLine(TextBox a, TextBox b) => a.top < b.bottom && b.top < a.bottom;

  /// Checks every dot of the heading: on the line of the word after it,
  /// and beside that word, on the side the screen reads from.
  void checkDots(RenderParagraph paragraph, TextDirection direction) {
    final text = paragraph.text.toPlainText();
    final em = paragraph.textScaler.scale(paragraph.text.style!.fontSize!);
    expect(_dot.allMatches(text), hasLength(5));
    for (var i = text.indexOf(_dot); i >= 0; i = text.indexOf(_dot, i + 1)) {
      var start = i + 1;
      while (_space(text[start])) {
        start++;
      }
      var end = text.indexOf(' ', start);
      if (end < 0) end = text.length;
      final word = text.substring(start, end);
      final dot = boxesOf(paragraph, i, i + 1).single;
      final boxes = boxesOf(paragraph, start, end);
      for (final box in boxes) {
        expect(sameLine(dot, box), isTrue, reason: 'the dot before "$word"');
      }
      final left = boxes.map((b) => b.left).reduce((a, b) => a < b ? a : b);
      final right = boxes.map((b) => b.right).reduce((a, b) => a > b ? a : b);
      // The two spaces after the dot, and no more.
      final gap = direction == TextDirection.ltr
          ? left - dot.right
          : dot.left - right;
      expect(gap, inInclusiveRange(0, em), reason: 'the dot before "$word"');
    }
  }

  for (final locale in const [Locale('en'), Locale('fa'), Locale('ru')]) {
    final direction = locale.languageCode == 'fa'
        ? TextDirection.rtl
        : TextDirection.ltr;
    for (final textScale in const [1.0, 1.15, 1.3, 1.6, 2.0]) {
      testWidgets(
        '[${locale.languageCode}] at 320 points and text size $textScale, '
        'each dot stays with the word after it',
        (tester) async {
          final paragraph = await heading(tester, locale, textScale);
          expect(
            Directionality.of(tester.element(find.byType(Scaffold))),
            direction,
          );
          final text = paragraph.text.toPlainText();
          // It wraps, so there is a line end to check.
          expect(
            sameLine(
              boxesOf(paragraph, 0, 1).single,
              boxesOf(paragraph, text.length - 1, text.length).single,
            ),
            isFalse,
          );
          checkDots(paragraph, direction);
        },
      );
    }

    testWidgets('[${locale.languageCode}] on a wide screen the heading is '
        'one line with each dot beside the word after it', (tester) async {
      final paragraph = await heading(
        tester,
        locale,
        1,
        size: const Size(1024, 768),
      );
      final text = paragraph.text.toPlainText();
      expect(
        sameLine(
          boxesOf(paragraph, 0, 1).single,
          boxesOf(paragraph, text.length - 1, text.length).single,
        ),
        isTrue,
      );
      checkDots(paragraph, direction);
    });
  }

  testWidgets('the heading still reads as one header with the six words', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await heading(tester, const Locale('en'), 1);
    final node = tester.getSemantics(
      find.byWidgetPredicate(
        (w) => w is Text && (w.data ?? '').contains('Язык'),
      ),
    );
    expect(node.flagsCollection.isHeader, isTrue);
    for (final word in ['Language', 'زبان', 'اللغة', 'Dil', 'Язык', '言語']) {
      expect(node.label, contains(word));
    }
    handle.dispose();
  });
}
