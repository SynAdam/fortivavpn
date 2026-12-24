import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/services/app_keeper_beat.dart';
import 'package:fortiva_vpn/services/app_notice_check.dart';
import 'package:fortiva_vpn/services/network_types.dart';
import 'package:fortiva_vpn/services/tunnel_channels.dart';

/// The platform channels the Dart side calls are the ones the native code
/// registers, on every platform. A channel name changed on one side only
/// would leave that platform calling a channel no one answers, and only a
/// phone or a desktop would show it. The native code cannot run in a unit
/// test, so this reads its source.
void main() {
  const android = 'android/app/src/main/java/com/vpn/fortivavpn';
  final literal = RegExp(r'''["'](fortiva/[a-z/]+)["']''');

  Set<String> namesIn(String path) => literal
      .allMatches(File(path).readAsStringSync())
      .map((m) => m[1]!)
      .toSet();

  test('Android registers the tunnel channels the app calls', () {
    // NetworkTypes holds the method channel's name, because the keeper's and
    // the message checks' engines answer one call on it too.
    expect(namesIn('$android/handler/NetworkTypes.kt'), {
      TunnelChannels.methodName,
    });
    expect(namesIn('$android/MainActivity.kt'), isEmpty);
    expect(
      File('$android/MainActivity.kt').readAsStringSync(),
      contains('private val CHANNEL = NetworkTypes.TUNNEL_CHANNEL'),
    );
    expect(namesIn('$android/AppEngine.kt'), {
      TunnelChannels.statusName,
      AppNoticeCheck.channelName,
      AppKeeperBeat.channelName,
    });
  });

  test('Android registers the channel of the network changes', () {
    final changes = NetworkTypes.changesChannel.name;
    expect(namesIn('lib/services/network_types.dart'), {changes});
    expect(namesIn('$android/handler/NetworkWatch.kt'), {changes});
    expect(
      File('$android/AppEngine.kt').readAsStringSync(),
      contains('NetworkWatch.CHANNEL)'),
    );
  });

  test('iOS registers the tunnel channels the app calls', () {
    expect(namesIn('ios/Runner/AppDelegate.swift'), {
      TunnelChannels.methodName,
      TunnelChannels.statusName,
    });
  });

  test('Android registers the keeper and notice channels', () {
    final keeper = namesIn('lib/services/keeper.dart');
    final notices = namesIn('lib/services/notice_channel.dart');
    expect(keeper, hasLength(1));
    expect(notices, hasLength(1));
    expect(namesIn('$android/service/KeeperJobService.kt'), keeper);
    expect(namesIn('$android/service/NoticeJobService.kt'), notices);
  });

  test('Android registers the message check in the app\'s engine', () {
    // The check's own channel, and the notices channel, whose answers the
    // app's engine gives as the check's own engine does (NoticeAnswers).
    final check = namesIn('lib/services/app_notice_check.dart');
    expect(check, {AppNoticeCheck.channelName});
    expect(namesIn('$android/AppEngine.kt'), containsAll(check));
    expect(
      File('$android/AppEngine.kt').readAsStringSync(),
      contains('NoticeJobService.CHANNEL)'),
    );
  });

  test('Android asks the app\'s engine for the keeper\'s beat', () {
    // The keeper's job asks on it (AppEngine.beatNow), and the app's Dart
    // answers. The keeper's own engine keeps its own channel.
    final beat = namesIn('lib/services/app_keeper_beat.dart');
    expect(beat, {AppKeeperBeat.channelName});
    expect(namesIn('$android/AppEngine.kt'), containsAll(beat));
    expect(namesIn('lib/services/keeper.dart'), isNot(containsAll(beat)));
    // The app's Dart asks on it for the keeper's dead tunnel notification,
    // and the app's engine posts it, and takes it away.
    final engine = File('$android/AppEngine.kt').readAsStringSync();
    expect(engine, contains('"showStalled" ->'));
    expect(engine, contains('"clearStalled" ->'));
  });

  test('Android names the tunnel in the app\'s counters as in the '
      'keeper\'s', () {
    // The keeper's mark names the tunnel (Keeper.stalledTunnelKey), and the
    // app writes it from its own reads (VpnService._markForKeeper).
    const named = '"tunnel" to TunnelProbe.vpnId(';
    expect(File('$android/AppEngine.kt').readAsStringSync(), contains(named));
    expect(
      File('$android/service/KeeperJobService.kt').readAsStringSync(),
      contains(named),
    );
  });

  test('macOS registers the daemon channel', () {
    final daemon = namesIn('lib/services/mac_daemon.dart');
    expect(daemon, hasLength(1));
    expect(namesIn('macos/Runner/TunnelDaemon.swift'), daemon);
  });

  // A test that mocks a channel the app does not call gets no calls. Its
  // checks then fail, or worse, pass without testing anything. Git merges
  // such a test without a conflict when another branch renames a channel.
  test('tests mock only the channels the app calls', () {
    final own = {
      TunnelChannels.methodName,
      TunnelChannels.statusName,
      NetworkTypes.changesChannel.name,
      ...namesIn('lib/services/keeper.dart'),
      ...namesIn('lib/services/notice_channel.dart'),
      ...namesIn('lib/services/app_notice_check.dart'),
      ...namesIn('lib/services/app_keeper_beat.dart'),
      ...namesIn('lib/services/mac_daemon.dart'),
    };
    final mocked = RegExp(
      r'''(?:Method|Event|BasicMessage)Channel\(\s*["']([^"']+)["']''',
    );
    final oldPrefix = ['com', 'vpn', 'fortivavpn/'].join('.');
    final stale = <String>[];
    final files = Directory('test')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'));
    for (final file in files) {
      for (final m in mocked.allMatches(file.readAsStringSync())) {
        final name = m[1]!;
        final ours = name.startsWith('fortiva/') || name.startsWith(oldPrefix);
        if (ours && !own.contains(name)) stale.add('${file.path}: $name');
      }
    }
    expect(stale, isEmpty);
  });
}
