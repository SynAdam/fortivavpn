import 'package:flutter/services.dart';

import '../core/desktop_core.dart';
import 'desktop_tunnel.dart';

/// The channels the app reaches the native tunnel through.
///
/// On Android and iOS these are the platform channels the native code
/// registers. On Windows and macOS they are [DesktopTunnel]'s, which answer
/// the same calls by asking the tunnel service. Everything that talks to the
/// tunnel takes its channel from here, so it never has to ask which platform
/// it is on, and tests that mock the platform channel keep working.
abstract final class TunnelChannels {
  /// The names Android's MainActivity and AppEngine, and iOS's AppDelegate,
  /// register the two channels under.
  static const methodName = 'fortiva/tunnel';
  static const statusName = 'fortiva/tunnel/status';

  static MethodChannel get method => DesktopCore.active
      ? DesktopTunnel.instance.method
      : const MethodChannel(methodName);

  static EventChannel get status => DesktopCore.active
      ? DesktopTunnel.instance.status
      : const EventChannel(statusName);
}
