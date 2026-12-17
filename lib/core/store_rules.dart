import 'package:flutter/foundation.dart';

/// What this platform's app store lets the app offer and say, in one place.
///
/// The first iOS release is free only (decided 2026-12-01). App Store
/// guideline 3.1.1 asks an iPhone app to sell what it unlocks through
/// in-app purchase. Guideline 3.1.3(b) lets it take a code bought elsewhere
/// only when it also sells the same thing through in-app purchase. The iOS
/// app sells nothing through in-app purchase yet, so it offers no way to
/// buy Premium and no box for a code. Guideline 2.3.10 keeps the names of
/// other platforms and stores, such as Google Play and Android, out of it.
///
/// Every other platform keeps what it had. Users on iOS keep the free daily
/// allowance from the backend, and a device that has Premium keeps it.
///
/// It also says which servers the app may use on this platform
/// ([usesCommunityLinks]), whether it may copy this device's connection
/// link ([exportsLinks]), where Contact Us goes while the support chat
/// is off ([contactsOnTelegram]), and whether the app may hold or ask a
/// site in Iran ([asksSitesInIran]).
///
/// `flutter test` runs as Android ([defaultTargetPlatform]). A test checks
/// iOS by setting debugDefaultTargetPlatformOverride, as the tests of
/// BlockAdult.supported do.
abstract final class StoreRules {
  static bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

  static bool get _desktop =>
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.macOS;

  /// Whether Premium is bought on the website on this platform: the
  /// Windows and Mac apps (decided 2026-12-17). They come from our website,
  /// not from Google Play or the App Store, and cannot buy inside the app,
  /// so the Premium screen's "Buy on the website" opens the website's
  /// Premium page (sitePage('/premium')). It sells a key, which goes in
  /// "Enter a code". BillingState.canBuy counts it as a way to buy, so the
  /// offers the backend turns on show here as on Android.
  ///
  /// Never on Android: the copy from Google Play and the APK are one app,
  /// and Google Play's payments policy forbids pointing its users to
  /// another way to pay. Never on iOS (guideline 3.1.1, [sellsPremium]).
  static bool get buysOnWebsite => _desktop;

  /// Whether this platform may sell Premium or take a code for it: the
  /// Premium screen and the Premium pill, "Enter a code", every offer of
  /// Premium, the renewal reminder, the support chat's question about
  /// getting Premium, and the Premium days invites add (the invite card's
  /// reward line, the invite screen's rows and the invite question about
  /// them). False on iOS until it sells through in-app purchase
  /// (ios/README.md, "Not done yet").
  static bool get sellsPremium => !_ios;

  /// Whether text on this platform may name Google Play, Android or a
  /// setting only Android has, such as always-on VPN. False on iOS, which
  /// shows a sentence that is true for it, or no sentence.
  ///
  /// Two iOS sentences name Android on purpose (decided 2026-12-03): Get
  /// help from a friend and the home screen's note that leads to it say
  /// which of a friend's devices can help, because iOS has no Help a friend
  /// connect (peerReceiveBodyIos, peerOfferBodyIos).
  static bool get namesAndroid => !_ios;

  /// Whether the app may list, test or dial community links: servers
  /// Fortiva does not run. False on iOS, which uses Fortiva's own servers
  /// only (decided 2026-12-02). There the app shows no community list and
  /// no Shared servers row, keeps no community link, and dials none.
  /// Fortiva's own shared servers (ServerState.officialServers) stay.
  ///
  /// It covers everything that brings in links the app cannot tell are
  /// ours: the public list, the links in a fallback file
  /// (ServerState._takeFallbackFile), and the links the backend asks
  /// phones to measure (CandidateProber). Where it is false the app asks
  /// the backend for neither list (ConfigService) and sends no checks of
  /// community links (CommunityChecks).
  static bool get usesCommunityLinks => !_ios;

  /// Whether Your servers offers Copy link, which puts this device's whole
  /// connection link on the clipboard. False on iOS (decided 2026-12-05),
  /// except in a test build ([exportsLinksOn]).
  static bool get exportsLinks =>
      exportsLinksOn(defaultTargetPlatform, testBuild: _testCopyLink);

  /// [exportsLinks] for [platform]. [testBuild] is true in a build made
  /// with `--dart-define=FORTIVA_TEST_COPY_LINK=true`, which the team's
  /// device tests use to read a door's shape (ios/device-kit, `kit.py
  /// link`). The define is read when the app is compiled, so a build made
  /// without it can never show Copy link on iOS. The App Store build
  /// (`ios/build.sh --archive` or `--ipa`) takes no other arguments, so it
  /// never has the define.
  @visibleForTesting
  static bool exportsLinksOn(
    TargetPlatform platform, {
    required bool testBuild,
  }) => platform != TargetPlatform.iOS || testBuild;

  static const bool _testCopyLink = bool.fromEnvironment(
    'FORTIVA_TEST_COPY_LINK',
  );

  /// Whether Contact Us in Settings and the support chat's own button open
  /// the Telegram channel while the chat is off. False on iOS (decided
  /// 2026-12-05): the channel's posts link Google Play and the APK, and an
  /// iOS app may not send people there. On iOS both write an email to
  /// [supportEmail] instead, and show the address as their text, so no new
  /// text needs translating.
  static bool get contactsOnTelegram => !_ios;

  /// The address Contact Us writes to where [contactsOnTelegram] is false.
  /// The source offer (sourceOfferBody) names the same address.
  static const supportEmail = 'admin@fortivavpn.com';

  /// An email to [supportEmail].
  static final supportMail = Uri(scheme: 'mailto', path: supportEmail);

  /// Whether the app may hold the address of a site in Iran, or ask one by
  /// itself. False on iOS (decided 2026-12-15). Apple follows the U.S.
  /// sanctions rules, and under App Store guideline 5 it takes no app that
  /// holds a link to a site in a country under U.S. embargo. So on iOS:
  ///
  ///  * the app makes no home check (ConnectDiagnostics.homeCheck). Its
  ///    own two sites are in Iran, and it cannot tell where a site the
  ///    backend sends is. A phone whose sites abroad do not answer is read
  ///    as having no internet, never as cut off;
  ///  * no site under Iran's top-level domains is one the app asks by
  ///    itself, whoever names it (StatePlatforms.mayAsk);
  ///  * the lists that name sites, apps and operators in Iran are left
  ///    out of the build: ConnectDiagnostics.homeUrls, the state
  ///    platforms' packages and domains (StatePlatforms), CarrierName's
  ///    spellings and ApnGuide.apnNames. Each is picked with
  ///    Platform.isIOS, which a release build for iOS compiles as a
  ///    constant, so the compiler drops the names. ios/scan_build.sh
  ///    refuses an iOS app that holds one.
  ///
  /// The setting "a country's sites without the VPN" stays on iOS for
  /// every country: it routes traffic, and asks no site.
  static bool get asksSitesInIran => !_ios;
}
