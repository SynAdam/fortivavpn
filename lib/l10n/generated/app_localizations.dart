import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_ar.dart';
import 'app_localizations_bn.dart';
import 'app_localizations_de.dart';
import 'app_localizations_en.dart';
import 'app_localizations_es.dart';
import 'app_localizations_fa.dart';
import 'app_localizations_fr.dart';
import 'app_localizations_hi.dart';
import 'app_localizations_id.dart';
import 'app_localizations_ja.dart';
import 'app_localizations_ko.dart';
import 'app_localizations_pt.dart';
import 'app_localizations_ru.dart';
import 'app_localizations_tr.dart';
import 'app_localizations_uk.dart';
import 'app_localizations_ur.dart';
import 'app_localizations_uz.dart';
import 'app_localizations_vi.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of S
/// returned by `S.of(context)`.
///
/// Applications need to include `S.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: S.localizationsDelegates,
///   supportedLocales: S.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the S.supportedLocales
/// property.
abstract class S {
  S(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static S? of(BuildContext context) {
    return Localizations.of<S>(context, S);
  }

  static const LocalizationsDelegate<S> delegate = _SDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ar'),
    Locale('bn'),
    Locale('de'),
    Locale('es'),
    Locale('fa'),
    Locale('fr'),
    Locale('hi'),
    Locale('id'),
    Locale('ja'),
    Locale('ko'),
    Locale('pt'),
    Locale('ru'),
    Locale('tr'),
    Locale('uk'),
    Locale('ur'),
    Locale('uz'),
    Locale('vi'),
    Locale('zh'),
  ];

  /// The app's name, the same as the name under the launcher icon (app_name in android/app/src/main/res/values/strings.xml) and the start of the Google Play title. Keep it exactly so, in Latin letters, in every language.
  ///
  /// In en, this message translates to:
  /// **'Fortiva VPN'**
  String get appTitle;

  /// No description provided for @statusDisconnected.
  ///
  /// In en, this message translates to:
  /// **'Not connected'**
  String get statusDisconnected;

  /// No description provided for @statusConnecting.
  ///
  /// In en, this message translates to:
  /// **'Connecting'**
  String get statusConnecting;

  /// No description provided for @statusConnected.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get statusConnected;

  /// No description provided for @statusDisconnecting.
  ///
  /// In en, this message translates to:
  /// **'Terminating...'**
  String get statusDisconnecting;

  /// No description provided for @statusError.
  ///
  /// In en, this message translates to:
  /// **'Error'**
  String get statusError;

  /// No description provided for @statusVerifying.
  ///
  /// In en, this message translates to:
  /// **'Verifying...'**
  String get statusVerifying;

  /// No description provided for @disconnect.
  ///
  /// In en, this message translates to:
  /// **'Terminate'**
  String get disconnect;

  /// No description provided for @connectBtn.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get connectBtn;

  /// No description provided for @disconnectBtn.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get disconnectBtn;

  /// No description provided for @pleaseWait.
  ///
  /// In en, this message translates to:
  /// **'PLEASE WAIT'**
  String get pleaseWait;

  /// No description provided for @locationLabel.
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get locationLabel;

  /// No description provided for @selectServer.
  ///
  /// In en, this message translates to:
  /// **'Choose a location'**
  String get selectServer;

  /// No description provided for @serverLocation.
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get serverLocation;

  /// A place on the home card and on Check my IP: its city, then its country, both already in this language. Only the punctuation between them is translated: the comma this language writes in a list.
  ///
  /// In en, this message translates to:
  /// **'{city}, {country}'**
  String placeCityCountry(String city, String country);

  /// No description provided for @searchServers.
  ///
  /// In en, this message translates to:
  /// **'Search servers'**
  String get searchServers;

  /// No description provided for @locationsTitle.
  ///
  /// In en, this message translates to:
  /// **'Locations'**
  String get locationsTitle;

  /// No description provided for @sortLatency.
  ///
  /// In en, this message translates to:
  /// **'Sort: Latency'**
  String get sortLatency;

  /// No description provided for @sortAZ.
  ///
  /// In en, this message translates to:
  /// **'Sort: A-Z'**
  String get sortAZ;

  /// No description provided for @sortedByLatency.
  ///
  /// In en, this message translates to:
  /// **'Sorted by latency'**
  String get sortedByLatency;

  /// No description provided for @sortedAZ.
  ///
  /// In en, this message translates to:
  /// **'Sorted A–Z'**
  String get sortedAZ;

  /// No description provided for @pingAll.
  ///
  /// In en, this message translates to:
  /// **'Test all'**
  String get pingAll;

  /// No description provided for @pinging.
  ///
  /// In en, this message translates to:
  /// **'Pinging...'**
  String get pinging;

  /// No description provided for @ping.
  ///
  /// In en, this message translates to:
  /// **'Ping'**
  String get ping;

  /// No description provided for @stop.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get stop;

  /// No description provided for @fastestServer.
  ///
  /// In en, this message translates to:
  /// **'Fastest'**
  String get fastestServer;

  /// No description provided for @timeout.
  ///
  /// In en, this message translates to:
  /// **'timeout'**
  String get timeout;

  /// No description provided for @tabCommunity.
  ///
  /// In en, this message translates to:
  /// **'Community'**
  String get tabCommunity;

  /// No description provided for @tabFree.
  ///
  /// In en, this message translates to:
  /// **'Free'**
  String get tabFree;

  /// No description provided for @tabPremium.
  ///
  /// In en, this message translates to:
  /// **'Premium'**
  String get tabPremium;

  /// No description provided for @noCommunityServers.
  ///
  /// In en, this message translates to:
  /// **'No community servers yet'**
  String get noCommunityServers;

  /// No description provided for @communityLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load this list'**
  String get communityLoadFailed;

  /// No description provided for @communityRetry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get communityRetry;

  /// No description provided for @officialTabExplainer.
  ///
  /// In en, this message translates to:
  /// **'Run by Fortiva and kept online by us. Shared by everyone who uses the app. Start here.'**
  String get officialTabExplainer;

  /// Note above the Community list. Says these are public servers shared by other people, that they may well be fine, that Fortiva does not run them, and that speed and availability vary. "Fine" means they may cause no problem at all, not that they are fast or work well: speed is the last sentence. Keep it calm and neutral, as in English, in plain everyday words.
  ///
  /// In en, this message translates to:
  /// **'Public servers shared by other people. They may well be fine, but Fortiva does not run them. Speed and availability vary.'**
  String get communityTabExplainer;

  /// No description provided for @noFreeServers.
  ///
  /// In en, this message translates to:
  /// **'No free servers yet'**
  String get noFreeServers;

  /// No description provided for @noPremiumServers.
  ///
  /// In en, this message translates to:
  /// **'No premium servers yet'**
  String get noPremiumServers;

  /// No description provided for @noResultsFor.
  ///
  /// In en, this message translates to:
  /// **'No results for \"{query}\"'**
  String noResultsFor(String query);

  /// No description provided for @proBadge.
  ///
  /// In en, this message translates to:
  /// **'PREMIUM'**
  String get proBadge;

  /// No description provided for @freeBadge.
  ///
  /// In en, this message translates to:
  /// **'FREE'**
  String get freeBadge;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @connection.
  ///
  /// In en, this message translates to:
  /// **'Network'**
  String get connection;

  /// No description provided for @dnsConfiguration.
  ///
  /// In en, this message translates to:
  /// **'DNS'**
  String get dnsConfiguration;

  /// No description provided for @customDns.
  ///
  /// In en, this message translates to:
  /// **'Use your own DNS servers'**
  String get customDns;

  /// Settings row with a switch, Connection section: refuses adult (pornographic) sites while the VPN is connected. Off until the user turns it on. Short. Use the plain words app stores use for adult content in this language.
  ///
  /// In en, this message translates to:
  /// **'Block adult content'**
  String get blockAdultTitle;

  /// Under blockAdultTitle, two sentences. The first says known adult sites do not open while Fortiva is connected: keep 'known', because no list is complete. The second says a change while connected makes Fortiva connect again.
  ///
  /// In en, this message translates to:
  /// **'Known adult sites do not open while Fortiva is connected. Changing this reconnects Fortiva.'**
  String get blockAdultSubtitle;

  /// Settings row, Network section: the setting that sends one country's sites and addresses around the VPN, directly through the person's own internet. Off until the person picks a country. Short.
  ///
  /// In en, this message translates to:
  /// **'A country\'s sites without the VPN'**
  String get directCountryTitle;

  /// Under directCountryTitle, always shown, four sentences: the sites and addresses of the picked country open directly, not through Fortiva; why that helps (faster, sites that refuse visitors from abroad work, they do not use the daily allowance: use the app's word for the allowance); the person's internet provider can see those visits; everything else stays in Fortiva.
  ///
  /// In en, this message translates to:
  /// **'Sites and addresses in the country you pick open directly, not through Fortiva. They load faster, sites that refuse visitors from abroad work, and they do not use your allowance. Your internet provider can see these visits. Everything else stays in Fortiva.'**
  String get directCountrySubtitle;

  /// Under directCountryTitle and in the country list: no country is picked, so everything goes through Fortiva. One word, as a settings value.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get directCountryOff;

  /// Under directCountryOff in the country list: with it, all traffic goes through Fortiva.
  ///
  /// In en, this message translates to:
  /// **'Everything goes through Fortiva'**
  String get directCountryOffDetail;

  /// Title of the screen that lists the countries for directCountryTitle.
  ///
  /// In en, this message translates to:
  /// **'Choose a country'**
  String get directCountryPickTitle;

  /// Hint in the search field above the country list.
  ///
  /// In en, this message translates to:
  /// **'Search countries'**
  String get directCountrySearch;

  /// Small label over the country the device's region settings name, which the country list shows first.
  ///
  /// In en, this message translates to:
  /// **'This device\'s region'**
  String get directCountryDeviceRegion;

  /// Shown in the country list when the search finds no country.
  ///
  /// In en, this message translates to:
  /// **'No country matches'**
  String get directCountryNoMatch;

  /// No description provided for @about.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get about;

  /// No description provided for @privacyPolicy.
  ///
  /// In en, this message translates to:
  /// **'Privacy Policy'**
  String get privacyPolicy;

  /// No description provided for @contactUs.
  ///
  /// In en, this message translates to:
  /// **'Contact Us'**
  String get contactUs;

  /// Settings item that opens the app's Google Play page so the user can rate it. Shown only when the app was installed from Google Play.
  ///
  /// In en, this message translates to:
  /// **'Rate Fortiva on Google Play'**
  String get rateOnGooglePlay;

  /// No description provided for @website.
  ///
  /// In en, this message translates to:
  /// **'Website'**
  String get website;

  /// No description provided for @copyright.
  ///
  /// In en, this message translates to:
  /// **'© 2026 Fortiva'**
  String get copyright;

  /// No description provided for @version.
  ///
  /// In en, this message translates to:
  /// **'Version'**
  String get version;

  /// No description provided for @language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// No description provided for @languageSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Interface language'**
  String get languageSubtitle;

  /// No description provided for @whatIsDns.
  ///
  /// In en, this message translates to:
  /// **'What is DNS?'**
  String get whatIsDns;

  /// No description provided for @dnsExplanation.
  ///
  /// In en, this message translates to:
  /// **'DNS turns website names into addresses your device can reach. Using a different DNS can make sites load faster and can help reach sites your provider blocks.'**
  String get dnsExplanation;

  /// No description provided for @configuration.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get configuration;

  /// No description provided for @primaryDns.
  ///
  /// In en, this message translates to:
  /// **'Primary DNS'**
  String get primaryDns;

  /// No description provided for @primaryDnsHint.
  ///
  /// In en, this message translates to:
  /// **'Default: 1.1.1.1'**
  String get primaryDnsHint;

  /// No description provided for @secondaryDns.
  ///
  /// In en, this message translates to:
  /// **'Secondary DNS (optional)'**
  String get secondaryDns;

  /// No description provided for @secondaryDnsHint.
  ///
  /// In en, this message translates to:
  /// **'Default: 8.8.8.8'**
  String get secondaryDnsHint;

  /// No description provided for @saveConfiguration.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get saveConfiguration;

  /// No description provided for @dnsSaved.
  ///
  /// In en, this message translates to:
  /// **'DNS settings saved'**
  String get dnsSaved;

  /// No description provided for @invalidPrimaryDns.
  ///
  /// In en, this message translates to:
  /// **'That primary DNS address is not valid'**
  String get invalidPrimaryDns;

  /// No description provided for @invalidSecondaryDns.
  ///
  /// In en, this message translates to:
  /// **'That secondary DNS address is not valid'**
  String get invalidSecondaryDns;

  /// No description provided for @statistics.
  ///
  /// In en, this message translates to:
  /// **'History'**
  String get statistics;

  /// No description provided for @overview.
  ///
  /// In en, this message translates to:
  /// **'OVERVIEW'**
  String get overview;

  /// No description provided for @connectionsLabel.
  ///
  /// In en, this message translates to:
  /// **'Sessions'**
  String get connectionsLabel;

  /// No description provided for @totalTime.
  ///
  /// In en, this message translates to:
  /// **'Time connected'**
  String get totalTime;

  /// No description provided for @dataUsage.
  ///
  /// In en, this message translates to:
  /// **'Data used'**
  String get dataUsage;

  /// No description provided for @uploaded.
  ///
  /// In en, this message translates to:
  /// **'Uploaded'**
  String get uploaded;

  /// No description provided for @downloaded.
  ///
  /// In en, this message translates to:
  /// **'Downloaded'**
  String get downloaded;

  /// No description provided for @total.
  ///
  /// In en, this message translates to:
  /// **'Total'**
  String get total;

  /// No description provided for @lastUpdated.
  ///
  /// In en, this message translates to:
  /// **'Last updated: {date}'**
  String lastUpdated(String date);

  /// No description provided for @today.
  ///
  /// In en, this message translates to:
  /// **'Today at {time}'**
  String today(String time);

  /// No description provided for @yesterday.
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get yesterday;

  /// No description provided for @daysAgo.
  ///
  /// In en, this message translates to:
  /// **'{count} days ago'**
  String daysAgo(int count);

  /// No description provided for @noDataYet.
  ///
  /// In en, this message translates to:
  /// **'No session data'**
  String get noDataYet;

  /// No description provided for @connectToStart.
  ///
  /// In en, this message translates to:
  /// **'Connect to start tracking'**
  String get connectToStart;

  /// No description provided for @errorConnectionFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not connect'**
  String get errorConnectionFailed;

  /// No description provided for @errorServerNotWorking.
  ///
  /// In en, this message translates to:
  /// **'This location is not working. Try another one.'**
  String get errorServerNotWorking;

  /// No description provided for @errorServerNotForwarding.
  ///
  /// In en, this message translates to:
  /// **'This location is not passing traffic. Try another one.'**
  String get errorServerNotForwarding;

  /// No description provided for @errorUnexpected.
  ///
  /// In en, this message translates to:
  /// **'Unexpected error'**
  String get errorUnexpected;

  /// No description provided for @errorDisconnectionFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not disconnect'**
  String get errorDisconnectionFailed;

  /// No description provided for @errorFailedToRegister.
  ///
  /// In en, this message translates to:
  /// **'Failed to register device'**
  String get errorFailedToRegister;

  /// No description provided for @ipInformation.
  ///
  /// In en, this message translates to:
  /// **'Check my IP'**
  String get ipInformation;

  /// No description provided for @connectionAnalytics.
  ///
  /// In en, this message translates to:
  /// **'History'**
  String get connectionAnalytics;

  /// No description provided for @recentSessions.
  ///
  /// In en, this message translates to:
  /// **'Recent connections'**
  String get recentSessions;

  /// No description provided for @speedTest.
  ///
  /// In en, this message translates to:
  /// **'Speed test'**
  String get speedTest;

  /// No description provided for @startTest.
  ///
  /// In en, this message translates to:
  /// **'RUN DIAGNOSTICS'**
  String get startTest;

  /// No description provided for @download.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get download;

  /// No description provided for @upload.
  ///
  /// In en, this message translates to:
  /// **'Upload'**
  String get upload;

  /// No description provided for @testingViaVpn.
  ///
  /// In en, this message translates to:
  /// **'Testing via tunnel'**
  String get testingViaVpn;

  /// No description provided for @testingDirect.
  ///
  /// In en, this message translates to:
  /// **'Testing direct connection'**
  String get testingDirect;

  /// No description provided for @splitTunneling.
  ///
  /// In en, this message translates to:
  /// **'Route Configuration'**
  String get splitTunneling;

  /// No description provided for @splitTunnelingDescription.
  ///
  /// In en, this message translates to:
  /// **'Choose which app categories bypass the tunnel. Excluded apps use your direct network connection.'**
  String get splitTunnelingDescription;

  /// No description provided for @enableSplitTunneling.
  ///
  /// In en, this message translates to:
  /// **'Enable Route Splitting'**
  String get enableSplitTunneling;

  /// No description provided for @splitTunnelActive.
  ///
  /// In en, this message translates to:
  /// **'Selected apps bypass tunnel'**
  String get splitTunnelActive;

  /// No description provided for @splitTunnelInactive.
  ///
  /// In en, this message translates to:
  /// **'All traffic routed through tunnel'**
  String get splitTunnelInactive;

  /// No description provided for @bypassVpnFor.
  ///
  /// In en, this message translates to:
  /// **'Bypass tunnel for'**
  String get bypassVpnFor;

  /// No description provided for @tools.
  ///
  /// In en, this message translates to:
  /// **'Diagnostics'**
  String get tools;

  /// No description provided for @settingsGeneral.
  ///
  /// In en, this message translates to:
  /// **'General'**
  String get settingsGeneral;

  /// No description provided for @shareDiagnosticsTitle.
  ///
  /// In en, this message translates to:
  /// **'Share connection diagnostics'**
  String get shareDiagnosticsTitle;

  /// Under the Share connection diagnostics switch in Settings. The first sentence names what the switch sends, and is Google Play's disclosure: keep it as it is. The next two say that the switch also lets the app test servers in the background, public servers shared by others among them, and that turning it off stops those tests. Change it whenever the switch starts or stops sending or testing something.
  ///
  /// In en, this message translates to:
  /// **'Sends connection reports, your carrier and country, phone model and Android version, where Google Play says you found the app, whether you saw or tapped our messages, Premium offers and invite card, when the app asked Google Play for a rating, whether Google Play sells Premium on your phone, and what happened when you tried to buy it. While it is on, the app also tests servers in the background, including public servers shared by others. Turning it off stops these tests. We never see the pages you open or what you send.'**
  String get shareDiagnosticsBody;

  /// shareDiagnosticsBody as the iOS app shows it, in its place, in Settings and on the first-run screen. It names only what the iOS app sends: no Android, Google Play, carrier, install source, rating asks or Premium offers, which the App Store keeps out of the iOS app or which iOS does not send. iOS gives apps no carrier, so the iOS app sends none. Keep the rest as shareDiagnosticsBody says it, except that the iOS app tests no public servers shared by others, so it does not name them. Change it whenever the iOS switch starts or stops sending or testing something.
  ///
  /// In en, this message translates to:
  /// **'Sends connection reports, your country, device model and system version, and whether you saw or tapped our messages and invite card. While it is on, the app also tests servers in the background. Turning it off stops these tests. We never see the pages you open or what you send.'**
  String get shareDiagnosticsBodyIos;

  /// shareDiagnosticsBody as the Windows and macOS apps show it, in Settings and on the first-run screen. It names only what the computer apps send: no carrier, device model, system version, Android, Google Play, install source or rating asks. They say 'clicked', not 'tapped'. Keep the rest as shareDiagnosticsBody says it. Change it whenever the switch on a computer starts or stops sending or testing something.
  ///
  /// In en, this message translates to:
  /// **'Sends connection reports, your country, and whether you saw or clicked our messages, Premium offers and invite card. While it is on, the app also tests servers in the background, including public servers shared by others. Turning it off stops these tests. We never see the pages you open or what you send.'**
  String get shareDiagnosticsBodyDesktop;

  /// Title of the screen shown once on a new install, after the language list, that says what the app collects. Short.
  ///
  /// In en, this message translates to:
  /// **'Your privacy'**
  String get firstRunDataTitle;

  /// Under firstRunDataTitle. Leads into the short lines after it (firstRunDataDevice, firstRunDataPlace, firstRunDataUsage, firstRunDataTyped, and on Android firstRunDataPurchases), which list what is collected whatever the diagnostics switch says.
  ///
  /// In en, this message translates to:
  /// **'To run the service, we collect:'**
  String get firstRunDataIntro;

  /// One line of the list after firstRunDataIntro: an identifier for the device (not a name or phone number) and the app's version number.
  ///
  /// In en, this message translates to:
  /// **'An ID for this device, and the app version'**
  String get firstRunDataDevice;

  /// One line of the list after firstRunDataIntro: the app's language and the country the app is used in.
  ///
  /// In en, this message translates to:
  /// **'Your language and country'**
  String get firstRunDataPlace;

