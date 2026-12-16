import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/store_rules.dart';
import 'package:fortiva_vpn/data/models/checklist_settings.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/utils/state_platforms.dart';

/// The iOS app holds no address of a site in Iran and asks none (decided
/// 2026-12-15). Apple follows the U.S. sanctions rules, and under App Store
/// guideline 5 it takes no app that holds a link to a site in a country
/// under U.S. embargo. One place says this: StoreRules.asksSitesInIran.
///
/// On iOS the app makes no home check, whatever the backend sends, and no
/// site under Iran's top-level domains is one it asks by itself. Every
/// other platform keeps what it had, which these tests check on Android,
/// the platform `flutter test` runs as.
///
/// What the iOS build holds is checked in two places. The last group here
/// reads the source: each address under Iran's top-level domains must sit
/// in a list picked with Platform.isIOS, which a release build for iOS
/// compiles as a constant. ios/scan_build.sh then reads the built app,
/// which is the check that counts.

/// Runs [body] with the platform set to iOS.
Future<void> _onIos(Future<void> Function() body) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  try {
    await body();
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

/// A host under one of Iran's top-level domains, where it ends: no letter,
/// digit, hyphen or further label follows.
final _hostInIran = RegExp(
  r'(?<![a-z0-9.-])((?:[a-z0-9-]+\.)+(?:ir|xn--mgba3a4f16a))'
  r'(?![a-z0-9-]|\.[a-z0-9])',
  caseSensitive: false,
);

/// An Android package whose id starts with Iran's top-level domain, as
/// ir.example.app does. Not a host that starts with the same letters, as
/// in https://ir.example.com/.
final _packageInIran = RegExp(
  r'(?<![a-z0-9.\-/@:])(ir\.[a-z0-9_]+(?:\.[a-z0-9_]+)*)(?![a-z0-9_])',
);

/// A string literal of Dart, Go or Swift on one line, quotes included.
final _literal = RegExp(
  r'''"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|`[^`\n]*`''',
);

/// Every name in [text] that [_hostInIran] or [_packageInIran] finds
/// inside a string literal on a line that is not a comment, with the
/// offset of its literal.
List<({String name, int at})> _namesInLiterals(String text) {
  final found = <({String name, int at})>[];
  var offset = 0;
  for (final line in text.split('\n')) {
    final code = line.trimLeft();
    if (!code.startsWith('//') && !code.startsWith('*')) {
      for (final literal in _literal.allMatches(line)) {
        final inside = literal.group(0)!;
        for (final pattern in [_hostInIran, _packageInIran]) {
          for (final m in pattern.allMatches(inside)) {
            found.add((name: m.group(1)!, at: offset + literal.start));
          }
        }
      }
    }
    offset += line.length + 1;
  }
  return found;
}

Iterable<File> _files(String folder, String ending) => Directory(folder)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith(ending));

