import 'package:flutter/material.dart';

import '../core/design_system.dart';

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
          child: MediaQuery(
            data: media.copyWith(size: Size(maxWidth, media.size.height)),
            child: child,
          ),
        ),
      ),
    );
  }
}
