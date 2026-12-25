import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../services/vpn_service.dart';
import 'connect_flow.dart';
import 'dedicated_state.dart';

/// Moves a tunnel off a shared link that only stood in for this device's
/// own servers, once they arrive ([ConnectFlow.moveOffStandIn]).
///
/// A tap with no servers of its own waits ownServersWait for them, then
/// dials a shared link. When they arrive while that tunnel is up and
/// checked, and the allowance is not spent, [move] runs: the doors are
/// checked beside the tunnel, and the tunnel moves to one that passed.
///
/// Heard on every change of the servers, the flow and the service. [move]
/// runs once per tunnel at most, because the flow gives each tunnel one
/// move ([ConnectFlow.standIn]), and never twice at once.
class StandInMove {
  StandInMove({
    required VpnService vpn,
    required ConnectFlow flow,
    required DedicatedState dedicated,
    required this.move,
  }) : _vpn = vpn,
       _flow = flow,
       _dedicated = dedicated {
    dedicated.addListener(_check);
    flow.addListener(_check);
    vpn.addListener(_check);
  }

  final VpnService _vpn;
  final ConnectFlow _flow;
  final DedicatedState _dedicated;

  /// Moves the tunnel (moveToOwnServers in dial_server.dart).
  final Future<void> Function() move;

  /// From remote config (`feature_flags.move_off_stand_in`), on unless the
  /// backend sends false, and kept between launches. See AppConfigState.
  /// Off, no move starts. A move under way runs to its end.
  static bool enabled = true;

  bool _running = false;
  bool _scheduled = false;
  bool _disposed = false;

  /// Whether a move is under way.
  bool get running => _running;

  /// Whether the tunnel stands in for servers that are here now.
  bool get _ready =>
      enabled &&
      _flow.standIn != null &&
      !_dedicated.isBlocked &&
      _dedicated.paths.isNotEmpty;

  void _check() {
    if (_disposed || _running || _scheduled || !_ready) return;
    // Not inside the notification: the move notifies the same listeners.
    _scheduled = true;
    unawaited(Future(_run));
  }

  Future<void> _run() async {
    _scheduled = false;
    if (_disposed || _running || !_ready) return;
    _running = true;
    try {
      await move();
    } catch (e) {
      debugPrint('StandInMove: move failed: $e');
    } finally {
      _running = false;
    }
  }

  void dispose() {
    _disposed = true;
    _dedicated.removeListener(_check);
    _flow.removeListener(_check);
    _vpn.removeListener(_check);
  }
}
