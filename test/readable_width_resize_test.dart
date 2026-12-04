import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/design_system.dart';
import 'package:fortiva_vpn/core/page_transitions.dart';
import 'package:fortiva_vpn/widgets/readable_width.dart';

/// A page in a ReadableWidth column keeps its state when the window is
/// resized across the column's width, as an iPad window in Split View or
/// Slide Over can be while a page is open.
///
/// ReadableWidth once returned the page bare at 720 points or less and
/// wrapped it above 720. A resize across 720 then built the page again
/// from scratch: the support chat lost what the person was typing, and the
/// chat's AI notice, open at the time, answered to a page that was gone,
/// so Agree sent nothing.

/// A page that keeps a draft, as the support chat does, under a bar that
/// takes a tone once the list scrolls under it.
class _Page extends StatefulWidget {
  const _Page();

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  final draft = TextEditingController();
  final focus = FocusNode();

  @override
  void dispose() {
    draft.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: FullWidthBar(
      AppBar(title: const Text('Page'), backgroundColor: AppDesign.appBarColor),
    ),
    body: Column(
      children: [
        Expanded(
          child: ListView(
            children: [
              for (var i = 0; i < 40; i++) ListTile(title: Text('Line $i')),
            ],
          ),
        ),
        TextField(controller: draft, focusNode: focus),
      ],
    ),
  );
}

/// iPad window widths: Split View at two thirds and at half of a 12.9 inch
/// iPad on its side, and Slide Over.
const _twoThirds = Size(981, 1024);
const _half = Size(678, 1024);
const _slideOver = Size(320, 1024);

void _size(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
}

void main() {
  /// The ways the app opens a page in a column: a page route with the
  /// page in ReadableWidth (Settings' pages), and the app's own
  /// transition, which adds ReadableWidth itself (Settings, the chat).
  final opens = <String, Route<void> Function()>{
    'a page route': () => MaterialPageRoute<void>(
      builder: (_) => const ReadableWidth(child: _Page()),
    ),
    'the slide up transition': () => SlideUpFadeTransition(page: const _Page()),
  };

  for (final MapEntry(key: name, value: route) in opens.entries) {
    for (final (from, to) in [
      (_twoThirds, _half),
      (_half, _twoThirds),
      (_twoThirds, _slideOver),
    ]) {
      testWidgets(
        'opened with $name, a page resized from ${from.width.round()} to '
        '${to.width.round()} and back keeps its draft, its focus and its '
        'state',
        (tester) async {
          _size(tester, from);
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: TextButton(
                      onPressed: () => Navigator.push(context, route()),
                      child: const Text('open'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();

          // The bar takes its tone. Before the typing, because on a
          // computer a press outside the box takes the focus from it.
          await tester.drag(find.byType(ListView), const Offset(0, -300));
          await tester.pumpAndSettle();
          await tester.enterText(find.byType(TextField), 'It does not connect');
          await tester.pump();
          final page = tester.state<_PageState>(find.byType(_Page));
          final bar = tester.state(find.byType(AppBar));
          final field = tester.state(find.byType(EditableText));
          expect(page.focus.hasFocus, isTrue);
          Color barTone() => tester
              .widget<Material>(
                find
                    .descendant(
                      of: find.byType(AppBar),
                      matching: find.byType(Material),
                    )
                    .first,
              )
              .color!;
          final tone = barTone();
          expect(tone, isNot(AppDesign.canvas));

          void check(Size size) {
            expect(
              tester.state(find.byType(_Page)),
              same(page),
              reason: '${size.width}',
            );
            expect(tester.state(find.byType(EditableText)), same(field));
            expect(tester.state(find.byType(AppBar)), same(bar));
            expect(page.draft.text, 'It does not connect');
            expect(page.focus.hasFocus, isTrue);
            expect(barTone(), tone);
            // The page fills a window no wider than the column, and sits
            // in the column on a wider one.
            final rect = tester.getRect(find.byType(TextField));
            final width = size.width > ReadableWidth.maxWidth
                ? ReadableWidth.maxWidth
                : size.width;
            expect(rect.width, width);
            expect(rect.center.dx, size.width / 2);
          }

          for (final size in [to, from, to, from]) {
            _size(tester, size);
            await tester.pumpAndSettle();
            check(size);
          }
        },
        variant: TargetPlatformVariant.all(),
      );
    }
  }

  testWidgets('a page in a column on a narrow window gets the screen as it '
      'is, and one on a wide window gets the column', (tester) async {
    addTearDown(tester.view.reset);
    late Size seen;
    late EdgeInsets padding;
    final page = Builder(
      builder: (context) {
        seen = MediaQuery.sizeOf(context);
        padding = MediaQuery.paddingOf(context);
        return const SizedBox.expand();
      },
    );
    _size(tester, _half);
    tester.view.padding = const FakeViewPadding(top: 24);
    await tester.pumpWidget(MaterialApp(home: ReadableWidth(child: page)));
    expect(seen, _half);
    expect(padding, const EdgeInsets.only(top: 24));
    _size(tester, _twoThirds);
    await tester.pump();
    expect(seen, Size(ReadableWidth.maxWidth, _twoThirds.height));
    expect(padding, const EdgeInsets.only(top: 24));
  });
}
