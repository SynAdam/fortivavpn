import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/utils/site_links.dart';

void main() {
  // Where the site serves each language of the app. English is at the root.
  // The site names ar, fr, pt and zh by region. Every one of these answered
  // for the home page and the privacy policy on 2026-12-05, and for the
  // terms on 2026-12-22. The site has no Bengali pages yet, so Bengali opens
  // the English ones: /bn/privacy would be a 404.
  const prefixes = {
    'en': '',
    'ar': '/ar-ae',
    'bn': '',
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

  group('the home page, the privacy policy and the terms', () {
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
        expect(
          sitePage('/terms', code).toString(),
          'https://fortivavpn.com$prefix/terms',
        );
      });
    }

    test('Bengali opens every page in English until the site has it', () {
      for (final page in ['/', '/privacy', '/premium', '/terms']) {
        expect(sitePage(page, 'bn').toString(), 'https://fortivavpn.com$page');
      }
    });

    test('a language the app does not know opens the English page', () {
      expect(sitePage('/', 'sv').toString(), 'https://fortivavpn.com/');
      expect(
        sitePage('/privacy', 'sv').toString(),
        'https://fortivavpn.com/privacy',
      );
      expect(
        sitePage('/terms', 'sv').toString(),
        'https://fortivavpn.com/terms',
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
