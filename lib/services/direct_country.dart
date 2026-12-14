import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/countries.dart';

/// The setting "a country's sites without the VPN".
///
/// Off until the person picks a country, and kept on the device alone:
/// nothing reports it. With a country picked, the tunnel sends that
/// country's sites and addresses out of the device's own network, and
/// everything else through Fortiva. Every country is offered, the same way
/// on every platform. The tunnel reads it when it starts
/// (VpnService.connect), so a change while it is up takes a new connect
/// (reconnect, in dial_server.dart). VpnService.setDirectCountry changes it.
///
/// The tunnel's two rules are built from the code: one for the country's
/// names, its top-level domain and, for Iran and Russia, a list of its
/// sites; and one for its addresses (windows/core/internal/config/direct.go,
/// android's DirectCountry.kt).
class DirectCountry {
  DirectCountry._();

  /// Where the choice is kept: the country's code in lower case.
  static const prefKey = 'pref_direct_country';

  /// The name it has in the platform's connect calls.
  static const argument = 'direct_country';

  /// Whether this platform's tunnel can send a country around it: Android's
  /// core, the desktop core, and the iOS extension, which runs the desktop
  /// core. Where it cannot, Settings shows no row, rather than one that
  /// does nothing.
  static bool get supported => switch (defaultTargetPlatform) {
    TargetPlatform.android ||
    TargetPlatform.iOS ||
    TargetPlatform.windows ||
    TargetPlatform.macOS => true,
    _ => false,
  };

  /// Whether the platform keeps its own copy of the choice for a tunnel
  /// started without the app, as BlockAdult.platformKeeps.
  static bool get platformKeeps => switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => true,
    _ => false,
  };

  /// The countries the person can pick, by their codes in upper case: every
  /// country the app has names for. The tunnels hold the same list
  /// (direct.go, DirectCountry.kt), which test/direct_country_test.dart
  /// checks.
  static List<String> get codes => CountryNames.codes;

  /// [code] as the setting keeps it, lower case, or null for none or a
  /// code that is no country.
  static String? normal(String? code) {
    final c = code?.trim();
    if (c == null || c.isEmpty || !CountryNames.isCountry(c)) return null;
    return c.toLowerCase();
  }

  /// The picked country's code in lower case, or null while it is off.
  static String? of(SharedPreferences prefs) =>
      normal(prefs.getString(prefKey));
}
