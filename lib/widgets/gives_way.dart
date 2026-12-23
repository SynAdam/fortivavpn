import 'dart:ui' show lerpDouble;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// The parts of a phone's home footer that give way where it does not fit
/// with the Premium card, in the order they do (the owner, 2026-12-22):
/// "Have an invite code?" first, then the grey note under the server
/// card's place, and last the Premium card's line under its title goes to
/// one line with an ellipsis.
enum GiveWayTurn { codeRow, serverNote, premiumLine }

/// A part of the phone's home footer that gives way where the footer does
/// not fit, so nothing scrolls. Giving way, it draws [short] in its place,
/// or, with no [short], it takes no room and draws nothing. The box above
/// the footer decides at its layout (GiveWayHost), in the order of [turn],
/// and a part gives way only where the footer does not fit with it. It
/// comes back once it fits.
///
/// Both are laid out every time, so the box above knows what the part
/// takes whole and given way. It decides at layout, so a part that does not
/// fit is never drawn whole, not even for one frame. A part that gives way
/// takes no taps, its whole form is out of the semantics tree, and from the
/// next frame out of the focus order. A screen reader still reads a [short]
/// Text whole, as it reads any Text cut with an ellipsis.
///
/// With [glide], a part that gives way or comes back after it was drawn
/// closes or opens its room over that time. Without it, it takes its new
/// room at once, for a part that an AnimatedSize around it already glides.
///
/// Without a GiveWayHost above it, as on a TV or a tablet, or in Settings,
/// a part never gives way.
class GivesWay extends StatefulWidget {
  const GivesWay({
    super.key,
    required this.turn,
    required this.child,
    this.short,
    this.glide,
    this.growsIn = false,
  });

  final GiveWayTurn turn;

  /// The part, whole.
  final Widget child;

  /// What the part draws in its place while it gives way. Null: nothing.
  final Widget? short;

  /// How long the part takes to close or open its room. Null: at once.
  final Duration? glide;

  /// Whether the part comes inside one that grows in, as the Premium card's
  /// line comes inside the card. Until the box above gives its word, a part
  /// waits given way where the box may need the room, so it is never drawn
  /// before it is known to fit. A part that [growsIn] waits whole instead
  /// once the screen was laid out: the card it comes in starts with no
  /// height, so the word is whole, and a part that changed its room before
  /// the word made the AnimatedSize around the card jump to its full
  /// height.
  final bool growsIn;

  @override
  State<GivesWay> createState() => _GivesWayState();
}

class _GivesWayState extends State<GivesWay>
    with SingleTickerProviderStateMixin {
  /// Whether the part gave way, as it last said.
  bool _away = false;

  late final AnimationController _glide = AnimationController(
    vsync: this,
    duration: widget.glide ?? Duration.zero,
  );

  void _gaveWay(bool away) {
    if (mounted && away != _away) setState(() => _away = away);
  }

  @override
  void didUpdateWidget(GivesWay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _glide.duration = widget.glide ?? Duration.zero;
  }

  @override
  void dispose() {
    _glide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final short = widget.short;
    return _GivesWayBox(
      turn: widget.turn,
      glide: widget.glide == null ? null : _glide,
      growsIn: widget.growsIn,
      onGaveWay: _gaveWay,
      children: [
        ExcludeFocus(excluding: _away, child: widget.child),
        if (short != null) ExcludeFocus(excluding: !_away, child: short),
      ],
    );
  }
}

class _GivesWayBox extends MultiChildRenderObjectWidget {
  const _GivesWayBox({
    required this.turn,
    required this.glide,
    required this.growsIn,
    required this.onGaveWay,
    super.children,
  });

  final GiveWayTurn turn;
  final AnimationController? glide;
  final bool growsIn;
  final ValueChanged<bool> onGaveWay;

  @override
  _RenderGivesWay createRenderObject(BuildContext context) => _RenderGivesWay(
    turn: turn,
    glide: glide,
    growsIn: growsIn,
    onGaveWay: onGaveWay,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderGivesWay renderObject) {
    renderObject
      ..turn = turn
      ..glide = glide
      ..growsIn = growsIn
      ..onGaveWay = onGaveWay;
  }
}