  /// One line of the list after firstRunDataIntro: how much data the person uses, which is what the free daily data is counted with. Use the word the app uses for the daily allowance in this language.
  ///
  /// In en, this message translates to:
  /// **'How much data you use, for your daily allowance'**
  String get firstRunDataUsage;

  /// One line of the list after firstRunDataIntro: what the person writes in the support chat, and codes the person types in, such as an invite code.
  ///
  /// In en, this message translates to:
  /// **'What you write to support, and codes you enter'**
  String get firstRunDataTyped;

  /// One line of the list after firstRunDataIntro, shown only on Android, where Premium can be bought in the app: the Premium purchases the person makes in the app. Use the app's words for Premium and for a purchase in this language.
  ///
  /// In en, this message translates to:
  /// **'Premium purchases you make in the app'**
  String get firstRunDataPurchases;

  /// On the first-run screen, under the title of the Share connection diagnostics switch: the switch is on until the person turns it off, which they can do in the app's Settings whenever they like. Use the same word for Settings as the app's settings screen.
  ///
  /// In en, this message translates to:
  /// **'On by default. You can turn it off in Settings at any time.'**
  String get firstRunDataDiagnosticsOn;

  /// The one button of the first-run screen about what the app collects. Goes on to the app's home screen.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get firstRunDataContinue;

  /// One line just above the Continue button of the first-run screen about what the app collects (firstRunDataContinue): pressing Continue means the person agrees to the terms of service. {terms} is replaced by firstRunDataTermsLink, the words that open the website's terms of service page. Keep {terms} once, where this language's word order puts it, and write the sentence so the words around it fit the linked words as they are.
  ///
  /// In en, this message translates to:
  /// **'By continuing you agree to the {terms}'**
  String firstRunDataTerms(String terms);

  /// The linked words inside firstRunDataTerms, which open the website's terms of service page. Use the title of that page in this language, so the reader sees the same words when it opens. In English the title is Terms of Service, shortened here to Terms.
  ///
  /// In en, this message translates to:
  /// **'Terms'**
  String get firstRunDataTermsLink;

  /// No description provided for @security.
  ///
  /// In en, this message translates to:
  /// **'Compliance'**
  String get security;

  /// No description provided for @privacyDashboard.
  ///
  /// In en, this message translates to:
  /// **'Endpoint Analysis'**
  String get privacyDashboard;

  /// In Settings, under the Endpoint Analysis row. Say that the screen shows your IP address and its location, in the same words as the screen's IP address and Location labels. Never say leak, protection or monitoring. Do not say that websites see this address: while connected it can be the phone's own address.
  ///
  /// In en, this message translates to:
  /// **'Your IP address and its location'**
  String get privacyDashboardSubtitle;

  /// No description provided for @connectionAnalyticsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Session history & reports'**
  String get connectionAnalyticsSubtitle;

  /// No description provided for @speedTestSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Throughput measurement'**
  String get speedTestSubtitle;

  /// No description provided for @splitTunnelingSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Configure route policies'**
  String get splitTunnelingSubtitle;

  /// No description provided for @splashTagline.
  ///
  /// In en, this message translates to:
  /// **'Private access, wherever you are'**
  String get splashTagline;

  /// No description provided for @openSourceLicence.
  ///
  /// In en, this message translates to:
  /// **'Open source licence'**
  String get openSourceLicence;

  /// No description provided for @sourceOfferTitle.
  ///
  /// In en, this message translates to:
  /// **'Open source licence'**
  String get sourceOfferTitle;

  /// No description provided for @sourceOfferBody.
  ///
  /// In en, this message translates to:
  /// **'Fortiva VPN is free software under the GNU General Public License v3. It builds on Xray-core and other open-source projects.\n\nYou are entitled to the complete source code for the version you have installed. To request it, email admin@fortivavpn.com with your app version. This offer is valid for three years from the date you received this version.'**
  String get sourceOfferBody;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @account.
  ///
  /// In en, this message translates to:
  /// **'Account'**
  String get account;

  /// No description provided for @deleteAccount.
  ///
  /// In en, this message translates to:
  /// **'Delete account'**
  String get deleteAccount;

  /// No description provided for @deleteAccountSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Permanently remove this device and your data'**
  String get deleteAccountSubtitle;

  /// No description provided for @deleteAccountConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete your account?'**
  String get deleteAccountConfirmTitle;

  /// Body of the Delete account dialog: what deleting removes. The app has no sign-in, so it lists no other account. The device has credentials on servers Fortiva runs, which many devices use; never say it has servers of its own.
  ///
  /// In en, this message translates to:
  /// **'This removes your device registration, the credentials made for this device on our servers, and your support chat messages. Your connection history on this phone is erased too.\n\nThis cannot be undone. You can start again at any time by reopening the app.'**
  String get deleteAccountConfirmBody;

  /// In the Delete account dialog, shown when GET /api/v1/app/config sends deleted_data_retention_days. Says what the privacy policy says in sections 4 and 6.3. There are no database backups, and the server logs hold network addresses, so never mention backups and never call the logs anonymous.
  ///
  /// In en, this message translates to:
  /// **'Your account record is removed immediately. Copies in our server logs are cleared within {days, plural, one{{days} day} other{{days} days}}.'**
  String deleteAccountConfirmRetention(int days);

  /// In the Delete account dialog, shown when the backend sends no retention period. Names no number. As deleteAccountConfirmRetention: never mention backups and never call the server logs anonymous.
  ///
  /// In en, this message translates to:
  /// **'Your account record is removed immediately. Copies in our server logs are cleared later, on the schedule in our privacy policy.'**
  String get deleteAccountConfirmRetentionNoDays;

  /// No description provided for @deleteAccountCancel.
  ///
  /// In en, this message translates to:
  /// **'Keep my account'**
  String get deleteAccountCancel;

  /// No description provided for @deleteAccountConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get deleteAccountConfirm;

  /// No description provided for @deleteAccountInProgress.
  ///
  /// In en, this message translates to:
  /// **'Deleting your account'**
  String get deleteAccountInProgress;

  /// No description provided for @deleteAccountDone.
  ///
  /// In en, this message translates to:
  /// **'Your account has been deleted.'**
  String get deleteAccountDone;

  /// No description provided for @deleteAccountFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not delete your account. Check your connection and try again.'**
  String get deleteAccountFailed;

  /// No description provided for @homeTapToConnect.
  ///
  /// In en, this message translates to:
  /// **'Tap to connect'**
  String get homeTapToConnect;

  /// No description provided for @homeChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking connection'**
  String get homeChecking;

  /// Home status line, and the place on the server card, while the app waits for this device's credentials on our servers. Never say a server is being set up for the user.
  ///
  /// In en, this message translates to:
  /// **'Setting up your access'**
  String get homePreparing;

  /// No description provided for @homeDisconnecting.
  ///
  /// In en, this message translates to:
  /// **'Disconnecting'**
  String get homeDisconnecting;

  /// No description provided for @homeFindingPath.
  ///
  /// In en, this message translates to:
  /// **'Finding a path'**
  String get homeFindingPath;

  /// No description provided for @diagCheckingInternet.
  ///
  /// In en, this message translates to:
  /// **'Checking your internet'**
  String get diagCheckingInternet;

  /// No description provided for @diagInternationalCut.
  ///
  /// In en, this message translates to:
  /// **'International internet is cut on this network'**
  String get diagInternationalCut;

  /// No description provided for @diagPathRow.
  ///
  /// In en, this message translates to:
  /// **'{city}, path {n}'**
  String diagPathRow(String city, int n);

  /// No description provided for @diagOpen.
  ///
  /// In en, this message translates to:
  /// **'open'**
  String get diagOpen;

  /// No description provided for @diagBlocked.
  ///
  /// In en, this message translates to:
  /// **'blocked'**
  String get diagBlocked;

  /// No description provided for @diagSkipped.
  ///
  /// In en, this message translates to:
  /// **'skipped today'**
  String get diagSkipped;

  /// No description provided for @diagConnectingThrough.
  ///
  /// In en, this message translates to:
  /// **'Connecting through {city}'**
  String diagConnectingThrough(String city);

  /// No description provided for @diagVerifying.
  ///
  /// In en, this message translates to:
  /// **'Verifying traffic'**
  String get diagVerifying;

  /// No description provided for @diagNoInternet.
  ///
  /// In en, this message translates to:
  /// **'Your phone has no internet right now.'**
  String get diagNoInternet;

  /// No description provided for @diagCutOff.
  ///
  /// In en, this message translates to:
  /// **'Your network cannot reach the international internet right now. Tap to try again.'**
  String get diagCutOff;

  /// No description provided for @diagNothingOpen.
  ///
  /// In en, this message translates to:
  /// **'Every path is blocked right now. Tap to try again.'**
  String get diagNothingOpen;

  /// No description provided for @homeTryingAgain.
  ///
  /// In en, this message translates to:
  /// **'Every path is blocked right now. Trying again soon.'**
  String get homeTryingAgain;

  /// No description provided for @homeCutOffTryingAgain.
  ///
  /// In en, this message translates to:
  /// **'Your network cannot reach the international internet right now. Trying again soon.'**
  String get homeCutOffTryingAgain;

  /// No description provided for @homeOfflineTryingAgain.
  ///
  /// In en, this message translates to:
  /// **'Your phone has no internet right now. Trying again soon.'**
  String get homeOfflineTryingAgain;

  /// No description provided for @diagPathFailed.
  ///
  /// In en, this message translates to:
  /// **'The path was open but the tunnel did not come up. Tap to try again.'**
  String get diagPathFailed;

  /// No description provided for @openVpnSettings.
  ///
  /// In en, this message translates to:
  /// **'Open VPN settings'**
  String get openVpnSettings;

  /// Settings row, Connection section: opens the steps for Android's own setting that blocks all internet while no VPN is connected. Only shown when the backend turns it on. Short.
  ///
  /// In en, this message translates to:
  /// **'Block internet without VPN'**
  String get killSwitchTitle;

  /// Under killSwitchTitle. One sentence. Says Android can do this, not that the app does it.
  ///
  /// In en, this message translates to:
  /// **'Android can block all internet on this phone while Fortiva is not connected.'**
  String get killSwitchSubtitle;

  /// The steps in the sheet that killSwitchTitle opens. Fortiva VPN is the app's name as Android's VPN list shows it (app_name in android/app/src/main/res/values/strings.xml): keep it exactly so, in Latin letters, in every language. The two quoted names are Android's own switch labels in Settings > Network > VPN: use the label Android shows in this language (AOSP Settings strings vpn_menu_lockdown and vpn_require_connection), quoted the way this language quotes system labels elsewhere in the app.
  ///
  /// In en, this message translates to:
  /// **'In Android\'s VPN settings, tap the gear next to Fortiva VPN. Turn on \"Always-on VPN\", then \"Block connections without VPN\".'**
  String get killSwitchSteps;

  /// Under killSwitchSteps. Says what happens while the setting is on (other apps have no internet until Fortiva connects) and how to undo it. Use the same Android label as killSwitchSteps.
  ///
  /// In en, this message translates to:
  /// **'While it is on, other apps have no internet until Fortiva connects. To undo it, turn off \"Block connections without VPN\" there.'**
  String get killSwitchUndo;

  /// No description provided for @yourServer.
  ///
  /// In en, this message translates to:
  /// **'YOUR SERVER'**
  String get yourServer;

  /// Line under YOUR SERVER on the home card, shown while the card holds one of this device's own servers. The server machine is run by Fortiva and many devices use it; what belongs to this device alone is its credentials on it. Never say the server is the user's alone or that no one else connects through it. Keep it about as long as the English, because the card counts toward the home screen's height.
  ///
  /// In en, this message translates to:
  /// **'Run by Fortiva, with credentials for this device alone.'**
  String get yourServerCaption;

  /// No description provided for @ourServer.
  ///
  /// In en, this message translates to:
  /// **'OUR SERVER'**
  String get ourServer;

  /// Line under OUR SERVER on the home card, shown before this device's credentials on our servers arrive. Never say the device gets a server of its own. Keep it about as long as the English, because the card counts toward the home screen's height.
  ///
  /// In en, this message translates to:
  /// **'Run by Fortiva and shared with everyone. Used until your access is ready.'**
  String get ourServerCaption;

  /// No description provided for @communityServer.
  ///
  /// In en, this message translates to:
  /// **'COMMUNITY SERVER'**
  String get communityServer;

  /// Line under COMMUNITY SERVER on the home card, shown whenever the status says the phone is connected through a community server. Same meaning as communityTabExplainer, for one server. Keep it about as long as the English, because the card counts toward the home screen's height. Calm and neutral, as in English.
  ///
  /// In en, this message translates to:
  /// **'A public server shared by others. Fortiva does not run it.'**
  String get communityServerCaption;

  /// Title of a community link that names no country; n is its position in the list, already in the phone's digits.
  ///
  /// In en, this message translates to:
  /// **'Community server {n}'**
  String communityServerNumber(String n);

  /// No description provided for @myServersTitle.
  ///
  /// In en, this message translates to:
  /// **'Your servers'**
  String get myServersTitle;

  /// Note at the top of Your servers. Each device gets its own credentials on servers Fortiva runs, which many devices use. Say the credentials belong to this install alone; never say the device gets a server of its own.
  ///
  /// In en, this message translates to:
  /// **'Every Fortiva device is given its own credentials on our servers in each location. They belong to this install alone. No account is needed.'**
  String get myServersExplainer;

  /// No description provided for @myServersInUse.
  ///
  /// In en, this message translates to:
  /// **'In use'**
  String get myServersInUse;

  /// No description provided for @myServersEmpty.
  ///
  /// In en, this message translates to:
  /// **'No servers assigned yet'**
  String get myServersEmpty;

  /// No description provided for @myServersRetry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get myServersRetry;

  /// Under a location on Your servers that did not load, and in the message shown when it did not.
  ///
  /// In en, this message translates to:
  /// **'This location is not available right now. Try again later.'**
  String get myServersPlaceUnavailable;

  /// No description provided for @myServersBlockedTitle.
  ///
  /// In en, this message translates to:
  /// **'You have used today\'s data'**
  String get myServersBlockedTitle;

  /// No description provided for @myServersBlockedWait.
  ///
  /// In en, this message translates to:
  /// **'Your allowance resets automatically. Check back soon.'**
  String get myServersBlockedWait;

  /// No description provided for @myServersMoved.
  ///
  /// In en, this message translates to:
  /// **'Now using {place}'**
  String myServersMoved(String place);

  /// No description provided for @copyLink.
  ///
  /// In en, this message translates to:
  /// **'Copy link'**
  String get copyLink;

  /// No description provided for @linkCopied.
  ///
  /// In en, this message translates to:
  /// **'Link copied'**
  String get linkCopied;

  /// No description provided for @quotaUsedToday.
  ///
  /// In en, this message translates to:
  /// **'{used} of {limit} used today'**
  String quotaUsedToday(String used, String limit);

  /// No description provided for @quotaUsedUp.
  ///
  /// In en, this message translates to:
  /// **'Daily data used up'**
  String get quotaUsedUp;

  /// No description provided for @quotaUnlimited.
  ///
  /// In en, this message translates to:
  /// **'Unlimited data'**
  String get quotaUnlimited;

  /// No description provided for @quotaDaily.
  ///
  /// In en, this message translates to:
  /// **'Daily data'**
  String get quotaDaily;

  /// No description provided for @quotaLimitReached.
  ///
  /// In en, this message translates to:
  /// **'Daily limit reached'**
  String get quotaLimitReached;

  /// No description provided for @quotaLeftOf.
  ///
  /// In en, this message translates to:
  /// **'{left} of {limit} left'**
  String quotaLeftOf(String left, String limit);

  /// No description provided for @quotaResetsShortly.
  ///
  /// In en, this message translates to:
  /// **'Resets shortly'**
  String get quotaResetsShortly;

  /// No description provided for @quotaResetsInHours.
  ///
  /// In en, this message translates to:
  /// **'Resets in {hours}h'**
  String quotaResetsInHours(int hours);

  /// No description provided for @quotaResetsInMinutes.
  ///
  /// In en, this message translates to:
  /// **'Resets in {minutes}m'**
  String quotaResetsInMinutes(int minutes);

  /// Subtitle of the Your servers row in Settings. The device has credentials on servers Fortiva runs, which many devices use; never say servers were made or set aside for this device.
  ///
  /// In en, this message translates to:
  /// **'This device\'s credentials on our servers'**
  String get myServersSubtitle;

  /// No description provided for @sharedServersTitle.
  ///
  /// In en, this message translates to:
  /// **'Shared servers'**
  String get sharedServersTitle;

  /// No description provided for @sharedServersSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Public locations, used as a fallback'**
  String get sharedServersSubtitle;

  /// No description provided for @tabOfficial.
  ///
  /// In en, this message translates to:
  /// **'Our servers'**
  String get tabOfficial;

  /// No description provided for @noOfficialServers.
  ///
  /// In en, this message translates to:
  /// **'No Fortiva servers right now'**
  String get noOfficialServers;

  /// No description provided for @inviteTitle.
  ///
  /// In en, this message translates to:
  /// **'Invite friends'**
  String get inviteTitle;

  /// No description provided for @inviteSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Earn extra daily data'**
  String get inviteSubtitle;

  /// No description provided for @inviteYourCode.
  ///
  /// In en, this message translates to:
  /// **'Your invite code'**
  String get inviteYourCode;

  /// No description provided for @inviteShareAction.
  ///
  /// In en, this message translates to:
  /// **'Share invite'**
  String get inviteShareAction;

  /// No description provided for @inviteCopyAction.
  ///
  /// In en, this message translates to:
  /// **'Copy code'**
  String get inviteCopyAction;

  /// No description provided for @inviteCodeCopied.
  ///
  /// In en, this message translates to:
  /// **'Code copied'**
  String get inviteCodeCopied;

  /// No description provided for @inviteShareMessage.
  ///
  /// In en, this message translates to:
  /// **'A free VPN that works well for me: Fortiva. No sign-up needed.\nInstall it from this link:\n{url}\nMy invite code: {code}'**
  String inviteShareMessage(String code, String url);

  /// No description provided for @inviteHowItWorks.
  ///
  /// In en, this message translates to:
  /// **'How it works'**
  String get inviteHowItWorks;

  /// Shown when the referral status sends bonus_per_referral_bytes and confirm_active_days.
  ///
  /// In en, this message translates to:
  /// **'Share your code. When someone installs the app, enters it, and uses the VPN on {days, plural, one{{days} day} other{{days} different days}}, you get {amount} added to your daily data. It stays on your account.'**
  String inviteHowItWorksBody(String amount, int days);

  /// Shown when the referral status sends confirm_active_days but no bonus_per_referral_bytes.
  ///
  /// In en, this message translates to:
  /// **'Share your code. When someone installs the app, enters it, and uses the VPN on {days, plural, one{{days} day} other{{days} different days}}, you get more data every day. It stays on your account.'**
  String inviteHowItWorksBodyNoAmount(int days);

  /// Shown when the referral status sends bonus_per_referral_bytes but no confirm_active_days.
  ///
  /// In en, this message translates to:
  /// **'Share your code. When someone installs the app, enters it, and uses the VPN for a while, you get {amount} added to your daily data. It stays on your account.'**
  String inviteHowItWorksBodyNoDays(String amount);

  /// No description provided for @inviteHowItWorksBodyNoAmountNoDays.
  ///
  /// In en, this message translates to:
  /// **'Share your code. When someone installs the app, enters it, and uses the VPN for a while, you get more data every day. It stays on your account.'**
  String get inviteHowItWorksBodyNoAmountNoDays;

  /// No description provided for @inviteHowItWorksCap.
  ///
  /// In en, this message translates to:
  /// **'You can earn up to {max} a day from invites.'**
  String inviteHowItWorksCap(String max);

  /// No description provided for @inviteStatInvited.
  ///
  /// In en, this message translates to:
  /// **'Invited'**
  String get inviteStatInvited;

  /// No description provided for @inviteStatEarning.
  ///
  /// In en, this message translates to:
  /// **'Qualified'**
  String get inviteStatEarning;

  /// No description provided for @inviteStatBonus.
  ///
  /// In en, this message translates to:
  /// **'Bonus data'**
  String get inviteStatBonus;

  /// No description provided for @inviteBonusPerDay.
  ///
  /// In en, this message translates to:
  /// **'+{amount} a day'**
  String inviteBonusPerDay(String amount);

  /// No description provided for @inviteNoBonusYet.
  ///
  /// In en, this message translates to:
  /// **'No bonus yet'**
  String get inviteNoBonusYet;

  /// No description provided for @invitePendingNote.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{} =1{1 invite has not qualified yet} other{{count} invites have not qualified yet}}'**
  String invitePendingNote(int count);

  /// No description provided for @inviteJoinedWith.
  ///
  /// In en, this message translates to:
  /// **'You joined with code {code}'**
  String inviteJoinedWith(String code);

  /// No description provided for @inviteLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load your invite code'**
  String get inviteLoadFailed;

