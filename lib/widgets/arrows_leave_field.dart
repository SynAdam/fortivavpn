import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Lets a TV remote's Up and Down leave a text field of one line.
///
/// Flutter's text shortcuts take the arrow keys for the caret, so the focus
/// stayed in the field and a person with a remote could not reach the
/// buttons under it (a remote has no Tab). In a field of one line Up and
/// Down have nowhere to go, so here they move the focus, as they do in
/// Android's own text fields. Left and Right still move the caret.
///
/// Android only: phones, tablets and TVs. The desktop apps and iOS keep
/// their own keys. Not for a field of several lines, such as the one in
/// the support chat, where Up and Down move between the lines.
class ArrowsLeaveField extends StatelessWidget {
  const ArrowsLeaveField({super.key, this.below, required this.child});

  /// Where Down goes when it can take the focus, such as the button that
  /// sends the field. While it cannot, as while that button is off, and
  /// when it is null, Down goes to the nearest thing under the field.
  final FocusNode? below;

  /// The text field.
  final Widget child;

  void _down() {
    final below = this.below;
    if (below != null && below.context != null && below.canRequestFocus) {
      below.requestFocus();
    } else {
      _move(TraversalDirection.down);
    }
  }

  void _move(TraversalDirection direction) =>
      FocusManager.instance.primaryFocus?.focusInDirection(direction);

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform != TargetPlatform.android) return child;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): _down,
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            _move(TraversalDirection.up),
      },
      child: child,
    );
  }
}