/// A box whose footer holds parts that give way (GivesWay), as the phone's
/// home screen under the top bar does. It decides at its layout which of
/// them give way, with [decideGiveWay].
mixin GiveWayHost on RenderBox {
  final _parts = <_RenderGivesWay>{};

  /// Whether a part may give way now. While this is false every part is
  /// whole, and the screen is as it was without them.
  bool get mayGiveWay;

  /// Whether every part that saves room by giving way has given way, as
  /// the last layout put them. A part that saves nothing, as a code row
  /// that is not due, counts as given way.
  bool get allGivenWay => _parts.every(
    (part) =>
        !part.hasSize ||
        part._givenWay ||
        part.fullHeight - part.shortHeight <= 0.5,
  );

  /// How much more room the parts take now than once each has glided to
  /// where the last layout put it: more while one closes, less while one
  /// opens, and nothing once every glide has ended.
  double get gliding {
    var more = 0.0;
    for (final part in _parts) {
      if (part.hasSize) more += part._drawn - part.takes;
    }
    return more;
  }

  /// Decides which parts give way in a footer [footer] tall, in their turn:
  /// each gives way where [fits] does not hold for the footer with it and
  /// the parts after it whole. Returns whether any part takes other room
  /// now, and then the footer must be laid out again.
  ///
  /// The footer is counted with each part whole in place of the room it
  /// takes now. While a part glides, or an AnimatedSize around it grows or
  /// shrinks, the footer holds a little more or less than that, and the
  /// answer leans the way the part is already going, so it never turns back
  /// halfway.
  bool decideGiveWay(
    double footer, {
    required bool Function(double footer) fits,
  }) {
    final parts = [
      for (final part in _parts)
        if (part.hasSize) part,
    ]..sort((a, b) => a.turn.index.compareTo(b.turn.index));
    if (parts.isEmpty) return false;
    var height = footer;
    for (final part in parts) {
      height += part.fullHeight - part.takes;
    }
    var moved = false;
    // The parts are in the footer, which is laid out again right away.
    invokeLayoutCallback<BoxConstraints>((_) {
      for (final part in parts) {
        final saves = part.fullHeight - part.shortHeight;
        final givesWay = mayGiveWay && saves > 0.5 && !fits(height);
        if (givesWay) height -= saves;
        if (part.decide(givesWay: givesWay)) moved = true;
      }
    });
    return moved;
  }
}

class _GivesWayParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderGivesWay extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _GivesWayParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _GivesWayParentData> {
  _RenderGivesWay({
    required this.turn,
    required AnimationController? glide,
    required this.growsIn,
    required this.onGaveWay,
  }) : _glide = glide;

  GiveWayTurn turn;
  bool growsIn;

  /// Told after a frame in which the part gave way or came back.
  ValueChanged<bool> onGaveWay;

  AnimationController? _glide;
  set glide(AnimationController? value) {
    if (value == _glide) return;
    if (attached) _glide?.removeListener(_onGlide);
    _glide = value;
    if (attached) _glide?.addListener(_onGlide);
  }

  static const Curve _curve = Curves.easeOutCubic;

  /// The part's height whole and given way, from the last layout. Kept
  /// here because only this box may read its children's sizes.
  double get fullHeight => _fullHeight;
  double _fullHeight = 0;
  double get shortHeight => _shortHeight;
  double _shortHeight = 0;

  /// The room the part takes once it is where the last layout put it.
  double get takes => _givenWay ? _shortHeight : _fullHeight;

  /// The room the part took at the last layout, part of the way there
  /// while it glides. Kept here for the box above, which may not read this
  /// box's size.
  double _drawn = 0;

  /// The last word of the box above, and the heights it was given for.
  bool _word = false;
  (double, double)? _wordFor;

  /// Whether the part was given way at the last layout, and whether that
  /// layout followed a word.
  bool _givenWay = false;
  bool _worded = false;

  /// Where a glide started, and the glide's value at the last layout.
  double _glideFrom = 0;
  double? _lastValue;

  /// What the screen last heard through [onGaveWay].
  bool _told = false;
  bool _telling = false;

  GiveWayHost? _host;

  final _clip = LayerHandle<ClipRectLayer>();

  /// The word of the box above for the heights now, or null while it has
  /// none: before its first word, and once the part's height changed.
  bool? get _wordNow {
    final at = _wordFor;
    if (at == null) return null;
    if ((at.$1 - _fullHeight).abs() > 0.5) return null;
    if ((at.$2 - _shortHeight).abs() > 0.5) return null;
    return _word;
  }

