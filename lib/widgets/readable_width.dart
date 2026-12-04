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
///
/// The widgets around the page are the same at every width; only their
/// sizes and color change. An iPad window in Split View or Slide Over can
/// be resized across [maxWidth] while a page is open, and a different set
/// of widgets there would rebuild the page from scratch: the chat would
/// lose what the person was typing, and a dialog the page waits on would
/// answer to a page that is gone.
class ReadableWidth extends StatelessWidget {
  const ReadableWidth({super.key, required this.child});

  final Widget child;

  static const double maxWidth = 720;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final wide = media.size.width > maxWidth;
    return ColoredBox(
      // Nothing to paint around a page that fills the screen.
      color: wide ? AppDesign.canvas : Colors.transparent,
      child: Center(
        child: SizedBox(
          width: wide ? maxWidth : double.infinity,
          height: double.infinity,
          child: _Column(
            screenWidth: media.size.width,
            child: MediaQuery(
              data: wide
                  ? media.copyWith(size: Size(maxWidth, media.size.height))
                  : media,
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
    // tap reaches them. On a screen no wider than the column the same
    // widgets lay the bar out as it was, so a resize across the column's
    // width keeps the bar's own state, such as its tone.
    final media = MediaQuery.of(context);
    final wide = column.screenWidth > ReadableWidth.maxWidth;
    final side = EdgeInsets.symmetric(
      horizontal: (column.screenWidth - ReadableWidth.maxWidth) / 2,
    );
    return OverflowBox(
      minWidth: wide ? column.screenWidth : null,
      maxWidth: wide ? column.screenWidth : null,
      fit: OverflowBoxFit.deferToChild,
      child: MediaQuery(
        data: wide
            ? media.copyWith(
                padding: media.padding + side,
                viewPadding: media.viewPadding + side,
              )
            : media,
        child: bar,
      ),
    );
  }
}
