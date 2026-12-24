import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/network_keys.dart';
import 'api_client.dart' show FreshConnections;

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
/// A relay can show the cut where the phone's own line does not: a kept
/// connection to that one relay stops answering after a few calls, while a
/// new connection to it gets through. So each relay's own readings are kept
/// too, by relay and network, and there only the calls through that relay
/// go on a connection of their own. The direct route's finding still
/// covers the direct route and every relay.
///
/// What is kept is the last probe run's finding for each network, and for
/// each relay on each network, by the key the probe measures the network
/// under (ConnectFlow.currentNetworkKey), with when it was found. A run that
/// finds no cut on a route clears that route there, and a finding older
/// than [keepFor] no longer counts.
class SizeCut {
  SizeCut._();

  /// Where the direct route's findings live: `<network>@<ISO time>` for each
  /// network that was cut on its last run.
  static const prefsKey = 'fortiva_size_cut_networks';

  /// Where the relays' findings live: `<relay>|<network>@<ISO time>` for
  /// each relay that was cut on a network on its last run there, the relay
  /// named as the size probe rows name it (relayLabel).
  static const relaysKey = 'fortiva_size_cut_relays';

  /// The size probe's name for the phone's own line. Every other route it
  /// measures is a relay, named `relay:` and the relay's host.
  static const direct = 'direct';

  /// How long a finding counts without a run that confirms it. The probe
  /// measures a network again within hours while the phone is on it.
  static const keepFor = Duration(days: 7);

  /// How many findings each list keeps; the oldest goes first.
  static const maxNetworks = 32;

  /// Whether the readings of [route] show the cut: some transfer came back
  /// whole and some got no answer within the probe's wait.
  ///
  /// A reading is a size probe row: `ok`, and `error` when it failed. Only
  /// [_noAnswer] counts as lost, because a frozen connection answers
  /// nothing. An answer with another status (a 429 or a 502) crossed the
  /// line, and a refused or unnamed host says nothing about the bytes. A
  /// route where nothing came back is not a cut: it is down, and a fresh
  /// connection would not help.
  ///
  /// On a relay, the rows are read in the order they were made, and a
  /// transfer counts as lost only after an earlier one on that route came
  /// back whole. The probe starts each route on a new connection, so a
  /// first transfer that gets no answer is a connect that stalled, not a
  /// kept connection being cut. When every transfer after it comes back
  /// whole, the kept connection carried them all. A small upload that gets
  /// no answer after the downloads came back whole is the cut.
  ///
  /// On the direct route, a lost transfer counts wherever it falls among
  /// the rows.
  static bool readingsShowCut(
    List<Map<String, dynamic>> rows, {
    String route = direct,
  }) {
    var arrived = false;
    var lost = false;
    for (final row in rows) {
      if (row['ok'] == true) {
        arrived = true;
      } else if (row['error'] == _noAnswer && (arrived || route == direct)) {
        lost = true;
      }
    }
    return arrived && lost;
  }

  /// How a size probe row names a transfer that got no answer in time
  /// (DeliveryLog.errorClass).
  static const _noAnswer = 'timeout';

