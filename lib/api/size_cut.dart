import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/network_keys.dart';

/// The networks where a connection to the backend stops carrying anything
/// once enough bytes have crossed it, as the size probe found them.
///
/// Some lines let a connection to the backend carry a few kilobytes and then
/// freeze it: nothing more arrives, and the call on it waits out its timeout.
/// Small transfers get through and larger ones do not. The size probe sends
/// its sizes one after another on one connection, so a larger size comes
/// after the TLS handshake and the smaller ones, past the line. ApiClient
/// keeps one connection open for many calls the same way, so a larger
/// answer, such as the server list, comes late on a connection that has
/// already carried too much, while a small call made early gets through.
///
/// The fix on such a network is a fresh connection for every call
/// (ApiClient.freshConnections): each then has the whole allowance for its
/// own answer. A fresh connection costs a TLS handshake, and on a line that
/// filters handshakes each one is another chance to be refused, so it is
/// used only on networks where the probe saw the cut.
///
/// What is kept is the last probe run's finding for each network, by the
/// key the probe measures it under (ConnectFlow.currentNetworkKey), with
/// when it was found. A run that finds no cut clears the network, and a
/// finding older than [keepFor] no longer counts.
class SizeCut {
  SizeCut._();

  /// Where the findings live: `<network>@<ISO time>` for each network that
  /// was cut on its last run.
  static const prefsKey = 'fortiva_size_cut_networks';

  /// How long a finding counts without a run that confirms it. The probe
  /// measures a network again within hours while the phone is on it.
  static const keepFor = Duration(days: 7);

  /// How many networks are remembered; the oldest finding goes first.
  static const maxNetworks = 32;

  /// Whether the readings of one route show the cut: some transfer came
  /// back whole and some got no answer within the probe's wait.
  ///
  /// A reading is a size probe row: `ok`, and `error` when it failed. Only
  /// [_noAnswer] counts as cut, because a frozen connection answers
  /// nothing. An answer with another status (a 429 or a 502) crossed the
  /// line, and a refused or unnamed host says nothing about the bytes. A
  /// route where nothing came back is not a cut: it is down, and a fresh
  /// connection would not help.
  static bool readingsShowCut(List<Map<String, dynamic>> rows) {
    var arrived = false;
    var lost = false;
    for (final row in rows) {
      if (row['ok'] == true) {
        arrived = true;
      } else if (row['error'] == _noAnswer) {
        lost = true;
      }
    }
    return arrived && lost;
  }

  /// How a size probe row names a transfer that got no answer in time
  /// (DeliveryLog.errorClass).
  static const _noAnswer = 'timeout';

  /// Whether any network was found cut within [keepFor]. Most phones never
  /// were, and then need no network read before a call. Never throws;
  /// false when nothing is known.
  static Future<bool> any({DateTime? now}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cutoff = (now ?? DateTime.now()).subtract(keepFor);
      for (final entry in prefs.getStringList(prefsKey) ?? const <String>[]) {
        final at = DateTime.tryParse(
          entry.substring(entry.lastIndexOf('@') + 1),
        );
        if (at != null && at.isAfter(cutoff)) return true;
      }
    } catch (e) {
      debugPrint('SizeCut: could not read the findings: $e');
    }
    return false;
  }

  /// Keep the finding of the last run on [network]. Never throws.
  static Future<void> note(
    String network, {
    required bool cut,
    DateTime? now,
  }) async {
    try {
      if (!NetworkKeys.mayKeep(network)) return;
      final prefs = await SharedPreferences.getInstance();
      final kept = [
        for (final entry in prefs.getStringList(prefsKey) ?? const <String>[])
          if (_network(entry) != network) entry,
      ];
      if (cut) {
        kept.add(
          '$network@${(now ?? DateTime.now()).toUtc().toIso8601String()}',
        );
      }
      while (kept.length > maxNetworks) {
        kept.removeAt(0);
      }
      await prefs.setStringList(prefsKey, kept);
    } catch (e) {
      debugPrint('SizeCut: could not keep the finding: $e');
    }
  }

  /// Whether the last run on [network] found the cut within [keepFor].
  /// Never throws; false when nothing is known.
  static Future<bool> on(String network, {DateTime? now}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cutoff = (now ?? DateTime.now()).subtract(keepFor);
      for (final entry in prefs.getStringList(prefsKey) ?? const <String>[]) {
        if (_network(entry) != network) continue;
        final at = DateTime.tryParse(
          entry.substring(entry.lastIndexOf('@') + 1),
        );
        return at != null && at.isAfter(cutoff);
      }
    } catch (e) {
      debugPrint('SizeCut: could not read the findings: $e');
    }
    return false;
  }

  static String? _network(String entry) {
    final at = entry.lastIndexOf('@');
    return at == -1 ? null : entry.substring(0, at);
  }
}