  /// No description provided for @inviteRetry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get inviteRetry;

  /// No description provided for @inviteHaveCodeTitle.
  ///
  /// In en, this message translates to:
  /// **'Have an invite code?'**
  String get inviteHaveCodeTitle;

  /// Shown when the referral status sends claim_window_hours.
  ///
  /// In en, this message translates to:
  /// **'{hours, plural, one{Enter it in your first hour} other{Enter it in your first {hours} hours}}'**
  String inviteHaveCodeSubtitle(int hours);

  /// No description provided for @inviteHaveCodeSubtitleNoHours.
  ///
  /// In en, this message translates to:
  /// **'Enter it soon after installing'**
  String get inviteHaveCodeSubtitleNoHours;

  /// No description provided for @inviteEnterCodeHint.
  ///
  /// In en, this message translates to:
  /// **'Invite code'**
  String get inviteEnterCodeHint;

  /// No description provided for @inviteApplyAction.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get inviteApplyAction;

  /// No description provided for @inviteNotNowAction.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get inviteNotNowAction;

  /// Shown to the person who just entered a code, under both invite rules, when the referral status sends confirm_active_days. Say when the invite counts. Never say earn, or that anyone is paid.
  ///
  /// In en, this message translates to:
  /// **'Invite accepted. It counts once you have used the VPN on {days, plural, one{{days} day} other{{days} different days}}, starting today.'**
  String inviteClaimAccepted(int days);

  /// Shown to the person who just entered a code, under both invite rules, when the backend sends no days. Names no number. Never say earn, or that anyone is paid.
  ///
  /// In en, this message translates to:
  /// **'Invite accepted. It counts once you have used the VPN for a while, starting today.'**
  String get inviteClaimAcceptedNoDays;

  /// No description provided for @inviteClaimAlready.
  ///
  /// In en, this message translates to:
  /// **'This device has already used an invite code'**
  String get inviteClaimAlready;

  /// No description provided for @inviteClaimRejected.
  ///
  /// In en, this message translates to:
  /// **'That code did not work. Check it and try again'**
  String get inviteClaimRejected;

  /// No description provided for @inviteClaimNetwork.
  ///
  /// In en, this message translates to:
  /// **'Could not reach the server. Try again'**
  String get inviteClaimNetwork;

  /// The title of the invite card on the home screen, shown after good connection days, while connected or right after the user disconnects. No-break spaces keep the request "Send it to a friend" on one line, so the title wraps after the question.
  ///
  /// In en, this message translates to:
  /// **'Does Fortiva work well for you? Send it to a friend'**
  String get inviteCardTitle;

  /// No description provided for @inviteCardBody.
  ///
  /// In en, this message translates to:
  /// **'Send the install link so they can connect for free too.'**
  String get inviteCardBody;

  /// The invite card's reward line, shown when the backend sends reward_premium_days.
  ///
  /// In en, this message translates to:
  /// **'{days, plural, one{When your friend starts using Fortiva, you get {days} day of Premium.} other{When your friend starts using Fortiva, you get {days} days of Premium.}}'**
  String inviteCardReward(int days);

  /// The invite card's reward line when the backend says the device earns but sends no number.
  ///
  /// In en, this message translates to:
  /// **'When your friend starts using Fortiva, you get Premium as a gift.'**
  String get inviteCardRewardNoAmount;

  /// No description provided for @inviteSendTelegram.
  ///
  /// In en, this message translates to:
  /// **'Telegram'**
  String get inviteSendTelegram;

  /// No description provided for @inviteSendWhatsApp.
  ///
  /// In en, this message translates to:
  /// **'WhatsApp'**
  String get inviteSendWhatsApp;

  /// No description provided for @inviteCopyLink.
  ///
  /// In en, this message translates to:
  /// **'Copy link'**
  String get inviteCopyLink;

  /// No description provided for @inviteOtherApps.
  ///
  /// In en, this message translates to:
  /// **'Other apps'**
  String get inviteOtherApps;

  /// Shown after Copy link on Android 12 and older. Android 13 and later show their own notice.
  ///
  /// In en, this message translates to:
  /// **'Invite message copied'**
  String get inviteLinkCopied;

  /// No description provided for @invitePasteBody.
  ///
  /// In en, this message translates to:
  /// **'Copy the code from your friend\'s message and paste it here.'**
  String get invitePasteBody;

  /// Reads the clipboard only when tapped. The website's invite page names this label, so keep both the same.
  ///
  /// In en, this message translates to:
  /// **'Paste'**
  String get invitePasteAction;

  /// No description provided for @inviteErrorTooLate.
  ///
  /// In en, this message translates to:
  /// **'The time to enter an invite code on this phone has passed.'**
  String get inviteErrorTooLate;

  /// No description provided for @inviteErrorUnknown.
  ///
  /// In en, this message translates to:
  /// **'We could not find this code. Copy it again from your friend\'s message.'**
  String get inviteErrorUnknown;

  /// No description provided for @inviteErrorOwnCode.
  ///
  /// In en, this message translates to:
  /// **'This is your own code. Enter your friend\'s code.'**
  String get inviteErrorOwnCode;

  /// No description provided for @inviteErrorMutual.
  ///
  /// In en, this message translates to:
  /// **'You and your friend cannot invite each other.'**
  String get inviteErrorMutual;

  /// No description provided for @inviteHowItWorksPremium.
  ///
  /// In en, this message translates to:
  /// **'{days, plural, one{Each friend who starts using Fortiva also gives you {days} day of Premium.} other{Each friend who starts using Fortiva also gives you {days} days of Premium.}}'**
  String inviteHowItWorksPremium(int days);

  /// No description provided for @inviteHowItWorksPremiumCap.
  ///
  /// In en, this message translates to:
  /// **'{max, plural, one{You can earn up to {max} day of Premium from invites.} other{You can earn up to {max} days of Premium from invites.}}'**
  String inviteHowItWorksPremiumCap(int max);

  /// Invite screen and introduction, invite tree rule: the bonus is live. It can go down when a friend stops. Never say it stays or is permanent. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Your bonus lasts while your friends keep using Fortiva. If a friend stops, your bonus can go down.'**
  String get inviteTreeLive;

  /// Invite screen and introduction, invite tree rule: what the next friend adds a day (next_invite_bytes) once their invite qualifies and while they are active. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Your next friend adds {amount} a day once they qualify and are active.'**
  String inviteTreeNext(String amount);

  /// Invite screen and introduction, invite tree rule: the bonus kept from invites made under the old rule (kept_bytes), shown when above zero. It is a minimum, not an amount added on top: the bonus is the larger of what friends add now and this amount. It is the one tree text allowed to say the bonus is kept, but it must not say it is kept for good: it goes down when an invite is removed. "Earlier invites" matches inviteTreeIntroTotalKept. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Your bonus does not go below {amount} a day, the bonus you had from earlier invites. This amount can go down only if one of your invites is removed.'**
  String inviteTreeKept(String amount);

  /// Invite screen, invite tree rule: title over this device's own slots, drawn in pairs.
  ///
  /// In en, this message translates to:
  /// **'Your slots'**
  String get inviteTreeSlotsTitle;

  /// Invite screen, invite tree rule: a slot with a friend who is active now. Legend and screen reader label.
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get inviteTreeSlotActive;

  /// Invite screen, invite tree rule: a slot with a friend whose invite qualified but who is not active now. Legend and screen reader label. Do not say joined: entering a code does not fill a slot.
  ///
  /// In en, this message translates to:
  /// **'Not active now'**
  String get inviteTreeSlotNotActive;

  /// Invite screen, invite tree rule: a slot nobody is in yet. Legend and screen reader label.
  ///
  /// In en, this message translates to:
  /// **'Open slot'**
  String get inviteTreeSlotEmpty;

  /// Invite screen, invite tree rule: what a pair or a row gives a day now.
  ///
  /// In en, this message translates to:
  /// **'+{amount} a day now'**
  String inviteTreePaysNow(String amount);

  /// Invite screen, invite tree rule: what a pair gives a day once both friends in it are active (full_bytes).
  ///
  /// In en, this message translates to:
  /// **'+{amount} a day when both are active'**
  String inviteTreePairFull(String amount);

  /// Invite screen, invite tree rule: a pair or a row that gives nothing now.
  ///
  /// In en, this message translates to:
  /// **'Nothing yet'**
  String get inviteTreeNothingYet;

  /// Invite screen, invite tree rule: title over the rows that show what the people in the user's slots, and the people in their slots, give. Not all of them are the user's friends: the first pair can hold people the user did not invite, so do not call them friends. Never use the word for level, tier or rank, never say people are under or below the user, and never say they earn for the user.
  ///
  /// In en, this message translates to:
  /// **'Through your slots'**
  String get inviteTreeFriendsTitle;

  /// Invite screen, invite tree rule: the first row under inviteTreeFriendsTitle, the people in the user's own slots. Do not call them friends, because the first pair can hold people the user did not invite. No level or rank wording.
  ///
  /// In en, this message translates to:
  /// **'In your slots'**
  String get inviteTreeRowFriends;

  /// Invite screen, invite tree rule: the rows after inviteTreeRowFriends, people further from the user. steps is how far they are, counted with the people in the user's own slots as one step. No level or rank wording, and never say under or below.
  ///
  /// In en, this message translates to:
  /// **'{steps, plural, one{{steps} step away} other{{steps} steps away}}'**
  String inviteTreeRowSteps(int steps);

  /// Invite screen, invite tree rule: under each row of inviteTreeFriendsTitle, how many people the row has and how many of them are active.
  ///
  /// In en, this message translates to:
  /// **'{people, plural, one{{people} person} other{{people} people}}, {active} active'**
  String inviteTreeRowPeople(int people, int active);

  /// How it works, invite tree rule: the number of this device's own slots, counted from the pairs the backend sends. A friend takes a slot once their invite qualifies, not when they enter the code: use the same word as inviteStatEarning and invitePendingNote.
  ///
  /// In en, this message translates to:
  /// **'{slots, plural, one{Share your code. The first friend who qualifies fills your slot.} other{Share your code. The first {slots} friends who qualify fill your slots, in pairs.}}'**
  String inviteTreeHowSlots(int slots);

  /// How it works, invite tree rule, when the slots are not known. Names no number. Qualify is the same word as in inviteStatEarning and invitePendingNote.
  ///
  /// In en, this message translates to:
  /// **'Share your code. The first friends who qualify fill your slots, in pairs.'**
  String get inviteTreeHowSlotsNoNumber;

  /// How it works, invite tree rule: a pair with both people active adds more data than one person alone. Say people, not friends, because the first pair can hold people the user did not invite. Say it adds data, never that it pays or earns.
  ///
  /// In en, this message translates to:
  /// **'A pair adds more data when both people in it are active.'**
  String get inviteTreeHowPair;

  /// How it works, invite tree rule: once the user's own slots are full, friends who qualify later take the next open slots, further from the user, and still add data, less the further they are. Talk about friends and data. Never use the word for level, tier or rank, never say under or below, and never say earn, income or wages.
  ///
  /// In en, this message translates to:
  /// **'When your slots are full, your next friends who qualify take the next open slots, further from you. They still add data for you, less the further they are.'**
  String get inviteTreeHowFriendsSlots;

  /// How it works, invite tree rule: when the slots of the people the user is placed with are full, their later friends can fill the user's first pair. Those people add data for the user like the user's own friends. Do not say who invited them, and never say above, under or below.
  ///
  /// In en, this message translates to:
  /// **'Your first pair can also take people you did not invite. They add data for you in the same way.'**
  String get inviteTreeHowOthers;

  /// How it works and the introduction, invite tree rule: a friend counts while they used the VPN on at least active_days days in the last active_window_days days. Use the verb of inviteClaimAccepted for "use the VPN". Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'A friend is active while they have used the VPN on at least {days, plural, one{{days} day} other{{days} days}} in the last {window, plural, one{{window} day} other{{window} days}}.'**
  String inviteTreeHowActive(int days, int window);

  /// How it works and the introduction, invite tree rule, when the backend sends no days. Names no number. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'A friend is active while they keep using the VPN.'**
  String get inviteTreeHowActiveNoNumber;

  /// How it works, invite tree rule: the most invites can add a day (max_bonus_bytes). The tree's own wording of inviteHowItWorksCap: say invites add data, never that the user earns, gets paid or makes it.
  ///
  /// In en, this message translates to:
  /// **'Invites can add up to {max} a day.'**
  String inviteTreeHowCap(String max);

  /// How it works, invite tree rule, when the backend sends no max_bonus_bytes. Names no number.
  ///
  /// In en, this message translates to:
  /// **'There is a daily limit to what invites can add.'**
  String get inviteTreeHowCapNoAmount;

  /// Invite tree introduction: its name, read by a screen reader as the screen opens, and the link to it on the limit sheet. Shown only under the invite tree rule. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income, pay or that the bonus stays.
  ///
  /// In en, this message translates to:
  /// **'How friends add data'**
  String get inviteTreeIntroTitle;

  /// Invite screen, How it works card under the invite tree rule: the link that opens the step by step introduction. Short.
  ///
  /// In en, this message translates to:
  /// **'Show me step by step'**
  String get inviteTreeIntroOpen;

  /// Invite tree introduction: which step is on screen, as "Step 2 of 4". current and total are the screen's own step numbers.
  ///
  /// In en, this message translates to:
  /// **'Step {current} of {total}'**
  String inviteTreeIntroStep(int current, int total);

  /// Invite tree introduction: closes it before the last step. Short.
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get inviteTreeIntroSkip;

  /// Invite tree introduction: goes to the next step. Short.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get inviteTreeIntroNext;

  /// Invite tree introduction: goes back one step. Short.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get inviteTreeIntroBack;

  /// Invite tree introduction: closes it on the last step. Short.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get inviteTreeIntroDone;

  /// Invite tree introduction, drawing: the label under the user's own disc. One short word.
  ///
  /// In en, this message translates to:
  /// **'You'**
  String get inviteTreeIntroYou;

  /// Invite tree introduction, step 1 title: friends who qualify fill the user's own slots, two at a time. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income, pay or that the bonus stays.
  ///
  /// In en, this message translates to:
  /// **'Friends fill your slots in pairs'**
  String get inviteTreeIntroSlotsTitle;

  /// Screen reader label for the step 1 drawing: the user's disc, their invite code, and their own slots in pairs, each in its real state. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'You, your invite code, and your slots in pairs. Each slot shows if it is open, or if the person in it is active or not active now.'**
  String get inviteTreeIntroSlotsArt;

  /// Invite tree introduction, step 2 title: a pair of slots adds the most data when both friends in it are active. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income, pay or that the bonus stays.
  ///
  /// In en, this message translates to:
  /// **'A pair adds the most when both are active'**
  String get inviteTreeIntroPairTitle;

  /// Invite tree introduction, step 2: what the user's first pair adds a day with both friends active (full) and with one active (one). Both amounts come from the backend. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income, pay or that the bonus stays.
  ///
  /// In en, this message translates to:
  /// **'When both friends in your first pair are active, it adds {full} a day. When only one of them is active, it adds {one} a day.'**
  String inviteTreeIntroPairBoth(String full, String one);

  /// Invite tree introduction, step 2, when the backend says one active friend alone adds nothing. full is what the pair adds with both active. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income, pay or that the bonus stays.
  ///
  /// In en, this message translates to:
  /// **'When both friends in your first pair are active, it adds {full} a day. When only one of them is active, it adds nothing.'**
  String inviteTreeIntroPairBothOnly(String full);

  /// Invite tree introduction, step 2, when the backend did not say what one active friend adds. full is what the pair adds with both active. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income, pay or that the bonus stays.
  ///
  /// In en, this message translates to:
  /// **'When both friends in your first pair are active, it adds {full} a day. When only one of them is active, it adds less.'**
  String inviteTreeIntroPairNoOne(String full);

  /// Invite tree introduction, step 2 note: the user's later pairs add less than the first. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income, pay or that the bonus stays.
  ///
  /// In en, this message translates to:
  /// **'Your other pairs add less.'**
  String get inviteTreeIntroPairOthersLess;

  /// Invite tree introduction, step 2 drawing: the chip over the pair, what it adds a day.
  ///
  /// In en, this message translates to:
  /// **'+{amount} a day'**
  String inviteTreeIntroAdds(String amount);

  /// Invite tree introduction, step 3 drawing: the caption under the user's friend. Short, at most two lines.
  ///
  /// In en, this message translates to:
  /// **'Your friend'**
  String get inviteTreeIntroYourFriend;

  /// Invite tree introduction, step 4 title: the user's daily data from friends. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income, pay or that the bonus stays.
  ///
  /// In en, this message translates to:
  /// **'Your data from friends'**
  String get inviteTreeIntroTotalTitle;

  /// Invite tree introduction, step 4: the label over what friends add a day now.
  ///
  /// In en, this message translates to:
  /// **'From friends now'**
  String get inviteTreeIntroTotalNow;

  /// Invite tree introduction, step 4: the legend row for the most invites can add a day (max_bonus_bytes). Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income, pay or that the bonus stays.
  ///
  /// In en, this message translates to:
  /// **'The most invites can add'**
  String get inviteTreeIntroTotalMost;

  /// Invite tree introduction, step 4: the legend row for the bonus kept from invites made under the old rule (kept_bytes). The bonus never drops below it.
  ///
  /// In en, this message translates to:
  /// **'Kept from earlier invites'**
  String get inviteTreeIntroTotalKept;

  /// Invite tree introduction, step 4: the most the daily data can reach with invites (max_total_bytes), free data and data from friends together. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income, pay or that the bonus stays.
  ///
  /// In en, this message translates to:
  /// **'Free data plus data from friends can reach {max} a day.'**
  String inviteTreeIntroTotalReach(String max);

  /// Invite tree introduction, step 4: an amount a day, beside a legend row and as the total from friends.
  ///
  /// In en, this message translates to:
  /// **'{amount} a day'**
  String inviteTreeIntroPerDay(String amount);

  /// Limit sheet under the invite tree rule, when the daily data is used up: what the next friend adds a day (next_invite_bytes) once their invite qualifies and while they are active, and that it does not add to today's data. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Your next friend adds {amount} a day once they qualify and are active. It does not add to today\'s data.'**
  String inviteTreeSheetNext(String amount);

  /// Invite screen under the invite tree rule: the line under the gift at the top, in place of inviteSubtitle. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income, pay or that the bonus stays.
  ///
  /// In en, this message translates to:
  /// **'Friends add to your daily data'**
  String get inviteTreeHero;

  /// Invite screen, How it works under the invite tree rule: the Premium days the user gets when a friend who entered their code qualifies. Only the person who invited gets them. Say it adds, never earn or gives you. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'{days, plural, one{Each friend who qualifies with your code also adds {days} day of Premium for you.} other{Each friend who qualifies with your code also adds {days} days of Premium for you.}}'**
  String inviteTreePremiumEach(int days);

  /// Invite screen, How it works under the invite tree rule: the most Premium days invites can give. Say invites add or give, never that the user earns.
  ///
  /// In en, this message translates to:
  /// **'{max, plural, one{Invites can add up to {max} day of Premium.} other{Invites can add up to {max} days of Premium.}}'**
  String inviteTreePremiumCap(int max);

  /// Invite tree introduction, step 1 body. slots is the number of the user's own slots, counted from the pairs the backend sends. It is always even. Both plural branches must say the same thing, because in some languages the one form is also used for other numbers. A slot is a place for one friend, and a pair is two slots side by side. Do not write a number word next to "friend". Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'{slots, plural, one{Friends who join with your code can add to your daily data. You have {slots} slot for them. Each slot holds a friend, and the slots come in pairs. Your first pair is filled first. More friends can still join when your slots are full.} other{Friends who join with your code can add to your daily data. You have {slots} slots for them. Each slot holds a friend, and the slots come in pairs. Your first pair is filled first. More friends can still join when your slots are full.}}'**
  String inviteTreeIntroSlotsBody(int slots);

  /// Fallback for inviteTreeIntroSlotsBody when the backend sent no pairs. It names no number. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Friends who join with your code can add to your daily data. You have slots for them. Each slot holds a friend, and the slots come in pairs. Your first pair is filled first. More friends can still join when your slots are full.'**
  String get inviteTreeIntroSlotsBodyNoNumber;

  /// Invite tree introduction, step 2 title. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'How a friend takes a slot'**
  String get inviteTreeIntroJoinTitle;

  /// Invite tree introduction, step 2, and the answer to "My friend entered my code". hours is claim_window_hours from the backend. "Their invite screen" is the friend's own invite screen in Fortiva, where "Have an invite code?" is shown. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'{hours, plural, one{Your friend must enter your code on their invite screen within {hours} hour of installing Fortiva.} other{Your friend must enter your code on their invite screen within {hours} hours of installing Fortiva.}}'**
  String inviteTreeIntroJoinCode(int hours);

  /// Fallback for inviteTreeIntroJoinCode. It names no number. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Your friend must enter your code on their invite screen soon after installing Fortiva.'**
  String get inviteTreeIntroJoinCodeNoNumber;

