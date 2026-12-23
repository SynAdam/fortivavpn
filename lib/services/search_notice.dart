import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/desktop_core.dart';
import 'tunnel_channels.dart';

/// Tells the platform while the connect button's search goes on with no
/// tunnel up, so the search lives on after the person closes the app
/// (clients #267, item G).
///
/// The search and its waits run in Dart (ConnectFlow), so they end with
/// the app. ConnectFlow calls [on] when a try ends with nothing and the
/// wait for the next one starts, and [off] when the search ends: a tunnel
/// is up, the person stopped it, no try is left, another VPN app took
/// over, the allowance is spent or the VPN permission was refused. One
/// [on] covers every wait of the search.
///
/// - Android: "searchOn" and "searchOff" on the tunnel channel. The
///   service that keeps the search going while the app is closed answers
///   them. Until it is in, nothing does.
/// - Windows and macOS: the same two calls on the runner's channel
///   [WindowSearchNotice.channelName]. While the search is on, closing the
///   window keeps the app running: Windows puts it on the taskbar, and the
///   Mac hides it and keeps it in the Dock. An [off] after such a close
///   ends the app, as the close would have.
/// - iOS, and tests: nothing ([NoSearchNotice]).
///
/// Both calls may come more than once in a row, and neither throws.
abstract class SearchNotice {
  const SearchNotice();

  /// The notice of the platform the app runs on.
  factory SearchNotice.platform() {
    if (DesktopCore.active) return const WindowSearchNotice();
    if (Platform.isAndroid) return const AndroidSearchNotice();
    return const NoSearchNotice();
  }

  /// The search goes on: a wait for the next try has started.
  Future<void> on();

  /// The search is over.
  Future<void> off();
}

/// Says nothing: iOS, where an app with no tunnel is suspended once it is
/// out of sight, and tests.
class NoSearchNotice extends SearchNotice {
  const NoSearchNotice();

  @override
  Future<void> on() async {}

  @override
  Future<void> off() async {}
}

/// Android's: the tunnel channel ([TunnelChannels.method]).
class AndroidSearchNotice extends SearchNotice {
  const AndroidSearchNotice([this._channel]);

  final MethodChannel? _channel;

  @override
  Future<void> on() => _say(_channel ?? TunnelChannels.method, 'searchOn');

  @override
  Future<void> off() => _say(_channel ?? TunnelChannels.method, 'searchOff');
}

/// The Windows and macOS runners': [channelName]
/// (windows/runner/flutter_window.cpp, macos/Runner/MainFlutterWindow.swift).
class WindowSearchNotice extends SearchNotice {
  const WindowSearchNotice([this._channel = const MethodChannel(channelName)]);

  static const channelName = 'fortiva/window';

  final MethodChannel _channel;

  @override
  Future<void> on() => _say(_channel, 'searchOn');

  @override
  Future<void> off() => _say(_channel, 'searchOff');
}

/// Calls [method] on [channel]. A side that does not answer it yet, or
/// fails, changes nothing: the search goes on as it would have.
Future<void> _say(MethodChannel channel, String method) async {
  try {
    await channel.invokeMethod<void>(method);
  } on MissingPluginException {
    // Nothing answers it on this side yet.
  } catch (e) {
    debugPrint('SearchNotice: $method failed: $e');
  }
}
