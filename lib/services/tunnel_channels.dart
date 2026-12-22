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

/// Why the app takes the tunnel down. The platform gets the word with
/// "disconnect" (and the account deletion's "forgetLink") as `reason`.
/// On iOS every stop turns Connect On Demand off first, so iOS does not
/// start the tunnel again, and the word goes into its log (AppStop in
/// ios/Runner/TunnelManager.swift). The desktop's tunnel service keeps
/// [user] with the tunnel's end as `user_stop`, so a window closed before
/// the stop finished leaves no drop for the next launch
/// (windows/core/internal/calls). Android ignores it.
enum TunnelStop {
  /// The person stopped it in the app.
  user('user'),

  /// The daily allowance is spent.
  allowance('allowance'),

  /// Disconnect on the required update's dialog.
  update('update'),

  /// The account was deleted.
  accountDeleted('account_deleted'),

  /// The tunnel carried nothing, and the app gave up on it.
  stalled('stalled'),

  /// The connect gave up on this start: its traffic check failed, or the
  /// start never answered.
  failed('failed'),

  /// The tunnel comes down to be started again: a new connect, or
  /// Reconnect.
  restart('restart');

  const TunnelStop(this.word);

  /// The word the platform gets.
  final String word;

  /// The arguments of the platform's "disconnect".
  Map<String, String> get arguments => {'reason': word};
}