  /// Invite tree introduction, step 2, and the count answer. days is confirm_active_days from the backend. "After that" means after entering the code, because earlier days do not count. Use the verb of inviteClaimAccepted for "use the VPN". Use the word of the Qualified tile (inviteStatEarning) for qualify. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'{days, plural, one{After that, they must use the VPN on {days} day. Then they qualify and take the next open slot.} other{After that, they must use the VPN on {days} different days. Then they qualify and take the next open slot.}}'**
  String inviteTreeIntroJoinQualify(int days);

  /// Fallback for inviteTreeIntroJoinQualify. It names no number. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'After that, they must use the VPN for a while. Then they qualify and take the next open slot.'**
  String get inviteTreeIntroJoinQualifyNoNumber;

  /// Invite tree introduction, step 2 note, and the count answer. "Your link" is the link in the invite the user shares. Write Google Play as the other strings in your language do. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'If they install from Google Play through your link, the code is entered for them.'**
  String get inviteTreeIntroJoinPlay;

  /// Answer to "My friend entered my code". Use the exact words of inviteStatInvited and inviteStatEarning. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Until they qualify, your invite screen counts them in \"Invited\", but not yet in \"Qualified\".'**
  String get inviteTreeIntroJoinWaiting;

  /// Invite tree introduction, step 2 drawing: the caption of the first stop. At most two short lines. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Enters your code'**
  String get inviteTreeIntroJoinStepCode;

  /// Invite tree introduction, step 2 drawing: the caption of the second stop, the days of use. At most two short lines. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Uses the VPN'**
  String get inviteTreeIntroJoinStepUse;

  /// Invite tree introduction, step 2 drawing: the caption of the last stop, the next open slot. At most two short lines. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Takes a slot'**
  String get inviteTreeIntroJoinStepSlot;

  /// Screen reader label for the step 2 drawing. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'A friend enters your code, uses the VPN on different days, and then takes the next open slot.'**
  String get inviteTreeIntroJoinArt;

  /// Invite tree introduction, step 3 body, shown above the table of the user's pairs. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Each pair can add data for you. It adds the most when both people in it are active.'**
  String get inviteTreeIntroPairsBody;

  /// Invite tree introduction, step 3: the small label at the top of the table. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'What each pair adds to your data a day'**
  String get inviteTreeIntroPairsCaption;

  /// Invite tree introduction, step 3 column heading: what a pair adds when both people in it are active. Keep it short. Do not write a number word with a unit. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Both active'**
  String get inviteTreeIntroBothActive;

  /// Invite tree introduction, step 3 column heading: what a pair adds when only one of its people is active. Keep it short. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'One active'**
  String get inviteTreeIntroOneActive;

  /// Invite tree introduction, step 3: one amount in the table, such as +1 GB. amount is a data amount from the backend, already formatted. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'+{amount}'**
  String inviteTreeIntroPlus(String amount);

  /// Invite tree introduction: shown in place of an amount when the backend says a pair adds nothing in that case. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Nothing'**
  String get inviteTreeIntroNothing;

  /// Invite tree introduction, step 3 note, shown when an amount in the table is highlighted. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'The highlighted amounts are what your pairs add now.'**
  String get inviteTreeIntroPairNow;

  /// Screen reader label for the step 3 table. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Your pairs, and what each one adds a day when both people in it are active, and when one is.'**
  String get inviteTreeIntroPairsArt;

  /// Invite tree introduction, step 4 title. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'A friend adds data while they are active'**
  String get inviteTreeIntroActiveTitle;

  /// Invite tree introduction, step 4 body. It must say the bonus can go down. Never say the bonus stays. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'If a friend stops using Fortiva, their pair adds less and your bonus can go down. They keep their slot. When they use Fortiva again, their pair adds more again.'**
  String get inviteTreeIntroActiveStops;

  /// Invite tree introduction, step 4 note. "Further away" means in slots that are not the user's own. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'People further away who add data for you also count only while they are active.'**
  String get inviteTreeIntroActiveFar;

  /// Screen reader label for the step 4 drawing. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'A pair where a friend stopped using Fortiva. The pair now adds less.'**
  String get inviteTreeIntroActiveArt;

  /// Invite tree introduction, step 5 title. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'When your slots are full'**
  String get inviteTreeIntroFullTitle;

  /// Invite tree introduction, step 5 body, and the answer to "What happens when my slots are full?". "Someone in your slots" is a person in one of the user's own slots. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'When all your slots are taken, your next friend goes into the first pair of someone in your slots, in order from your first slot. That pair adds data for that person, and less for you.'**
  String get inviteTreeIntroFullBody;

  /// Invite tree introduction, step 5 note, and the answer to "What happens when my slots are full?". Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'The further away a slot is, the less it adds for you. Slots very far away add nothing.'**
  String get inviteTreeIntroFullLess;

  /// Invite tree introduction, step 5 drawing: short caption at the open slot where the user's next friend goes. It is shown with the amount that friend adds. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Your next friend'**
  String get inviteTreeIntroNextFriend;

  /// Invite tree introduction, step 5 drawing: short caption when the user still has open slots of their own. The drawing is then an example. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'A later friend'**
  String get inviteTreeIntroLaterFriend;

  /// Screen reader label for the step 5 drawing. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'A later friend takes an open slot in the first pair of someone in your slots. That pair adds data for that person, and less for you.'**
  String get inviteTreeIntroFullArt;

  /// Invite tree introduction, step 6 title. Shown only to users who joined with someone's code. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Your first pair can hold people you did not invite'**
  String get inviteTreeIntroOthersTitle;

  /// Invite tree introduction, step 6 body. "Their" is the friend whose code the user entered. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'You joined with a friend\'s code. When their slots are full, their next friends can take an open slot in your first pair. Friends of other people can too. Whoever takes it adds data for you in the same way as your own friends.'**
  String get inviteTreeIntroOthersWhy;

  /// Part of the answer to "Who are the people in my slots I did not invite?". Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Your own friends fill your other open slots, and after that, open slots further away.'**
  String get inviteTreeIntroOthersYours;

  /// Invite tree introduction, step 6 drawing: short caption at the person in the user's first pair who came from someone else. At most two short lines. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Not invited by you'**
  String get inviteTreeIntroNotInvited;

  /// Screen reader label for the step 6 drawing. The drawing is an example, not the user's own slots. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'An example of your first pair, with a friend you invited and a person you did not invite. Both add data for you while they are active.'**
  String get inviteTreeIntroOthersArt;

  /// Invite tree introduction, last step title, above the Share button. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Invite friends who will use Fortiva'**
  String get inviteTreeIntroShareTitle;

  /// Invite tree introduction, last step body. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'A friend adds data for you only while they are active. Send your invite to friends who need a VPN.'**
  String get inviteTreeIntroShareBody;

  /// Title of the invite tree questions page, and the link that opens it from the introduction and the invite screen. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Questions and answers'**
  String get inviteTreeQaTitle;

  /// Invite tree questions page: a question. End it with your script's question mark. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'My friend entered my code. When do they take a slot?'**
  String get inviteTreeQaCountQ;

  /// Invite tree questions page: part of the count answer, after the line that names the days. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'A day counts only when they use some data through the VPN that day. Opening the app is not enough. There is no deadline for these days.'**
  String get inviteTreeQaCountDay;

  /// Invite tree questions page: last part of the count answer. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'A phone that already entered a code cannot enter another one. You and a friend cannot enter each other\'s codes.'**
  String get inviteTreeQaCountOther;

  /// Invite tree questions page: a question. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Why did my bonus go down?'**
  String get inviteTreeQaDownQ;

  /// Invite tree questions page: first part of the answer to "Why did my bonus go down?". Never say the bonus stays. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Someone who adds data for you is not active now. It can be a friend in your slots or someone further away. When they use Fortiva again, they add data again.'**
  String get inviteTreeQaDownA;

  /// Invite tree questions page: part of the down answer, after the line that says when a friend is active. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'A friend who stops still counts as active for a while. So your bonus can go down a while after they stop.'**
  String get inviteTreeQaDownLater;

  /// Invite tree questions page: part of the down answer. "Removed" is neutral. Do not use a word for punished. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Your bonus can also go down when an invite is removed, for example when that friend deletes their Fortiva account.'**
  String get inviteTreeQaDownRemoved;

  /// Invite tree questions page: a question. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'What happens when my slots are full?'**
  String get inviteTreeQaFullQ;

  /// Invite tree questions page: part of the full answer, after inviteTreeIntroFullBody. Say further away. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'When those first pairs are full too, your next friend goes further away, into the first pair of someone in those pairs. That pair adds data for that person, and smaller amounts for you and for each person between you.'**
  String get inviteTreeQaFullFurther;

  /// Invite tree questions page: a question. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Do my friends\' friends add data for me?'**
  String get inviteTreeQaFriendsQ;

  /// Invite tree questions page: the answer to "Do my friends' friends add data for me?". Calm and plain. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Some of them do. The first pair of each person in your slots adds data for that person, and a smaller amount for you. Their other pairs add data only for them. Further away, only first pairs add data for you, and the further away they are, the less they add, until they add nothing.'**
  String get inviteTreeQaFriendsA;

  /// Invite tree questions page: a question. Shown only to users who joined with someone's code. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Who are the people in my slots I did not invite?'**
  String get inviteTreeQaOthersQ;

  /// Invite tree questions page: the answer to "Who are the people in my slots I did not invite?". Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'They are friends of someone whose slots are full, for example the person who invited you. They took an open slot in your first pair, and you cannot choose or remove them. They add data for you in the same way as your own friends.'**
  String get inviteTreeQaOthersA;

  /// Invite tree questions page: a question. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Why is my bonus different from the amounts on the invite screen?'**
  String get inviteTreeQaSumQ;

  /// Invite tree questions page: the answer to the sum question. Write "Through your slots" exactly as inviteTreeFriendsTitle, the title of that card. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Each row in \"Through your slots\" shows what the people in that row add now. Your bonus is their total, up to the limit.'**
  String get inviteTreeQaSumA;

  /// Invite tree questions page: a question. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Can I free a slot or choose who takes it?'**
  String get inviteTreeQaSlotQ;

  /// Invite tree questions page: the answer to "Can I free a slot or choose who takes it?". Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'No. A friend keeps their slot even when they stop using Fortiva. Their slot opens again only when their invite is removed, for example when they delete their Fortiva account. Open slots are filled in order, and nobody can choose who takes one.'**
  String get inviteTreeQaSlotA;

  /// Invite tree questions page: a question. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Can my friends see whether I use Fortiva?'**
  String get inviteTreeQaPrivacyQ;

  /// Invite tree questions page: the privacy answer. Use the words of inviteTreeSlotActive and inviteTreeSlotNotActive for active and not active now. Do not say nobody can see usage; say the invite screen never shows it. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'If you joined with a friend\'s code, the person whose slot you are in can see whether you are active or not active now. Other people see only how many people are active, not who. The invite screen never shows anyone\'s name, phone or how much they use.'**
  String get inviteTreeQaPrivacyA;

  /// Invite tree questions page: a question. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Is there a limit?'**
  String get inviteTreeQaLimitQ;

  /// Invite tree questions page: part of the limit answer, after the line that names the limit or says there is one. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Once your invites add that much, more friends do not add more data.'**
  String get inviteTreeQaLimitMore;

  /// Invite tree questions page: a question. Shown only when the user kept a bonus from earlier invites. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'What happens to the bonus I already have?'**
  String get inviteTreeQaKeptQ;

  /// Invite tree questions page: part of the kept answer and the sum answer. The user gets the larger amount, not both. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'When the bonus from your earlier invites is more than what your friends add now, you get that bonus instead. The two are not added together.'**
  String get inviteTreeQaKeptMore;

  /// Invite tree questions page: last part of the kept answer. Neutral words. Do not name any rule or check. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'An invite is removed when that friend deletes their Fortiva account, or when Fortiva cancels it for misuse.'**
  String get inviteTreeQaKeptRemoved;

  /// Invite tree questions page: a question, for users who knew the earlier fixed amount per friend. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'What changed in invites?'**
  String get inviteTreeQaChangedQ;

  /// Invite tree questions page: the answer to "What changed in invites?". Name no amount. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Before, each friend who qualified added a fixed amount of data. Now friends add data while they are active, through your slots and pairs, and your bonus can go down.'**
  String get inviteTreeQaChangedA;

  /// Invite tree questions page: a question. Shown only when the invite screen shows Premium days. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Do invites add Premium days?'**
  String get inviteTreeQaPremiumQ;

  /// Invite tree questions page: last part of the Premium answer. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'It does not matter which slot your friend takes. People you did not invite do not add Premium days.'**
  String get inviteTreeQaPremiumOwn;

  /// Invite tree questions page: a question. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Does my friend get anything?'**
  String get inviteTreeQaGetsQ;

  /// Invite tree questions page: the answer to "Does my friend get anything?". Never promise the friend a reward for entering the code. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Not for entering your code. Like everyone, they have their own code and slots, and friends who join with their code add data for them. Once they qualify, their first pair can also hold people they did not invite, and those people add data for them too.'**
  String get inviteTreeQaGetsA;

  /// Invite tree questions page: last part of the answer to "Does my friend get anything?". Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'If they are in your slots, you can see whether they are active or not active now. You never see their name or how much they use.'**
  String get inviteTreeQaGetsSee;

  /// Invite tree rule: shown when the bonus is the amount kept from the old rule (kept_bytes) and the next friend would not lift it, so the backend sends no next_invite_bytes. No number. Never say it stays. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Your bonus is now the amount kept from your earlier invites. It goes up once your friends together add more than that.'**
  String get inviteTreeKeptFloor;

  /// Invite tree introduction, step "Your data from friends", and the questions page: the most friends can add a day (max_bonus_bytes) and the most free data and data from friends can reach together (max_total_bytes). Both amounts come from the backend. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Friends can add up to {most} a day. Your free data and the data from friends together can reach {total} a day.'**
  String inviteTreeIntroTotalUpTo(String most, String total);

  /// Invite tree introduction, step 3: shown only when the backend's amounts for the user's pairs go down from the first pair to the last. No number. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Your first pair adds the most. Each later pair adds less.'**
  String get inviteTreeIntroPairsOrder;

  /// Invite tree introduction, step 6 drawing: short caption at the person who invited the user, where the people the user did not invite come from. At most two short lines. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Invited you'**
  String get inviteTreeIntroInvitedYou;

  /// Limit sheet, invite tree rule: the short link that opens the step by step introduction. One short line. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Step by step guide'**
  String get inviteTreeIntroGuide;

  /// Invite tree questions page: a question. End it with your script's question mark. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'Does my friend lose any data because of me?'**
  String get inviteTreeQaCostQ;

  /// Invite tree questions page: the answer to inviteTreeQaCostQ. What a friend adds is not taken from the friend. Never say it stays. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'No. What a friend adds for you does not come out of their own data. Their daily data does not change because of you.'**
  String get inviteTreeQaCostA;

  /// Invite tree questions page: a question. End it with your script's question mark. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'When does the data from a friend start?'**
  String get inviteTreeQaStartQ;

  /// Invite tree questions page: the answer to inviteTreeQaStartQ. The backend updates the bonus through the day, so it goes up soon after the friend is in a slot and active. No number. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'As soon as your friend is in a slot and active. Your bonus is updated through the day, so it goes up soon after, on the same day. Until your friend qualifies, they add nothing.'**
  String get inviteTreeQaStartA;

  /// Invite tree questions page: a question. End it with your script's question mark. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'What if my friend reinstalls Fortiva or changes phone?'**
  String get inviteTreeQaPhoneQ;

  /// Invite tree questions page: the answer to inviteTreeQaPhoneQ. A reinstall on the same phone is usually the same phone to Fortiva; a new phone is a new one, and the slot keeps the old phone. Never say it stays. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income or pay.
  ///
  /// In en, this message translates to:
  /// **'After a reinstall on the same phone, Fortiva usually knows the phone again, and nothing changes. A new phone is new to Fortiva. The slot is still the old phone\'s, and it counts as not active once the old phone is no longer used.'**
  String get inviteTreeQaPhoneA;

  /// How Premium was paid: days earned by inviting friends (source referral).
  ///
  /// In en, this message translates to:
  /// **'From your invites'**
  String get premiumSourceInvite;

  /// No description provided for @quotaBonusIncluded.
  ///
  /// In en, this message translates to:
  /// **'includes {amount} invite bonus'**
  String quotaBonusIncluded(String amount);

  /// No description provided for @updateTitle.
  ///
  /// In en, this message translates to:
  /// **'Update available'**
  String get updateTitle;

  /// No description provided for @updateRequiredTitle.
  ///
  /// In en, this message translates to:
  /// **'Update required'**
  String get updateRequiredTitle;

  /// No description provided for @updateBody.
  ///
  /// In en, this message translates to:
  /// **'Fortiva {version} is out. Update for the newest fixes.'**
  String updateBody(String version);

  /// No description provided for @updateRequiredBody.
  ///
  /// In en, this message translates to:
  /// **'This version is no longer supported. Update to keep using Fortiva.'**
  String get updateRequiredBody;

  /// Under the update text on a TV whose copy Google did not sign. Downloader is the name of an app: keep it in Latin letters. {address} is the website address the TV types, fortivavpn.com/apk.
  ///
  /// In en, this message translates to:
  /// **'On this TV, open the Downloader app and type {address} to install the newest version.'**
  String updateTvDownloader(String address);

  /// No description provided for @updateNow.
  ///
  /// In en, this message translates to:
  /// **'Update'**
  String get updateNow;

  /// No description provided for @updateLater.
  ///
  /// In en, this message translates to:
  /// **'Later'**
  String get updateLater;

  /// No description provided for @updateDownloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading the update...'**
  String get updateDownloading;

  /// No description provided for @updateInstalling.
  ///
  /// In en, this message translates to:
  /// **'Installing the update. Fortiva opens again in a moment.'**
  String get updateInstalling;

  /// No description provided for @updateFromPlay.
  ///
  /// In en, this message translates to:
  /// **'Google Play'**
  String get updateFromPlay;

  /// No description provided for @updateFromTelegram.
  ///
  /// In en, this message translates to:
  /// **'Telegram channel'**
  String get updateFromTelegram;

  /// No description provided for @updateConnect.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get updateConnect;

  /// No description provided for @updateConnectHint.
  ///
  /// In en, this message translates to:
  /// **'If Google Play or Telegram does not open, tap Connect first.'**
  String get updateConnectHint;

  /// No description provided for @updateConnected.
  ///
  /// In en, this message translates to:
  /// **'You are connected. Download the update now.'**
  String get updateConnected;

  /// No description provided for @updateReconnect.
  ///
  /// In en, this message translates to:
  /// **'Not working? Reconnect'**
  String get updateReconnect;

  /// No description provided for @updateDisconnect.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get updateDisconnect;

  /// No description provided for @updateDisconnectHint.
  ///
  /// In en, this message translates to:
  /// **'Tap Disconnect to download the update over your normal internet.'**
  String get updateDisconnectHint;

  /// No description provided for @updateNotCarrying.
  ///
  /// In en, this message translates to:
  /// **'You are connected, but nothing is getting through. Try Reconnect, or tap Disconnect to use your normal internet.'**
  String get updateNotCarrying;

  /// No description provided for @diagVerdictNoInternet.
  ///
  /// In en, this message translates to:
  /// **'Your phone has no internet connection. Fortiva cannot connect until that is back.'**
  String get diagVerdictNoInternet;

  /// No description provided for @diagVerdictCutOff.
  ///
  /// In en, this message translates to:
  /// **'Your network cannot reach the international internet right now. Try again in a few minutes.'**
  String get diagVerdictCutOff;

  /// No description provided for @diagVerdictNeedsPermission.
  ///
  /// In en, this message translates to:
  /// **'Fortiva does not have permission to run a VPN, or another VPN app is set to always on.'**
  String get diagVerdictNeedsPermission;

  /// diagVerdictNeedsPermission as the iOS app shows it, in its place, with Try again as the error bar's button. iOS asks the user to allow the app's VPN configuration. Names no Android setting such as always-on VPN.
  ///
  /// In en, this message translates to:
  /// **'Fortiva does not have permission to run a VPN. Try again, and allow it when asked.'**
  String get diagVerdictNeedsPermissionIos;

  /// No description provided for @diagVerdictServerUnreachable.
  ///
  /// In en, this message translates to:
  /// **'This server cannot be reached from your network. It is either blocked here or down.'**
  String get diagVerdictServerUnreachable;

  /// No description provided for @diagVerdictBlockedTls.
  ///
  /// In en, this message translates to:
  /// **'The connection to this server is being cut while it is being set up. That is what filtering looks like.'**
  String get diagVerdictBlockedTls;

  /// No description provided for @diagVerdictThrottled.
  ///
  /// In en, this message translates to:
  /// **'The server answered every check and the tunnel still carried nothing. The connection is being slowed.'**
  String get diagVerdictThrottled;

