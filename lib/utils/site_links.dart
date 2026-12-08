/// The prefix the website serves each app language under. English is at the
/// root, with no prefix, and so is a language not listed here.
///
/// The site names some languages by region: the app's ar is ar-ae, fr is
/// fr-fr, pt is pt-br and zh is zh-hans. An address under any other prefix,
/// such as /ar/privacy, is a 404.
const _sitePrefixes = {
  'ar': 'ar-ae',
  'de': 'de',
  'es': 'es',
  'fa': 'fa',
  'fr': 'fr-fr',
  'hi': 'hi',
  'id': 'id',
  'ja': 'ja',
  'ko': 'ko',
  'pt': 'pt-br',
  'ru': 'ru',
  'tr': 'tr',
  'uk': 'uk',
  'ur': 'ur',
  'uz': 'uz',
  'vi': 'vi',
  'zh': 'zh-hans',
};

/// The pages the app opens that the site has in every language of
/// [_sitePrefixes]: the home page and the privacy policy. Both answered
/// under every prefix on 2026-12-05. Before adding a page here, check that
/// it does.
const _pagesInEveryLanguage = {'/', '/privacy'};

/// The website's address for one of its pages, in the app's language.
///
/// The address alone decides the page's language, so the app has to name it.
/// A page in [_pagesInEveryLanguage] opens under the language's prefix. A
/// language the site does not have, and any other page, open the English
/// page at the root, because a page the site lacks in a language would be a
/// 404 there. [path] starts with a slash: `/` for the home page.
Uri sitePage(String path, String languageCode) {
  final prefix = _pagesInEveryLanguage.contains(path)
      ? _sitePrefixes[languageCode]
      : null;
  return Uri.parse(
    'https://fortivavpn.com${prefix == null ? '' : '/$prefix'}$path',
  );
}

/// What a TV types into the Downloader app to install the newest APK.
///
/// The website redirects it to the newest public APK, which the bot puts
/// there only once Google Play gives that version to everyone, so it never
/// offers a build ahead of Play. A TV that installed the APK cannot update
/// from Google Play, where the app is not offered for TVs, and has no
/// Telegram, so this is its way to update (issue #424). Written without
/// https:// because a person types it with a remote.
const tvApkAddress = 'fortivavpn.com/apk';
