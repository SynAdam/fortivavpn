import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/support_service.dart';
import 'package:fortiva_vpn/core/design_system.dart';
import 'package:fortiva_vpn/core/state/support_state.dart';
import 'package:fortiva_vpn/data/models/support_chat.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/support_screen.dart';
import 'package:fortiva_vpn/widgets/message_links.dart';
import 'package:fortiva_vpn/widgets/typed_text.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/app_theme.dart';
import 'helpers/invite_home.dart' show loadShippedFonts;

/// A Persian answer with a web address, in the chat's narrow bubbles on
/// phones from 320 to 430 wide, with the Arabic-script font the app ships:
/// the address is one left-to-right run, and a line never breaks after
/// https:// or inside the host when they fit on a line. Without the marks
/// that keep it together, the same text in the same bubble does break
/// after https:// (the control in the first test), as a phone showed it.
/// An address in brackets or quotes is never cut inside a word either.

const _address = 'https://fortivavpn.com/privacy';
const _answer = 'برای خواندن سیاست حریم خصوصی این صفحه را باز کنید: $_address';

final _t0 = DateTime.utc(2026, 12, 2, 12);

class _Backend implements SupportService {
  _Backend(this.messages);

  List<Map<String, dynamic>> messages;

  Map<String, dynamic> get _quota => {
    'limit': 10,
    'remaining': 7,
    'conversation_limit': 6,
    'conversation_left': 4,
    'resets_at': _t0.add(const Duration(hours: 8)).toIso8601String(),
    'conversation_resets_at': null,
    'paused_until': null,
    'server_time': _t0.toIso8601String(),
  };

  @override
  Future<SupportStatus> status(String deviceId) async =>
      SupportStatus.fromJson({
        'enabled': true,
        'mode': 'ai',
        'quota': _quota,
        'thread': {'id': 1, 'ticket': 'none'},
        'pending': false,
        'server_time': _t0.toIso8601String(),
      });

  @override
  Future<SupportPage> fetch(String deviceId, int after, String lang) async =>
      SupportPage.fromJson({
        'mode': 'ai',
        'quota': _quota,
        'thread': {'id': 1, 'ticket': 'none'},
        'pending': false,
        'server_time': _t0.toIso8601String(),
        'messages': [
          for (final m in messages)
            if ((m['id'] as int) > after) m,
        ],
      });

  @override
  Future<SupportReply> send(String deviceId, Map<String, dynamic> body) =>
      throw UnimplementedError();

  @override
  Future<void> rate(String deviceId, int messageId, String value) async {}

  @override
  Future<SupportReply> startNew(String deviceId) => throw UnimplementedError();
}

Map<String, dynamic> _wire(int id, String role, String text) => {
  'id': id,
  'role': role,
  'status': 'sent',
  'code': null,
  'redacted': false,
  'text': text,
  'rating': null,
  'created_at': _t0.add(Duration(seconds: id)).toIso8601String(),
};

/// The paragraph of the message holding [words].
RenderParagraph _paragraph(WidgetTester tester, String words) =>
    tester.renderObject<RenderParagraph>(
      find.byWidgetPredicate(
        (w) =>
            w is RichText &&
            MessageLinks.withoutMarks(
              w.text.toPlainText(includeSemanticsLabels: false),
            ).contains(words),
      ),
    );

/// Each letter of the address in [p], as written, with the box it is drawn
/// in.
List<(String, Rect)> _letters(RenderParagraph p) {
  final plain = p.text.toPlainText(includeSemanticsLabels: false);
  final start = plain.indexOf('\u2066');
  final end = plain.indexOf('\u2069', start);
  expect(start, greaterThanOrEqualTo(0), reason: 'the address is kept whole');
  final out = <(String, Rect)>[];
  for (var i = start + 1; i < end; i++) {
    final c = plain[i];
    if (MessageLinks.withoutMarks(c).isEmpty) continue;
    final boxes = p.getBoxesForSelection(
      TextSelection(baseOffset: i, extentOffset: i + 1),
    );
    out.add((c, boxes.first.toRect()));
  }
  return out;
}

/// The address cut where its lines break, as written.
List<String> _lines(List<(String, Rect)> letters) {
  final out = <String>[];
  double? top;
  for (final (c, box) in letters) {
    if (top == null || (box.top - top).abs() > 1) {
      out.add('');
      top = box.top;
    }
    out[out.length - 1] += c;
  }
  return out;
}

