import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';

/// The iOS app declares every language the app ships. Without
/// CFBundleLocalizations in ios/Runner/Info.plist, iOS takes the app for an
/// English-only one: it offers no language choice for the app in Settings,
/// draws the system's own controls in the app in English, and the App Store
/// lists English only.
void main() {
  /// Apple names the script of the Chinese the app ships (simplified).
  const appleCode = {'zh': 'zh-Hans'};

  List<String> declared() {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    final block = RegExp(
      r'<key>CFBundleLocalizations</key>\s*<array>(.*?)</array>',
      dotAll: true,
    ).firstMatch(plist);
    expect(block, isNotNull, reason: 'Info.plist has no CFBundleLocalizations');
    return [
      for (final m in RegExp(
        r'<string>([^<]*)</string>',
      ).allMatches(block![1]!))
        m[1]!,
    ];
  }

  List<String> arbCodes() => [
    for (final file in Directory('lib/l10n').listSync())
      if (RegExp(r'app_([a-z]{2,3})\.arb$').firstMatch(file.path) case final m?)
        m[1]!,
  ];

  test('Info.plist declares each language of lib/l10n, and no other', () {
    final codes = arbCodes();
    expect(codes, hasLength(18));
    expect(declared().toSet(), {
      for (final code in codes) appleCode[code] ?? code,
    });
    expect(declared(), hasLength(codes.length), reason: 'a language twice');
  });

  test('English, the fallback, is declared first', () {
    expect(declared().first, 'en');
  });

  test('the app draws each declared language', () {
    final drawn = {for (final l in S.supportedLocales) l.languageCode};
    for (final code in declared()) {
      expect(drawn, contains(code.split('-').first), reason: code);
    }
  });
}
