import 'package:flutter/foundation.dart';

/// What this platform's app store lets the app offer and say, in one place.
///
/// The first iOS release is free only (decided 2026-12-01). App Store
/// guideline 3.1.1 asks an iPhone app to sell what it unlocks through
/// in-app purchase. Guideline 3.1.3(b) lets it take a code bought elsewhere
/// only when it also sells the same thing through in-app purchase. The iOS
/// app sells nothing through in-app purchase yet, so it offers no way to
/// buy Premium and no box for a code. Guideline 2.3.10 keeps the names of
/// other platforms and stores, such as Google Play and Android, out of it.
///
/// Every other platform keeps what it had. Users on iOS keep the free daily
/// allowance from the backend, and a device that has Premium keeps it.
///
/// `flutter test` runs as Android ([defaultTargetPlatform]). A test checks
/// iOS by setting debugDefaultTargetPlatformOverride, as the tests of
/// BlockAdult.supported do.
abstract final class StoreRules {
  static bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

  /// Whether this platform may sell Premium or take a code for it: the
  /// Premium screen and the Premium pill, "Enter a code", every offer of
  /// Premium, the renewal reminder, the support chat's question about
  /// getting Premium, and the Premium days invites add (the invite card's
  /// reward line, the invite screen's rows and the invite question about
  /// them). False on iOS until it sells through in-app purchase
  /// (ios/README.md, "Not done yet").
  static bool get sellsPremium => !_ios;

  /// Whether text on this platform may name Google Play, Android or a
  /// setting only Android has, such as always-on VPN. False on iOS, which
  /// shows a sentence that is true for it, or no sentence.
  static bool get namesAndroid => !_ios;
}
