import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/widgets/corner_button_layout.dart';

/// The column's top in a view [view] tall, for a column [column] tall and
/// no corner button (the chat is off), keeping [topRoom] above it.
Future<double> _top(
  WidgetTester tester, {
  required double view,
  required double column,
  double topRoom = 20,
}) async {
  const key = Key('column');
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: 360,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: view),
            child: CornerButtonLayout(
              besideWidth: 220,
              topRoom: topRoom,
              button: const SizedBox.shrink(),
              content: SizedBox(key: key, width: 220, height: column),
            ),
          ),
        ),
      ),
    ),
  );
  return tester.getTopLeft(find.byKey(key)).dy;
}

/// The layout in a view [view] tall, 360 wide: a column of a top part
/// ([topKey], 150 tall) and a line under it (100 tall), [columnWidth] wide,
/// and a square corner button [button] wide (none when 0).
Future<RenderCornerButtonLayout> _layout(
  WidgetTester tester, {
  required double view,
  double columnWidth = 220,
  double button = 0,
}) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: 360,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: view),
            child: CornerButtonLayout(
              besideWidth: 220,
              topRoom: 20,
              button: SizedBox.square(dimension: button),
              content: Column(
                key: _columnKey,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(key: _topKey, width: columnWidth, height: 150),
                  SizedBox(width: columnWidth, height: 100),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  return tester.renderObject<RenderCornerButtonLayout>(
    find.byType(CornerButtonLayout),
  );
}

const _columnKey = Key('column');
const _topKey = Key('top part');

/// The layout in a view [view] tall, [width] wide, with a 56 corner button
/// (none when [button] is false) and a top room of 20: a column of a part
/// 150 tall and [partWidth] wide over a line 30 tall and [lineWidth] wide,
/// which is drawn smaller, as a spent day's status line is, when the column
/// is laid out narrower than it.
Future<void> _spentLayout(
  WidgetTester tester, {
  required double view,
  double width = 360,
  double partWidth = 160,
  double lineWidth = 160,
  bool button = true,
  bool keepTopRoom = true,
  double? leastScale = 0.85,
}) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: width,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: view),
            child: CornerButtonLayout(
              besideWidth: 220,
              topRoom: 20,
              keepTopRoom: keepTopRoom,
              leastScale: leastScale,
              button: SizedBox.square(
                key: _buttonKey,
                dimension: button ? 56 : 0,
              ),
              content: Column(
                key: _columnKey,
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(width: partWidth, height: 150),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: SizedBox(
                      key: _lineKey,
                      width: lineWidth,
                      height: 30,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

const _buttonKey = Key('button');
const _lineKey = Key('line');

/// Whether the button sits beside the column rather than under it.
bool _besideColumn(WidgetTester tester) =>
    tester.getRect(find.byKey(_buttonKey)).top <
    tester.getRect(find.byKey(_columnKey)).bottom;

void main() {
  group('CornerButtonLayout.fitsWith', () {
    // Each case: the view now, the change asked about, the column's width
    // and the corner button's size.
    const cases = [
      (600.0, -350.0, 220.0, 0.0),
      (600.0, -351.0, 220.0, 0.0),
      (300.0, -40.0, 220.0, 0.0),
      (240.0, 10.0, 220.0, 0.0),
      (240.0, 9.0, 220.0, 0.0),
      // A column too wide for the button beside it: the button goes under
      // it, and on a short view after it, out of view.
      (500.0, -150.0, 340.0, 48.0),
      (500.0, -180.0, 340.0, 48.0),
      (500.0, -251.0, 340.0, 48.0),
      (320.0, 100.0, 340.0, 48.0),
      // Beside a narrow column.
      (400.0, -150.0, 160.0, 48.0),
      (400.0, -151.0, 160.0, 48.0),
    ];

    testWidgets('tells, without a layout, whether the column would be in '
        'view in a taller or shorter view', (tester) async {
      for (final (view, change, width, button) in cases) {
        final why = 'view $view by $change, column $width, button $button';
        final told = (await _layout(
          tester,
          view: view,
          columnWidth: width,
          button: button,
        )).fitsWith(change);
        await _layout(
          tester,
          view: view + change,
          columnWidth: width,
          button: button,
        );
        final column = tester.getRect(find.byKey(_columnKey));
        final inView =
            column.top >= -0.5 && column.bottom <= view + change + 0.5;
        expect(told, inView, reason: why);
      }
      // The plain cases, spelled out.
      expect((await _layout(tester, view: 600)).fitsWith(-350), isTrue);
      expect((await _layout(tester, view: 600)).fitsWith(-351), isFalse);
    });

    testWidgets('with a part named, only the column down to that part '
        'counts', (tester) async {
      final layout = await _layout(tester, view: 400);
      final top = tester.renderObject<RenderBox>(find.byKey(_topKey));
      expect(layout.fitsWith(-200), isFalse);
      expect(layout.fitsWith(-200, through: top), isTrue);
      expect(layout.fitsWith(-251, through: top), isFalse);
      await _layout(tester, view: 200);
      final part = tester.getRect(find.byKey(_topKey));
      expect(part.bottom, lessThanOrEqualTo(200));
    });

    testWidgets('says yes when it cannot tell', (tester) async {
      final layout = await _layout(tester, view: 400);
      final elsewhere = RenderConstrainedBox(
        additionalConstraints: const BoxConstraints.tightFor(
          width: 10,
          height: 10,
        ),
      );
      expect(layout.fitsWith(-1000, through: elsewhere), isTrue);
    });
  });

  group('CornerButtonLayout top room', () {
    testWidgets('a column with room to spare stays centred', (tester) async {
      expect(await _top(tester, view: 600, column: 250), 175);
    });

    testWidgets('a column with a little room keeps the room above it', (
      tester,
    ) async {
      // Centred it would start 10 down, and the view would cut what the
      // power button draws above its edge.
      expect(await _top(tester, view: 270, column: 250), 20);
    });

    testWidgets('with less room than that it takes all there is, and stays '
        'in the view', (tester) async {
      expect(await _top(tester, view: 262, column: 250), 12);
      expect(await _top(tester, view: 250, column: 250), 0);
    });

    testWidgets('no room asked for centres as before', (tester) async {
      expect(await _top(tester, view: 270, column: 250, topRoom: 0), 10);
    });
  });

  group('CornerButtonLayout on a spent day', () {
    // 150 + 30 tall, and the button under it keeps 56 + 14 + 8: in a view
    // 270 tall the column would move up to 12 from the top, into the 20
    // kept for the power button's glow.
    testWidgets('with keepTopRoom the button moves closer to the side '
        'rather than push the column into the top room', (tester) async {
      await _spentLayout(tester, view: 270, partWidth: 214, leastScale: null);
      expect(_besideColumn(tester), isTrue);
      final layout = tester.getTopLeft(find.byType(CornerButtonLayout)).dx;
      expect(tester.getTopRight(find.byKey(_buttonKey)).dx - layout, 360 - 12);
      expect(tester.getTopLeft(find.byKey(_columnKey)).dy, 45);
    });

    testWidgets('without keepTopRoom the column moves into the top room, as '
        'before', (tester) async {
      await _spentLayout(
        tester,
        view: 270,
        partWidth: 214,
        keepTopRoom: false,
        leastScale: null,
      );
      expect(_besideColumn(tester), isFalse);
      expect(tester.getTopLeft(find.byKey(_columnKey)).dy, 12);
    });

    testWidgets('a line too wide for the button beside it is drawn as '
        'narrow as the room beside the button', (tester) async {
      await _spentLayout(tester, view: 270, lineWidth: 254);
      expect(_besideColumn(tester), isTrue);
      // 360 less 12, 56 and a gap of 2 on each side.
      expect(tester.getSize(find.byKey(_columnKey)).width, 220);
      expect(tester.getRect(find.byKey(_lineKey)).width, closeTo(220, 0.01));
      expect(tester.getTopLeft(find.byKey(_columnKey)).dy, greaterThan(20));
    });

    testWidgets('never under leastScale of the column', (tester) async {
      // 220 of 254 is about 87%.
      await _spentLayout(tester, view: 270, lineWidth: 254, leastScale: 0.9);
      expect(_besideColumn(tester), isFalse);
      expect(tester.getRect(find.byKey(_lineKey)).width, 254);
    });

    testWidgets('never narrower than the usual width', (tester) async {
      // At 356 the button keeps 20 from the side, so the room beside it is
      // 200, under the 220 of the usual width.
      await _spentLayout(
        tester,
        view: 270,
        width: 356,
        lineWidth: 230,
        leastScale: 0.5,
      );
      expect(_besideColumn(tester), isFalse);
      expect(tester.getRect(find.byKey(_lineKey)).width, 230);
    });

    testWidgets('not narrower where the button fits under the column with '
        'the top room kept', (tester) async {
      await _spentLayout(tester, view: 400, lineWidth: 254);
      expect(_besideColumn(tester), isFalse);
      expect(tester.getRect(find.byKey(_lineKey)).width, 254);
    });

    testWidgets('not narrower without a button', (tester) async {
      await _spentLayout(tester, view: 200, lineWidth: 254, button: false);
      expect(tester.getRect(find.byKey(_lineKey)).width, 254);
    });
  });
}