void main() {
  setUp(() => ChecklistSettings.current = null);
  tearDown(() => ChecklistSettings.current = null);

  test('only iOS may not hold or ask a site in Iran', () {
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      expect(
        StoreRules.asksSitesInIran,
        platform != TargetPlatform.iOS,
        reason: '$platform',
      );
    }
    debugDefaultTargetPlatformOverride = null;
  });

  group('on iOS', () {
    test('the home check has no site, whatever the backend sends', () async {
      await _onIos(() async {
        expect(ConnectDiagnostics.currentHomeUrls, isEmpty);
        ChecklistSettings.current = ChecklistSettings.fromJson({
          'home_control_urls': ['https://a.example/', 'https://b.example/'],
        });
        expect(ConnectDiagnostics.currentHomeUrls, isEmpty);
      });
    });

    test('the home check asks no one and answers fail at once', () async {
      var hits = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        hits++;
        request.response.close();
      });
      addTearDown(() => server.close(force: true));
      final site = 'http://127.0.0.1:${server.port}/';
      await _onIos(() async {
        expect(await ConnectDiagnostics().homeCheck(urls: [site]), {
          'control_home': 'fail',
        });
        ChecklistSettings.current = ChecklistSettings.fromJson({
          'home_control_urls': ['https://a.example/'],
        });
        expect(await ConnectDiagnostics().homeCheck(), {
          'control_home': 'fail',
        });
      });
      expect(hits, 0);
      // The same call asks the site on Android.
      final asked = await ConnectDiagnostics().homeCheck(urls: [site]);
      expect(asked['control_home'], 'ok');
      expect(hits, 1);
    });

    test('no site under Iran\'s top-level domains may be asked', () async {
      await _onIos(() async {
        for (final url in [
          'https://divar.ir/',
          'https://www.example.ir/path?x=1',
          'http://example.ir:8080/',
          'https://EXAMPLE.IR/',
          'https://example.ir./',
          'https://a.b.example.ir/',
          'https://example.xn--mgba3a4f16a/',
          'https://ir/',
        ]) {
          expect(StatePlatforms.mayAsk(url), isFalse, reason: url);
        }
      });
    });

    test('a site elsewhere may be asked, as before', () async {
      await _onIos(() async {
        for (final url in [
          'https://www.example.com/',
          'http://connectivitycheck.gstatic.com/generate_204',
          'http://cp.cloudflare.com/generate_204',
          // The letters "ir" elsewhere in the name are no top-level domain.
          'https://ir.example.com/',
          'https://example.irish/',
          'https://example.ir.example.org/',
          'https://sir.example/',
          'https://198.51.100.7/',
        ]) {
          expect(StatePlatforms.mayAsk(url), isTrue, reason: url);
        }
      });
    });

    test(
      'a list of control sites that names one in Iran is not taken',
      () async {
        await _onIos(() async {
          final refused = ChecklistSettings.fromJson({
            'control_urls': [
              'http://cp.cloudflare.com/generate_204',
              'https://www.example.ir/',
            ],
          });
          expect(refused?.control, isNull);
          final taken = ChecklistSettings.fromJson({
            'control_urls': ['http://cp.cloudflare.com/generate_204'],
          });
          expect(taken!.control, ['http://cp.cloudflare.com/generate_204']);
        });
      },
    );
  });

  group('on Android', () {
    test('the home check keeps its own two sites and the backend\'s', () {
      expect(ConnectDiagnostics.homeUrls, hasLength(2));
      expect(ConnectDiagnostics.currentHomeUrls, ConnectDiagnostics.homeUrls);
      ChecklistSettings.current = ChecklistSettings.fromJson({
        'home_control_urls': ['https://a.example/'],
      });
      expect(ConnectDiagnostics.currentHomeUrls, ['https://a.example/']);
    });

    test('a site under Iran\'s top-level domains may be asked, unless it is '
        'a state platform', () {
      expect(StatePlatforms.mayAsk('https://www.example.ir/'), isTrue);
      expect(StatePlatforms.mayAsk('https://web.bale.ir/'), isFalse);
    });
  });

  test('underIranTld reads the end of the host only', () {
    for (final host in [
      'ir',
      'example.ir',
      'a.b.example.ir',
      'EXAMPLE.IR',
      'example.ir.',
      'example.xn--mgba3a4f16a',
    ]) {
      expect(StatePlatforms.underIranTld(host), isTrue, reason: host);
    }
    for (final host in [
      '',
      'example.com',
      'ir.example.com',
      'example.irish',
      'example.ir.example.org',
      'sir',
      '198.51.100.7',
    ]) {
      expect(StatePlatforms.underIranTld(host), isFalse, reason: host);
    }
  });

  group('the source', () {
    // The addresses under Iran's top-level domains that the app's code may
    // hold, and the packages named after one: each sits in a list that
    // Platform.isIOS leaves out of the iOS build.
    const allowed = {
      'lib/services/connect_diagnostics.dart': {'divar.ir'},
      'lib/utils/state_platforms.dart': {
        'bale.ir',
        'ble.ir',
        'eitaa.ir',
        'rubika.ir',
        'iranlms.ir',
        'splus.ir',
        'sapp.ir',
        'shad.ir',
        'ir.eitaa.messenger',
        'ir.resaneh1.iptv',
        'ir.nasim',
        'ir.medu.shad',
      },
    };

    test('the patterns find an address and a package in Iran', () {
      expect(
        _namesInLiterals(
          "const a = ['https://www.example.ir/x', 'ir.example.app'];\n"
          "// 'https://comment.ir/' is a comment\n"
          "const b = 'https://ir.example.com/ and example.irish';\n",
        ).map((n) => n.name),
        ['www.example.ir', 'ir.example.app'],
      );
    });

    test('the app\'s code holds an address in Iran only in a list that '
        'Platform.isIOS leaves out of the iOS build', () {
      final seen = <String, Set<String>>{};
      for (final file in _files('lib', '.dart')) {
        final path = file.path.replaceAll('\\', '/');
        final text = file.readAsStringSync();
        for (final found in _namesInLiterals(text)) {
          expect(
            allowed[path] ?? const <String>{},
            contains(found.name),
            reason:
                '$path names ${found.name}. The iOS app may hold no address '
                'of a site in Iran (StoreRules.asksSitesInIran): leave it '
                'out of the iOS build with Platform.isIOS, and add it here.',
          );
          // From the declaration the literal is in, up to the literal.
          final from = text.lastIndexOf(RegExp(r'\n  static '), found.at);
          expect(
            from >= 0 &&
                text.substring(from, found.at).contains('Platform.isIOS'),
            isTrue,
            reason:
                '$path: ${found.name} is not in a list picked with '
                'Platform.isIOS',
          );
          seen.putIfAbsent(path, () => {}).add(found.name);
        }
      }
      // Nothing listed above that is gone: the list stays true.
      expect(seen, allowed);
    });

    test('no text of the app, in any language, holds an address in Iran', () {
      for (final file in _files('lib/l10n', '.arb')) {
        final text = file.readAsStringSync();
        expect(
          [
            ..._hostInIran.allMatches(text).map((m) => m.group(1)),
            ..._packageInIran.allMatches(text).map((m) => m.group(1)),
          ],
          isEmpty,
          reason: file.path,
        );
      }
    });

    test('the tunnel core and the iOS code hold no address in Iran', () {
      final sources = [
        ..._files('windows/core', '.go').where(
          (f) => !f.path.endsWith('_test.go') && !f.path.contains('/.src/'),
        ),
        ..._files('ios/Runner', '.swift'),
        ..._files('ios/Shared', '.swift'),
        ..._files('ios/tunnel-ext', '.swift'),
      ];
      expect(sources.length, greaterThan(50));
      for (final file in sources) {
        expect(
          _namesInLiterals(file.readAsStringSync()).map((n) => n.name),
          isEmpty,
          reason: file.path,
        );
      }
    });
  });
}
