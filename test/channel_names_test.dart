import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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
    expect(namesIn('$android/MainActivity.kt'), {TunnelChannels.methodName});
    expect(namesIn('$android/AppEngine.kt'), {TunnelChannels.statusName});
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
      ...namesIn('lib/services/keeper.dart'),
      ...namesIn('lib/services/notice_channel.dart'),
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