  /// Error bar text, and the line under the connect button after a search ended, when the backup network found no way through the phone's network in its time. The network blocks the way out, and nothing on the phone is wrong. Says what the user can do: try again later, or use another network. Do not name the backup network.
  ///
  /// In en, this message translates to:
  /// **'No way through was found on this network right now. Try again later, or connect on another network, such as mobile data or Wi-Fi.'**
  String get diagVerdictNoWayThrough;

  /// Error bar after a connect ended because this device twice would not let the app start its VPN connection (Android could not create the VPN interface). Seen mostly on some TV boxes. Says what the person can try: restart the device, then try again. Not about the VPN permission request (vpnPermissionUnavailable is). Do not name technical parts such as the interface.
  ///
  /// In en, this message translates to:
  /// **'This device did not let Fortiva start a VPN connection. Restart the device, then try again. If that does not help, this device may not allow VPN apps.'**
  String get diagVerdictNoInterface;

  /// No description provided for @diagCheckInternet.
  ///
  /// In en, this message translates to:
  /// **'Check your internet'**
  String get diagCheckInternet;

  /// No description provided for @diagTryServer.
  ///
  /// In en, this message translates to:
  /// **'Start a new search on {server}'**
  String diagTryServer(String server);

  /// No description provided for @diagTryAnotherServer.
  ///
  /// In en, this message translates to:
  /// **'Try another server'**
  String get diagTryAnotherServer;

  /// No description provided for @diagDetails.
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get diagDetails;

  /// No description provided for @diagDetailsHide.
  ///
  /// In en, this message translates to:
  /// **'Hide details'**
  String get diagDetailsHide;

  /// Shown while connected when the phone has Private DNS set to a hostname and name lookups fail through it. Android keeps using that DNS server even with a VPN on, and some providers in Iran do not answer phones that reach them from abroad.
  ///
  /// In en, this message translates to:
  /// **'Private DNS is on ({host}), so some sites may not open. Turn Private DNS off in your phone\'s settings.'**
  String privateDnsWarning(String host);

  /// No description provided for @openNetworkSettings.
  ///
  /// In en, this message translates to:
  /// **'Open network settings'**
  String get openNetworkSettings;

  /// No description provided for @testPointStatus.
  ///
  /// In en, this message translates to:
  /// **'Test point · last check {time} · {open} of {total} doors open'**
  String testPointStatus(String time, int open, int total);

  /// Tooltip of the bell on the home screen that opens the messages from the Fortiva team.
  ///
  /// In en, this message translates to:
  /// **'Messages'**
  String get messagesTooltip;

  /// Title of the screen that lists the messages from the Fortiva team.
  ///
  /// In en, this message translates to:
  /// **'Messages'**
  String get inboxTitle;

  /// Shown on the messages screen when there is no message.
  ///
  /// In en, this message translates to:
  /// **'No messages right now.'**
  String get inboxEmpty;

  /// Closes a message from the Fortiva team that popped up.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get messageClose;

  /// Title of the in-app support chat screen. Also the name the support assistant uses for the chat.
  ///
  /// In en, this message translates to:
  /// **'Support'**
  String get supportTitle;

  /// Tooltip and screen reader label of the round chatbot button on the home screen that opens the support chat.
  ///
  /// In en, this message translates to:
  /// **'Chat with support'**
  String get supportTooltip;

  /// Line under a failed connection on the home screen that opens the support chat.
  ///
  /// In en, this message translates to:
  /// **'Ask support'**
  String get supportAskAction;

  /// Subtitle of Contact Us in Settings when it opens the support chat.
  ///
  /// In en, this message translates to:
  /// **'Chat with us in the app'**
  String get supportContactSubtitle;

  /// Short line at the top of the support chat saying the answers are written automatically.
  ///
  /// In en, this message translates to:
  /// **'Answers are written automatically and can be wrong.'**
  String get supportAutomaticNotice;

  /// Line at the top of the support chat while automatic answers are switched off and every message goes to people on the Fortiva team.
  ///
  /// In en, this message translates to:
  /// **'Automatic answers are off for now. Your messages go to our team.'**
  String get supportStaffNotice;

  /// Title of the notice the support chat shows before the first question goes to the AI assistant. It must say AI. Never name the AI service or its maker, because the provider may change.
  ///
  /// In en, this message translates to:
  /// **'AI answers here'**
  String get supportAiNoticeTitle;

  /// Body of the notice: an AI service that works on our behalf writes the answers, and what it gets with a question (the question, this chat, and facts about the device and the connection). The wording follows section 1.5 of the privacy policy at fortivavpn.com/privacy: where the website has the policy in this language, the first sentence is the policy's own sentence. Keep the rest as short as the English. Never name the AI service or its maker, because the provider may change.
  ///
  /// In en, this message translates to:
  /// **'Answers are written by an AI service that works on our behalf. It gets your question, this chat and facts about your device and connection.'**
  String get supportAiNoticeBody;

  /// Second paragraph of the notice: what the Not now button does. The quoted words are the button's label (supportAiNoticeNotNow) and must match it.
  ///
  /// In en, this message translates to:
  /// **'Tap \"Not now\" to send your messages only to our team.'**
  String get supportAiNoticeTeam;

  /// Button on the notice: do not send questions to the AI assistant. Messages then go to people on the Fortiva team only.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get supportAiNoticeNotNow;

  /// Button on the notice: agree that questions in the chat go to the AI assistant.
  ///
  /// In en, this message translates to:
  /// **'Agree'**
  String get supportAiNoticeAgree;

  /// Tappable line at the top of the support chat after the user chose Not now: only people on the Fortiva team read the messages. Tapping it opens the notice again, so the user can choose the AI.
  ///
  /// In en, this message translates to:
  /// **'Only our team reads your messages. Tap here to ask the AI.'**
  String get supportAiTeamOnlyLine;

  /// Tappable line at the top of the support chat after the user chose Agree: the AI answers the messages. Tapping it sends the next messages to people on the Fortiva team only, with no question asked, and the line becomes supportAiTeamOnlyLine.
  ///
  /// In en, this message translates to:
  /// **'The AI answers your messages. Tap here to send them only to our team.'**
  String get supportAiAgreedLine;

  /// Tappable line at the top of the support chat after the user chose Agree, while their messages go to people on the Fortiva team for now (for example while automatic answers are off). Tapping it sends the next messages to the Fortiva team only, so the AI never reads them, and the line then offers the AI again. Never name the AI service or its maker.
  ///
  /// In en, this message translates to:
  /// **'Tap here to send your messages only to our team.'**
  String get supportAiToTeamLine;

  /// Hint in the support chat's input box.
  ///
  /// In en, this message translates to:
  /// **'Write your question'**
  String get supportInputHint;

  /// Hint in the support chat's input box when the message will go to people on the Fortiva team.
  ///
  /// In en, this message translates to:
  /// **'Write to our team'**
  String get supportInputHintTeam;

  /// Tooltip of the send button in the support chat.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get supportSend;

  /// How many questions the user can still ask the assistant today.
  ///
  /// In en, this message translates to:
  /// **'{remaining} of {limit} questions left today'**
  String supportQuotaLeft(int remaining, int limit);

  /// When the user can ask the assistant again. {time} is a duration such as '5 h 20 min'.
  ///
  /// In en, this message translates to:
  /// **'You can ask again in {time}.'**
  String supportWaitIn(String time);

  /// A duration of hours and minutes, short form.
  ///
  /// In en, this message translates to:
  /// **'{hours} h {minutes} min'**
  String supportDurationHours(int hours, int minutes);

  /// A duration of minutes, short form.
  ///
  /// In en, this message translates to:
  /// **'{minutes} min'**
  String supportDurationMinutes(int minutes);

  /// Starts a new conversation in the support chat; also the mark where a new conversation starts.
  ///
  /// In en, this message translates to:
  /// **'New conversation'**
  String get supportNewConversation;

  /// Under a message that is being sent.
  ///
  /// In en, this message translates to:
  /// **'Sending'**
  String get supportSending;

  /// Under a message that could not be sent yet. Tapping it tries again.
  ///
  /// In en, this message translates to:
  /// **'Not sent. Tap to try again.'**
  String get supportNotSent;

  /// Tooltip of the thumbs up under an answer.
  ///
  /// In en, this message translates to:
  /// **'Helpful'**
  String get supportRateUp;

  /// Tooltip of the thumbs down under an answer.
  ///
  /// In en, this message translates to:
  /// **'Not helpful'**
  String get supportRateDown;

  /// Shown after the user marks an answer as not helpful.
  ///
  /// In en, this message translates to:
  /// **'Thanks. Our team will look at this answer.'**
  String get supportRatedDown;

  /// Shown for a moment after the user copies a whole message in the support chat.
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get supportCopied;

  /// Label above a reply written by a person on the Fortiva team.
  ///
  /// In en, this message translates to:
  /// **'Fortiva team'**
  String get supportTeamLabel;

  /// Shown when the support chat is switched off.
  ///
  /// In en, this message translates to:
  /// **'Chat is not available right now.'**
  String get supportUnavailable;

  /// Button that opens the Fortiva Telegram channel when the chat is switched off.
  ///
  /// In en, this message translates to:
  /// **'Message us on Telegram'**
  String get supportOpenTelegram;

  /// Shown when a message could not be sent for a reason the app cannot name.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong. Please try again.'**
  String get supportGenericError;

  /// The message is longer than the limit.
  ///
  /// In en, this message translates to:
  /// **'Your message is too long. Keep it under {max} characters.'**
  String supportCodeTooLong(int max);

  /// The message had no text.
  ///
  /// In en, this message translates to:
  /// **'Your message is empty.'**
  String get supportCodeEmpty;

  /// The user tried to ask while the previous question is still being answered.
  ///
  /// In en, this message translates to:
  /// **'Please wait for the answer to your last question.'**
  String get supportCodeWaitReply;

  /// The user sent too many messages in a short time.
  ///
  /// In en, this message translates to:
  /// **'You are sending messages too quickly. Please wait a little.'**
  String get supportCodeSlowDown;

  /// The user has asked all of today's questions.
  ///
  /// In en, this message translates to:
  /// **'You have used all of today\'s questions.'**
  String get supportCodeQuotaDay;

  /// Automatic answers are paused for a while.
  ///
  /// In en, this message translates to:
  /// **'Automatic answers are paused for now.'**
  String get supportCodePaused;

  /// Too many people are asking at once.
  ///
  /// In en, this message translates to:
  /// **'Our assistant is busy right now. Please try again in a few minutes.'**
  String get supportCodeBusy;

  /// Friendly reply when the user only said hello or thanks.
  ///
  /// In en, this message translates to:
  /// **'Hi! How can I help you with Fortiva?'**
  String get supportCodeGreeting;

  /// The message could not be read as a question.
  ///
  /// In en, this message translates to:
  /// **'Sorry, I did not understand that. Please write your question again.'**
  String get supportCodeGibberish;

  /// Personal details or links were removed from the user's message before it was answered.
  ///
  /// In en, this message translates to:
  /// **'We removed personal details and links from your message.'**
  String get supportCodeRedacted;

  /// The message was only personal details or links, so nothing was left to send.
  ///
  /// In en, this message translates to:
  /// **'Your message only had personal details or links, so it was not sent. Please describe the problem in words.'**
  String get supportCodeRedactedEmpty;

  /// The question is not about using Fortiva.
  ///
  /// In en, this message translates to:
  /// **'I can only help with questions about using Fortiva.'**
  String get supportCodeOffTopic;

  /// The message was rude.
  ///
  /// In en, this message translates to:
  /// **'Let\'s keep it respectful. I am here to help you with Fortiva.'**
  String get supportCodeAbuse;

  /// The assistant could not answer this time.
  ///
  /// In en, this message translates to:
  /// **'The assistant could not answer this time. Please try again in a little while.'**
  String get supportCodeAiUnavailable;

  /// The message went to people on the Fortiva team.
  ///
  /// In en, this message translates to:
  /// **'Sent to our team. Their reply will show up here.'**
  String get supportCodeToStaff;

  /// The question was passed to people on the Fortiva team.
  ///
  /// In en, this message translates to:
  /// **'We passed your question to our team. Their reply will show up here.'**
  String get supportCodeTicketOpened;

  /// Under a message that waited on the phone for a day without reaching us. It will not be sent.
  ///
  /// In en, this message translates to:
  /// **'This message could not be sent. Write it again if you still need help.'**
  String get supportCodeNotSent;

  /// Under the title of the support chat: who answers there. Short.
  ///
  /// In en, this message translates to:
  /// **'AI assistant'**
  String get supportAssistantSubtitle;

  /// Shown with animated dots in the first seconds after the user asked the assistant a question.
  ///
  /// In en, this message translates to:
  /// **'Reading your question'**
  String get supportThinkingReading;

  /// Shown with animated dots a few seconds after the question, while the answer is being looked for.
  ///
  /// In en, this message translates to:
  /// **'Looking for the answer'**
  String get supportThinkingSearching;

  /// Shown with animated dots once the assistant has been working on the answer for a while.
  ///
  /// In en, this message translates to:
  /// **'Writing the answer'**
  String get supportThinkingWriting;

  /// Shown with animated dots when the answer takes unusually long.
  ///
  /// In en, this message translates to:
  /// **'Still on it, thanks for waiting'**
  String get supportThinkingStill;

  /// Suggested question on the empty support chat. Tapping it asks it. The user speaks.
  ///
  /// In en, this message translates to:
  /// **'I can\'t connect'**
  String get supportSuggestConnect;

  /// Suggested question on the empty support chat, about how much data the user has left today. The user speaks.
  ///
  /// In en, this message translates to:
  /// **'How much data do I have today?'**
  String get supportSuggestData;

  /// Suggested question on the empty support chat. The user speaks.
  ///
  /// In en, this message translates to:
  /// **'My connection is slow'**
  String get supportSuggestSlow;

  /// Suggested question on the empty support chat while connected: whether Fortiva is busy now, as at peak hours. The user speaks.
  ///
  /// In en, this message translates to:
  /// **'Is it busy right now?'**
  String get supportSuggestBusy;

  /// Suggested question on the empty support chat while not connected and without Premium: how to get Premium, by buying it or through invites. The user speaks.
  ///
  /// In en, this message translates to:
  /// **'How do I get Premium?'**
  String get supportSuggestPremium;

  /// Above the input box once people on the Fortiva team took over the conversation and the user is writing to them.
  ///
  /// In en, this message translates to:
  /// **'This conversation is now with our team.'**
  String get supportWithTeam;

  /// Hint in the disabled input box while the assistant is too busy to take questions.
  ///
  /// In en, this message translates to:
  /// **'Try again in a few minutes.'**
  String get supportTryAgainSoon;

  /// A duration of a whole number of hours, short form, in the same style as supportDurationHours.
  ///
  /// In en, this message translates to:
  /// **'{hours} h'**
  String supportDurationWholeHours(int hours);

  /// Read by a screen reader on the home screen chat button when a reply in the support chat has not been seen yet. Short.
  ///
  /// In en, this message translates to:
  /// **'New reply'**
  String get supportUnreadReply;

  /// Name of the paid tier that lifts the daily data limit. Title of the Premium screen and of its tile in Settings.
  ///
  /// In en, this message translates to:
  /// **'Premium'**
  String get premiumTitle;

  /// No description provided for @premiumTileSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Unlimited data with no daily limit'**
  String get premiumTileSubtitle;

  /// No description provided for @premiumTileActive.
  ///
  /// In en, this message translates to:
  /// **'Premium is on'**
  String get premiumTileActive;

  /// Short action on the quota card and the spent-allowance notice that opens the Premium screen.
  ///
  /// In en, this message translates to:
  /// **'Get unlimited'**
  String get premiumGetUnlimited;

  /// No description provided for @premiumHeadline.
  ///
  /// In en, this message translates to:
  /// **'Get unlimited data'**
  String get premiumHeadline;

  /// No description provided for @premiumPitch.
  ///
  /// In en, this message translates to:
  /// **'Premium lifts the daily limit, so you can use as much data as you like until it ends.'**
  String get premiumPitch;

  /// No description provided for @premiumActiveTitle.
  ///
  /// In en, this message translates to:
  /// **'Premium is on'**
  String get premiumActiveTitle;

  /// Premium status line. {date} is the end date, already formatted for the language.
  ///
  /// In en, this message translates to:
  /// **'Unlimited data until {date}'**
  String premiumActiveUntil(String date);

  /// Premium status line when the backend sent no end date. Names no date.
  ///
  /// In en, this message translates to:
  /// **'Unlimited data'**
  String get premiumActiveNoDate;

  /// Shown under the status of a Google Play subscription that renews by itself.
  ///
  /// In en, this message translates to:
  /// **'Renews automatically through Google Play'**
  String get premiumRenews;

  /// Shown in the status card of a Google Play subscription, under how it was paid. A Google Play purchase has no key: Premium turns on in Fortiva on the buyer's other Android devices that use the same Google Play, the first time the app is opened there. Name Google Play, not an account: the app has no sign-in of its own. Say device, not phone: a tablet or a TV counts too. Names no number.
  ///
  /// In en, this message translates to:
  /// **'Works on your other devices too, through Google Play. Just open Fortiva there.'**
  String get premiumPlayOtherDevices;

  /// How Premium was paid: an access key typed into the app.
  ///
  /// In en, this message translates to:
  /// **'Activated with a key'**
  String get premiumSourceKey;

  /// No description provided for @premiumSourceGooglePlay.
  ///
  /// In en, this message translates to:
  /// **'Paid through Google Play'**
  String get premiumSourceGooglePlay;

  /// How Premium was paid: the team gave it by hand.
  ///
  /// In en, this message translates to:
  /// **'A gift from the Fortiva team'**
  String get premiumSourceManual;

  /// Under the Premium status, in place of premiumSourceKey: this device's Premium days now are a gift the team gave in an event, such as New Year, taken from Home's gift card. Short.
  ///
  /// In en, this message translates to:
  /// **'A gift from an event'**
  String get premiumSourceEvent;

  /// No description provided for @premiumYourKey.
  ///
  /// In en, this message translates to:
  /// **'Your key'**
  String get premiumYourKey;

  /// No description provided for @premiumKeyHint.
  ///
  /// In en, this message translates to:
  /// **'Keep this key safe. Enter it on another phone to move Premium there.'**
  String get premiumKeyHint;

  /// Shown under the access key instead of premiumKeyHint when the key works on more than one device at once ({count} is 2 or more, from premium.devices). Entering it on another device adds that device and keeps Premium on this one. Say device, not phone: a TV or a computer counts too.
  ///
  /// In en, this message translates to:
  /// **'Keep this key safe. It works on {count, plural, one{{count} device} other{{count} devices}} at once: enter it on each of them.'**
  String premiumKeyHintDevices(int count);

  /// Shown under the access key when the backend sends move_limit and move_window_days.
  ///
  /// In en, this message translates to:
  /// **'A key can move to another phone {count, plural, =1{once} other{up to {count} times}} in {days, plural, one{{days} day} other{{days} days}}.'**
  String premiumKeyMoves(int count, int days);

  /// Shown under the access key when the backend sends no move limit. Names no number.
  ///
  /// In en, this message translates to:
  /// **'A key can move to another phone only a limited number of times.'**
  String get premiumKeyMovesNoNumber;

  /// No description provided for @premiumCopy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get premiumCopy;

  /// No description provided for @premiumCopied.
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get premiumCopied;

  /// No description provided for @premiumChoosePlan.
  ///
  /// In en, this message translates to:
  /// **'Choose a plan'**
  String get premiumChoosePlan;

  /// Title of a plan. {days} is the plan length the backend sends.
  ///
  /// In en, this message translates to:
  /// **'{days, plural, one{{days} day of unlimited data} other{{days} days of unlimited data}}'**
  String premiumPlanDays(int days);

  /// Title of a plan when the backend sent no length. Names no number.
  ///
  /// In en, this message translates to:
  /// **'Unlimited data'**
  String get premiumPlanNoDays;

  /// No description provided for @premiumBuy.
  ///
  /// In en, this message translates to:
  /// **'Buy'**
  String get premiumBuy;

  /// No description provided for @premiumPlayUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Google Play is not available right now. Try again later.'**
  String get premiumPlayUnavailable;

  /// No description provided for @premiumPlayPending.
  ///
  /// In en, this message translates to:
  /// **'Your payment is pending in Google Play. Premium starts as soon as it goes through.'**
  String get premiumPlayPending;

  /// No description provided for @premiumPlayConfirming.
  ///
  /// In en, this message translates to:
  /// **'Confirming your purchase...'**
  String get premiumPlayConfirming;

  /// Google Play took the money but our server could not confirm it yet. The app keeps the purchase and sends it again by itself.
  ///
  /// In en, this message translates to:
  /// **'Your payment went through, but we could not confirm it yet. We will keep trying, so you do not need to pay again.'**
  String get premiumPlayRetrying;

  /// No description provided for @premiumPlayRefused.
  ///
  /// In en, this message translates to:
  /// **'We could not confirm this purchase. If you were charged, contact support.'**
  String get premiumPlayRefused;

