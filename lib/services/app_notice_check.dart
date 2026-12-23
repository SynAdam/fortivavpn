import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'notice_pull.dart';

/// The background check for messages ([NoticePull]), run in the app's own
/// engine while it lives without a screen.
///
/// On Android, NoticeJobService asks for it over [channelName] when the
/// app's engine is there (AppEngine), and builds an engine of its own for
/// noticePullMain only when it is not. Up to 2.9.0 every check built that
/// second engine beside the app's, and Google Play's ANR reports show the
/// main thread in its start and its end.
///
/// main() has already set up what noticePullMain sets up for its engine,
/// so nothing here does it again. Above all, the app's routes to the
/// backend through the tunnel (ApiClient.tunnelSocks and
/// tunnelOnCommunity, set by VpnService) stay the app's.
class AppNoticeCheck {
  AppNoticeCheck({
    Future<Object?> Function()? check,
    Duration budget = NoticePull.budget,
    DateTime Function()? clock,
    bool? android,
    MethodChannel channel = const MethodChannel(channelName),
  }) : _check = check ?? _pull,
       _budget = budget,
       _clock = clock ?? DateTime.now,
       _android = android ?? Platform.isAndroid,
       _channel = channel;

  /// The one in the app's engine, listening from main().
  static final instance = AppNoticeCheck();

  /// Shared with AppEngine.kt.
  static const channelName = 'fortiva/notices/check';

  /// The answer when the ask came after its start-by time, and nothing ran.
  /// Shared with NoticeJobService.LATE.
  static const tooLate = 'late';

  final Future<Object?> Function() _check;
  final Duration _budget;
  final DateTime Function() _clock;
  final bool _android;
  final MethodChannel _channel;

  /// What the app does once a check has ended: MessageState takes up what
  /// it saved. Set while the app's state exists.
  Future<void> Function()? afterCheck;

  // The check that runs now, until it ends, also after its ask was
  // answered with a timeout.
  Future<Object?>? _running;

  static Future<Object?> _pull() async =>
      (await NoticePull().run()).source.name;

  /// Answer the service's asks. Android only.
  void listen() {
    if (!_android) return;
    _channel.setMethodCallHandler(handle);
  }

  /// One ask, answered once, when the check has ended: where the messages
  /// came from (NoticeSource), "timeout" or "failed". Or [tooLate] at once,
  /// when the service no longer waits for this engine and may have started
  /// the check in an engine of its own. An ask that comes while a check
  /// runs waits for that one rather than starting a second.
  @visibleForTesting
  Future<Object?> handle(MethodCall call) async {
    if (call.method != 'runCheck') throw MissingPluginException();
    final args = call.arguments;
    final startBy = args is Map ? args['startBy'] : null;
    if (startBy is int && _clock().millisecondsSinceEpoch > startBy) {
      return tooLate;
    }
    // Before the check starts, so the service does not start one of its own.
    unawaited(_taken());
    final running = _running ?? _start();
    try {
      return '${await running.timeout(_budget)}';
    } on TimeoutException {
      debugPrint('AppNoticeCheck: the check ran out of time');
      return 'timeout';
    } catch (e) {
      debugPrint('AppNoticeCheck: the check failed ($e)');
      return 'failed';
    }
  }

  Future<Object?> _start() {
    // In a microtask, so the check is [_running] before any of it runs.
    final check = Future<Object?>.microtask(_check);
    _running = check;
    unawaited(
      check.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
        if (identical(_running, check)) _running = null;
        unawaited(_after());
      }),
    );
    return check;
  }

  Future<void> _taken() async {
    try {
      await _channel.invokeMethod<void>('checking');
    } catch (e) {
      debugPrint('AppNoticeCheck: could not say the check started ($e)');
    }
  }

  Future<void> _after() async {
    try {
      await afterCheck?.call();
    } catch (e) {
      debugPrint('AppNoticeCheck: could not take up the check ($e)');
    }
  }
}
