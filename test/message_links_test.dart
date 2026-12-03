import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/widgets/message_links.dart';

import 'helpers/app_theme.dart';

/// The properties worth pinning: web addresses in a support chat message
/// are found with http, https or as a bare fortivavpn.com address, without
/// the punctuation after them; every http and https address opens, on any
/// site and any path, as written; no other scheme is a link, and an
/// address whose text hides the host it goes to does not open;
/// an address is laid out as one left-to-right run that a line does not
/// break inside while it fits; a tap on a link opens it with a finger or a
/// mouse, the selection does not take that tap, and what is copied from a
/// selection is the text as written.

/// Touch on Android and iOS, and a mouse on Windows and macOS.
final _phones = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});
final _desktops = TargetPlatformVariant({
  TargetPlatform.windows,
  TargetPlatform.macOS,
});
final _everyPlatform = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
  TargetPlatform.windows,
  TargetPlatform.macOS,
});

/// The addresses [text] holds, as written.
List<String> written(String text) => [
  for (final l in MessageLinks.find(text)) text.substring(l.start, l.end),
];

/// What a tap on the addresses in [text] opens, null where nothing opens.
List<Uri?> opened(String text) => [
  for (final l in MessageLinks.find(text)) l.opens ? l.url : null,
];

void main() {
  group('finding addresses', () {
    test('https, http, and a bare fortivavpn.com address', () {
      expect(written('Read https://fortivavpn.com/privacy please'), [
        'https://fortivavpn.com/privacy',
      ]);
      expect(written('Old link http://fortivavpn.com/help here'), [
        'http://fortivavpn.com/help',
      ]);
      expect(written('See fortivavpn.com/fa/privacy for it'), [
        'fortivavpn.com/fa/privacy',
      ]);
      expect(written('Our site is fortivavpn.com'), ['fortivavpn.com']);
      expect(written('Or www.fortivavpn.com/help'), [
        'www.fortivavpn.com/help',
      ]);
      expect(
        MessageLinks.find('See fortivavpn.com/fa/privacy').single.url,
        Uri.parse('https://fortivavpn.com/fa/privacy'),
      );
      expect(written('HTTPS://FortivaVPN.com/Help'), [
        'HTTPS://FortivaVPN.com/Help',
      ]);
    });

    test('punctuation after an address is not part of it', () {
      for (final end in ['.', ',', ')', ']', '!', '?', ':', ';']) {
        expect(written('(see https://fortivavpn.com/privacy$end'), [
          'https://fortivavpn.com/privacy',
        ], reason: end);
      }
      expect(written('[https://fortivavpn.com/help].'), [
        'https://fortivavpn.com/help',
      ]);
      // Persian, Arabic and Urdu commas, question marks, semicolons and
      // full stops.
      for (final end in ['\u060C', '\u061F', '\u061B', '\u06D4']) {
        expect(
          written('صفحه https://fortivavpn.com/privacy$end را ببینید'),
          ['https://fortivavpn.com/privacy'],
          reason: end,
        );
      }
      // A Persian word written right after it, with no space.
      expect(written('https://fortivavpn.com/privacyرا ببینید'), [
        'https://fortivavpn.com/privacy',
      ]);
      // A bracket the address opens itself stays in it.
      expect(written('see https://en.wikipedia.org/wiki/VPN_(app).'), [
        'https://en.wikipedia.org/wiki/VPN_(app)',
      ]);
    });

    test('two addresses in one message', () {
      const text =
          'Help: https://fortivavpn.com/help, privacy: fortivavpn.com/privacy.';
      expect(written(text), [
        'https://fortivavpn.com/help',
        'fortivavpn.com/privacy',
      ]);
      expect(opened(text), [
        Uri.parse('https://fortivavpn.com/help'),
        Uri.parse('https://fortivavpn.com/privacy'),
      ]);
    });

    test('no address', () {
      for (final text in [
        'Turn off Private DNS and connect again.',
        'دیتای موبایل رو امتحان کن.',
        'Version 2.4.2 is out.',
        'https:// alone',
        '',
      ]) {
        expect(MessageLinks.find(text), isEmpty, reason: text);
      }
      // An email address, and a name that goes on past ours.
      expect(written('Write to admin@fortivavpn.com today'), isEmpty);
      expect(
        written('fortivavpn.community and fortivavpn.com.example'),
        isEmpty,
      );
    });
  });

  group('what a tap opens', () {
    test('every http and https address, on any site, as written', () {
      for (final address in [
        'https://fortivavpn.com/privacy',
        'https://www.fortivavpn.com/',
        'https://example.com/fortivavpn.com',
        'https://t.me/fortivavpn',
        'https://fortivavpn.com.example/',
        'https://fortivavpn.com:8443/help',
        'https://192.0.2.10/status',
        'https://[2001:db8::1]:8080/a',
        'https://Example.COM/Page?q=1#top',
        'HTTPS://EXAMPLE.COM/',
      ]) {
        expect(opened(address), [Uri.parse(address)], reason: address);
      }
      // http stays http: the app does not rewrite an address.
      for (final address in [
        'http://fortivavpn.com/privacy',
        'http://example.org/page',
        'http://198.51.100.7:8080/',
      ]) {
        final url = opened(address).single;
        expect(url, Uri.parse(address), reason: address);
        expect(url!.scheme, 'http', reason: address);
      }
      // An address written without a scheme opens over https.
      expect(opened('fortivavpn.com/fa/privacy'), [
        Uri.parse('https://fortivavpn.com/fa/privacy'),
      ]);
    });

    test('the APK download page opens like any other page', () {
      for (final apk in [
        'https://fortivavpn.com/apk',
        'HTTP://FortivaVPN.com/APK/',
      ]) {
        expect(opened(apk), [Uri.parse(apk)], reason: apk);
      }
      expect(opened('fortivavpn.com/apk/lite'), [
        Uri.parse('https://fortivavpn.com/apk/lite'),
      ]);
    });

    test('no other scheme is a link', () {
      for (final text in [
        'javascript:alert(1)',
        'javascript://fortivavpn.com/%0Aalert(1)',
        'intent://scan/#Intent;scheme=zxing;end',
        'file:///etc/hosts',
        'tel:+15555550100',
        'sms:+15555550100',
        'mailto:admin@fortivavpn.com',
        'data:text/html,<script>alert(1)</script>',
        'fortiva://connect',
        'tg://resolve?domain=fortiva_vpn',
        'market://details?id=com.example',
        'ftp://example.org/file',
        'xhttps://example.org/',
      ]) {
        expect(opened(text), isEmpty, reason: text);
      }
      // Only the https address after another scheme's name is a link.
      expect(written('javascript:https://example.org/'), [
        'https://example.org/',
      ]);
    });

    test('an address whose text hides its host does not open', () {
      for (final hidden in [
        // A user name before an @: the host is the part after it.
        'https://fortivavpn.com@example.org/',
        'http://fortivavpn.com@example.org/help',
        'https://fortivavpn.com:443@example.org/',
        'https://user:secret@example.org/',
        'https://@example.org/',
        // A host written with % escapes, whether Uri decodes them or keeps
        // them. A browser decodes them all: the first goes to a host with a
        // Cyrillic a, the others to example.org or past google.com.
        'https://fortivavpn.com%2Eexample.org/',
        'https://%66ortivavpn.com/',
        'https://%D0%B0pple.com/',
        'https://fortivavpn.com%40example.org/',
        'https://www.google.com%E3%80%82example.org/',
        'https://example.org%2Ffortivavpn.com/',
        'https://fortivavpn.com%23.example.org/',
      ]) {
        final links = MessageLinks.find(hidden);
        expect(links, hasLength(1), reason: hidden);
        expect(links.single.opens, isFalse, reason: hidden);
      }
      // In a sentence, the address is still one run that can be copied.
      expect(written('Is https://fortivavpn.com@example.org/ yours?'), [
        'https://fortivavpn.com@example.org/',
      ]);
    });

    test('an address cut inside its host does not open', () {
      // An address ends at the first letter that is not ASCII. Inside the
      // host, the person reads a longer name than the one a tap would open.
      for (final (text, cut) in [
        ('https://münchen.de/', 'https://m'),
        // A Cyrillic м, written as an escape so it can be told apart.
        ('https://paypal.co\u043C/', 'https://paypal.co'),
        ('see https://fortivavpn.co.\u043C ok', 'https://fortivavpn.co'),
        // A combining accent on the last letter of the host.
        ('https://example.org\u0301/', 'https://example.org'),
        ('fortivavpn.comرا ببینید', 'fortivavpn.com'),
        // An invisible character inside the host. The person reads the
        // letters after it as part of the host.
        ('https://fortivavpn.co\u200Bm/premium', 'https://fortivavpn.co'),
        ('https://fortivavpn.co\u00ADm/', 'https://fortivavpn.co'),
        ('fortivavpn.com\u200B.example.org', 'fortivavpn.com'),
        ('https://fortivavpn\u200C.com/', 'https://fortivavpn'),
        ('https://fortivavpn.co\u200D\u2060m', 'https://fortivavpn.co'),
        ('https://fortivavpn.co\u200Em', 'https://fortivavpn.co'),
        ('https://fortivavpn.co\uFEFFm', 'https://fortivavpn.co'),
        // A tag character, outside the Basic Multilingual Plane.
        ('https://fortivavpn.co\u{E0020}m', 'https://fortivavpn.co'),
        // Code points kept for characters that are drawn as nothing, though
        // none is assigned yet.
        ('https://fortivavpn.co\u2065m/premium', 'https://fortivavpn.co'),
        ('https://fortivavpn.co\uFFF0m/premium', 'https://fortivavpn.co'),
        ('https://fortivavpn.co\uFFF8m/premium', 'https://fortivavpn.co'),
        ('https://fortivavpn.co\u{E0000}m/premium', 'https://fortivavpn.co'),
        ('https://fortivavpn.co\u{E0002}m/premium', 'https://fortivavpn.co'),
        ('https://fortivavpn.co\u{E0080}m/premium', 'https://fortivavpn.co'),
        ('https://fortivavpn.co\u{E0FFF}m/premium', 'https://fortivavpn.co'),
        ('fortivavpn.com\u2065.example.org', 'fortivavpn.com'),
        // An override that turns the letters after it around.
        ('https://fortivavpn.com\u202Egro.elpmaxe', 'https://fortivavpn.com'),
        ('https://fortivavpn.com\u200B:8080/', 'https://fortivavpn.com'),
        ('https://fortivavpn.com.\u200B\u043C', 'https://fortivavpn.com'),
        (
          'https://fortivavpn.com\u200F.\u200Bexample',
          'https://fortivavpn.com',
        ),
      ]) {
        final links = MessageLinks.find(text);
        expect(links, hasLength(1), reason: text);
        expect(text.substring(links.single.start, links.single.end), cut);
        expect(links.single.opens, isFalse, reason: text);
      }
      // A mark that sets the direction, after an address and before a space
      // or punctuation, hides nothing: the address opens.
      for (final text in [
        'صفحه https://fortivavpn.com\u200F را ببینید',
        'https://fortivavpn.com\u200E',
        'https://fortivavpn.com\u200F.',
        'https://fortivavpn.com\u200F\u200E). ok',
        '«https://fortivavpn.com\u200F»',
        'fortivavpn.com\u200F، ببینید',
      ]) {
        expect(opened(text), [
          Uri.parse('https://fortivavpn.com'),
        ], reason: text);
      }
      // Punctuation after the host, Persian or not, ends the address there.
      for (final end in ['\u060C', '\u061F', '\u06D4', '\u3002', '\u00BB']) {
        expect(opened('صفحه https://fortivavpn.com$end را ببینید'), [
          Uri.parse('https://fortivavpn.com'),
        ], reason: end);
      }
      // In a path, the link is the part before the letter, underlined, and
      // a tap opens that part.
      expect(opened('https://fa.wikipedia.org/wiki/ویکی\u200Cپدیا'), [
        Uri.parse('https://fa.wikipedia.org/wiki/'),
      ]);
    });
  });

  group('marks', () {
    test('take no room, and copying takes them out again', () {
      const address = 'https://fortivavpn.com/privacy';
      for (final breakable in [false, true]) {
        final shown = MessageLinks.keepTogether(address, breakable: breakable);
        expect(shown, isNot(address));
        expect(MessageLinks.withoutMarks(shown), address);
      }
      // Persian's zero width non-joiner is a letter of the text, not a mark.
      expect(MessageLinks.withoutMarks('می\u200Cشه'), 'می\u200Cشه');
    });

    test('a long address breaks only after a separator in its path', () {
      const address = 'https://fortivavpn.com/help/wont-connect';
      final shown = MessageLinks.keepTogether(address, breakable: true);
      // Each place a line may break follows a separator past the host.
      final breaks = <String>[];
      for (var i = 0, at = 0; i < shown.length; i++) {
        if (shown[i] == '\u200B') breaks.add(address.substring(0, at));
        if (!'\u2066\u2069\u2060\u200B'.contains(shown[i])) at++;
      }
      expect(breaks, [
        'https://fortivavpn.com/',
        'https://fortivavpn.com/help/',
        'https://fortivavpn.com/help/wont-',
      ]);
      // Only a host too long for a line by itself may break, after :// or a
      // dot of the host.
      const short = 'https://fortivavpn.com/help';
      final host = MessageLinks.keepTogether(
        short,
        breakable: true,
        breakHost: true,
      );
      final hostBreaks = <String>[];
      for (var i = 0, at = 0; i < host.length; i++) {
        if (host[i] == '\u200B') hostBreaks.add(short.substring(0, at));
        if (!'\u2066\u2069\u2060\u200B'.contains(host[i])) at++;
      }
      expect(hostBreaks, [
        'https://',
        'https://fortivavpn.',
        'https://fortivavpn.com/',
      ]);
      expect(
        MessageLinks.keepTogether(address).contains('\u200B'),
        isFalse,
        reason: 'an address that fits on a line never breaks',
      );
    });
  });

  group('LinkedMessageText', () {
    Future<List<Uri>> pump(
      WidgetTester tester,
      String text, {
      String language = 'en',
      double width = 360,
    }) async {
      final opened = <Uri>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: appThemeFor(const Locale('en')),
          localizationsDelegates: S.localizationsDelegates,
          supportedLocales: S.supportedLocales,
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: LinkedMessageText(
                  text,
                  language: language,
                  onOpen: opened.add,
                ),
              ),
            ),
          ),
        ),
      );
      // The selection takes the text in on the frame after the first.
      await tester.pump();
      return opened;
    }

    RenderParagraph paragraph(WidgetTester tester) =>
        tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.byType(LinkedMessageText),
            matching: find.byType(RichText),
          ),
        );

    /// The middle of the [n]th address on screen, or of [word] when given.
    Offset centerOf(WidgetTester tester, {int n = 0, String? word}) {
      final p = paragraph(tester);
      final plain = p.text.toPlainText(includeSemanticsLabels: false);
      int start;
      int end;
      if (word != null) {
        start = plain.indexOf(word);
        end = start + word.length;
      } else {
        start = -1;
        for (var i = 0; i <= n; i++) {
          start = plain.indexOf('\u2066', start + 1);
        }
        end = plain.indexOf('\u2069', start) + 1;
      }
      final box = p
          .getBoxesForSelection(
            TextSelection(baseOffset: start, extentOffset: end),
          )
          .first;
      return p.localToGlobal(box.toRect().center);
    }

    testWidgets(
      'a tap on a link opens it, with a finger or a mouse',
      (tester) async {
        final opened = await pump(
          tester,
          'Read https://fortivavpn.com/privacy, or fortivavpn.com/help.',
        );
        await tester.tapAt(centerOf(tester));
        await tester.pump(const Duration(milliseconds: 500));
        expect(opened, [Uri.parse('https://fortivavpn.com/privacy')]);

        await tester.tapAt(
          centerOf(tester, n: 1),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(opened, [
          Uri.parse('https://fortivavpn.com/privacy'),
          Uri.parse('https://fortivavpn.com/help'),
        ]);

        // A tap on the words around them opens nothing.
        await tester.tapAt(centerOf(tester, word: 'Read'));
        await tester.pump(const Duration(milliseconds: 500));
        expect(opened, hasLength(2));
      },
      variant: _everyPlatform,
    );

    testWidgets('a link is underlined and shows a hand to a mouse', (
      tester,
    ) async {
      await pump(tester, 'Read https://fortivavpn.com/privacy now');
      final spans = <TextSpan>[];
      paragraph(tester).text.visitChildren((span) {
        if (span is TextSpan && span.recognizer != null) spans.add(span);
        return true;
      });
      expect(spans, hasLength(1));
      expect(spans.single.style?.decoration, TextDecoration.underline);
      expect(spans.single.mouseCursor, SystemMouseCursors.click);
      // A screen reader gets the address as written.
      expect(spans.single.semanticsLabel, 'https://fortivavpn.com/privacy');
    });

    /// The links of the message on screen: the spans a tap opens.
    List<TextSpan> links(WidgetTester tester) {
      final spans = <TextSpan>[];
      paragraph(tester).text.visitChildren((span) {
        if (span is TextSpan && span.recognizer != null) spans.add(span);
        return true;
      });
      return spans;
    }

    testWidgets(
      'an address on another site, or over http, opens as written',
      (tester) async {
        final opened = await pump(
          tester,
          'Try https://example.com/page or http://example.org/a today',
        );
        expect(links(tester), hasLength(2));
        await tester.tapAt(centerOf(tester));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.tapAt(
          centerOf(tester, n: 1),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(opened, [
          Uri.parse('https://example.com/page'),
          Uri.parse('http://example.org/a'),
        ]);
      },
      variant: _everyPlatform,
    );

    testWidgets('an address whose text hides its host is not a link', (
      tester,
    ) async {
      for (final text in [
        'Open https://fortivavpn.com@example.org/ now',
        // A zero width space inside the host: it reads as
        // https://fortivavpn.com/premium.
        'Open https://fortivavpn.co\u200Bm/premium now',
        // The same with a code point that is drawn as nothing but is not a
        // format character.
        'Open https://fortivavpn.co\u2065m/premium now',
      ]) {
        final opened = await pump(tester, text);
        expect(links(tester), isEmpty, reason: text);
        // Kept together and read out as written, like any other address.
        final plain = paragraph(
          tester,
        ).text.toPlainText(includeSemanticsLabels: false);
        expect(plain, contains('\u2066'), reason: text);
        await tester.tapAt(centerOf(tester));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.tapAt(centerOf(tester), kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 500));
        expect(opened, isEmpty, reason: text);
      }
    });

    testWidgets('a link of another scheme is plain text', (tester) async {
      final opened = await pump(
        tester,
        'Run javascript:alert(1) or intent://scan/#Intent;end or tel:+15555550100',
      );
      expect(links(tester), isEmpty);
      final plain = paragraph(
        tester,
      ).text.toPlainText(includeSemanticsLabels: false);
      expect(plain, isNot(contains('\u2066')));
      for (final word in ['javascript', 'intent', 'tel:']) {
        await tester.tapAt(centerOf(tester, word: word));
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(opened, isEmpty);
    });

    group('copying a selection', () {
      late List<String> clipboard;

      setUp(() {
        clipboard = [];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                clipboard.add((call.arguments as Map)['text'] as String);
              }
              return null;
            });
      });

      tearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      const text = 'Read https://fortivavpn.com/privacy, then fortivavpn.com';

      testWidgets('by touch copies the text as written', (tester) async {
        await pump(tester, text);
        await tester.longPressAt(centerOf(tester, word: 'Read'));
        await tester.pumpAndSettle();
        // "Select all" on Android, "Select All" on iOS.
        await tester.tap(find.textContaining(RegExp(r'^Select [Aa]ll$')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Copy'));
        await tester.pumpAndSettle();
        expect(clipboard, [text]);
      }, variant: _phones);

      testWidgets('by mouse and keyboard copies the text as written', (
        tester,
      ) async {
        await pump(tester, text);
        final p = paragraph(tester);
        final start = p.localToGlobal(Offset.zero);
        final gesture = await tester.startGesture(
          start + const Offset(1, 4),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        await gesture.moveTo(p.localToGlobal(p.size.bottomRight(Offset.zero)));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        final modifier = defaultTargetPlatform == TargetPlatform.macOS
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
        await tester.sendKeyUpEvent(modifier);
        await tester.pump();
        expect(clipboard, [text]);
      }, variant: _desktops);
    });
  });
}