  /// No description provided for @premiumPlayNotAvailable.
  ///
  /// In en, this message translates to:
  /// **'Premium is not available on this phone right now. If you were charged, contact support.'**
  String get premiumPlayNotAvailable;

  /// No description provided for @premiumNotAvailable.
  ///
  /// In en, this message translates to:
  /// **'Premium is not available on this phone right now.'**
  String get premiumNotAvailable;

  /// No description provided for @premiumPlayFailed.
  ///
  /// In en, this message translates to:
  /// **'The purchase did not go through. Try again.'**
  String get premiumPlayFailed;

  /// No description provided for @premiumNowOn.
  ///
  /// In en, this message translates to:
  /// **'Premium is on. Enjoy unlimited data.'**
  String get premiumNowOn;

  /// No description provided for @premiumRestore.
  ///
  /// In en, this message translates to:
  /// **'Restore purchases'**
  String get premiumRestore;

  /// No description provided for @premiumRestoreDone.
  ///
  /// In en, this message translates to:
  /// **'Your purchase is restored on this phone.'**
  String get premiumRestoreDone;

  /// Shown after Restore purchases when Google Play has no purchase of Fortiva to restore. Name Google Play, not an account.
  ///
  /// In en, this message translates to:
  /// **'Google Play has no purchase to restore.'**
  String get premiumRestoreNone;

  /// No description provided for @premiumRestoreFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not restore your purchase. Try again later.'**
  String get premiumRestoreFailed;

  /// Shown after Restore purchases when the Google Play purchase is already on as many devices at once as it can be (reason devices_full). The limit is high and is there for safety, so name no number. «Support» is the name of the in-app chat screen (supportTitle): use that word exactly.
  ///
  /// In en, this message translates to:
  /// **'This purchase is already on as many devices as it can be. Write to «Support» and we will help.'**
  String get premiumRestoreDevicesFull;

  /// Under a Google Play plan's price: how often Play bills and that it renews until cancelled. {count} is the number of days in Play's own billing period, never a number from the app.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Billed every day. Renews automatically until you cancel.} other{Billed every {count} days. Renews automatically until you cancel.}}'**
  String premiumRenewsDays(int count);

  /// As premiumRenewsDays, for a billing period in weeks.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Billed every week. Renews automatically until you cancel.} other{Billed every {count} weeks. Renews automatically until you cancel.}}'**
  String premiumRenewsWeeks(int count);

  /// As premiumRenewsDays, for a billing period in months.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Billed every month. Renews automatically until you cancel.} other{Billed every {count} months. Renews automatically until you cancel.}}'**
  String premiumRenewsMonths(int count);

  /// As premiumRenewsDays, for a billing period in years.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Billed every year. Renews automatically until you cancel.} other{Billed every {count} years. Renews automatically until you cancel.}}'**
  String premiumRenewsYears(int count);

  /// Under a Google Play plan's price when Play gave no billing period that could be read. Names no number.
  ///
  /// In en, this message translates to:
  /// **'Renews automatically until you cancel.'**
  String get premiumRenewsNoPeriod;

  /// On a Google Play plan card, in place of the price while an offer gives the first days, weeks or months for nothing (a free trial). Google Play's offer, not the app's.
  ///
  /// In en, this message translates to:
  /// **'Free'**
  String get premiumOfferFree;

  /// Under the offer's price (or premiumOfferFree) on a Google Play plan card: how long that first price lasts, when Play's offer counts in days. The plan's own price follows in premiumOfferThen. Reads as the end of '0.99 USD for the first month'.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{for the first day} other{for the first {count} days}}'**
  String premiumOfferFirstDays(int count);

  /// As premiumOfferFirstDays, for an offer that counts in weeks.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{for the first week} other{for the first {count} weeks}}'**
  String premiumOfferFirstWeeks(int count);

  /// As premiumOfferFirstDays, for an offer that counts in months.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{for the first month} other{for the first {count} months}}'**
  String premiumOfferFirstMonths(int count);

  /// As premiumOfferFirstDays, for an offer that counts in years.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{for the first year} other{for the first {count} years}}'**
  String premiumOfferFirstYears(int count);

  /// On a Google Play plan card with an offer, before the line on how often Play bills: the plan's own price, which the subscription costs once the offer's first price is over. {price} is Google Play's price as Play writes it.
  ///
  /// In en, this message translates to:
  /// **'After that, {price}.'**
  String premiumOfferThen(String price);

  /// A small badge on a Google Play plan card with an offer: how much less each period of the offer costs than the plan's own price, in percent, worked out from Google Play's two prices. Keep it short.
  ///
  /// In en, this message translates to:
  /// **'Save {percent}%'**
  String premiumOfferSave(int percent);

  /// On a plan chip of the Premium screen, under the plan's length in large digits: the unit only, such as 'months' under '3'. {count} is the number of months, from Google Play's billing period (a yearly plan counts as 12). The number itself is drawn above this word, so do not put {count} in the text. Keep it to one short word: the chip is about 76 dp wide.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{month} other{months}}'**
  String premiumTermMonths(int count);

  /// As premiumTermMonths, when Google Play gives no billing period and the backend gives the plan's length in days. The unit only: the number is drawn above it, so do not put {count} in the text.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{day} other{days}}'**
  String premiumTermDays(int count);

  /// How much less the first period of a Google Play offer costs than the plan's own price, worked out from Google Play's two prices and rounded down. Shown on a small tab on a plan chip and as a large badge on the Premium screen. Write the percent sign the way your language writes it (for example with a space, or before the number); the app adds none. Keep it short: the tab is about 76 dp wide.
  ///
  /// In en, this message translates to:
  /// **'{percent}% off'**
  String premiumOfferPercentOff(int percent);

  /// Next to the offer's percent on the Premium screen, when the team has set an end date for the offer. {date} is that date in the app's language, such as 'Jan 15, 2027'. A plain date, never a countdown.
  ///
  /// In en, this message translates to:
  /// **'Offer ends {date}'**
  String premiumOfferEnds(String date);

  /// As premiumCostsMonths, for a plan that bills in days.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Premium costs {price} a day.} other{Premium costs {price} every {count} days.}}'**
  String premiumCostsDays(int count, String price);

  /// As premiumCostsMonths, for a plan that bills in weeks.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Premium costs {price} a week.} other{Premium costs {price} every {count} weeks.}}'**
  String premiumCostsWeeks(int count, String price);

  /// First line of the price panel on the Premium screen, in bold, when the plan has a first-period offer: the plan's own price, which Google Play charges every period after the offer, said plainly as the price of Premium. It means "Premium's price is {price} per period": not "from", not "only", not "regular price". Use the word for Premium the other Premium texts use. {price} is the plan's own price, as Google Play writes it. {count} is the plan's billing period in months, from Google Play.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Premium costs {price} a month.} other{Premium costs {price} every {count} months.}}'**
  String premiumCostsMonths(int count, String price);

  /// As premiumCostsMonths, for a plan that bills in years.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Premium costs {price} a year.} other{Premium costs {price} every {count} years.}}'**
  String premiumCostsYears(int count, String price);

  /// Next to a Google Play offer's low price on the Premium screen: the low price is for this first stretch only, and the plan's own price follows. Say "first" in words, so it never reads as the plan's own length ("only 1 year" would read as a one-year plan). {count} is the offer's length in days, from Google Play.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{First day only} other{First {count} days only}}'**
  String premiumOfferOnlyDays(int count);

  /// As premiumOfferOnlyDays, for an offer that counts in weeks.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{First week only} other{First {count} weeks only}}'**
  String premiumOfferOnlyWeeks(int count);

  /// As premiumOfferOnlyDays, for an offer that counts in months.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{First month only} other{First {count} months only}}'**
  String premiumOfferOnlyMonths(int count);

  /// As premiumOfferOnlyDays, for an offer that counts in years.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{First year only} other{First {count} years only}}'**
  String premiumOfferOnlyYears(int count);

  /// Under the price of a plan longer than one month, smaller: what the price comes to for each month. {price} is worked out from Google Play's price, rounded up, and written the way Google Play writes prices in that currency.
  ///
  /// In en, this message translates to:
  /// **'{price} per month'**
  String premiumPerMonth(String price);

  /// A small tag next to premiumPerMonth, on the one plan whose own price costs the least for each month of all the plans shown. Keep it short.
  ///
  /// In en, this message translates to:
  /// **'Lowest price per month'**
  String get premiumLowestPerMonth;

  /// A badge on a plan longer than one month that has no offer: how much less it costs for each month than the monthly plan, both at Google Play's prices on sale today, rounded down. Write the percent sign the way your language writes it; the app adds none.
  ///
  /// In en, this message translates to:
  /// **'{percent}% less than paying monthly'**
  String premiumLessThanMonthly(int percent);

  /// First row of a two-row timeline on the Premium screen: the stretch of a Google Play offer at its low price, with that price at the end of the row. {count} is the offer's length in days, from Google Play.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{First day} other{First {count} days}}'**
  String premiumStepFirstDays(int count);

  /// As premiumStepFirstDays, for an offer that counts in weeks.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{First week} other{First {count} weeks}}'**
  String premiumStepFirstWeeks(int count);

  /// As premiumStepFirstDays, for an offer that counts in months.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{First month} other{First {count} months}}'**
  String premiumStepFirstMonths(int count);

  /// As premiumStepFirstDays, for an offer that counts in years.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{First year} other{First {count} years}}'**
  String premiumStepFirstYears(int count);

  /// Second row of the timeline under premiumStepFirstMonths: after the offer, Google Play charges the plan's own price this often, with that price at the end of the row. {count} is the plan's billing period in months, from Google Play.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{After that, every month} other{After that, every {count} months}}'**
  String premiumStepAfterMonths(int count);

  /// As premiumStepAfterMonths, for a plan that bills in years.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{After that, every year} other{After that, every {count} years}}'**
  String premiumStepAfterYears(int count);

  /// Small line under premiumStepAfterMonths: the plan's own price repeats until the user cancels the subscription.
  ///
  /// In en, this message translates to:
  /// **'Until you cancel'**
  String get premiumStepUntilCancel;

  /// The one Buy button of the Premium screen, for the plan picked above it. {count} is the plan's length in months, from Google Play (a yearly plan counts as 12). {price} is what Google Play charges today, as Google Play writes it. It may take two lines.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Buy {count} month for {price}} other{Buy {count} months for {price}}}'**
  String premiumBuyTerm(int count, String price);

  /// The Buy button when Google Play gives no length for the plan. {price} is what Google Play charges today, as Google Play writes it.
  ///
  /// In en, this message translates to:
  /// **'Buy for {price}'**
  String premiumBuyFor(String price);

  /// The Buy button when Google Play gives the first stretch of the plan for free. The line under the button says what Google Play charges after it.
  ///
  /// In en, this message translates to:
  /// **'Start free trial'**
  String get premiumBuyFreeTrial;

  /// Line under the Buy button when the plan has an offer: what Google Play charges once the offer is over, how often, and that the plan renews automatically. Google Play's subscriptions policy asks for the words about renewing automatically, next to the price: keep them. Two sentences: premiumCancelAnytime follows them. {price} is the plan's own price, as Google Play writes it. {count} is the plan's billing period in months, from Google Play.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Then {price} every month. Renews automatically.} other{Then {price} every {count} months. Renews automatically.}}'**
  String premiumThenRenewsMonths(int count, String price);

  /// As premiumThenRenewsMonths, for a plan that bills in years.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Then {price} every year. Renews automatically.} other{Then {price} every {count} years. Renews automatically.}}'**
  String premiumThenRenewsYears(int count, String price);

  /// Line under the Buy button when the plan has no offer: how often Google Play charges the plan again. A sentence: premiumCancelAnytime follows it. {count} is the plan's billing period in months, from Google Play.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Renews every month.} other{Renews every {count} months.}}'**
  String premiumBarRenewsMonths(int count);

  /// As premiumBarRenewsMonths, for a plan that bills in years.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Renews every year.} other{Renews every {count} years.}}'**
  String premiumBarRenewsYears(int count);

  /// Last sentence of the line under the Buy button, after premiumThenRenewsMonths or premiumBarRenewsMonths.
  ///
  /// In en, this message translates to:
  /// **'Cancel anytime in Google Play.'**
  String get premiumCancelAnytime;

  /// In the Buy button while the app waits for Google Play's prices. A spinner is shown next to it.
  ///
  /// In en, this message translates to:
  /// **'Loading prices'**
  String get premiumLoadingPrices;

  /// Under the Google Play plans: how to cancel, and what happens after. Names no number.
  ///
  /// In en, this message translates to:
  /// **'You can cancel anytime in Google Play. Premium stays on until the end of the time you paid for.'**
  String get premiumPlayCancelNote;

  /// Button that opens Google Play's page for managing or cancelling the subscription.
  ///
  /// In en, this message translates to:
  /// **'Manage or cancel subscription'**
  String get premiumManageSubscription;

  /// In place of the Buy button on the Google Play plan this phone already subscribes to.
  ///
  /// In en, this message translates to:
  /// **'Current plan'**
  String get premiumCurrentPlan;

  /// Under the Google Play plans when this phone already has a Google Play subscription, so another plan of it is not sold here.
  ///
  /// In en, this message translates to:
  /// **'You already have a Google Play subscription. Manage or cancel it in Google Play.'**
  String get premiumPlaySubscribed;

  /// Heading above the Google Play plans a subscriber may change to, when the team offers them a price for the change. The chips, the price panel and Buy follow it.
  ///
  /// In en, this message translates to:
  /// **'Change your plan'**
  String get premiumChangeTitle;

  /// Under those plans: Buy changes the Google Play subscription the person has now to the plan picked, and Google Play's own sheet shows the price and the start before they confirm. Names no number.
  ///
  /// In en, this message translates to:
  /// **'Google Play changes your subscription to the plan you pick. It shows the price and when it starts before you confirm.'**
  String get premiumChangeNote;

  /// After Buy, when Google Play took the plan change and starts the new plan at the next renewal of the one that runs now.
  ///
  /// In en, this message translates to:
  /// **'Done. Your new plan starts when your current one renews.'**
  String get premiumPlayChangeLater;

  /// On the Premium page of a Google Play subscriber, while a plan change Google Play took waits to start at the next renewal of the plan that runs now. Shown in place of the plans to change to, also after the app was closed and opened again.
  ///
  /// In en, this message translates to:
  /// **'Your new plan starts when your current one renews.'**
  String get premiumPlayChangeWaiting;

  /// No description provided for @premiumEnterCode.
  ///
  /// In en, this message translates to:
  /// **'Enter a code'**
  String get premiumEnterCode;

  /// The pill at the start of the home screen's top bar, on a device without Premium that can enter a key but is offered nothing to buy (for example the APK from the Telegram channel, Windows or macOS). A tap opens the box for a Premium key or a gift code. Keep it to two or three short words: it shares the bar with the language, bell and Settings buttons. Name no price and no way to pay.
  ///
  /// In en, this message translates to:
  /// **'Premium key'**
  String get premiumKeyChip;

  /// On the Premium screen of a copy of the app that was not installed from Google Play, where Google Play cannot sell. Names no other way to pay: no Telegram, Stars, crypto or website.
  ///
  /// In en, this message translates to:
  /// **'To buy through Google Play, you need the Google Play version of Fortiva.'**
  String get premiumNeedsPlayVersion;

  /// Button on the Premium screen of the Windows and Mac apps only. It opens the website's Premium page, which sells a Premium key. Never shown on Android or iOS.
  ///
  /// In en, this message translates to:
  /// **'Buy on the website'**
  String get premiumBuyOnWebsite;

  /// Under the premiumBuyOnWebsite button on the Windows and Mac apps: the website gives a key, which is entered on this screen with premiumEnterCode. Names no way to pay and no price.
  ///
  /// In en, this message translates to:
  /// **'Pay on our website to get a Premium key, then enter it here.'**
  String get premiumBuyOnWebsiteHint;

  /// No description provided for @premiumOff.
  ///
  /// In en, this message translates to:
  /// **'Premium is not on sale right now.'**
  String get premiumOff;

  /// No description provided for @premiumLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load Premium. Check your connection and try again.'**
  String get premiumLoadFailed;

  /// No description provided for @premiumRetry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get premiumRetry;

  /// No description provided for @redeemTitle.
  ///
  /// In en, this message translates to:
  /// **'Enter a code'**
  String get redeemTitle;

  /// Under the title of the code dialog. A key is what a Premium purchase outside Google Play gives; a gift code adds data.
  ///
  /// In en, this message translates to:
  /// **'A Premium key or a gift code'**
  String get redeemSubtitle;

  /// No description provided for @redeemHint.
  ///
  /// In en, this message translates to:
  /// **'Code'**
  String get redeemHint;

  /// No description provided for @redeemApply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get redeemApply;

  /// No description provided for @redeemCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get redeemCancel;

  /// No description provided for @redeemInvalid.
  ///
  /// In en, this message translates to:
  /// **'That does not look like a code. Check it and try again.'**
  String get redeemInvalid;

  /// No description provided for @redeemUnknown.
  ///
  /// In en, this message translates to:
  /// **'We do not know this code. Check it and try again.'**
  String get redeemUnknown;

  /// No description provided for @redeemExpired.
  ///
  /// In en, this message translates to:
  /// **'This code has expired.'**
  String get redeemExpired;

  /// No description provided for @redeemRevoked.
  ///
  /// In en, this message translates to:
  /// **'This code is no longer valid.'**
  String get redeemRevoked;

  /// No description provided for @redeemMovedTooOften.
  ///
  /// In en, this message translates to:
  /// **'This key has moved between phones too often lately. Try again later.'**
  String get redeemMovedTooOften;

  /// Shown when a Premium key is entered on one device more than it works on (reason devices_full). A key for several devices stays on the devices it was first entered on and never moves by itself; only the team frees the place of a lost or replaced device. «Support» is the name of the in-app chat screen (supportTitle): use that word exactly. Say device, not phone: a TV or a computer counts too.
  ///
  /// In en, this message translates to:
  /// **'This key is already on all the devices it works on. If one of them is lost or replaced, write to «Support» and we will free its place.'**
  String get redeemDevicesFull;

  /// No description provided for @redeemExhausted.
  ///
  /// In en, this message translates to:
  /// **'This code has been used up.'**
  String get redeemExhausted;

  /// No description provided for @redeemAlreadyUsed.
  ///
  /// In en, this message translates to:
  /// **'This phone has already used this code.'**
  String get redeemAlreadyUsed;

  /// No description provided for @redeemUnmetered.
  ///
  /// In en, this message translates to:
  /// **'This phone already has unlimited data, so it does not need this code.'**
  String get redeemUnmetered;

  /// No description provided for @redeemRateLimited.
  ///
  /// In en, this message translates to:
  /// **'Too many tries. Wait a little and try again.'**
  String get redeemRateLimited;

  /// No description provided for @redeemUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This is not available right now. Try again later.'**
  String get redeemUnavailable;

  /// No description provided for @redeemNetwork.
  ///
  /// In en, this message translates to:
  /// **'Could not reach the server. Check your connection and try again.'**
  String get redeemNetwork;

  /// No description provided for @redeemFailed.
  ///
  /// In en, this message translates to:
  /// **'That code did not work. Check it and try again.'**
  String get redeemFailed;

  /// No description provided for @redeemMoved.
  ///
  /// In en, this message translates to:
  /// **'Premium moved to this phone.'**
  String get redeemMoved;

  /// After a gift code worked. {amount} is the data it added, such as a size with its unit.
  ///
  /// In en, this message translates to:
  /// **'Code accepted. {amount} of extra data added.'**
  String redeemPromo(String amount);

  /// After a gift code worked, when the backend did not say how much it added. Names no number.
  ///
  /// In en, this message translates to:
  /// **'Code accepted. Extra data added.'**
  String get redeemPromoNoAmount;

  /// Title over a QR code a TV shows for a link it cannot open, such as Telegram or a website. The user scans it with their phone.
  ///
  /// In en, this message translates to:
  /// **'Open on your phone'**
  String get tvScanTitle;

  /// Under that title: how to open the link on a phone.
  ///
  /// In en, this message translates to:
  /// **'Point your phone\'s camera at this code.'**
  String get tvScanBody;

  /// Tooltip of the refresh button a list shows on a TV, where it cannot be pulled down to refresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get refresh;

  /// Closes an offer of Premium without buying. Short.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get premiumNotNow;

  /// Title of the sheet that opens when the user taps Connect after the daily data is used up.
  ///
  /// In en, this message translates to:
  /// **'Today\'s data is used up'**
  String get premiumLimitSheetTitle;

  /// First row of that sheet: the free way back, waiting until the daily data resets. The reset time is shown under it.
  ///
  /// In en, this message translates to:
  /// **'Wait for the reset'**
  String get premiumLimitWait;

  /// Row of that sheet that opens the invite screen. Names no amount.
  ///
  /// In en, this message translates to:
  /// **'Invite friends for more data'**
  String get premiumLimitInvite;

