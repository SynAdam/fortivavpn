import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'keeper.dart';

/// The keeper's ask for one heartbeat in the app's own engine, on Android.
///
/// The tunnel's process starts the keeper (KeeperJobService) when the app
/// has not read the tunnel's counters for 7 minutes. While an activity
/// shows the app's engine, the app's 5 minute heartbeat should have read
/// them, so Android has held the app's timers, most likely by freezing its
/// process. The job thaws it and asks over [channelName] for one beat
/// (VpnService.beatNow), rather than building a second engine beside the
/// app's. Until 2026-12-23 the job did nothing while an activity existed,
/// and a frozen app sent no beat until the user came back to it, on
/// Android 14 and later above all (issue #582).
class AppKeeperBeat {
  AppKeeperBeat({
    Duration budget = AppKeeperBeat.budget,
    bool? android,
    MethodChannel channel = const MethodChannel(channelName),
  }) : _budget = budget,
       _android = android ?? Platform.isAndroid,
       _channel = channel;

  /// The one in the app's engine, listening from main().
  static final instance = AppKeeperBeat();

  /// Shared with AppEngine.kt.
  static const channelName = 'fortiva/keeper/app';

  /// The longest Dart takes to answer. The job waits 100 s at most
  /// (KeeperJobService.BUDGET_MS), and the beat's stall check can take
  /// three checks ten seconds apart.
  static const budget = Duration(seconds: 75);

  /// The answer while the app has no tunnel service yet: it is starting,
  /// and reads its own from its first frame.
  static const starting = 'starting';

  /// The answer when the beat ran out of [budget]. It goes on in the
  /// background.
  static const timeout = 'timeout';

  /// The answer when the beat threw.
  static const failed = 'failed';

  /// What [beat] answers when a look found the tunnel dead while the app
  /// was away (VpnService.beatStalled). The tunnel stays up, and the move
  /// to another door waits for the app. The user is told in the keeper's
  /// notification ([tellStalled]), as the keeper's own engine tells them.
  /// VpnService posts it as part of the finding, not on this answer, so a
  /// beat that runs out of [budget] does not lose it. A tap on it opens
  /// the app, which looks at the tunnel once more and moves when it still
  /// carries nothing.
  static const stalled = 'stalled';

  final Duration _budget;
  final bool _android;
  final MethodChannel _channel;

  /// The beat: VpnService.beatNow of the app's tunnel service. Set while
  /// the app's state exists.
  Future<String> Function()? beat;

  /// Answer the job's asks. Android only.
  void listen() {
    if (!_android) return;
    _channel.setMethodCallHandler(handle);
  }

  /// One ask, answered once, when the beat is done: what [beat] answered,
  /// or [starting], [timeout] or [failed]. Every answer ends the job. The
  /// job runs the keeper in an engine of its own only when the ask itself
  /// fails, before Dart took it.
  @visibleForTesting
  Future<Object?> handle(MethodCall call) async {
    if (call.method != 'beatNow') throw MissingPluginException();
    final beat = this.beat;
    if (beat == null) return starting;
    try {
      return await beat().timeout(_budget);
    } on TimeoutException {
      debugPrint('AppKeeperBeat: the beat ran out of time');
      return timeout;
    } catch (e) {
      debugPrint('AppKeeperBeat: the beat failed ($e)');
      return failed;
    }
  }

  /// Post the keeper's dead tunnel notification (AppEngine.kt), with the
  /// keeper's words in the language the user chose (Keeper.stalledWords).
  /// For VpnService, when a look during a keeper job found the tunnel dead
  /// while the app was away. True when it was posted. Never throws.
  Future<bool> tellStalled() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final words = Keeper.stalledWords(Keeper.chosenLanguage(prefs));
      return await _channel.invokeMethod<bool>('showStalled', words) == true;
    } catch (e) {
      debugPrint('AppKeeperBeat: notification not posted ($e)');
      return false;
    }
  }

  /// Take the keeper's dead tunnel notification away (AppEngine.kt), as
  /// the keeper takes its own away (KeeperChannel.clearStalled). For
  /// VpnService, when a tunnel it told the user of carries again while the
  /// app is away. Never throws.
  Future<void> clearStalled() async {
    try {
      await _channel.invokeMethod<void>('clearStalled');
    } catch (e) {
      debugPrint('AppKeeperBeat: notification not taken away ($e)');
    }
  }
}
