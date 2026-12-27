/// The prefix the website serves each app language under. English is at the
/// root, with no prefix, and so is a language not listed here.
///
/// The site names some languages by region: the app's ar is ar-ae, fr is
/// fr-fr, pt is pt-br and zh is zh-hans. An address under any other prefix,
/// such as /ar/privacy, is a 404. Add a language here only once its home
/// page, privacy policy, Premium page and terms answer.
const _sitePrefixes = {
  'ar': 'ar-ae',
  'bn': 'bn',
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
/// [_sitePrefixes]: the home page and the privacy policy, which answered
/// under every prefix on 2026-12-05, the Premium page the Windows and Mac
/// apps buy on (StoreRules.buysOnWebsite), which did on 2026-12-17, and the
/// terms the first run links, which did on 2026-12-22. In Bengali all four
/// did on 2026-12-26.
/// Before adding a page here, check that it does.
const _pagesInEveryLanguage = {'/', '/privacy', '/premium', '/terms'};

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

/// The website's Premium page. With [token] (BillingState.websiteToken) the
/// page gives this computer the price of the creator's code it applied. The
/// token is after the #, which a browser never sends in an address; the
/// page itself asks for the price with it.
Uri premiumPage(String languageCode, {String? token}) {
  final page = sitePage('/premium', languageCode);
  return token == null ? page : page.replace(fragment: 'link=$token');
}

/// What a TV types into the Downloader app to install the newest APK.
///
/// The website redirects it to the newest public APK, which the bot puts
/// there only once Google Play's phone track gives that version to
/// everyone. The APK is the phone build, and Play's TV track can be some
/// days behind. A TV that installed the APK cannot update from Google
/// Play, which cannot update a copy signed with our key, and has no
/// Telegram, so this is its way to update (issue #424). Written without
/// https:// because a person types it with a remote.
const tvApkAddress = 'fortivavpn.com/apk';
