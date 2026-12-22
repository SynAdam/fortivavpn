import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What the platform says when the person stopped the tunnel outside the
/// app: on Android, from the notification, the quick settings tile or the
/// widget (V2RayVpnService.REASON_USER_STOP). The desktop's tunnel service
/// keeps it with the end of a tunnel the person stopped in the app
/// (engine.ReasonUserStop), which the next launch finds when the window
/// closed before the stop finished. The app files it as the person's own
/// disconnect, not as a drop.
const stopReasonUser = 'user_stop';

/// What Android says of a tunnel whose process ended with no stop because
/// the phone restarted or shut down (TunnelEnds.REASON_RESTART) or the app
/// was updated (TunnelEnds.REASON_UPDATE). Neither is the tunnel failing
/// the person, so the app files them as the session's end, not as a drop.
/// The Windows service says the same of a PC that shut down or restarted
/// with the tunnel up, and of an update (windows/core/internal/tunnelend).
const endReasonRestart = 'phone_restart';
const endReasonUpdate = 'app_update';

/// What the Windows service says when it closed the tunnel because no one
/// was signed in to Windows any more: a sign-out, or a shut down with Fast
/// Startup (engine.ReasonSignedOut). No failure either.
const endReasonSignedOut = 'signed_out';

/// The ends the app files as disconnected: the person's own stop, and the
/// ends no failure made.
const endsNotDrops = {
  stopReasonUser,
  endReasonRestart,
  endReasonUpdate,
  endReasonSignedOut,
};

/// A tunnel that ended, as the platform keeps it until the app has filed
/// it ([TunnelEndStore]). [id] names it to the platform, [endedAt] is when
/// it ended, [ran] how long it ran, and [reason] the platform's word for
/// why (the drop reasons of VpnService, or [stopReasonUser]), empty when
/// nothing said why.
@immutable
class TunnelEnd {
  const TunnelEnd({
    required this.id,
    required this.endedAt,
    required this.reason,
    this.ran,
  });

  final String id;
  final DateTime endedAt;
  final Duration? ran;
  final String reason;

  static final _id = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
  static final _word = RegExp(r'^[a-z][a-z0-9_]{0,31}$');

  /// One end as the platform's channel gives it: `id`, `ended_ms` (Unix
  /// ms), `ran_s` and `reason`. Null for anything else. Only an id, two
  /// numbers and a short lower-case word pass, so nothing else the
  /// platform holds can reach a report.
  static TunnelEnd? fromChannel(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final ended = raw['ended_ms'];
    if (id is! String || !_id.hasMatch(id)) return null;
    if (ended is! num || !ended.isFinite || ended <= 0) return null;
    final ran = raw['ran_s'];
    final reason = raw['reason'];
    return TunnelEnd(
      id: id,
      endedAt: DateTime.fromMillisecondsSinceEpoch(ended.round(), isUtc: true),
      ran: ran is num && ran.isFinite && ran >= 0
          ? Duration(milliseconds: (ran * 1000).round())
          : null,
      reason: reason is String && _word.hasMatch(reason) ? reason : '',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TunnelEnd &&
      other.id == id &&
      other.endedAt == endedAt &&
      other.ran == ran &&
      other.reason == reason;

  @override
  int get hashCode => Object.hash(id, endedAt, ran, reason);

  @override
  String toString() => 'TunnelEnd($id, $endedAt, $ran, $reason)';
}

/// Where the platform keeps the ends of tunnels that may have ended while
/// the app could not see them, because the tunnel runs apart from the app:
/// in its own process on Android (TunnelEnds.kt), and in the tunnel service
/// on Windows and macOS (windows/core/internal/tunnelend). The app files
/// each one it did not see itself, then marks it filed, so no later launch
/// files it again (VpnService).
abstract interface class TunnelEndStore {
  /// The ends not marked filed, oldest first, or null when the platform
  /// does not answer.
  Future<List<TunnelEnd>?> unfiled();

  /// Marks the ends of [ids] filed. Answers whether the platform heard it.
  Future<bool> filed(List<String> ids);
}

/// A [TunnelEndStore] the platform answers on the tunnel's method channel:
/// "tunnelEnds" and "tunnelEndsFiled" (MainActivity on Android, the tunnel
/// service through DesktopTunnel on Windows and macOS). Never throws.
class ChannelTunnelEndStore implements TunnelEndStore {
  ChannelTunnelEndStore(this._channel);

  final MethodChannel _channel;

  static const _wait = Duration(seconds: 5);

  @override
  Future<List<TunnelEnd>?> unfiled() async {
    try {
      final raw = await _channel
          .invokeMethod<List<Object?>>('tunnelEnds')
          .timeout(_wait);
      if (raw == null) return null;
      final ends = raw.map(TunnelEnd.fromChannel).nonNulls.toList()
        ..sort((a, b) => a.endedAt.compareTo(b.endedAt));
      return ends;
    } catch (e) {
      debugPrint('TunnelEnds: tunnelEnds: $e');
      return null;
    }
  }

  @override
  Future<bool> filed(List<String> ids) async {
    if (ids.isEmpty) return true;
    try {
      await _channel
          .invokeMethod<void>('tunnelEndsFiled', {'ids': ids})
          .timeout(_wait);
      return true;
    } catch (e) {
      debugPrint('TunnelEnds: tunnelEndsFiled: $e');
      return false;
    }
  }
}
