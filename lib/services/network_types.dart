import 'dart:io' show Platform;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException;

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
/// connectivity_plus's onConnectivityChanged is still used. Its network
/// callbacks run off the main thread, but the plugin reads the network on
/// the main thread when Dart starts listening, and again 500 ms after a
/// network is lost (ConnectivityBroadcastReceiver in connectivity_plus
/// 7.3.1).
abstract final class NetworkTypes {
  /// What checkConnectivity would answer. Throws when the read fails, as
  /// checkConnectivity does.
  ///
  /// Only the app's own engine (MainActivity) answers the tunnel channel.
  /// The background engines of the keeper and the message checks do not,
  /// so there the call finds no handler, and connectivity_plus answers as it
  /// did before.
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