  /// Limit sheet, under today's rule: what the next confirmed friend adds a day, once they have used the VPN on that many different days (days), and that it does not add to today's data. Shown under the tree rule too, so the same word rules apply. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income, pay or that the bonus stays.
  ///
  /// In en, this message translates to:
  /// **'Your next friend adds {amount} a day once they have used Fortiva on {days, plural, one{{days} day} other{{days} different days}}. It does not add to today\'s data.'**
  String premiumLimitInviteNext(String amount, int days);

  /// Limit sheet, under today's rule, when the backend sends no day count. Names no number of days. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income, pay or that the bonus stays.
  ///
  /// In en, this message translates to:
  /// **'Your next friend adds {amount} a day once they have used Fortiva for a while. It does not add to today\'s data.'**
  String premiumLimitInviteNextNoDays(String amount);

  /// Limit sheet, when no amount is known: friends add to the daily data once they start using the app, and not to today's data. Names no number. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income, pay or that the bonus stays.
  ///
  /// In en, this message translates to:
  /// **'Friends you invite add to your daily data once they start using Fortiva. It does not add to today\'s data.'**
  String get premiumLimitInviteNoAmount;

  /// Limit sheet and the last step of the invite tree introduction: invites already add the most data they can, so a further invite adds none. Talk about friends, slots, pairs and data. Never use a word for level, tier or rank, never say people are under or below the user, and never say earn, income, pay or that the bonus stays.
  ///
  /// In en, this message translates to:
  /// **'Your invites already add the most data they can.'**
  String get premiumLimitInvitesFull;

  /// Limit sheet: the link that opens the invite screen. Short.
  ///
  /// In en, this message translates to:
  /// **'See your invites'**
  String get premiumLimitSeeInvites;

  /// Limit sheet: the Share button's label after a share, because a pair needs two friends. Short.
  ///
  /// In en, this message translates to:
  /// **'Share with another friend'**
  String get premiumLimitShareAgain;

  /// A button on the sheet that opens when the day's data is used up. It opens the box for a Premium key, for someone who already has one. Said by the user, in the first person. Name no price and no way to pay: it is not an offer to buy.
  ///
  /// In en, this message translates to:
  /// **'I have a Premium key'**
  String get premiumLimitHaveKey;

  /// Under Get unlimited on that sheet: what Premium gives. Never says faster.
  ///
  /// In en, this message translates to:
  /// **'Premium has no daily limit.'**
  String get premiumNoDailyLimit;

  /// Title of a quiet card on the home screen offering Premium, shown only while the connection works.
  ///
  /// In en, this message translates to:
  /// **'Want no daily limit?'**
  String get premiumCalmTitle;

  /// Body of that card. Says the free plan does not change.
  ///
  /// In en, this message translates to:
  /// **'Premium gives you unlimited data. Your free plan stays as it is.'**
  String get premiumCalmBody;

  /// Title of a card on My servers, shown once invites can add no more daily data, so the phone has the most free data there is.
  ///
  /// In en, this message translates to:
  /// **'The next step is Premium'**
  String get premiumNextStepTitle;

  /// Body of that card. Names no amount.
  ///
  /// In en, this message translates to:
  /// **'You already have the most free data. Premium has no daily limit.'**
  String get premiumNextStepBody;

  /// Small tag on a location only Premium can use, in the list of servers. Same word as the Premium name.
  ///
  /// In en, this message translates to:
  /// **'Premium'**
  String get premiumLockedTag;

  /// Title of the sheet opened from a locked location. {place} is a city name.
  ///
  /// In en, this message translates to:
  /// **'Unlock {place} with Premium'**
  String premiumLockedTitle(String place);

  /// Body of that sheet. Says the free servers do not change.
  ///
  /// In en, this message translates to:
  /// **'This location is for Premium. Your free servers stay the same.'**
  String get premiumLockedBody;

  /// Headline of the Premium screen when the user came from the daily limit.
  ///
  /// In en, this message translates to:
  /// **'No daily limit'**
  String get premiumHeadlineLimit;

  /// Headline of the Premium screen when the user came from a locked location. {place} is a city name.
  ///
  /// In en, this message translates to:
  /// **'Unlock {place} with Premium'**
  String premiumHeadlineLocked(String place);

  /// Line under the plans on the Premium screen, as Google Play asks: the free plan still works without buying.
  ///
  /// In en, this message translates to:
  /// **'The free plan keeps working without Premium.'**
  String get premiumFreeStays;

  /// Reminder on the home screen before Premium that does not renew by itself ends. {date} is the end date, already formatted for the language.
  ///
  /// In en, this message translates to:
  /// **'Premium ends on {date}'**
  String premiumEndsOn(String date);

  /// Under that reminder, only in the build that sells keys, where renewing adds the new time after the current end, so nothing paid is lost.
  ///
  /// In en, this message translates to:
  /// **'Renew to keep unlimited data. Renewing adds time to your current end date.'**
  String get premiumRenewBody;

  /// Note on the home screen after Premium ended. {date} is the end date, already formatted for the language.
  ///
  /// In en, this message translates to:
  /// **'Premium ended on {date}. Your free plan is back.'**
  String premiumEndedOn(String date);

  /// Button that opens the Premium screen to buy more time. Short.
  ///
  /// In en, this message translates to:
  /// **'Renew'**
  String get premiumRenew;

  /// Name of the Android notification channel for messages from the Fortiva team, shown in the system notification settings. Short.
  ///
  /// In en, this message translates to:
  /// **'Messages from Fortiva'**
  String get noticeChannelName;

  /// Description of that notification channel, shown under its name in the system notification settings.
  ///
  /// In en, this message translates to:
  /// **'News and messages from the Fortiva team'**
  String get noticeChannelDescription;

  /// Title of the Settings row about notifications for messages from the Fortiva team. Short.
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get noticesSettingTitle;

  /// Under that row while notifications are allowed.
  ///
  /// In en, this message translates to:
  /// **'On. Messages from the Fortiva team can reach you even when the app is closed.'**
  String get noticesSettingOn;

  /// Under that row while notifications are not allowed. Tapping the row turns them on.
  ///
  /// In en, this message translates to:
  /// **'Off. Turn them on to get messages from the Fortiva team even when the app is closed.'**
  String get noticesSettingOff;

  /// A short card at the top of the Messages screen while notifications are off.
  ///
  /// In en, this message translates to:
  /// **'Turn on notifications to get messages from the Fortiva team even when the app is closed.'**
  String get noticesOffCard;

  /// Button on that card that turns notifications on. Short.
  ///
  /// In en, this message translates to:
  /// **'Turn on'**
  String get noticesTurnOn;

  /// A card on the Messages screen, shown only when something on the phone may stop messages arriving while the app is closed.
  ///
  /// In en, this message translates to:
  /// **'Your phone may hold back messages from the Fortiva team while the app is closed. Let Fortiva run in the background so they reach you.'**
  String get backgroundCard;

  /// Under that card: what to do on the system screen the button opens.
  ///
  /// In en, this message translates to:
  /// **'On the next screen, choose Fortiva (if it is not listed, show all apps). Then set its battery use to Unrestricted, or allow it to start and run in the background.'**
  String get backgroundHint;

  /// Button on that card that opens the phone's settings. Short.
  ///
  /// In en, this message translates to:
  /// **'Allow'**
  String get backgroundAllow;

  /// Button on that card that closes it for a while. Short.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get backgroundNotNow;

  /// Title of the Settings row that opens the phone's background settings. Short.
  ///
  /// In en, this message translates to:
  /// **'Messages while closed'**
  String get backgroundSettingTitle;

  /// Under that row.
  ///
  /// In en, this message translates to:
  /// **'Let Fortiva run in the background so messages reach you while the app is closed.'**
  String get backgroundSettingSubtitle;

  /// The same card when Data Saver is what holds messages back.
  ///
  /// In en, this message translates to:
  /// **'Data Saver on your phone may stop messages from the Fortiva team while the app is closed.'**
  String get backgroundCardData;

  /// Under that card: what to do on the Data Saver page the button opens.
  ///
  /// In en, this message translates to:
  /// **'On the next screen, turn on Unrestricted data.'**
  String get backgroundHintData;

  /// Title of the home screen card that shows how to turn on IPv6 for the SIM. Shown only on mobile data from operators the backend names, on phones with no IPv6 route. Short.
  ///
  /// In en, this message translates to:
  /// **'A steadier connection on this SIM'**
  String get apnGuideTitle;

  /// One sentence under that title. IPv6 is not translated.
  ///
  /// In en, this message translates to:
  /// **'Your phone is not using IPv6 on this SIM. Turning it on helps Fortiva stay connected.'**
  String get apnGuideBody;

  /// Button on that card that opens the steps. Short.
  ///
  /// In en, this message translates to:
  /// **'Show me how'**
  String get apnGuideShowMe;

  /// Button on that card that hides it for 14 days. Short.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get apnGuideNotNow;

  /// Title of the sheet with the steps. IPv6 is not translated.
  ///
  /// In en, this message translates to:
  /// **'Turn on IPv6 for this SIM'**
  String get apnGuideSheetTitle;

  /// Step 1. {button} is the label of the button at the bottom of the sheet (apnGuideOpenSettings). The path is the one on Samsung phones; use the names Samsung shows in the language.
  ///
  /// In en, this message translates to:
  /// **'Tap \"{button}\" (or go to Settings > Connections > Mobile networks > Access Point Names).'**
  String apnGuideStepOpen(String button);

  /// Step 2. {apn} is the access point the SIM uses, such as mcinet or mtnirancell, and is not translated.
  ///
  /// In en, this message translates to:
  /// **'Tap the access point in use ({apn}).'**
  String apnGuideStepAccessPoint(String apn);

  /// Step 2 when the app does not know the access point's name.
  ///
  /// In en, this message translates to:
  /// **'Tap the access point in use.'**
  String get apnGuideStepAccessPointAny;

  /// Step 3. APN protocol is the setting's name on the phone; IPv4/IPv6 is the value to pick and is not translated.
  ///
  /// In en, this message translates to:
  /// **'Tap \"APN protocol\" and choose \"IPv4/IPv6\".'**
  String get apnGuideStepProtocol;

  /// Step 4. On Samsung, Save is in the menu behind the three dots.
  ///
  /// In en, this message translates to:
  /// **'Save (on Samsung: the three-dot menu, then Save).'**
  String get apnGuideStepSave;

  /// Step 5.
  ///
  /// In en, this message translates to:
  /// **'Turn mobile data off and on again.'**
  String get apnGuideStepRestart;

  /// Reassurance under the steps: how to undo the change. IPv4 is not translated.
  ///
  /// In en, this message translates to:
  /// **'If mobile data stops working, set APN protocol back to IPv4.'**
  String get apnGuideUndo;

  /// Button that opens the phone's list of access points (APNs). APN is not translated.
  ///
  /// In en, this message translates to:
  /// **'Open APN settings'**
  String get apnGuideOpenSettings;

  /// Status line under the connect button while the app, on its own, looks for another server because the connected tunnel stopped carrying any data.
  ///
  /// In en, this message translates to:
  /// **'The connection stopped working. Finding another path.'**
  String get homeStallSearching;

  /// Status line under the connect button when the tunnel is up but the app found that no data gets through it.
  ///
  /// In en, this message translates to:
  /// **'Connected, but no data is getting through'**
  String get homeStalled;

  /// Settings row and screen title. The screen shows codes that a friend's phone can photograph, so a friend whose Fortiva cannot connect gets what it needs from this phone. Also named inside peerReceiveBody, so keep it short.
  ///
  /// In en, this message translates to:
  /// **'Help a friend connect'**
  String get peerShareTitle;

  /// Under that Settings row.
  ///
  /// In en, this message translates to:
  /// **'Pass what Fortiva needs to a friend\'s phone'**
  String get peerShareSubtitle;

  /// First text on that screen. Says what the user gets, never how it works.
  ///
  /// In en, this message translates to:
  /// **'If a friend\'s Fortiva cannot connect, their phone can get what it needs from yours. This works without internet.'**
  String get peerShareBody;

  /// Under the first text, when there is something to pass on. {action} is the name of the other phone's button, peerReceiveTitle, already translated.
  ///
  /// In en, this message translates to:
  /// **'In Fortiva on their phone, open Settings and tap {action}. Then show them these codes one at a time, or send this to them.'**
  String peerShareSteps(String action);

  /// Under a spinner while the screen gets the newest copy before showing the codes.
  ///
  /// In en, this message translates to:
  /// **'Getting the newest copy'**
  String get peerShareLoading;

  /// Shown instead of the codes when this phone has nothing recent enough to pass on, even after trying to get a newer copy. The user may already be connected, so never tell them to connect.
  ///
  /// In en, this message translates to:
  /// **'This phone has nothing recent to pass on. Try again later.'**
  String get peerShareNothing;

  /// Under the code on screen, when there are several. Digits are filled in by the app.
  ///
  /// In en, this message translates to:
  /// **'Code {current} of {total}'**
  String peerShareCodeOf(int current, int total);

  /// Button that shows the previous code. Short.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get peerSharePrevious;

  /// Button that shows the next code. Short.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get peerShareNext;

  /// Button that copies what the friend needs, to paste into a message. Short.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get peerShareCopy;

  /// Button that opens the phone's share sheet (Quick Share, Bluetooth, messengers) to send it to the friend. Short.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get peerShareSend;

  /// Short note after Copy.
  ///
  /// In en, this message translates to:
  /// **'Copied. Paste it in a message to your friend.'**
  String get peerShareCopied;

  /// Settings row, screen title, and the button under the home screen's offer. Opens the screen where this phone takes what it needs from a friend's phone. Also named inside peerShareSteps, so keep it short.
  ///
  /// In en, this message translates to:
  /// **'Get help from a friend'**
  String get peerReceiveTitle;

  /// Under that Settings row.
  ///
  /// In en, this message translates to:
  /// **'When nothing else connects'**
  String get peerReceiveSubtitle;

  /// First text on that screen. {action} is the name of the friend's Settings row, peerShareTitle, already translated.
  ///
  /// In en, this message translates to:
  /// **'Ask a friend whose Fortiva connects to open Settings in Fortiva and tap {action}. Then get it from their phone in one of these ways.'**
  String peerReceiveBody(String action);

  /// First text on that screen in the iOS app, in place of peerReceiveBody. Two sentences, shown as two numbered steps. The friend needs Fortiva on an Android phone or on a computer, where the friend's Settings row is. {action} is the name of that row, peerShareTitle, already translated. The iOS screen has one button, peerReceivePaste, so the second step says how the text gets here: the friend taps {copy}, the name of the friend's button peerShareCopy, already translated, and sends the text in a message.
  ///
  /// In en, this message translates to:
  /// **'Ask a friend who has Fortiva on Android or a computer to open Settings in Fortiva and tap {action}. Then ask them to tap {copy} and send you the text in a message, and paste it here when it arrives.'**
  String peerReceiveBodyIos(String action, String copy);

  /// Button that opens the phone's camera app to take a photo of the code on the friend's screen.
  ///
  /// In en, this message translates to:
  /// **'Photograph their codes'**
  String get peerReceivePhotograph;

  /// The same button once some codes are read and more are needed.
  ///
  /// In en, this message translates to:
  /// **'Photograph the next code'**
  String get peerReceivePhotographNext;

  /// Under that button while codes are being read. Digits are filled in by the app.
  ///
  /// In en, this message translates to:
  /// **'{have} of {total} codes read'**
  String peerReceiveProgress(int have, int total);

  /// Button that opens the file picker, for a file the friend sent by Quick Share, Bluetooth or a messenger.
  ///
  /// In en, this message translates to:
  /// **'Open a file they sent'**
  String get peerReceiveFile;

  /// Button that reads what the user copied from a message the friend sent.
  ///
  /// In en, this message translates to:
  /// **'Paste what they sent'**
  String get peerReceivePaste;

  /// After a photo in which no code could be read.
  ///
  /// In en, this message translates to:
  /// **'No code found in that photo. Hold the phone closer, with the whole code in view.'**
  String get peerReceiveNoCode;

  /// After a photo, file or paste that is not something Fortiva can use, or is incomplete.
  ///
  /// In en, this message translates to:
  /// **'Fortiva cannot use that. Ask your friend to send it again.'**
  String get peerReceiveRefused;

  /// After a photo, file or paste of something this phone already has.
  ///
  /// In en, this message translates to:
  /// **'You already have this, or something newer. Try connecting again, or ask another friend.'**
  String get peerReceiveNotNewer;

  /// Short note after it worked. The screen closes and the user is back where the connect button is.
  ///
  /// In en, this message translates to:
  /// **'Done. Tap the button to connect.'**
  String get peerReceiveTaken;

  /// When the phone has no camera app or no file picker to open.
  ///
  /// In en, this message translates to:
  /// **'This phone cannot do that. Try another way.'**
  String get peerReceiveUnavailable;

  /// After Paste when nothing was copied.
  ///
  /// In en, this message translates to:
  /// **'Nothing copied yet. Copy what your friend sent, then tap here again.'**
  String get peerReceiveNothingToPaste;

  /// Note on the home screen when connecting failed and the app could not get anything newer by itself. The button under it is peerReceiveTitle.
  ///
  /// In en, this message translates to:
  /// **'Still cannot connect? A friend whose Fortiva works can help from their phone.'**
  String get peerOfferBody;

  /// Note on the home screen in the iOS app, in place of peerOfferBody. The iOS app cannot help a friend connect, so the friend needs Fortiva on an Android phone or on a computer. Use the words of peerReceiveBodyIos for Android and a computer. The button under it is peerReceiveTitle.
  ///
  /// In en, this message translates to:
  /// **'Still cannot connect? A friend who has Fortiva on Android or a computer can help.'**
  String get peerOfferBodyIos;

  /// After a photo of a code this phone has already read.
  ///
  /// In en, this message translates to:
  /// **'You already have this code. Ask your friend to show the next one.'**
  String get peerReceiveAgain;

  /// After Paste when the copied text is not something Fortiva can use.
  ///
  /// In en, this message translates to:
  /// **'What you copied is not from Fortiva. Copy your friend\'s whole message, then try again.'**
  String get peerReceivePasteNotOurs;

  /// When the camera app said it took a photo but gave none back. {action} is the name of the Open a file button (peerReceiveFile), already translated.
  ///
  /// In en, this message translates to:
  /// **'The camera did not hand the photo back. Take the photo with the camera app, then tap {action}.'**
  String peerReceiveNoPhoto(String action);

  /// Small hint under the Open a file button.
  ///
  /// In en, this message translates to:
  /// **'A file from a messenger may need to be saved to Downloads first.'**
  String get peerReceiveFileHint;

  /// Home status line while the app dials the backup network by itself, after our servers and the community links did not connect. Do not name the network.
  ///
  /// In en, this message translates to:
  /// **'Nothing else connected. Trying a backup network now.'**
  String get homeTryingBackup;

  /// Home status line while connected through the backup network, in place of statusConnected.
  ///
  /// In en, this message translates to:
  /// **'Connected through a backup network'**
  String get homeConnectedBackup;

  /// Heading of the home server card while connected through the backup network. In capitals, like yourServer and communityServer.
  ///
  /// In en, this message translates to:
  /// **'BACKUP NETWORK'**
  String get backupNetwork;

  /// What the checklist row and the session history call the backup network.
  ///
  /// In en, this message translates to:
  /// **'Backup network'**
  String get backupNetworkTitle;

  /// Caption of the home server card while connected through the backup network.
  ///
  /// In en, this message translates to:
  /// **'Used when nothing else connects. It can be slower than our servers.'**
  String get backupNetworkCaption;

  /// Place line of the home server card on the backup network when its country is not known.
  ///
  /// In en, this message translates to:
  /// **'Location picked automatically'**
  String get backupNetworkPlace;

  /// Button that starts the speed test.
  ///
  /// In en, this message translates to:
  /// **'Start test'**
  String get speedTestStart;

  /// Button that starts the speed test again after a result.
  ///
  /// In en, this message translates to:
  /// **'Test again'**
  String get speedTestAgain;

  /// Button label while the speed test runs.
  ///
  /// In en, this message translates to:
  /// **'Testing'**
  String get speedTestRunning;

  /// Line under the speed gauge before a test has run.
  ///
  /// In en, this message translates to:
  /// **'See how fast your connection is right now.'**
  String get speedTestIdle;

  /// Line under the speed gauge while the first step of the test runs.
  ///
  /// In en, this message translates to:
  /// **'Checking response time'**
  String get speedTestPhasePing;

  /// Line under the speed gauge while the download speed is measured.
  ///
  /// In en, this message translates to:
  /// **'Measuring download speed'**
  String get speedTestPhaseDownload;

  /// Line under the speed gauge while the upload speed is measured.
  ///
  /// In en, this message translates to:
  /// **'Measuring upload speed'**
  String get speedTestPhaseUpload;

  /// Line under the speed gauge once a result is shown.
  ///
  /// In en, this message translates to:
  /// **'Test finished'**
  String get speedTestDone;

  /// Line under the speed gauge when the test stopped without a result.
  ///
  /// In en, this message translates to:
  /// **'The test could not finish. Check your internet and try again.'**
  String get speedTestFailed;

