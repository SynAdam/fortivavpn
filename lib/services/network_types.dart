import 'dart:io' show Platform;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart'
    show EventChannel, MissingPluginException;

import 'tunnel_channels.dart';

/// The phone's network types, as connectivity_plus's checkConnectivity
/// answers them.
///
/// On Android connectivity_plus reads them on the main thread. That read is
/// a binder call into the system, and on a busy phone it took longer than
/// the 5 seconds Android allows before it counts an ANR. Google Play's ANR
/// reports for 2.3.0 show it. On Android the tunnel channel's
/// "networkTypes" reads the same values off the main thread
/// (MainActivity.networkTypes). Every other platform asks connectivity_plus.
///
/// The same goes for the changes ([changes]): connectivity_plus's
/// onConnectivityChanged reads the network on the main thread when Dart
/// starts listening, and again 500 ms after a network is lost
/// (ConnectivityBroadcastReceiver in connectivity_plus 7.3.1).
abstract final class NetworkTypes {
  /// What checkConnectivity would answer. Throws when the read fails, as
  /// checkConnectivity does.
  ///
  /// The app's own engine (MainActivity) answers it, and so do the
  /// background engines of the keeper and the message checks, which answer
  /// nothing else on the tunnel channel (NetworkTypes.onlyNetworkTypes).
  /// Where nothing answers, connectivity_plus does.
  static Future<List<ConnectivityResult>> check({
    @visibleForTesting bool? android,
  }) async {
    if (!(android ?? Platform.isAndroid)) {
      return Connectivity().checkConnectivity();
    }
    try {
      final names = await TunnelChannels.method.invokeListMethod<String>(
        'networkTypes',
      );
      return fromNames(names ?? const []);
    } on MissingPluginException {
      return Connectivity().checkConnectivity();
    }
  }

  /// What onConnectivityChanged would send: the network types now, then
  /// again on each change.
  ///
  /// On Android only the app's own engine has the stream
  /// (NetworkWatch.kt). Listened to in another engine, it sends nothing.
  ///
  /// One stream for everyone who listens, as the plugin has. Flutter keeps
  /// one listener for each channel name, so a second stream would take the
  /// events from the first, and cancelling it would leave the first with
  /// none. A listener that joins later gets the changes from then on, not
  /// the network types now.
  static Stream<List<ConnectivityResult>> changes({
    @visibleForTesting bool? android,
  }) {
    if (!(android ?? Platform.isAndroid)) {
      return Connectivity().onConnectivityChanged;
    }
    return _changes ??= changesChannel.receiveBroadcastStream().map(
      (names) => fromNames([for (final name in names as List) '$name']),
    );
  }

  /// For tests, where a stream ends.
  @visibleForTesting
  static void forgetChanges() => _changes = null;

  static Stream<List<ConnectivityResult>>? _changes;

  /// Shared with NetworkWatch.kt.
  @visibleForTesting
  static const changesChannel = EventChannel('fortiva/network/changes');

  /// The plugin's own reading of the names (parseConnectivityResults):
  /// a name it does not know is `none`.
  @visibleForTesting
  static List<ConnectivityResult> fromNames(List<String> names) => [
    for (final name in names)
      switch (name.trim()) {
        'bluetooth' => ConnectivityResult.bluetooth,
        'wifi' => ConnectivityResult.wifi,
        'ethernet' => ConnectivityResult.ethernet,
        'mobile' => ConnectivityResult.mobile,
        'vpn' => ConnectivityResult.vpn,
        'satellite' => ConnectivityResult.satellite,
        'other' => ConnectivityResult.other,
        _ => ConnectivityResult.none,
      },
  ];
}
