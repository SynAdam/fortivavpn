import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../services/vpn_service.dart';
import 'dedicated_state.dart';

/// Takes the tunnel down when it is on a shared link held with this
/// device's own doors and the daily allowance is spent
/// ([VpnService.onSharedHeldWithOwn]).
///
/// Our doors stop carrying for a device whose allowance ran out. The core
/// then goes by itself to a shared link held with them, and nothing meters
/// a shared link. The app run that dialled the tunnel ends it when the core
/// moves there (ConnectFlow._endOnSharedIfSpent). The tunnel runs in a
/// process of its own and outlives that run: an app opened again over it
/// has no run that follows the core. This covers that app, and an
/// allowance that is found spent after the move:
///
/// - In an app reopened over the tunnel, when the core goes from one of our
///   doors to such a link: at once when the allowance is known to be spent,
///   else after [ask] (refreshAllowance), which takes the tunnel down when
///   the backend says it is spent.
/// - In any app, when the allowance turns spent while the tunnel is on such
///   a link, for example on the refresh every 45 minutes (DoorRefresh).
///
/// While the app's own process is not running, nothing ends the link. The
/// home screen asks about the allowance when the app is next opened
/// (refreshAllowance).
class SharedLinkAllowance {
  SharedLinkAllowance({
    required VpnService vpn,
    required DedicatedState dedicated,
    required this.ask,
  }) : _vpn = vpn,
       _dedicated = dedicated {
    _seen = _read();
    vpn.addListener(_onVpn);
    dedicated.addListener(_onDedicated);
  }

  final VpnService _vpn;
  final DedicatedState _dedicated;

  /// Asks the backend about the allowance again and takes the tunnel down
  /// when it is spent (refreshAllowance in dial_server.dart).
  final Future<void> Function() ask;

  _Reading? _seen;
  bool _asking = false;
  bool _disposed = false;

  /// The attempt the tunnel was taken down for, so it is taken down once.
  String? _stopped;

  _Reading _read() => _Reading(
    attempt: _vpn.attemptId,
    up: _vpn.isConnected,
    shared: _vpn.onSharedHeldWithOwn,
  );

  void _onVpn() {
    if (_disposed) return;
    final was = _seen;
    final now = _read();
    _seen = now;
    // The run that dialled the tunnel follows the core itself.
    if (_vpn.knowsDoors) return;
    if (!now.up || !now.shared) return;
    // A move the core made while this app watched: from one of our doors
    // of the same tunnel to the shared link.
    if (was == null || !was.up || was.shared || was.attempt != now.attempt) {
      return;
    }
    if (_dedicated.isBlocked) {
      _stopSoon();
      return;
    }
    if (_asking) return;
    _asking = true;
    debugPrint(
      'SharedLinkAllowance: the core left our door for a shared link, '
      'asking about the allowance',
    );
    // Not inside the notification: the answer notifies, and a stop does.
    unawaited(
      Future(() async {
        try {
          await ask();
        } catch (e) {
          debugPrint('SharedLinkAllowance: could not ask ($e)');
        } finally {
          _asking = false;
        }
      }),
    );
  }

  void _onDedicated() {
    if (_disposed || !_dedicated.isBlocked) return;
    if (!_vpn.isConnected || !_vpn.onSharedHeldWithOwn) return;
    _stopSoon();
  }

  void _stopSoon() {
    // Not inside the notification: a stop notifies the same listeners.
    unawaited(
      Future(() async {
        if (_disposed || !_dedicated.isBlocked) return;
        if (!_vpn.isConnected || !_vpn.onSharedHeldWithOwn) return;
        final attempt = _vpn.attemptId;
        if (attempt != null && attempt == _stopped) return;
        _stopped = attempt;
        debugPrint(
          'SharedLinkAllowance: allowance spent, the shared link comes down',
        );
        await _vpn.stopFor(TunnelStop.allowance);
      }),
    );
  }

  void dispose() {
    _disposed = true;
    _vpn.removeListener(_onVpn);
    _dedicated.removeListener(_onDedicated);
  }
}

/// What the app last heard of the tunnel.
class _Reading {
  const _Reading({
    required this.attempt,
    required this.up,
    required this.shared,
  });

  final String? attempt;
  final bool up;
  final bool shared;
}