  /// Whether any network, or any relay on one, was found cut within
  /// [keepFor]. Most phones never were, and then need no network read
  /// before a call. Never throws; false when nothing is known.
  static Future<bool> any({DateTime? now}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cutoff = (now ?? DateTime.now()).subtract(keepFor);
      for (final entry in [
        ...?prefs.getStringList(prefsKey),
        ...?prefs.getStringList(relaysKey),
      ]) {
        if (_current(entry, cutoff)) return true;
      }
    } catch (e) {
      debugPrint('SizeCut: could not read the findings: $e');
    }
    return false;
  }

  /// Keep the finding of the last run on [network] for [route]: [direct],
  /// or a relay as the size probe names it. A route of any other name is
  /// not kept. Never throws.
  static Future<void> note(
    String network, {
    required bool cut,
    String route = direct,
    DateTime? now,
  }) async {
    try {
      if (!NetworkKeys.mayKeep(network)) return;
      final at = (now ?? DateTime.now()).toUtc().toIso8601String();
      final prefs = await SharedPreferences.getInstance();
      if (route == direct) {
        await prefs.setStringList(
          prefsKey,
          _noted(prefs.getStringList(prefsKey), network, cut, at),
        );
      } else if (_isRelay(route)) {
        await prefs.setStringList(
          relaysKey,
          _noted(prefs.getStringList(relaysKey), '$route|$network', cut, at),
        );
      }
    } catch (e) {
      debugPrint('SizeCut: could not keep the finding: $e');
    }
  }

  /// Whether the last run on [network] found the cut on [route] within
  /// [keepFor]. Never throws; false when nothing is known.
  static Future<bool> on(
    String network, {
    String route = direct,
    DateTime? now,
  }) async {
    if (route != direct && !_isRelay(route)) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final cutoff = (now ?? DateTime.now()).subtract(keepFor);
      final name = route == direct ? network : '$route|$network';
      final list = route == direct ? prefsKey : relaysKey;
      for (final entry in prefs.getStringList(list) ?? const <String>[]) {
        if (_name(entry) == name) return _current(entry, cutoff);
      }
    } catch (e) {
      debugPrint('SizeCut: could not read the findings: $e');
    }
    return false;
  }

  /// The relays, as the size probe names them, whose last run on [network]
  /// found the cut within [keepFor]. Never throws; empty when nothing is
  /// known.
  static Future<Set<String>> relaysOn(String network, {DateTime? now}) async {
    final relays = <String>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      final cutoff = (now ?? DateTime.now()).subtract(keepFor);
      for (final entry in prefs.getStringList(relaysKey) ?? const <String>[]) {
        final name = _name(entry);
        final bar = name?.indexOf('|') ?? -1;
        if (bar == -1 || name!.substring(bar + 1) != network) continue;
        if (_current(entry, cutoff)) relays.add(name.substring(0, bar));
      }
    } catch (e) {
      debugPrint('SizeCut: could not read the findings: $e');
    }
    return relays;
  }

  /// Which calls go on a connection of their own on the network the phone
  /// is on (ApiClient.freshConnections): every call on the phone's own
  /// network where its direct route showed the cut, otherwise the calls
  /// through each relay that showed it there itself.
  ///
  /// None while [allowed], the backend's switch
  /// (AppConfig.apiFreshConnections), is off. A phone that never found the
  /// cut anywhere does not read [network]. A [network] that throws makes
  /// this throw, and ApiClient then keeps its connections.
  static Future<FreshConnections> freshConnections({
    required bool allowed,
    required Future<String> Function() network,
    DateTime? now,
  }) async {
    if (!allowed) return FreshConnections.none;
    if (!await any(now: now)) return FreshConnections.none;
    final key = await network();
    if (await on(key, now: now)) return FreshConnections.every;
    final relays = await relaysOn(key, now: now);
    return relays.isEmpty
        ? FreshConnections.none
        : FreshConnections(relays: relays);
  }

  /// [entries] with the finding for [name] replaced: by one found [at] when
  /// [cut], by none otherwise. At most [maxNetworks] are kept.
  static List<String> _noted(
    List<String>? entries,
    String name,
    bool cut,
    String at,
  ) {
    final kept = [
      for (final entry in entries ?? const <String>[])
        if (_name(entry) != name) entry,
    ];
    if (cut) kept.add('$name@$at');
    while (kept.length > maxNetworks) {
      kept.removeAt(0);
    }
    return kept;
  }

  /// Whether [route] names a relay the way the size probe does. Such a name
  /// has no `|`, which parts the relay from the network in [relaysKey].
  static bool _isRelay(String route) =>
      route.startsWith('relay:') && !route.contains('|');

  static bool _current(String entry, DateTime cutoff) {
    final at = DateTime.tryParse(entry.substring(entry.lastIndexOf('@') + 1));
    return at != null && at.isAfter(cutoff);
  }

  /// What [entry] is about: the network, or the relay and the network.
  static String? _name(String entry) {
    final at = entry.lastIndexOf('@');
    return at == -1 ? null : entry.substring(0, at);
  }
}
