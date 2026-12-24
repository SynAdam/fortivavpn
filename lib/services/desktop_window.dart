import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'search_notice.dart';

/// What the tray icon on Windows, and the menu bar item on a Mac, show.
/// The texts are in the app's language (DesktopTray).
@immutable
class TrayState {
  const TrayState({
    required this.status,
    required this.tooltip,
    required this.on,
    required this.open,
    required this.stop,
    required this.quit,
    required this.awake,
    this.rtl = false,
  });

  /// The menu's first line, which cannot be clicked: the state of the
  /// tunnel in a few words, as the home screen says it.
  final String status;

  /// Shown while the pointer rests on the icon.
  final String tooltip;

  /// Whether a tunnel is up and carries: the icon in colour on Windows,
  /// filled on a Mac. Otherwise grey, or drawn as an outline.
  final bool on;

  /// The menu line that shows the window.
  final String open;

  /// The menu line that takes the tunnel down or stops the search, as the
  /// power button does. Null while there is nothing to stop.
  final String? stop;

  /// The menu line that ends the app, after the tunnel is down.
  final String quit;

  /// Whether a tunnel is up or a search runs. The Mac then keeps App Nap
  /// from holding back the app's timers while no window shows.
  final bool awake;

  /// Whether the app's language is written right to left, so the menu is
  /// laid out that way.
  final bool rtl;

  Map<String, Object?> toMap() => {
    'status': status,
    'tooltip': tooltip,
    'on': on,
    'open': open,
    'stop': stop,
    'quit': quit,
    'awake': awake,
    'rtl': rtl,
  };

  @override
  bool operator ==(Object other) =>
      other is TrayState &&
      other.status == status &&
      other.tooltip == tooltip &&
      other.on == on &&
      other.open == open &&
      other.stop == stop &&
      other.quit == quit &&
      other.awake == awake &&
      other.rtl == rtl;

  @override
  int get hashCode =>
      Object.hash(status, tooltip, on, open, stop, quit, awake, rtl);
}

/// The Windows and macOS runners' window, its tray icon (the menu bar item
/// on a Mac) and their notices, on the runner's channel
/// [WindowSearchNotice.channelName] (windows/runner/flutter_window.cpp,
/// macos/Runner/MainFlutterWindow.swift).
///
/// The runner makes the icon at the first [setTray]. From then on, closing
/// the window hides it and the app runs on: the tunnel stays up, and the
/// app keeps its heartbeats, its stall watch and the session's end, as
/// Android's notification keeps a phone's app going. The icon's menu shows
/// the window again, stops the tunnel, or quits. Before the first
/// [setTray], and with a runner older than this, a close ends the app as
/// it did before.
///
/// The runner calls into Dart on the same channel:
/// - `windowHidden` and `windowShown`, as the window goes into the tray and
///   comes back ([hidden]);
/// - `trayStop`, the menu's stop line ([onStop]);
/// - `quitAsked`, the menu's quit line, and on a Mac also Quit in the app
///   menu and Cmd-Q ([onQuit]). The runner ends the app once this call is
///   answered, or after a wait of its own, whichever comes first;
/// - `noticeOpened`, a click on a notice [notify] posted. The runner has
///   shown the window already.
///
/// Every call to the runner is safe to make anywhere: with nothing to
/// answer it, or a failure, it does nothing and never throws.
class DesktopWindow {
  DesktopWindow([
    this._channel = const MethodChannel(WindowSearchNotice.channelName),
  ]);

  /// The app's one window.
  static final DesktopWindow instance = DesktopWindow();

  final MethodChannel _channel;

  bool _hidden = false;
  bool _listening = false;

  /// Whether the window is closed and the app runs on in the tray.
  bool get hidden => _hidden;

  /// The tray menu's stop line was clicked.
  VoidCallback? onStop;

  /// The person asked the app to quit. The runner ends it once this
  /// completes.
  Future<void> Function()? onQuit;

  /// The window went into the tray ([hidden] is true), or came back.
  VoidCallback? onHidden;
  VoidCallback? onShown;

  /// A notice was clicked, and the window shows.
  VoidCallback? onNoticeOpened;

  /// Starts answering the runner's calls. Once is enough.
  void listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler(answer);
  }

  /// What the runner's calls do. Public for tests.
  @visibleForTesting
  Future<Object?> answer(MethodCall call) async {
    switch (call.method) {
      case 'windowHidden':
        _hidden = true;
        _tell(onHidden);
        return null;
      case 'windowShown':
        _hidden = false;
        _tell(onShown);
        return null;
      case 'trayStop':
        _tell(onStop);
        return null;
      case 'noticeOpened':
        _hidden = false;
        _tell(onNoticeOpened);
        return null;
      case 'quitAsked':
        try {
          await onQuit?.call();
        } catch (e) {
          debugPrint('DesktopWindow: the stop before quitting failed ($e)');
        }
        return null;
    }
    throw MissingPluginException('DesktopWindow: no ${call.method}');
  }

  /// Shows [state] in the tray, and makes the icon the first time.
  Future<void> setTray(TrayState state) => _say('tray', state.toMap());

  /// Takes the icon away, for an app that ends by itself (DesktopUpdate).
  /// A close of the window ends the app again after this.
  Future<void> removeTray() => _say('trayGone');

  /// Posts a notice from the tray: a Windows notification next to the
  /// icon, a notification on a Mac, which asks the person once whether
  /// the app may post them. Whether it was posted.
  Future<bool> notify({required String title, required String body}) async {
    try {
      return await _channel.invokeMethod<bool>('notify', {
            'title': title,
            'body': body,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } catch (e) {
      debugPrint('DesktopWindow: notice not posted ($e)');
      return false;
    }
  }

  /// Takes away the notice [notify] posted, when it still shows.
  Future<void> clearNotice() => _say('clearNotice');

  void _tell(VoidCallback? listener) {
    try {
      listener?.call();
    } catch (e) {
      debugPrint('DesktopWindow: listener failed ($e)');
    }
  }

  Future<void> _say(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // A runner without the tray: nothing to do.
    } catch (e) {
      debugPrint('DesktopWindow: $method failed ($e)');
    }
  }

  /// Forgets the window's state, for tests.
  @visibleForTesting
  void resetForTest() {
    _hidden = false;
    _listening = false;
    onStop = null;
    onQuit = null;
    onHidden = null;
    onShown = null;
    onNoticeOpened = null;
  }
}