  /// Unit of the speed numbers: megabits per second, short form.
  ///
  /// In en, this message translates to:
  /// **'Mbps'**
  String get speedTestUnit;

  /// Check my IP: heading over the address.
  ///
  /// In en, this message translates to:
  /// **'IP address'**
  String get ipAddressLabel;

  /// Check my IP: message after the address was copied.
  ///
  /// In en, this message translates to:
  /// **'Address copied'**
  String get ipCopied;

  /// Check my IP: label of the country and city row.
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get ipLocation;

  /// Check my IP: label of the internet provider row.
  ///
  /// In en, this message translates to:
  /// **'Internet provider'**
  String get ipProvider;

  /// Check my IP: label of the organization row.
  ///
  /// In en, this message translates to:
  /// **'Organization'**
  String get ipOrganization;

  /// Check my IP: label of the time zone row.
  ///
  /// In en, this message translates to:
  /// **'Time zone'**
  String get ipTimeZone;

  /// Check my IP: label of the map coordinates row.
  ///
  /// In en, this message translates to:
  /// **'Coordinates'**
  String get ipCoordinates;

  /// Check my IP: shown when the address could not be read.
  ///
  /// In en, this message translates to:
  /// **'Could not check your address'**
  String get ipCheckFailed;

  /// History: label of the average length of one connection.
  ///
  /// In en, this message translates to:
  /// **'Average connection'**
  String get historyAverage;

  /// History: heading over the chart of time connected on each of the most recent days. Not the calendar week: the chart ends today.
  ///
  /// In en, this message translates to:
  /// **'Recent days'**
  String get historyRecentDays;

  /// History: when a connection started, for yesterday. {time} is a clock time.
  ///
  /// In en, this message translates to:
  /// **'Yesterday at {time}'**
  String yesterdayAt(String time);

  /// History: when a connection started, for an earlier day. {date} is a date and {time} a clock time.
  ///
  /// In en, this message translates to:
  /// **'{date} at {time}'**
  String dateAt(String date, String time);

  /// A duration of seconds, short form, in the same style as supportDurationMinutes.
  ///
  /// In en, this message translates to:
  /// **'{seconds} s'**
  String durationSeconds(int seconds);

  /// Name of the first stage of the connect search: this device's own servers, run by Fortiva.
  ///
  /// In en, this message translates to:
  /// **'Fortiva servers'**
  String get stageOwn;

  /// Name of the second stage of the connect search: the community servers, in the app's usual name for them.
  ///
  /// In en, this message translates to:
  /// **'Community servers'**
  String get stageCommunity;

  /// Name of the second stage of the connect search in the iOS app, in place of stageCommunity: servers run by Fortiva and shared by everyone who uses the app. Write Fortiva as stageOwn does in this language. Also named inside stageNextTry and stageNextTryStarting, so it must read correctly there too.
  ///
  /// In en, this message translates to:
  /// **'Fortiva shared servers'**
  String get stageCommunityIos;

  /// Small line over the search: which stage runs now. n and total are already in the phone's digits. No percentage.
  ///
  /// In en, this message translates to:
  /// **'Stage {n} of {total}'**
  String stageProgress(int n, int total);

  /// Home status line while the app tries this device's own servers.
  ///
  /// In en, this message translates to:
  /// **'Trying Fortiva servers'**
  String get stageTryingOwn;

  /// Home status line while the app tries community servers, when our own servers were not tried first.
  ///
  /// In en, this message translates to:
  /// **'Trying community servers'**
  String get stageTryingCommunity;

  /// Home status line in the iOS app while it tries Fortiva's shared servers (stageCommunityIos), when this device's own servers were not tried first. In place of stageTryingCommunity.
  ///
  /// In en, this message translates to:
  /// **'Trying Fortiva shared servers'**
  String get stageTryingCommunityIos;

  /// Home status line once our own servers did not connect and the app tries community servers. Do not name how they are blocked.
  ///
  /// In en, this message translates to:
  /// **'Fortiva servers did not connect here. Trying community servers.'**
  String get stageOwnFailedTryingCommunity;

  /// Home status line in the iOS app once this device's own servers did not connect and the app tries Fortiva's shared servers (stageCommunityIos). In place of stageOwnFailedTryingCommunity. "Your servers" as in myServersTitle. Do not say why they did not connect.
  ///
  /// In en, this message translates to:
  /// **'Your servers did not connect here. Trying Fortiva shared servers.'**
  String get stageOwnFailedTryingCommunityIos;

  /// Checklist row while the app dials the server that worked last time on this network, before any check. server is a place name.
  ///
  /// In en, this message translates to:
  /// **'Last server that worked: {server}'**
  String stageLastWorked(String server);

  /// One line for a finished stage of the search whose paths all read blocked. count is how many paths were tried.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{{count} path tried, blocked here} other{{count} paths tried, blocked here}}'**
  String stageTriedBlocked(int count);

  /// One line for a finished stage of the search where a path was open but nothing connected. count is how many paths were tried.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{{count} path tried, it did not connect} other{{count} paths tried, none connected}}'**
  String stageTriedFailed(int count);

  /// One line for a finished stage of the search that did not connect, when no path count is known.
  ///
  /// In en, this message translates to:
  /// **'Did not connect'**
  String get stageNotConnected;

  /// One line for the stage of the search that connected.
  ///
  /// In en, this message translates to:
  /// **'Connected here'**
  String get stageConnected;

  /// One line for a stage of the search that was not tried on this try.
  ///
  /// In en, this message translates to:
  /// **'Skipped this time'**
  String get stageSkipped;

  /// One line in the stage of the search that runs now, in place of the paths it has not checked yet when they do not all fit on screen. count is how many.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{{count} more path to check} other{{count} more paths to check}}'**
  String stageMoreToCheck(int count);

  /// While the app waits to try again by itself: when, and the stage it starts with. time is a countdown such as 0:42, stage a stage name.
  ///
  /// In en, this message translates to:
  /// **'Next try starts with {stage} in {time}'**
  String stageNextTry(String stage, String time);

  /// Second line under the status after about 15 seconds of searching. Says the search can take a while and that the power button stops it. No exact time.
  ///
  /// In en, this message translates to:
  /// **'This can take a minute or two. Tap the button to stop the search.'**
  String get searchSlowHint;

  /// Home status line for a moment after the user stopped a search with the power button.
  ///
  /// In en, this message translates to:
  /// **'Search stopped'**
  String get searchStopped;

  /// Home status line while connected through a community server, in place of statusConnected.
  ///
  /// In en, this message translates to:
  /// **'Connected through a community server'**
  String get homeConnectedCommunity;

  /// Row under the first stage of the search while the app asks for this device's own servers before its first try, on a phone that has none yet.
  ///
  /// In en, this message translates to:
  /// **'Getting your servers'**
  String get stageGettingServers;

  /// Small line over the search once the wait before the next try is over and that try is being made ready. stage is a stage name.
  ///
  /// In en, this message translates to:
  /// **'Starting the next try with {stage}'**
  String stageNextTryStarting(String stage);

  /// Error bar after a connect that Android's VPN permission request ended without an OK. The user may have chosen Cancel, or the phone closed the request. The bar's button (vpnPermissionTryAgain) starts the connect again. OK is the button of Android's own request: use the word Android shows on that button in this language.
  ///
  /// In en, this message translates to:
  /// **'Android did not get an OK for the VPN connection. Try again and choose OK when Android asks.'**
  String get vpnPermissionDenied;

  /// Error bar when another VPN app is set as Android's always-on VPN, so Android would not start this app's VPN. The bar's button opens Android's VPN settings (openVpnSettings). Name Android's switch the way killSwitchSteps names it in this language.
  ///
  /// In en, this message translates to:
  /// **'{app} is set as always-on VPN, so Android will not let another VPN start. Open VPN settings, turn off always-on for {app}, then try again.'**
  String vpnPermissionBlockedBy(String app);

  /// Error bar when Android closed its VPN permission request by itself and the app could not read which app, if any, is set as always-on VPN. The bar's button opens Android's VPN settings (openVpnSettings).
  ///
  /// In en, this message translates to:
  /// **'Android closed the VPN permission request. If another VPN app is set as always-on, turn that off in VPN settings, then try again.'**
  String get vpnPermissionBlocked;

  /// Error bar when the device did not show Android's VPN permission request at all. Seen on some TV boxes whose Android has no such request. The bar's button opens Android's VPN settings (openVpnSettings).
  ///
  /// In en, this message translates to:
  /// **'This device did not show the VPN permission request. If another VPN app is set as always-on, turn it off. Some TV boxes do not allow VPN apps at all.'**
  String get vpnPermissionUnavailable;

  /// Error bar when Android gave the VPN permission but the connect did not go on after it. Another try connects. The bar's button (vpnPermissionTryAgain) starts the connect again.
  ///
  /// In en, this message translates to:
  /// **'Android allowed the VPN connection. Try again to connect.'**
  String get vpnPermissionGrantedNoLink;

  /// Button on the error bar of vpnPermissionDenied and vpnPermissionGrantedNoLink. Starts the same connect as the Connect button. Short.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get vpnPermissionTryAgain;

  /// Windows and macOS only: a line in the menu of the app's icon in the notification area (Windows) or the menu bar (Mac). Shows the app's window again after it was closed. Fortiva VPN is the app's name: keep it exactly so, in Latin letters. Short, in the form this language uses for menu commands.
  ///
  /// In en, this message translates to:
  /// **'Open Fortiva VPN'**
  String get trayOpen;

  /// Windows and macOS only: the last line in the menu of the app's icon in the notification area (Windows) or the menu bar (Mac). Takes the VPN connection down and ends the app. Fortiva VPN is the app's name: keep it exactly so, in Latin letters. Use the word this language's Windows and macOS use for ending an app (macOS: Quit).
  ///
  /// In en, this message translates to:
  /// **'Quit Fortiva VPN'**
  String get trayQuit;

  /// Windows and macOS only: the text of a notification shown once, the first time the person closes the app's window. The app keeps running in the notification area (Windows) or the menu bar (Mac), and its icon there opens the window again, takes the VPN connection down, or ends the app. Fortiva VPN is the app's name: keep it exactly so, in Latin letters.
  ///
  /// In en, this message translates to:
  /// **'Fortiva VPN is still running. Use its icon to open it, disconnect or quit.'**
  String get trayStillRunning;

  /// Title of Home's gift card, shown during an event the team runs. The gift is extra data for each day of the event, added only when the user taps the card's button (eventGiftButton). Used when the backend sent no title in this language. Short.
  ///
  /// In en, this message translates to:
  /// **'A gift for you'**
  String get eventGiftTitle;

  /// Body of Home's gift card, under eventGiftTitle. Nothing is added before the tap. Used when the backend sent no body in this language. Never say the data refills; daily data resets.
  ///
  /// In en, this message translates to:
  /// **'Get {amount} of extra data every day until {date}.'**
  String eventGiftBody(String amount, String date);

  /// The gift card's one button. A tap adds the gift for every day left in the event. Short.
  ///
  /// In en, this message translates to:
  /// **'Get your gift'**
  String get eventGiftButton;

  /// Line on Home after the gift was added, until the event ends. Used when the backend sent no such line in this language.
  ///
  /// In en, this message translates to:
  /// **'Gift added: {amount} of extra data a day until {date}.'**
  String eventGiftAdded(String amount, String date);

  /// One-line row on Home after the user closed the gift card without taking the gift. Its action (eventGiftGetIt) adds the gift. Short.
  ///
  /// In en, this message translates to:
  /// **'Your gift is waiting'**
  String get eventGiftWaiting;

  /// Action at the end of the eventGiftWaiting row. Adds the gift. One or two words.
  ///
  /// In en, this message translates to:
  /// **'Get it'**
  String get eventGiftGetIt;

  /// Shown on the gift card when the tap could not reach us or failed. The button stays, and another tap tries again.
  ///
  /// In en, this message translates to:
  /// **'The gift was not added. Try again.'**
  String get eventGiftTryAgain;

  /// Label of the gift card's close button, read by screen readers. Closing keeps a row on Home to take the gift later.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get eventGiftClose;

  /// Line under the daily data on Home and on the data card, while an event's gift adds to each day's data. Says how much of the day's data is the gift.
  ///
  /// In en, this message translates to:
  /// **'Includes a {amount} daily gift'**
  String eventGiftQuotaPart(String amount);

  /// A gift of Premium days as a length of time, in the words of the gift card. It stands inside eventGiftPremiumBody and eventGiftPremiumAdded and in the team's own sentences, so write it as it reads after a verb such as "get".
  ///
  /// In en, this message translates to:
  /// **'{days, plural, one{{days} day} other{{days} days}}'**
  String eventGiftDays(int days);

  /// Body of Home's gift card, under eventGiftTitle, on a device that already has Premium. The gift is more Premium days, which start when the Premium the user has now ends. Nothing is added before the tap (eventGiftButton). Used when the backend sent no body in this language. Name no price.
  ///
  /// In en, this message translates to:
  /// **'Get {days} of Premium, added after your current Premium ends. Take the gift by {date}.'**
  String eventGiftPremiumBody(String days, String date);

  /// Line on Home after a gift of Premium days was added, until the event ends. eventGiftPremiumUntil stands under it. Used when the backend sent no such line in this language.
  ///
  /// In en, this message translates to:
  /// **'Gift added: {days} of Premium.'**
  String eventGiftPremiumAdded(String days);

  /// Second line on Home after a gift of Premium days was added: when the user's Premium ends now, with the gift in it.
  ///
  /// In en, this message translates to:
  /// **'Your Premium now runs until {date}.'**
  String eventGiftPremiumUntil(String date);

  /// Title of the dialog that shows a creator's code's terms before the person applies it. {code} is the code in Latin letters, such as ALIHADI.
  ///
  /// In en, this message translates to:
  /// **'Code {code}'**
  String codeTermsTitle(String code);

  /// A line of a creator's code's terms: the extra free data each day and for how many days. {amount} is a size with its unit, such as 1 GB.
  ///
  /// In en, this message translates to:
  /// **'{days, plural, =1{{amount} more data a day, for 1 day} other{{amount} more data a day, for {days} days}}'**
  String codeGiftLine(String amount, int days);

  /// As codeGiftLine, when the backend did not say for how many days.
  ///
  /// In en, this message translates to:
  /// **'{amount} more data a day'**
  String codeGiftDaily(String amount);

  /// A line of a creator's code's terms: the discount on Premium. Write the percent sign the way your language writes it.
  ///
  /// In en, this message translates to:
  /// **'{percent}% off Premium'**
  String codeDiscountLine(int percent);

  /// As codeDiscountLine, with how many months the discount lasts.
  ///
  /// In en, this message translates to:
  /// **'{months, plural, =1{{percent}% off Premium for the first month} other{{percent}% off Premium for the first {months} months}}'**
  String codeDiscountMonths(int percent, int months);

  /// A line of a creator's code's terms: the last day to buy with the discount. {date} is a date.
  ///
  /// In en, this message translates to:
  /// **'Buy Premium by {date} to get the discount.'**
  String codeBuyBy(String date);

  /// A line of a creator's code's terms, under the discount: only someone who never had Premium gets it.
  ///
  /// In en, this message translates to:
  /// **'Only if you never had Premium.'**
  String get codeNewSubscribers;

  /// A creator's code's terms when it gives this device no extra data and no discount.
  ///
  /// In en, this message translates to:
  /// **'This code adds nothing on this device. Entering it supports its creator.'**
  String get codeNothingHere;

  /// A line of a creator's code's terms: the last day it can be entered. {date} is a date.
  ///
  /// In en, this message translates to:
  /// **'You can enter this code until {date}.'**
  String codeUntil(String date);

  /// A line of a creator's code's terms: a new version of the terms starts on {date}.
  ///
  /// In en, this message translates to:
  /// **'Its terms change on {date}.'**
  String codeTermsChange(String date);

  /// A creator's code can no longer be entered.
  ///
  /// In en, this message translates to:
  /// **'This code has ended.'**
  String get codeEnded;

  /// A creator's code is stopped for a while.
  ///
  /// In en, this message translates to:
  /// **'This code is paused. Try again later.'**
  String get codePaused;

  /// A creator's code can be entered only from a later date.
  ///
  /// In en, this message translates to:
  /// **'This code has not started yet.'**
  String get codeNotStarted;

  /// The person typed a creator's code this device already applied.
  ///
  /// In en, this message translates to:
  /// **'This device already uses this code.'**
  String get codeAlreadyUsed;

  /// A device can apply one creator's code only.
  ///
  /// In en, this message translates to:
  /// **'This device already uses another creator\'s code.'**
  String get codeOneOnly;

  /// A creator's code that only new installs may apply.
  ///
  /// In en, this message translates to:
  /// **'This code is only for people new to Fortiva.'**
  String get codeNotEligible;

  /// After a creator's code was applied, when it gave no extra data and no discount on this device.
  ///
  /// In en, this message translates to:
  /// **'Code applied.'**
  String get codeApplied;

  /// After a creator's code was applied. {amount} is a size with its unit, such as 1 GB. {date} is a date.
  ///
  /// In en, this message translates to:
  /// **'Code applied. {amount} more data a day until {date}.'**
  String codeAppliedGift(String amount, String date);

  /// After a creator's code was applied that gave a discount. {date} is the last day to buy with it.
  ///
  /// In en, this message translates to:
  /// **'Code applied. {percent}% off Premium until {date}.'**
  String codeAppliedDiscount(int percent, String date);

  /// Settings card and the title of the code box where only creators' codes can be entered. A creator is a person who makes videos or posts about the app.
  ///
  /// In en, this message translates to:
  /// **'Enter a creator\'s code'**
  String get creatorCodeEnter;

  /// Under creatorCodeEnter: where such a code comes from.
  ///
  /// In en, this message translates to:
  /// **'A code from a video or a post'**
  String get creatorCodeLine;

  /// Settings card title: the creator's code this device uses. {code} is the code in Latin letters.
  ///
  /// In en, this message translates to:
  /// **'Your code: {code}'**
  String yourCodeTitle(String code);

  /// Line on the Your code card: the extra data each day and when it ends.
  ///
  /// In en, this message translates to:
  /// **'{amount} more data a day until {date}'**
  String yourCodeGift(String amount, String date);

  /// Line on the Your code card: the discount and the last day to buy with it.
  ///
  /// In en, this message translates to:
  /// **'{percent}% off Premium until {date}'**
  String yourCodeDiscount(int percent, String date);

  /// Line on the Your code card when the code gives nothing more now.
  ///
  /// In en, this message translates to:
  /// **'You support this code\'s creator.'**
  String get yourCodeSupports;

  /// Starts the line under the Buy button when the price comes from a creator's code.
  ///
  /// In en, this message translates to:
  /// **'Price with your creator\'s code.'**
  String get codeOfferLine;

  /// Under the Buy button with a creator's code: the price after the first month, and for how many more months, before the plan's own price. {price} is Google Play's price.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Then {price} for 1 more month.} other{Then {price} every month for {count} more months.}}'**
  String codeOfferNextMonths(int count, String price);

  /// Starts the line under the Buy button on the Premium screen when a creator's code gave the person a discount, but Google Play does not sell that price to them, so the plan shows its usual price.
  ///
  /// In en, this message translates to:
  /// **'The price with your creator\'s code is not available here. This is the usual price.'**
  String get codeOfferNotHere;

  /// Starts the line under the Buy button on the Premium screen when a creator's code gave the person a discount that Google Play does not sell to them, and another offer of the team is shown in its place. It is the first sentence of codeOfferNotHere alone, because that offer is not the usual price.
  ///
  /// In en, this message translates to:
  /// **'The price with your creator\'s code is not available here.'**
  String get codeOfferNotHereDiscount;
}

class _SDelegate extends LocalizationsDelegate<S> {
  const _SDelegate();

  @override
  Future<S> load(Locale locale) {
    return SynchronousFuture<S>(lookupS(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>[
    'ar',
    'bn',
    'de',
    'en',
    'es',
    'fa',
    'fr',
    'hi',
    'id',
    'ja',
    'ko',
    'pt',
    'ru',
    'tr',
    'uk',
    'ur',
    'uz',
    'vi',
    'zh',
  ].contains(locale.languageCode);

  @override
  bool shouldReload(_SDelegate old) => false;
}

S lookupS(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'ar':
      return SAr();
    case 'bn':
      return SBn();
    case 'de':
      return SDe();
    case 'en':
      return SEn();
    case 'es':
      return SEs();
    case 'fa':
      return SFa();
    case 'fr':
      return SFr();
    case 'hi':
      return SHi();
    case 'id':
      return SId();
    case 'ja':
      return SJa();
    case 'ko':
      return SKo();
    case 'pt':
      return SPt();
    case 'ru':
      return SRu();
    case 'tr':
      return STr();
    case 'uk':
      return SUk();
    case 'ur':
      return SUr();
    case 'uz':
      return SUz();
    case 'vi':
      return SVi();
    case 'zh':
      return SZh();
  }

  throw FlutterError(
    'S.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
