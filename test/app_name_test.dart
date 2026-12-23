import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// One name for the app everywhere it shows: under the launcher icon, as
/// the title in the app and on the recent apps screen, at the start of every
/// Google Play title, and on the other platforms (clients #129). Before, the
/// launcher said FortivaVPN, the title said Fortiva in seven languages and
/// FortivaVPN in the rest, and Google Play said Fortiva VPN.
void main() {
  const name = 'Fortiva VPN';

  String read(String path) => File(path).readAsStringSync();

  /// The first group of [pattern] in the file at [path].
  String? find(String path, String pattern) =>
      RegExp(pattern).firstMatch(read(path))?.group(1);

  const strings = 'android/app/src/main/res/values/strings.xml';

  test('the launcher label is the name', () {
    expect(
      find(strings, r'<string name="app_name"[^>]*>([^<]+)</string>'),
      name,
    );
  });

  test('the quick settings tile keeps its own label in the list of tiles', () {
    // Once added, the tile shows app_name (QSTileService.setState).
    expect(
      find(strings, r'<string name="app_tile_name"[^>]*>([^<]+)</string>'),
      'Switch',
    );
  });

  test('appTitle is the name in every language', () {
    final files = [
      for (final f in Directory('lib/l10n').listSync().whereType<File>())
        if (f.path.endsWith('.arb')) f,
    ];
    expect(files, hasLength(19));
    for (final f in files) {
      final arb = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      expect(arb['appTitle'], name, reason: f.path);
    }
  });

  test('the recent apps screen shows the name', () {
    expect(
      find(
        'lib/main.dart',
        r"MaterialApp\((?:\s*//[^\n]*)*\s*title: '([^']+)'",
      ),
      name,
    );
  });

  test('every Google Play title starts with the name', () {
    final titles = [
      for (final d in Directory(
        'android/fastlane/metadata/android',
      ).listSync().whereType<Directory>())
        if (File('${d.path}/title.txt').existsSync())
          File('${d.path}/title.txt'),
    ];
    expect(titles, isNotEmpty);
    for (final t in titles) {
      expect(t.readAsStringSync().trim(), startsWith(name), reason: t.path);
    }
  });

  test('the other platforms show the same name', () {
    expect(
      find('windows/runner/main.cpp', r'kWindowTitle\[\] = L"([^"]+)"'),
      name,
    );
    expect(
      find('windows/installer/fortiva.iss', r'(?:^|\n)AppName=([^\r\n]+)'),
      name,
    );
    expect(
      find(
        'macos/Runner/Configs/AppInfo.xcconfig',
        r'PRODUCT_NAME = ([^\r\n]+)',
      ),
      name,
    );
    expect(
      find(
        'router/files/usr/share/luci/menu.d/luci-app-fortiva.json',
        r'"title": "([^"]+)"',
      ),
      name,
    );
    final browser =
        jsonDecode(read('browser/src/manifest.json')) as Map<String, dynamic>;
    expect(browser['name'], name);
    expect(browser['short_name'], name);
    expect((browser['action'] as Map)['default_title'], name);
    final web = jsonDecode(read('web/manifest.json')) as Map<String, dynamic>;
    expect(web['name'], name);
    expect(web['short_name'], name);
  });
}
