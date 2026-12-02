import 'dart:io';

import 'package:flutter/foundation.dart';

import 'desktop_core.dart';

/// Which platforms run a tunnel core that does what Android's core does with
/// a connect, in one place, so a new platform changes one line here.
///
/// These cores hold the dialled door and its standby doors as one group,
/// split the TLS hello of a link that names `fragment`, and hold our own
/// doors behind a community link and move back to them:
///
/// - Android's core.
/// - The desktop core (windows/core), on Windows and macOS ([DesktopCore]).
/// - FortivaCore in the iOS packet tunnel extension, which is the desktop
///   core built for iOS (ios/README.md, "How the tunnel runs").
///
/// Linux runs no client, so it has none of these.
abstract final class TunnelCore {
  /// Stands in for the platform in tests, which run on a desktop. Null
  /// reads the real platform.
  @visibleForTesting
  static TargetPlatform? platformForTest;

  /// Whether this platform's tunnel core is one of those above.
  static bool get sameAsAndroid {
    final platform = platformForTest;
    if (platform != null) return _platforms.contains(platform);
    return Platform.isAndroid || Platform.isIOS || DesktopCore.active;
  }

  static const _platforms = {
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.windows,
    TargetPlatform.macOS,
  };
}
