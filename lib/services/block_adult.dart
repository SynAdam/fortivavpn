import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The setting to block adult content (clients #484).
///
/// Off until the user turns it on, and kept on the phone alone: nothing
/// reports it. While it is on, the tunnel refuses the sites of a list and
/// asks a resolver that answers no adult name. The tunnel reads it when it
/// starts (VpnService.connect), so a change while it is up takes a new
/// connect (reconnect, in dial_server.dart). VpnService.setBlockAdult
/// changes it.
class BlockAdult {
  BlockAdult._();

  /// Where the choice is kept.
  static const prefKey = 'pref_block_adult';

  /// The name it has in the platform's connect calls.
  static const argument = 'block_adult';

  /// Whether this platform's tunnel can block: Android's core, the desktop
  /// core, and the iOS extension, which runs the desktop core. Where it
  /// cannot, Settings shows no switch, rather than one that does nothing.
  static bool get supported => switch (defaultTargetPlatform) {
    TargetPlatform.android ||
    TargetPlatform.iOS ||
    TargetPlatform.windows ||
    TargetPlatform.macOS => true,
    _ => false,
  };

  /// Whether the platform keeps its own copy of the choice for a tunnel
  /// started without the app (VpnService.setBlockAdult): Android for the
  /// tile, the widget and always-on, iOS in the connect map its VPN
  /// configuration stores for a start from the Settings app or by iOS.
  static bool get platformKeeps => switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => true,
    _ => false,
  };

  /// Whether the user turned it on.
  static bool isOn(SharedPreferences prefs) => prefs.getBool(prefKey) ?? false;
}