/// Checks that the address in [p] reads as one left-to-right run, that its
/// first line starts with its scheme and host when they fit on a line, and
/// that every line of it ends where an address may break, and returns its
/// lines. [before] is the punctuation written right before the address,
/// with no space, which a line cannot break away from it, such as an
/// opening bracket.
List<String> _expectCutWhereAllowed(
  RenderParagraph p,
  String why, {
  String before = '',
}) {
  final letters = _letters(p);
  expect(letters.map((l) => l.$1).join(), _address, reason: why);
  final lines = _lines(letters);
  // Whether the scheme and host, with the slash after them and what is
  // written right before them, fit on a line of this bubble by themselves.
  const head = 'https://fortivavpn.com/';
  final headPainter = TextPainter(
    text: TextSpan(text: '$before$head', style: p.text.style),
    textDirection: TextDirection.ltr,
    textScaler: p.textScaler,
  )..layout();
  final headFits = headPainter.width <= p.constraints.maxWidth - 1;
  headPainter.dispose();
  // Where a line may end inside the address: after a separator of the
  // path, and only when the host does not fit on a line by itself, after
  // :// or a dot of the host.
  bool allowed(int cut) {
    final c = _address[cut - 1];
    if (cut >= head.length && '/?&#=-_.'.contains(c)) return true;
    return !headFits && (cut == 'https://'.length || c == '.');
  }

  if (headFits) {
    // Never cut inside the scheme or the host.
    expect(lines.first, startsWith(head), reason: '$why: $lines');
  }
  var cut = 0;
  for (final line in lines.take(lines.length - 1)) {
    cut += line.length;
    expect(allowed(cut), isTrue, reason: '$why: $lines');
  }
  // One left-to-right run: each letter of a line right of the one before
  // it, in a right-to-left bubble.
  for (var i = 1; i < letters.length; i++) {
    if ((letters[i].$2.top - letters[i - 1].$2.top).abs() > 1) continue;
    expect(
      letters[i].$2.left,
      greaterThanOrEqualTo(letters[i - 1].$2.left),
      reason: '$why: ${letters[i - 1].$1}${letters[i].$1}',
    );
  }
  return lines;
}