  /// Where the part waits for the word (GivesWay.growsIn).
  bool get _untold {
    final host = _host;
    if (host == null || !host.mayGiveWay) return false;
    return !growsIn || !host.hasSize;
  }

  /// The child drawn now: the whole part, [GivesWay.short], or none.
  RenderBox? get _shown {
    final full = firstChild;
    if (full == null || !_givenWay) return full;
    return childAfter(full);
  }

  /// The word of the box above, from its layout. True when this part takes
  /// other room now, and the footer must be laid out again.
  bool decide({required bool givesWay}) {
    _word = givesWay;
    _wordFor = (_fullHeight, _shortHeight);
    if (givesWay == _givenWay) {
      _worded = true;
      return false;
    }
    markNeedsLayout();
    markNeedsSemanticsUpdate();
    return true;
  }

  void _onGlide() {
    if (_glide?.value != _lastValue) markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _GivesWayParentData) {
      child.parentData = _GivesWayParentData();
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    RenderObject? up = parent;
    while (up != null && up is! GiveWayHost) {
      up = up.parent;
    }
    final host = up as GiveWayHost?;
    host?._parts.add(this);
    _host = host;
    _glide?.addListener(_onGlide);
  }

  @override
  void detach() {
    _host?._parts.remove(this);
    _host = null;
    _glide?.removeListener(_onGlide);
    super.detach();
  }

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }

  @override
  void performLayout() {
    final full = firstChild!;
    final short = childAfter(full);
    full.layout(constraints, parentUsesSize: true);
    short?.layout(constraints, parentUsesSize: true);
    _fullHeight = full.size.height;
    _shortHeight = short?.size.height ?? 0;
    final word = _wordNow;
    final givenWay = word ?? _untold;
    final glide = _glide;
    // A word that turns a part drawn under an earlier word glides it from
    // where it is. The first word, and the first after its height changed,
    // put it in place at once.
    if (glide != null &&
        word != null &&
        _worded &&
        givenWay != _givenWay &&
        hasSize) {
      _glideFrom = size.height;
      _lastValue = 0;
      glide.forward(from: 0);
    }
    _givenWay = givenWay;
    _worded = word != null;
    final target = givenWay ? _shortHeight : _fullHeight;
    final height = glide != null && glide.isAnimating
        ? lerpDouble(_glideFrom, target, _curve.transform(glide.value))!
        : target;
    _lastValue = glide?.value;
    final width = (_shown ?? full).size.width;
    size = constraints.constrain(Size(width, height));
    _drawn = size.height;
    _tell();
  }

  /// Tells [onGaveWay] once the frame is done, if the part changed sides.
  void _tell() {
    if (_telling || _givenWay == _told) return;
    _telling = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _telling = false;
      if (_givenWay == _told) return;
      _told = _givenWay;
      onGaveWay(_givenWay);
    });
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final full = firstChild;
    if (full == null) return constraints.smallest;
    final shown = _shown;
    if (shown == null) {
      return constraints.constrain(
        Size(full.getDryLayout(constraints).width, 0),
      );
    }
    return shown.getDryLayout(constraints);
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      firstChild?.getMinIntrinsicWidth(height) ?? 0;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      firstChild?.getMaxIntrinsicWidth(height) ?? 0;

  @override
  double computeMinIntrinsicHeight(double width) =>
      _shown?.getMinIntrinsicHeight(width) ?? 0;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _shown?.getMaxIntrinsicHeight(width) ?? 0;

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      _shown?.getDistanceToActualBaseline(baseline);

  @override
  void paint(PaintingContext context, Offset offset) {
    final shown = _shown;
    if (shown == null) {
      _clip.layer = null;
      return;
    }
    if (shown.size.height <= size.height + 0.5) {
      _clip.layer = null;
      context.paintChild(shown, offset);
      return;
    }
    // Gliding: the part is taller than the room it has so far.
    _clip.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      (context, offset) => context.paintChild(shown, offset),
      oldLayer: _clip.layer,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final shown = _shown;
    if (shown == null) return false;
    return shown.hitTest(result, position: position);
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    final shown = _shown;
    if (shown != null) visitor(shown);
  }
}
