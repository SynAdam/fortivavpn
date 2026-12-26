import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Android draws only the shape of the icon in the status bar, in the
/// notifications and on the quick settings tile. A picture without a
/// transparent background is a square there, as ours was up to 2.6.0.
void main() {
  const res = 'android/app/src/main/res';

  test('the notification icon is one shape on a transparent background', () {
    final files = [
      for (final d in Directory(res).listSync().whereType<Directory>())
        for (final f in d.listSync().whereType<File>())
          if (RegExp(r'[/\\]fortiva\.\w+$').hasMatch(f.path))
            f.path.replaceAll(r'\', '/'),
    ];
    expect(files, ['$res/drawable/fortiva.xml']);

    final icon = File(files.single).readAsStringSync();
    expect(icon, contains('<vector'));
    expect(
      RegExp(r'fillColor="([^"]+)"').allMatches(icon).map((m) => m.group(1)),
      ['#FFFFFFFF'],
    );
    // The shape leaves the edges of the 24 by 24 square free.
    expect(icon, isNot(contains('M0,0')));
  });

  test('the notifications and the tile use it', () {
    const java = 'android/app/src/main/java/com/vpn/fortivavpn/service';
    for (final (file, call) in [
      ('NotificationService.kt', r'setSmallIcon\(([^)]+)\)'),
      ('NoticeNotifier.kt', r'setSmallIcon\(([^)]+)\)'),
      ('QSTileService.kt', r'createWithResource\([^,]+, ([^)]+)\)'),
    ]) {
      final used = RegExp(
        call,
      ).allMatches(File('$java/$file').readAsStringSync());
      expect(used, isNotEmpty, reason: file);
      for (final m in used) {
        expect(m.group(1), 'R.drawable.fortiva', reason: file);
      }
    }
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(
      RegExp(
        r'QSTileService"\s+android:icon="([^"]+)"',
      ).firstMatch(manifest)?.group(1),
      '@drawable/fortiva',
    );
  });
}
