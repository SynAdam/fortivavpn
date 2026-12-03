import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;

import '../core/design_system.dart';
import '../core/form_factor.dart';

/// Keeps a screen made for a phone to a column on a wider screen.
///
/// Every screen but home is a list built for a phone held upright. Across
/// a TV its lines run too long to read, and the remote's focus crosses the
/// whole width to reach a switch. On a tablet held upright, such as an
/// iPad in portrait, which iOS does not keep to the phone's portrait lock,
/// the page stretched to the full width the same way. On any screen wider
/// than [maxWidth] this centres the page at [maxWidth] and tells it the
/// screen is that wide, so what it sizes from the screen (chat bubbles,
/// say) fits the column. A phone is never that wide, so on a phone it is
/// the page as it was. Home lays itself out side by side on a wide screen
/// (FormFactor.isWide) and uses this for its one column on a tall one.
///
/// A page whose bar changes tone as the list scrolls under it wraps that
/// bar in [FullWidthBar], so on a tablet the tone reaches both edges of
/// the screen.
class ReadableWidth extends StatelessWidget {
  const ReadableWidth({super.key, required this.child});

  final Widget child;

  static const double maxWidth = 720;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    if (media.size.width <= maxWidth) return child;
    return ColoredBox(
      color: AppDesign.canvas,
      child: Center(
        child: SizedBox(
          width: maxWidth,
          height: double.infinity,
          child: _Column(
            screenWidth: media.size.width,
            child: MediaQuery(
              data: media.copyWith(size: Size(maxWidth, media.size.height)),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// The real width of the screen around a [ReadableWidth] column.
class _Column extends InheritedWidget {
  const _Column({required this.screenWidth, required super.child});

  final double screenWidth;

  @override
  bool updateShouldNotify(_Column old) => screenWidth != old.screenWidth;
}

/// A page's app bar that fills the whole width of the screen when the page
/// sits in a [ReadableWidth] column, with its title and buttons still over
/// the column.
///
/// Without it a bar that takes a tone once the list scrolls under it
/// (AppDesign.appBarColor) changes tone only over the column, which looks
/// like a box floating at the top of a tablet. On a screen no wider than
/// the column, such as any phone, this is the bar as it was. On a TV or a
/// computer it is also the bar as it was, over the column only
/// (FormFactor.isPhoneOrTablet).
class FullWidthBar extends StatelessWidget implements PreferredSizeWidget {
  const FullWidthBar(this.bar, {super.key});

  final AppBar bar;

  @override
  Size get preferredSize => bar.preferredSize;

  @override
  Widget build(BuildContext context) {
    final column = context.dependOnInheritedWidgetOfExactType<_Column>();
    if (column == null || !FormFactor.isPhoneOrTablet) return bar;
    // The bar is laid out as wide as the screen, centred on the column,
    // and paints its fill there. The extra padding on each side keeps its
    // title and buttons inside the column, where they were, and where a
    // tap reaches them.
    final media = MediaQuery.of(context);
    final side = EdgeInsets.symmetric(
      horizontal: (column.screenWidth - ReadableWidth.maxWidth) / 2,
    );
    return OverflowBox(
      minWidth: column.screenWidth,
      maxWidth: column.screenWidth,
      fit: OverflowBoxFit.deferToChild,
      child: MediaQuery(
        data: media.copyWith(
          padding: media.padding + side,
          viewPadding: media.viewPadding + side,
        ),
        child: bar,
      ),
    );
  }
}
