import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'tunnel_channels.dart';

/// The licence notices of the iOS tunnel core, on the app's licences page.
///
/// The iOS app carries the notices of everything its tunnel is built from
/// (ios/core/notices.sh writes them into FortivaCore.framework), and the
/// tunnel channel answers `notices` with that text. [register] adds them to
/// Flutter's licence registry, which the licences page lists next to the
/// Dart packages' own licences. The text is read only when the page opens.
///
/// iOS only: the notices are the iOS build's. The other platforms answer
/// no `notices` call.
abstract final class TunnelNotices {
  /// The name the entry has on the licences page.
  static const package = 'Fortiva VPN tunnel';

  /// Whether this platform shows them.
  static bool get shown =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static bool _registered = false;

  /// Adds the notices to the licence registry once. Nothing off iOS.
  static void register({MethodChannel? channel}) {
    if (!shown || _registered) return;
    _registered = true;
    LicenseRegistry.addLicense(() => entries(channel ?? TunnelChannels.method));
  }

  /// The notices as licence entries: one, or none when the platform has no
  /// text to give.
  @visibleForTesting
  static Stream<LicenseEntry> entries(MethodChannel channel) async* {
    String? text;
    try {
      text = await channel.invokeMethod<String>('notices');
    } catch (_) {
      text = null;
    }
    if (text == null || text.trim().isEmpty) return;
    yield LicenseEntryWithLineBreaks(const [package], text);
  }

  @visibleForTesting
  static void resetForTest() => _registered = false;
}
