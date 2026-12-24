import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/models/connection_info.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../services/desktop_window.dart';
import '../../services/vpn_service.dart';
import '../design_system.dart';
import '../desktop_core.dart';
import 'connect_flow.dart';
import 'dial_server.dart';
import 'locale_state.dart';

/// The tray icon on Windows and the menu bar item on a Mac (DesktopWindow):
/// what they show, what their menu does, and the notices they post while
/// the window is closed.
///
/// Closing the window no longer ends the app (clients #583). The app runs
/// on in the tray, so its heartbeats, its stall watch and the session's end
/// go on as on a phone whose app is in the background, and the tunnel can
/// be seen and stopped without the window:
///
/// - The icon is in colour (filled on a Mac) while a tunnel is up and
///   carries, and its menu's first line says what the home screen says.
/// - The menu's stop line does what the power button does: it takes the
///   tunnel down, or stops the search ([stopConnecting]).
/// - Quit takes the tunnel down and files the session's end before the app
///   ends, at most [quitWait] for the tunnel and [flushWait] for the
///   reports. A sign-out, a shut down, an installer and the app's own
///   update still end the app without a stop, as before: the service keeps
///   such a tunnel, sends its heartbeats and keeps its end.
/// - When the stall watch finds the tunnel dead while the window is closed
///   (VpnService.stalled), a notice says "Connected, but no data is getting
///   through", as Android's keeper says it on a phone. The app looks for
///   another door at once (StallRecovery), and the notice goes when the
///   search ends or the window shows.
/// - The first time the window goes into the tray, a notice says that the
///   app runs on and where to find it ([hintKey]).
class DesktopTray {
  DesktopTray({
    required VpnService vpn,
    required ConnectFlow flow,
    required LocaleState locale,
    DesktopWindow? window,
    Future<void> Function()? stop,
    Future<SharedPreferences> Function()? prefs,
    this.quitWait = const Duration(seconds: 5),
    this.flushWait = const Duration(seconds: 3),
    bool? active,
  }) : _vpn = vpn,
       _flow = flow,
       _locale = locale,
       _window = window ?? DesktopWindow.instance,
       _stopNow = stop,
       _prefs = prefs ?? SharedPreferences.getInstance,
       _active = active ?? DesktopCore.active;

  final VpnService _vpn;
  final ConnectFlow _flow;
  final LocaleState _locale;
  final DesktopWindow _window;
  final Future<void> Function()? _stopNow;
  final Future<SharedPreferences> Function() _prefs;
  final bool _active;

  /// The longest Quit waits for the tunnel to come down.
  final Duration quitWait;

  /// The longest Quit waits for the reports, the session's end among them,
  /// to go.
  final Duration flushWait;

  /// Set once the first close has told the person the app runs on.
  static const hintKey = 'tray_hint_shown';

  TrayState? _sent;
  bool _started = false;

  /// Whether this stalled tunnel was seen, so a notice goes once per dead
  /// tunnel, and only for one found while the window was closed.
  bool _stallSeen = false;

  /// Whether a stall notice may still show.
  bool _noticeUp = false;

  /// Starts showing the tunnel in the tray. Nothing on a phone.
  void start() {
    if (_started || !_active) return;
    _started = true;
    _window
      ..onStop = _stop
      ..onQuit = quit
      ..onHidden = _hidden
      ..onShown = _shown
      ..onNoticeOpened = _shown
      ..listen();
    _vpn.addListener(_sync);
    _flow.addListener(_sync);
    _locale.addListener(_sync);
    _sync();
  }

  void dispose() {
    if (!_started) return;
    _vpn.removeListener(_sync);
    _flow.removeListener(_sync);
    _locale.removeListener(_sync);
  }

  S get _s {
    try {
      return lookupS(_locale.locale ?? const Locale('en'));
    } catch (_) {
      return lookupS(const Locale('en'));
    }
  }

  bool get _connected => _vpn.isConnected && !_vpn.isVerifying;

