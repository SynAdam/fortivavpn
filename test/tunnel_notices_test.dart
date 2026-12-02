import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/services/tunnel_notices.dart';

/// The iOS tunnel's licence notices reach the licences page through the
/// tunnel channel's `notices` call.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/tunnel_notices');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void answer(Object? Function() value) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'notices');
      return value();
    });
  }

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
    TunnelNotices.resetForTest();
  });

  test('the text is one entry under the tunnel name', () async {
    answer(() => 'Fortiva VPN: notices\n\nMozilla Public License 2.0\n');
    final entries = await TunnelNotices.entries(channel).toList();
    expect(entries, hasLength(1));
    expect(entries.single.packages, [TunnelNotices.package]);
    final text = entries.single.paragraphs.map((p) => p.text).join('\n');
    expect(text, contains('Mozilla Public License 2.0'));
  });

  test('no text or a platform error gives no entry', () async {
    answer(() => null);
    expect(await TunnelNotices.entries(channel).toList(), isEmpty);
    answer(() => '  ');
    expect(await TunnelNotices.entries(channel).toList(), isEmpty);
    answer(() => throw PlatformException(code: 'EXCEPTION'));
    expect(await TunnelNotices.entries(channel).toList(), isEmpty);
  });

  test('only iOS shows them', () {
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      expect(
        TunnelNotices.shown,
        platform == TargetPlatform.iOS,
        reason: '$platform',
      );
    }
  });

  test('on iOS they are on the licences page', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    answer(() => 'the notices of the iOS tunnel');
    TunnelNotices.register(channel: channel);
    final all = await LicenseRegistry.licenses.toList();
    expect(
      all.where((e) => e.packages.contains(TunnelNotices.package)),
      hasLength(1),
    );
  });
}
