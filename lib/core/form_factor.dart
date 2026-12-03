import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../services/tunnel_channels.dart';

/// Whether the app is running on a TV, where a remote is all the user has.
///
/// One app serves phones and TVs. On a TV it does not lock itself to
/// portrait, a remote's focus is always drawn, and a link nothing on the
/// TV can open is shown as a QR code for a phone, see openOutside.
/// The layout follows the screen's shape, see [isWide], so a box that does
/// not say it is a TV still gets the TV layout. Only two touches made for
/// tablets ask [isPhoneOrTablet].
abstract final class FormFactor {
  static bool _tv = false;

  static bool get isTv => _tv;

  /// Whether the app runs on a phone or a tablet: iOS, or Android that is
  /// not a TV. On a tablet a page's tinted bar fills the screen's width
  /// (FullWidthBar) and a dialog is no wider than AppDesign.dialogMaxWidth.
  /// TVs and computers keep the look they had before those two.
  static bool get isPhoneOrTablet =>
      !_tv &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  @visibleForTesting
  static set isTvForTest(bool value) => _tv = value;

  /// `--dart-define=FORTIVA_TV=true` makes any Android device a TV, for
  /// trying the TV app on a tablet or a phone emulator without a TV.
  static const bool _forced = bool.fromEnvironment('FORTIVA_TV');

  /// Ask the platform, once, before the first frame. Never throws: anything
  /// that goes wrong leaves the app a phone app, as it was before TVs.
  static Future<void> read() async {
    if (!Platform.isAndroid) return;
    if (_forced) {
      _tv = true;
      return;
    }
    try {
      _tv =
          await TunnelChannels.method.invokeMethod<bool>('isTelevision') ??
          false;
    } catch (e) {
      debugPrint('FormFactor: could not tell whether this is a TV ($e)');
    }
  }

  /// The narrowest screen laid out side by side instead of as one column.
  /// A TV is 960 wide in logical pixels, some boxes 1280.
  static const double wideFrom = 720;

  /// Whether [size] is a screen to lay out side by side: a TV, a tablet on
  /// its side, a wide window. A phone held upright never is.
  static bool isWide(Size size) =>
      size.width >= wideFrom && size.width > size.height;
}
