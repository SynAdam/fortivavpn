import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/utils/site_links.dart';

void main() {
  // Where the site serves each language of the app. English is at the root.
  // The site names ar, fr, pt and zh by region. Every one of these answered
  // for the home page and the privacy policy on 2026-12-05.
  const prefixes = {
    'en': '',
    'ar': '/ar-ae',
    'de': '/de',
    'es': '/es',
    'fa': '/fa',
    'fr': '/fr-fr',
    'hi': '/hi',
    'id': '/id',
    'ja': '/ja',
    'ko': '/ko',
    'pt': '/pt-br',
    'ru': '/ru',
    'tr': '/tr',
    'uk': '/uk',
    'ur': '/ur',
    'uz': '/uz',
    'vi': '/vi',
    'zh': '/zh-hans',
  };

  test('names every language of the app', () {
    expect(prefixes.keys.toSet(), LocaleState.supportedLanguages.keys.toSet());
  });

  group('the home page and the privacy policy', () {
    for (final MapEntry(key: code, value: prefix) in prefixes.entries) {
      test('[$code] open in the language, at fortivavpn.com$prefix/', () {
        expect(
          sitePage('/', code).toString(),
          'https://fortivavpn.com$prefix/',
        );
        expect(
          sitePage('/privacy', code).toString(),
          'https://fortivavpn.com$prefix/privacy',
        );
      });
    }

    test('a language the app does not know opens the English page', () {
      expect(sitePage('/', 'sv').toString(), 'https://fortivavpn.com/');
      expect(
        sitePage('/privacy', 'sv').toString(),
        'https://fortivavpn.com/privacy',
      );
    });
  });

  test('a page not known to be in every language opens in English', () {
    for (final code in prefixes.keys) {
      expect(
        sitePage('/english-only', code).toString(),
        'https://fortivavpn.com/english-only',
        reason: code,
      );
    }
  });
}