void main() {
  setUpAll(() => loadShippedFonts(rtl: true));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<SupportState> pumpChat(
    WidgetTester tester,
    _Backend backend,
    Size size,
    double scale,
  ) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = SupportState(
      service: backend,
      deviceId: () async => 'DEV-1',
      register: () async {},
      sharing: () async => false,
      language: () => 'fa',
      clock: () => _t0,
      foreground: () => true,
    );
    await state.checkStatus(force: true);
    const locale = Locale('fa');
    await tester.pumpWidget(
      ChangeNotifierProvider<SupportState>(
        key: UniqueKey(),
        create: (_) => state,
        child: MaterialApp(
          locale: locale,
          theme: appThemeFor(locale),
          localizationsDelegates: S.localizationsDelegates,
          supportedLocales: S.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const SupportScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return state;
  }

  testWidgets('an address at the end of a Persian answer is never cut after '
      'https://', (tester) async {
    var whole = 0;
    var cutBefore = 0;
    for (final width in [320.0, 340.0, 360.0, 375.0, 390.0, 412.0, 430.0]) {
      for (final scale in [1.0, 1.3]) {
        final why = '$width wide at $scale';
        await pumpChat(
          tester,
          _Backend([
            _wire(1, 'user', 'سیاست حریم خصوصی کجاست؟'),
            _wire(2, 'assistant', _answer),
          ]),
          Size(width, 800),
          scale,
        );
        final p = _paragraph(tester, 'سیاست حریم خصوصی این');
        final lines = _expectCutWhereAllowed(p, why);
        if (lines.length == 1) whole++;

        // The control: the same text with no marks, in the same bubble.
        final plain = MessageLinks.withoutMarks(
          p.text.toPlainText(includeSemanticsLabels: false),
        );
        final control = TextPainter(
          text: TextSpan(text: plain, style: p.text.style),
          textDirection: TextDirection.rtl,
          textScaler: p.textScaler,
        )..layout(maxWidth: p.constraints.maxWidth);
        final at = plain.indexOf(_address);
        final scheme = control.getBoxesForSelection(
          TextSelection(baseOffset: at, extentOffset: at + 8),
        );
        final host = control.getBoxesForSelection(
          TextSelection(baseOffset: at + 8, extentOffset: at + 22),
        );
        if ((scheme.first.top - host.first.top).abs() > 1) cutBefore++;
        control.dispose();
      }
    }
    // Most of these bubbles have the room for the whole address on one line.
    expect(whole, greaterThanOrEqualTo(6));
    // Without the marks, some of these bubbles cut it after https://.
    expect(cutBefore, greaterThan(0));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  // An address in brackets or quotes: a line cannot break between the
  // address and the bracket or quote before it, or the punctuation after
  // it, so these are laid out as one run that is wider than the address.
  // Each comes with what is written right before the address.
  const bracketed = [
    ('برای خواندن سیاست حریم خصوصی این صفحه را باز کنید ($_address).', '('),
    ('برای خواندن سیاست حریم خصوصی این صفحه را باز کنید «$_address».', '«'),
    ('برای خواندن سیاست حریم خصوصی [این صفحه]($_address) را باز کنید.', '('),
  ];

  testWidgets('an address in brackets or quotes is never cut inside a word', (
    tester,
  ) async {
    // Phones where the address fits on a line of the bubble by itself, but
    // not with the brackets or quotes around it.
    const phones = [
      (336.0, 1.0),
      (340.0, 1.0),
      (343.0, 1.0),
      (345.0, 1.0),
      (347.0, 1.0),
      (375.0, 1.15),
      (380.0, 1.15),
      (384.0, 1.15),
      (386.0, 1.15),
      (413.0, 1.3),
      (418.0, 1.3),
      (424.0, 1.3),
      (426.0, 1.3),
    ];
    for (final (answer, before) in bracketed) {
      for (final (width, scale) in phones) {
        await pumpChat(
          tester,
          _Backend([
            _wire(1, 'user', 'سیاست حریم خصوصی کجاست؟'),
            _wire(2, 'assistant', answer),
          ]),
          Size(width, 800),
          scale,
        );
        _expectCutWhereAllowed(
          _paragraph(tester, 'برای خواندن'),
          '$answer, $width wide at $scale',
          before: before,
        );
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('in a bubble of any width, an address in brackets or quotes '
      'breaks only where it may', (tester) async {
    const locale = Locale('fa');
    final style = AppDesign.textThemeForLocale(
      locale,
    ).bodyLarge?.copyWith(color: AppDesign.textPrimary, letterSpacing: 0);
    var whole = 0;
    var broken = 0;
    for (final (answer, before) in bracketed) {
      for (final scale in [1.0, 1.15, 1.3]) {
        for (var width = 160.0; width <= 320; width++) {
          await tester.pumpWidget(
            MaterialApp(
              locale: locale,
              theme: appThemeFor(locale),
              localizationsDelegates: S.localizationsDelegates,
              supportedLocales: S.supportedLocales,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Align(
                alignment: Alignment.topRight,
                child: SizedBox(
                  width: width,
                  child: LinkedMessageText(
                    answer,
                    language: 'fa',
                    style: style,
                  ),
                ),
              ),
            ),
          );
          final lines = _expectCutWhereAllowed(
            _paragraph(tester, 'برای خواندن'),
            '$answer, $width wide at $scale',
            before: before,
          );
          lines.length == 1 ? whole++ : broken++;
        }
      }
    }
    // These widths go from bubbles that hold the address on one line to
    // bubbles that must break it.
    expect(whole, greaterThan(100));
    expect(broken, greaterThan(100));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the typed answer breaks its lines where the whole one does', (
    tester,
  ) async {
    final backend = _Backend([_wire(1, 'assistant', 'سلام')]);
    final state = await pumpChat(tester, backend, const Size(360, 800), 1);
    backend.messages = [
      ...backend.messages,
      _wire(2, 'user', 'سیاست حریم خصوصی کجاست؟'),
      _wire(3, 'assistant', _answer),
    ];
    await state.poll();
    await tester.pump();
    expect(find.byType(TypedText), findsOneWidget);
    final typed = tester.getSize(find.byType(TypedText));
    final typedLines = _lines(
      _letters(_paragraph(tester, 'سیاست حریم خصوصی این')),
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.byType(TypedText), findsNothing);
    final p = _paragraph(tester, 'سیاست حریم خصوصی این');
    expect(_lines(_letters(p)), typedLines);
    expect(
      tester.getSize(
        find.ancestor(
          of: find.byWidgetPredicate((w) => w is RichText && w.text == p.text),
          matching: find.byType(LinkedMessageText),
        ),
      ),
      typed,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
