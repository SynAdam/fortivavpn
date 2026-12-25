import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/design_system.dart';
import '../data/models/gift_event.dart';

/// The picture of a gift card: one of [GiftPicture], drawn here in the
/// app's colours as flat shapes. Nothing is downloaded and no file ships
/// with it, so a phone that cannot reach us still draws it.
///
/// A picture only decorates the card. Screen readers skip it: the card's
/// title says what it is.
class EventPicture extends StatelessWidget {
  const EventPicture({super.key, required this.picture, this.size = 56});

  final GiftPicture picture;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: EventPicturePainter(picture)),
      ),
    );
  }
}

/// Draws [picture] on a 100 by 100 grid, scaled to the size it is given.
class EventPicturePainter extends CustomPainter {
  const EventPicturePainter(this.picture);

  final GiftPicture picture;

  static const _gold = AppDesign.warning;
  static const _ember = AppDesign.brandBright;
  static const _green = AppDesign.protected;
  static const _deepGreen = AppDesign.protectedDeep;
  static const _sky = AppDesign.info;
  static const _snow = AppDesign.textPrimary;

  @override
  void paint(Canvas canvas, Size size) {
    final side = math.min(size.width, size.height);
    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(side / 100);
    // A soft disc behind every picture, so each sits on the card the same.
    canvas.drawCircle(
      const Offset(50, 50),
      48,
      Paint()..color = AppDesign.surfaceHigh,
    );
    switch (picture) {
      case GiftPicture.gift:
        _gift(canvas);
      case GiftPicture.tree:
        _tree(canvas);
      case GiftPicture.snow:
        _snowflake(canvas);
      case GiftPicture.fireworks:
        _fireworks(canvas);
      case GiftPicture.flowers:
        _flowers(canvas);
      case GiftPicture.lantern:
        _lantern(canvas);
    }
    canvas.restore();
  }

  static Paint _fill(Color color) => Paint()..color = color;

