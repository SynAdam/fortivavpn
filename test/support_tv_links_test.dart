import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/form_factor.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/widgets/focus_ring.dart';
import 'package:fortiva_vpn/widgets/message_links.dart';
import 'package:fortiva_vpn/widgets/tappable.dart';

import 'helpers/app_theme.dart';

/// The properties worth pinning: on a TV each address in a support chat
/// message that opens is also a button under the text, which a remote can
/// move to and press, once for each address, in the order they are
/// written and in the message's own direction; the white ring draws around
/// the button the remote is on; a phone, Windows and a Mac get no button.

final _everyPlatform = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
  TargetPlatform.windows,
  TargetPlatform.macOS,
});

/// A TV's screen: 1920 by 1080 pixels, 960 by 540 in logical pixels.
void _tvScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
}

/// Let the TV's first focus run. It waits a turn of the event loop, which
/// a pump with no duration does not give.
Future<void> _settleFocus(WidgetTester tester) async {
  await tester.pump(Duration.zero);
  await tester.pump(Duration.zero);
}

void main() {
  setUp(() => FormFactor.isTvForTest = true);

  tearDown(() {
    FormFactor.isTvForTest = false;
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic;
  });

  /// A message [width] wide on a TV's screen, about as wide as an answer
  /// there, with a button above it and one below it at
  /// the side the message starts on, as Copy and the thumbs sit under an
  /// answer in the chat. Returns what was opened.
  Future<List<Uri>> pump(
    WidgetTester tester,
    String text, {
    String language = 'en',
    double width = 760,
    bool links = true,
  }) async {
    _tvScreen(tester);
    // A TV is always in keyboard mode (main).
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    final opened = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: appThemeFor(const Locale('en')),
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        builder: (context, child) => FocusRing(child: child!),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                textDirection: language == 'fa'
                    ? TextDirection.rtl
                    : TextDirection.ltr,
                children: [
                  TextButton(onPressed: () {}, child: const Text('Above')),
                  LinkedMessageText(
                    text,
                    language: language,
                    onOpen: links ? opened.add : null,
                  ),
                  TextButton(onPressed: () {}, child: const Text('Below')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await _settleFocus(tester);
    return opened;
  }

  /// The buttons under the message.
  Finder buttons() => find.descendant(
    of: find.byType(LinkedMessageText),
    matching: find.byType(Tappable),
  );

  /// What the [n]th button shows, without the marks that keep an address
  /// together.
  String label(WidgetTester tester, int n) => MessageLinks.withoutMarks(
    tester
        .widget<Text>(
          find.descendant(of: buttons().at(n), matching: find.byType(Text)),
        )
        .data!,
  );

  /// The text of the message, without its buttons.
  Finder messageText() => find.descendant(
    of: find.byType(SelectionArea),
    matching: find.byType(RichText),
  );

  /// Whether the remote is on the [n]th button.
  bool onButton(WidgetTester tester, int n) => Focus.of(
    tester.element(
      find
          .descendant(of: buttons().at(n), matching: find.byType(Container))
          .first,
    ),
  ).hasPrimaryFocus;

  bool onText(String text) =>
      Focus.of(find.text(text).evaluate().single).hasPrimaryFocus;

  // The ring's own painter, over the whole app.
  final ring = find.byWidgetPredicate(
    (w) => w is CustomPaint && '${w.painter.runtimeType}' == '_RingPainter',
  );

  /// The ring around [control]: 3 outside it, with corners of 16.
  RRect ringAround(WidgetTester tester, Finder control) =>
      RRect.fromRectAndRadius(
        tester.getRect(control).inflate(3),
        const Radius.circular(16),
      );

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    // The ring is placed after a frame and drawn on the next.
    await tester.pump();
    await tester.pump();
  }

  const two =
      'Read https://fortivavpn.com/faq, or fortivavpn.com/help '
      'if it still does not connect.';

  testWidgets('a message with two links shows two buttons, in the order the '
      'links are written', (tester) async {
    await pump(tester, two);
    expect(buttons(), findsNWidgets(2));
    expect(label(tester, 0), 'https://fortivavpn.com/faq');
    expect(label(tester, 1), 'fortivavpn.com/help');
    expect(
      find.descendant(
        of: buttons().at(0),
        matching: find.byIcon(Icons.open_in_new_rounded),
      ),
      findsOneWidget,
    );
    // Under the text.
    final text = tester.getRect(messageText());
    expect(tester.getRect(buttons().at(0)).top, greaterThan(text.bottom));
    // Left to right in an English message, on one line when they fit.
    expect(
      tester.getCenter(buttons().at(0)).dx,
      lessThan(tester.getCenter(buttons().at(1)).dx),
    );
    expect(
      tester.getCenter(buttons().at(0)).dy,
      tester.getCenter(buttons().at(1)).dy,
    );
  });

  testWidgets('the remote moves down to the first button, across to the '
      'next, and on down; the ring is drawn around each', (tester) async {
    await pump(tester, two);
    // The screen starts on the first control, above the message.
    expect(onText('Above'), isTrue);

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(onButton(tester, 0), isTrue);
    expect(
      tester.renderObject(ring),
      paints
        ..rrect(rrect: ringAround(tester, buttons().at(0)))
        ..rrect(
          rrect: ringAround(tester, buttons().at(0)),
          color: FocusRing.color,
        ),
    );

    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(onButton(tester, 1), isTrue);
    expect(
      tester.renderObject(ring),
      paints
        ..rrect(rrect: ringAround(tester, buttons().at(1)))
        ..rrect(
          rrect: ringAround(tester, buttons().at(1)),
          color: FocusRing.color,
        ),
    );

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(onText('Below'), isTrue);
    // Up goes back to the button it came from.
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(onButton(tester, 1), isTrue);
  });

  testWidgets('the centre button, and Enter too, opens the link of the '
      'button the remote is on', (tester) async {
    final opened = await pump(tester, two);
    await press(tester, LogicalKeyboardKey.arrowDown);
    // The centre button of a remote.
    await press(tester, LogicalKeyboardKey.select);
    expect(opened, [Uri.parse('https://fortivavpn.com/faq')]);

    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.enter);
    expect(opened, [
      Uri.parse('https://fortivavpn.com/faq'),
      Uri.parse('https://fortivavpn.com/help'),
    ]);
  });

  testWidgets('a tap on a button opens its link too', (tester) async {
    final opened = await pump(tester, two);
    await tester.tap(buttons().at(1));
    await tester.pump(const Duration(milliseconds: 500));
    expect(opened, [Uri.parse('https://fortivavpn.com/help')]);
  });

  testWidgets('a message with no links shows no button', (tester) async {
    await pump(tester, 'Turn the app off and on again, then try once more.');
    expect(buttons(), findsNothing);
    // The remote goes past the message.
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(onText('Below'), isTrue);
  });

  testWidgets('a phone, Windows and a Mac show no button', (tester) async {
    FormFactor.isTvForTest = false;
    await pump(tester, two);
    expect(buttons(), findsNothing);
    expect(find.byIcon(Icons.open_in_new_rounded), findsNothing);
    // The links in the text still open with a touch or a click.
    final spans = <TextSpan>[];
    tester.renderObject<RenderParagraph>(messageText()).text.visitChildren((
      span,
    ) {
      if (span is TextSpan && span.recognizer != null) spans.add(span);
      return true;
    });
    expect(spans, hasLength(2));
  }, variant: _everyPlatform);

  testWidgets('a message whose links do not open shows no button', (
    tester,
  ) async {
    await pump(tester, two, links: false);
    expect(buttons(), findsNothing);
  });

  testWidgets('an address that does not open gets no button', (tester) async {
    final opened = await pump(
      tester,
      'Open https://fortivavpn.com@example.org/ or https://example.com/a',
    );
    expect(buttons(), findsOneWidget);
    expect(label(tester, 0), 'https://example.com/a');
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    expect(opened, [Uri.parse('https://example.com/a')]);
  });

  testWidgets('an address written twice gets one button', (tester) async {
    await pump(
      tester,
      'See fortivavpn.com/help. Again: https://fortivavpn.com/help and '
      'https://fortivavpn.com/privacy',
    );
    expect(buttons(), findsNWidgets(2));
    expect(label(tester, 0), 'fortivavpn.com/help');
    expect(label(tester, 1), 'https://fortivavpn.com/privacy');
  });

  testWidgets('a Persian message lays the buttons out right to left', (
    tester,
  ) async {
    final opened = await pump(
      tester,
      'راهنما را در fortivavpn.com/help ببینید و حریم خصوصی را در '
      'fortivavpn.com/privacy.',
      language: 'fa',
    );
    expect(buttons(), findsNWidgets(2));
    expect(label(tester, 0), 'fortivavpn.com/help');
    final first = tester.getRect(buttons().at(0));
    final second = tester.getRect(buttons().at(1));
    expect(first.center.dy, second.center.dy);
    expect(first.left, greaterThan(second.right));
    // The first starts at the right edge of the message.
    expect(
      first.right,
      moreOrLessEquals(tester.getRect(find.byType(LinkedMessageText)).right),
    );
    // The address still reads left to right inside its button.
    expect(
      tester
          .widget<Text>(
            find.descendant(of: buttons().at(0), matching: find.byType(Text)),
          )
          .data,
      startsWith('\u2066'),
    );

    // Down to the first, and left to the next, as the text reads.
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(onButton(tester, 0), isTrue);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(onButton(tester, 1), isTrue);
    await press(tester, LogicalKeyboardKey.select);
    expect(opened, [Uri.parse('https://fortivavpn.com/privacy')]);
  });

  testWidgets('a long address fits its button, broken only in its path', (
    tester,
  ) async {
    const address =
        'https://fortivavpn.com/blog/a-long-article-name/with-more-parts/'
        'and-more-of-them-here';
    await pump(tester, 'Read $address today.', width: 500);
    // An overflow is reported as an exception.
    expect(tester.takeException(), isNull);
    expect(buttons(), findsOneWidget);
    expect(label(tester, 0), address);
    expect(tester.getRect(buttons().at(0)).width, lessThanOrEqualTo(500));
    final shown = tester
        .widget<Text>(
          find.descendant(of: buttons().at(0), matching: find.byType(Text)),
        )
        .data!;
    // A line may break after a slash of the path, never inside the host.
    final firstBreak = shown.indexOf('\u200B');
    expect(firstBreak, greaterThan(0));
    expect(
      MessageLinks.withoutMarks(shown.substring(0, firstBreak)),
      'https://fortivavpn.com/',
    );
  });
}