  bool get _starting => _flow.isBusy || _vpn.isConnecting || _vpn.isVerifying;

  /// Whether a tunnel is up or on its way, or a search runs.
  bool get _busy => _starting || _vpn.status.isActive;

  /// What the tray shows now.
  TrayState get state {
    final s = _s;
    final connected = _connected;
    final starting = _starting;
    final disconnecting = _vpn.status == VpnStatus.disconnecting;
    final String status;
    if (disconnecting) {
      status = s.homeDisconnecting;
    } else if (connected && _vpn.stalled) {
      status = s.homeStalled;
    } else if (connected && _vpn.checkingTunnel) {
      status = s.homeChecking;
    } else if (connected) {
      status = s.statusConnected;
    } else if (starting) {
      status = s.statusConnecting;
    } else {
      status = s.statusDisconnected;
    }
    return TrayState(
      status: status,
      tooltip: '${s.appTitle}\n$status',
      on: connected && !_vpn.stalled,
      open: s.trayOpen,
      stop: disconnecting
          ? null
          : connected
          ? s.updateDisconnect
          : starting
          ? s.stop
          : null,
      quit: s.trayQuit,
      awake: _busy,
      rtl: AppDesign.isRtlLocale(_locale.locale),
    );
  }

  void _sync() {
    final next = state;
    if (next != _sent) {
      _sent = next;
      unawaited(_window.setTray(next));
    }
    _syncNotice();
  }

  void _syncNotice() {
    if (_vpn.stalled && _connected) {
      if (_stallSeen) return;
      _stallSeen = true;
      // Found while the window shows: the home screen says it.
      if (!_window.hidden) return;
      _noticeUp = true;
      final s = _s;
      unawaited(_window.notify(title: s.appTitle, body: s.homeStalled));
      return;
    }
    _stallSeen = false;
    // The search after the dead tunnel ended, with a tunnel or without:
    // the notice is no longer true.
    if (_noticeUp && !_starting) _clearNotice();
  }

  void _clearNotice() {
    _noticeUp = false;
    unawaited(_window.clearNotice());
  }

  void _shown() {
    if (_noticeUp) _clearNotice();
    _sync();
  }

  void _hidden() {
    _sync();
    unawaited(_hintOnce());
  }

  Future<void> _hintOnce() async {
    try {
      final prefs = await _prefs();
      if (prefs.getBool(hintKey) == true) return;
      await prefs.setBool(hintKey, true);
      final s = _s;
      await _window.notify(title: s.appTitle, body: s.trayStillRunning);
    } catch (e) {
      debugPrint('DesktopTray: no hint ($e)');
    }
  }

  void _stop() {
    if (!_busy) return;
    unawaited(_stopTunnel());
  }

  Future<void> _stopTunnel() async {
    final stop = _stopNow;
    if (stop != null) return stop();
    await stopConnecting(vpn: _vpn, flow: _flow);
  }

  /// The person asked the app to quit: the tunnel comes down first, and the
  /// session's end is sent, so nothing runs on that nobody sees.
  Future<void> quit() async {
    if (_busy) {
      await _stopTunnel().timeout(quitWait, onTimeout: () {});
      await _down(quitWait);
    }
    try {
      await _vpn.flushReports().timeout(flushWait);
    } catch (e) {
      debugPrint('DesktopTray: reports not sent before quitting ($e)');
    }
  }

  /// Completes once no tunnel is up or on its way, or after [limit].
  Future<void> _down(Duration limit) async {
    bool down() =>
        !_vpn.status.isActive && !_vpn.isVerifying && !_vpn.isConnecting;
    if (down()) return;
    final done = Completer<void>();
    void check() {
      if (down() && !done.isCompleted) done.complete();
    }

    final timer = Timer(limit, () {
      if (!done.isCompleted) done.complete();
    });
    _vpn.addListener(check);
    try {
      await done.future;
    } finally {
      timer.cancel();
      _vpn.removeListener(check);
    }
  }
}