  static Paint _line(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round;

  void _gift(Canvas canvas) {
    final box = RRect.fromLTRBR(24, 46, 76, 80, const Radius.circular(4));
    canvas.drawRRect(box, _fill(_ember));
    final lid = RRect.fromLTRBR(20, 36, 80, 48, const Radius.circular(4));
    canvas.drawRRect(lid, _fill(AppDesign.accentAmberLight));
    canvas.drawRect(const Rect.fromLTRB(46, 36, 54, 80), _fill(_gold));
    // The bow: two loops and a knot.
    final bow = _line(_gold, 5);
    canvas.drawOval(const Rect.fromLTRB(31, 22, 50, 37), bow);
    canvas.drawOval(const Rect.fromLTRB(50, 22, 69, 37), bow);
    canvas.drawCircle(const Offset(50, 35), 5, _fill(_gold));
  }

  void _tree(Canvas canvas) {
    canvas.drawRect(
      const Rect.fromLTRB(45, 72, 55, 84),
      _fill(AppDesign.steelMid),
    );
    Path tier(double top, double bottom, double half) => Path()
      ..moveTo(50, top)
      ..lineTo(50 + half, bottom)
      ..lineTo(50 - half, bottom)
      ..close();
    canvas.drawPath(tier(44, 74, 28), _fill(_deepGreen));
    canvas.drawPath(tier(30, 58, 22), _fill(_green));
    canvas.drawPath(tier(18, 42, 15), _fill(AppDesign.protectedBright));
    for (final dot in const [Offset(40, 64), Offset(60, 52), Offset(46, 40)]) {
      canvas.drawCircle(dot, 3.2, _fill(_ember));
    }
    _star(canvas, const Offset(50, 16), 8, _gold);
  }

  void _snowflake(Canvas canvas) {
    final arm = _line(_snow, 4);
    final twig = _line(_sky, 3.5);
    for (var i = 0; i < 6; i++) {
      final a = i * math.pi / 3 - math.pi / 2;
      final tip = Offset(50 + 32 * math.cos(a), 50 + 32 * math.sin(a));
      canvas.drawLine(const Offset(50, 50), tip, arm);
      final mid = Offset(50 + 20 * math.cos(a), 50 + 20 * math.sin(a));
      for (final turn in const [-0.7, 0.7]) {
        final b = a + turn;
        canvas.drawLine(
          mid,
          Offset(mid.dx + 10 * math.cos(b), mid.dy + 10 * math.sin(b)),
          twig,
        );
      }
    }
    canvas.drawCircle(const Offset(50, 50), 5, _fill(_sky));
  }

  void _fireworks(Canvas canvas) {
    void burst(Offset c, double r, Color color, int rays) {
      final ray = _line(color, 3.5);
      for (var i = 0; i < rays; i++) {
        final a = i * 2 * math.pi / rays;
        canvas.drawLine(
          Offset(c.dx + r * 0.35 * math.cos(a), c.dy + r * 0.35 * math.sin(a)),
          Offset(c.dx + r * math.cos(a), c.dy + r * math.sin(a)),
          ray,
        );
        canvas.drawCircle(
          Offset(c.dx + (r + 4) * math.cos(a), c.dy + (r + 4) * math.sin(a)),
          2,
          _fill(color),
        );
      }
    }

    burst(const Offset(42, 42), 20, _gold, 10);
    burst(const Offset(68, 60), 13, _ember, 8);
    burst(const Offset(30, 70), 9, _sky, 7);
  }

  void _flowers(Canvas canvas) {
    final stem = _line(_green, 4);
    canvas.drawLine(const Offset(50, 56), const Offset(50, 86), stem);
    final leaf = Path()
      ..moveTo(50, 76)
      ..quadraticBezierTo(64, 64, 70, 72)
      ..quadraticBezierTo(62, 82, 50, 76)
      ..close();
    canvas.drawPath(leaf, _fill(_deepGreen));
    for (var i = 0; i < 5; i++) {
      final a = i * 2 * math.pi / 5 - math.pi / 2;
      canvas.drawCircle(
        Offset(50 + 14 * math.cos(a), 40 + 14 * math.sin(a)),
        10,
        _fill(_ember),
      );
    }
    canvas.drawCircle(const Offset(50, 40), 8, _fill(_gold));
  }

  void _lantern(Canvas canvas) {
    canvas.drawLine(
      const Offset(50, 6),
      const Offset(50, 22),
      _line(AppDesign.steelLight, 2.5),
    );
    // The glow, then the body and its two caps.
    canvas.drawCircle(
      const Offset(50, 52),
      30,
      _fill(_gold.withValues(alpha: 0.18)),
    );
    canvas.drawOval(const Rect.fromLTRB(28, 26, 72, 78), _fill(_ember));
    final rib = _line(AppDesign.accentAmberLight, 2.5);
    canvas.drawOval(const Rect.fromLTRB(40, 26, 60, 78), rib);
    canvas.drawLine(const Offset(50, 26), const Offset(50, 78), rib);
    canvas.drawRRect(
      RRect.fromLTRBR(38, 20, 62, 28, const Radius.circular(3)),
      _fill(_gold),
    );
    canvas.drawRRect(
      RRect.fromLTRBR(38, 76, 62, 84, const Radius.circular(3)),
      _fill(_gold),
    );
    canvas.drawLine(
      const Offset(50, 84),
      const Offset(50, 94),
      _line(_gold, 3),
    );
  }

  static void _star(Canvas canvas, Offset c, double r, Color color) {
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final a = i * math.pi / 5 - math.pi / 2;
      final reach = i.isEven ? r : r * 0.45;
      final p = Offset(c.dx + reach * math.cos(a), c.dy + reach * math.sin(a));
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    path.close();
    canvas.drawPath(path, _fill(color));
  }

  @override
  bool shouldRepaint(EventPicturePainter old) => old.picture != picture;
}
