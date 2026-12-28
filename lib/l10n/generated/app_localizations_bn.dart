// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Bengali Bangla (`bn`).
class SBn extends S {
  SBn([String locale = 'bn']) : super(locale);

  @override
  String get appTitle => 'Fortiva VPN';

  @override
  String get statusDisconnected => 'সংযুক্ত নয়';

  @override
  String get statusConnecting => 'সংযোগ হচ্ছে';

  @override
  String get statusConnected => 'সংযুক্ত';

  @override
  String get statusDisconnecting => 'সংযোগ বিচ্ছিন্ন হচ্ছে...';

  @override
  String get statusError => 'ত্রুটি';

  @override
  String get statusVerifying => 'যাচাই হচ্ছে...';

  @override
  String get disconnect => 'সংযোগ বিচ্ছিন্ন করুন';

  @override
  String get connectBtn => 'সংযোগ করুন';

  @override
  String get disconnectBtn => 'সংযোগ বিচ্ছিন্ন করুন';

  @override
  String get pleaseWait => 'অনুগ্রহ করে অপেক্ষা করুন';

  @override
  String get locationLabel => 'লোকেশন';

  @override
  String get selectServer => 'একটি লোকেশন বেছে নিন';

  @override
  String get serverLocation => 'লোকেশন';

  @override
  String placeCityCountry(String city, String country) {
    return '$city, $country';
  }

  @override
  String get searchServers => 'সার্ভার খুঁজুন';

  @override
  String get locationsTitle => 'লোকেশন';

  @override
  String get sortLatency => 'সাজান: পিং';

  @override
  String get sortAZ => 'সাজান: নাম';

  @override
  String get sortedByLatency => 'পিং অনুযায়ী সাজানো';

  @override
  String get sortedAZ => 'নাম অনুযায়ী সাজানো';

  @override
  String get pingAll => 'সব পরীক্ষা করুন';

  @override
  String get pinging => 'পিং করা হচ্ছে...';

  @override
  String get ping => 'পিং';

  @override
  String get stop => 'থামান';

  @override
  String get fastestServer => 'সবচেয়ে দ্রুত';

  @override
  String get timeout => 'সময় শেষ';

  @override
  String get tabCommunity => 'কমিউনিটি';

  @override
  String get tabFree => 'ফ্রি';

  @override
  String get tabPremium => 'প্রিমিয়াম';

  @override
  String get noCommunityServers => 'এখনও কোনো কমিউনিটি সার্ভার নেই';

  @override
  String get communityLoadFailed => 'এই তালিকাটি লোড করা যায়নি';

  @override
  String get communityRetry => 'আবার চেষ্টা করুন';

  @override
  String get officialTabExplainer =>
      'Fortiva এগুলো চালায় এবং আমরাই এগুলো সচল রাখি। অ্যাপের সব ব্যবহারকারী এগুলো একসাথে ব্যবহার করেন। এখান থেকে শুরু করুন।';

  @override
  String get communityTabExplainer =>
      'অন্যদের শেয়ার করা পাবলিক সার্ভার। এগুলোতে কোনো সমস্যা না-ও থাকতে পারে, তবে Fortiva এগুলো চালায় না। গতি আর চালু থাকা একেক সময় একেক রকম হয়।';

  @override
  String get noFreeServers => 'এখনও কোনো ফ্রি সার্ভার নেই';

  @override
  String get noPremiumServers => 'এখনও কোনো প্রিমিয়াম সার্ভার নেই';

  @override
  String noResultsFor(String query) {
    return '\"$query\" দিয়ে কিছু পাওয়া যায়নি';
  }

  @override
  String get proBadge => 'প্রিমিয়াম';

  @override
  String get freeBadge => 'ফ্রি';

  @override
  String get settings => 'সেটিংস';

  @override
  String get connection => 'নেটওয়ার্ক';

  @override
  String get dnsConfiguration => 'DNS';

  @override
  String get customDns => 'নিজের DNS সার্ভার ব্যবহার করুন';

  @override
  String get blockAdultTitle => 'প্রাপ্তবয়স্কদের কনটেন্ট ব্লক করুন';

  @override
  String get blockAdultSubtitle =>
      'Fortiva সংযুক্ত থাকার সময় পরিচিত প্রাপ্তবয়স্ক সাইটগুলো খুলবে না। এটি বদলালে Fortiva আবার সংযোগ করবে।';

  @override
  String get directCountryTitle => 'একটি দেশের সাইট VPN ছাড়া';

  @override
  String get directCountrySubtitle =>
      'আপনার বেছে নেওয়া দেশের সাইট ও ঠিকানা Fortiva দিয়ে নয়, সরাসরি খোলে। এগুলো দ্রুত লোড হয়, বিদেশ থেকে আসা ভিজিটর ফিরিয়ে দেয় এমন সাইটও কাজ করে, আর এগুলো আপনার দৈনিক ডেটা থেকে কাটে না। আপনার ইন্টারনেট প্রোভাইডার এই ভিজিটগুলো দেখতে পারে। বাকি সবকিছু Fortiva দিয়েই যায়।';

  @override
  String get directCountryOff => 'বন্ধ';

  @override
  String get directCountryOffDetail => 'সবকিছু Fortiva দিয়ে যায়';

  @override
  String get directCountryPickTitle => 'একটি দেশ বেছে নিন';

  @override
  String get directCountrySearch => 'দেশ খুঁজুন';

  @override
  String get directCountryDeviceRegion => 'এই ডিভাইসের অঞ্চল';

  @override
  String get directCountryNoMatch => 'কোনো দেশ মেলেনি';

  @override
  String get about => 'সম্পর্কে';

  @override
  String get privacyPolicy => 'গোপনীয়তা নীতি';

  @override
  String get contactUs => 'যোগাযোগ করুন';

  @override
  String get rateOnGooglePlay => 'Google Play-তে Fortiva-কে রেটিং দিন';

  @override
  String get website => 'ওয়েবসাইট';

  @override
  String get copyright => '© 2026 Fortiva';

  @override
  String get version => 'ভার্সন';

  @override
  String get language => 'ভাষা';

  @override
  String get languageSubtitle => 'অ্যাপের ভাষা';

  @override
  String get whatIsDns => 'DNS কী?';

  @override
  String get dnsExplanation =>
      'DNS ওয়েবসাইটের নামকে এমন ঠিকানায় বদলে দেয়, যেখানে আপনার ডিভাইস পৌঁছাতে পারে। অন্য DNS ব্যবহার করলে সাইট দ্রুত লোড হতে পারে, আর আপনার প্রোভাইডার যেসব সাইট ব্লক করে সেগুলোতে পৌঁছাতেও সাহায্য হতে পারে।';

  @override
  String get configuration => 'সেটিংস';

  @override
  String get primaryDns => 'প্রাথমিক DNS';

  @override
  String get primaryDnsHint => 'ডিফল্ট: 1.1.1.1';

  @override
  String get secondaryDns => 'দ্বিতীয় DNS (ঐচ্ছিক)';

  @override
  String get secondaryDnsHint => 'ডিফল্ট: 8.8.8.8';

  @override
  String get saveConfiguration => 'সংরক্ষণ করুন';

  @override
  String get dnsSaved => 'DNS সেটিংস সংরক্ষণ হয়েছে';

  @override
  String get invalidPrimaryDns => 'প্রাথমিক DNS ঠিকানাটি সঠিক নয়';

  @override
  String get invalidSecondaryDns => 'দ্বিতীয় DNS ঠিকানাটি সঠিক নয়';

  @override
  String get statistics => 'ইতিহাস';

  @override
  String get overview => 'সারসংক্ষেপ';

  @override
  String get connectionsLabel => 'সেশন';

  @override
  String get totalTime => 'সংযুক্ত থাকার সময়';

  @override
  String get dataUsage => 'ব্যবহৃত ডেটা';

  @override
  String get uploaded => 'আপলোড';

  @override
  String get downloaded => 'ডাউনলোড';

  @override
  String get total => 'মোট';

  @override
  String lastUpdated(String date) {
    return 'সর্বশেষ আপডেট: $date';
  }

  @override
  String today(String time) {
    return 'আজ $time';
  }

  @override
  String get yesterday => 'গতকাল';

  @override
  String daysAgo(int count) {
    return '$count দিন আগে';
  }

  @override
  String get noDataYet => 'কোনো সেশনের তথ্য নেই';

  @override
  String get connectToStart => 'হিসাব রাখা শুরু করতে সংযোগ করুন';

  @override
  String get errorConnectionFailed => 'সংযোগ করা যায়নি';

  @override
  String get errorServerNotWorking =>
      'এই লোকেশনটি কাজ করছে না। অন্য একটি চেষ্টা করুন।';

  @override
  String get errorServerNotForwarding =>
      'এই লোকেশন দিয়ে ট্রাফিক যাচ্ছে না। অন্য একটি চেষ্টা করুন।';

  @override
  String get errorUnexpected => 'অপ্রত্যাশিত ত্রুটি';

  @override
  String get errorDisconnectionFailed => 'সংযোগ বিচ্ছিন্ন করা যায়নি';

  @override
  String get errorFailedToRegister => 'ডিভাইস নিবন্ধন করা যায়নি';

  @override
  String get ipInformation => 'আমার IP দেখুন';

  @override
  String get connectionAnalytics => 'ইতিহাস';

  @override
  String get recentSessions => 'সাম্প্রতিক সংযোগ';

  @override
  String get speedTest => 'স্পিড টেস্ট';

  @override
  String get startTest => 'পরীক্ষা শুরু করুন';

  @override
  String get download => 'ডাউনলোড';

  @override
  String get upload => 'আপলোড';

  @override
  String get testingViaVpn => 'টানেল দিয়ে পরীক্ষা হচ্ছে';

  @override
  String get testingDirect => 'সরাসরি সংযোগ পরীক্ষা হচ্ছে';

  @override
  String get splitTunneling => 'রুট সেটিংস';

  @override
  String get splitTunnelingDescription =>
      'কোন ধরনের অ্যাপ টানেলের বাইরে থাকবে, তা বেছে নিন। বাদ দেওয়া অ্যাপগুলো আপনার সরাসরি নেটওয়ার্ক সংযোগ ব্যবহার করে।';

  @override
  String get enableSplitTunneling => 'রুট ভাগ করা চালু করুন';

  @override
  String get splitTunnelActive => 'বেছে নেওয়া অ্যাপগুলো টানেলের বাইরে';

  @override
  String get splitTunnelInactive => 'সব ট্রাফিক টানেল দিয়ে যায়';

  @override
  String get bypassVpnFor => 'যেগুলো টানেলের বাইরে থাকবে';

  @override
  String get tools => 'ডায়াগনস্টিকস';

  @override
  String get settingsGeneral => 'সাধারণ';

  @override
  String get shareDiagnosticsTitle => 'সংযোগের ডায়াগনস্টিক তথ্য শেয়ার করুন';

  @override
  String get shareDiagnosticsBody =>
      'যা পাঠায়: সংযোগের রিপোর্ট, আপনার মোবাইল অপারেটর ও দেশ, ফোনের মডেল ও Android ভার্সন, Google Play অনুযায়ী আপনি অ্যাপটি কোথায় পেয়েছেন, আমাদের বার্তা, প্রিমিয়াম অফার ও আমন্ত্রণ কার্ড আপনি দেখেছেন বা ট্যাপ করেছেন কি না, অ্যাপ কখন Google Play-এ রেটিং চেয়েছে, Google Play আপনার ফোনে প্রিমিয়াম বিক্রি করে কি না, এবং আপনি কেনার চেষ্টা করলে কী হয়েছে। এটি চালু থাকলে অ্যাপ ব্যাকগ্রাউন্ডে সার্ভারও পরীক্ষা করে, অন্যদের শেয়ার করা পাবলিক সার্ভারসহ। এটি বন্ধ করলে এই পরীক্ষাগুলো থেমে যায়। আপনি কোন পেজ খোলেন বা কী পাঠান, তা আমরা কখনও দেখি না।';

  @override
  String get shareDiagnosticsBodyIos =>
      'যা পাঠায়: সংযোগের রিপোর্ট, আপনার দেশ, ডিভাইসের মডেল ও সিস্টেম ভার্সন, এবং আমাদের বার্তা ও আমন্ত্রণ কার্ড আপনি দেখেছেন বা ট্যাপ করেছেন কি না। এটি চালু থাকলে অ্যাপ ব্যাকগ্রাউন্ডে সার্ভারও পরীক্ষা করে। এটি বন্ধ করলে এই পরীক্ষাগুলো থেমে যায়। আপনি কোন পেজ খোলেন বা কী পাঠান, তা আমরা কখনও দেখি না।';

  @override
  String get shareDiagnosticsBodyDesktop =>
      'যা পাঠায়: সংযোগের রিপোর্ট, আপনার দেশ, এবং আমাদের বার্তা, প্রিমিয়াম অফার ও আমন্ত্রণ কার্ড আপনি দেখেছেন বা ক্লিক করেছেন কি না। এটি চালু থাকলে অ্যাপ ব্যাকগ্রাউন্ডে সার্ভারও পরীক্ষা করে, অন্যদের শেয়ার করা পাবলিক সার্ভারসহ। এটি বন্ধ করলে এই পরীক্ষাগুলো থেমে যায়। আপনি কোন পেজ খোলেন বা কী পাঠান, তা আমরা কখনও দেখি না।';

  @override
  String get firstRunDataTitle => 'আপনার গোপনীয়তা';

  @override
  String get firstRunDataIntro => 'সেবা চালাতে আমরা যা সংগ্রহ করি:';

  @override
  String get firstRunDataDevice => 'এই ডিভাইসের একটি আইডি, আর অ্যাপের ভার্সন';

  @override
  String get firstRunDataPlace => 'আপনার ভাষা ও দেশ';

  @override
  String get firstRunDataUsage =>
      'আপনি কতটা ডেটা ব্যবহার করেন, আপনার দৈনিক ডেটার হিসাবের জন্য';

  @override
  String get firstRunDataTyped => 'সাপোর্টে আপনি যা লেখেন, আর যে কোড দেন';

  @override
  String get firstRunDataPurchases => 'অ্যাপে আপনার করা প্রিমিয়াম কেনাকাটা';

  @override
  String get firstRunDataDiagnosticsOn =>
      'শুরু থেকেই চালু থাকে। সেটিংস থেকে যেকোনো সময় এটি বন্ধ করতে পারেন।';

  @override
  String get firstRunDataContinue => 'চালিয়ে যান';

  @override
  String firstRunDataTerms(String terms) {
    return 'চালিয়ে গেলে আপনি $terms মেনে নিচ্ছেন';
  }

  @override
  String get firstRunDataTermsLink => 'সেবার শর্তাবলি';

  @override
  String get security => 'নিরাপত্তা';

  @override
  String get privacyDashboard => 'গোপনীয়তা ড্যাশবোর্ড';

  @override
  String get privacyDashboardSubtitle => 'আপনার IP ঠিকানা ও এর লোকেশন';

  @override
  String get connectionAnalyticsSubtitle => 'সেশনের ইতিহাস ও রিপোর্ট';

  @override
  String get speedTestSubtitle => 'গতি মাপুন';

  @override
  String get splitTunnelingSubtitle => 'রুটের নিয়ম ঠিক করুন';

  @override
  String get splashTagline => 'যেখানেই থাকুন, প্রাইভেট অ্যাক্সেস';

  @override
  String get openSourceLicence => 'ওপেন সোর্স লাইসেন্স';

  @override
  String get sourceOfferTitle => 'ওপেন সোর্স লাইসেন্স';

  @override
  String get sourceOfferBody =>
      'Fortiva VPN একটি মুক্ত সফটওয়্যার, যা GNU General Public License v3-এর অধীনে আসে। এটি Xray-core এবং অন্যান্য ওপেন সোর্স প্রকল্পের ওপর তৈরি।\n\nআপনি যে ভার্সন ইনস্টল করেছেন, তার সম্পূর্ণ সোর্স কোড পাওয়ার অধিকার আপনার আছে। এটি চাইতে আপনার অ্যাপের ভার্সন লিখে admin@fortivavpn.com-এ ইমেইল করুন। এই ভার্সন পাওয়ার তারিখ থেকে তিন বছর পর্যন্ত এই প্রস্তাব বহাল থাকে।';

  @override
  String get close => 'বন্ধ করুন';

  @override
  String get account => 'অ্যাকাউন্ট';

  @override
  String get deleteAccount => 'অ্যাকাউন্ট মুছুন';

  @override
  String get deleteAccountSubtitle =>
      'এই ডিভাইস ও আপনার ডেটা চিরতরে মুছে ফেলুন';

  @override
  String get deleteAccountConfirmTitle => 'আপনার অ্যাকাউন্ট মুছবেন?';

  @override
  String get deleteAccountConfirmBody =>
      'এতে আপনার ডিভাইসের নিবন্ধন, আমাদের সার্ভারে এই ডিভাইসের জন্য তৈরি অ্যাক্সেস তথ্য, এবং আপনার সাপোর্ট চ্যাটের বার্তা মুছে যায়। এই ফোনে থাকা আপনার সংযোগের ইতিহাসও মুছে যায়।\n\nএটি আর ফেরানো যাবে না। অ্যাপটি আবার খুলে যেকোনো সময় নতুন করে শুরু করতে পারেন।';

  @override
  String deleteAccountConfirmRetention(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days দিনের',
      one: '$days দিনের',
    );
    return 'আপনার অ্যাকাউন্টের রেকর্ড সঙ্গে সঙ্গে মুছে ফেলা হয়। আমাদের সার্ভার লগে থাকা কপি $_temp0 মধ্যে মুছে যায়।';
  }

  @override
  String get deleteAccountConfirmRetentionNoDays =>
      'আপনার অ্যাকাউন্টের রেকর্ড সঙ্গে সঙ্গে মুছে ফেলা হয়। আমাদের সার্ভার লগে থাকা কপি পরে মুছে যায়, আমাদের গোপনীয়তা নীতির সময়সূচি অনুযায়ী।';

  @override
  String get deleteAccountCancel => 'অ্যাকাউন্ট রাখুন';

  @override
  String get deleteAccountConfirm => 'মুছুন';

  @override
  String get deleteAccountInProgress => 'আপনার অ্যাকাউন্ট মোছা হচ্ছে';

  @override
  String get deleteAccountDone => 'আপনার অ্যাকাউন্ট মুছে ফেলা হয়েছে।';

  @override
  String get deleteAccountFailed =>
      'আপনার অ্যাকাউন্ট মোছা যায়নি। ইন্টারনেট সংযোগ দেখে আবার চেষ্টা করুন।';

  @override
  String get homeTapToConnect => 'সংযোগ করতে ট্যাপ করুন';

  @override
  String get homeChecking => 'সংযোগ যাচাই হচ্ছে';

  @override
  String get homePreparing => 'আপনার অ্যাক্সেস তৈরি হচ্ছে';

  @override
  String get homeDisconnecting => 'সংযোগ বিচ্ছিন্ন হচ্ছে';

  @override
  String get homeFindingPath => 'পথ খোঁজা হচ্ছে';

  @override
  String get diagCheckingInternet => 'আপনার ইন্টারনেট যাচাই হচ্ছে';

  @override
  String get diagInternationalCut =>
      'এই নেটওয়ার্কে আন্তর্জাতিক ইন্টারনেট বন্ধ';

  @override
  String diagPathRow(String city, int n) {
    return '$city, পথ $n';
  }

  @override
  String get diagOpen => 'খোলা';

  @override
  String get diagBlocked => 'বন্ধ';

  @override
  String get diagSkipped => 'আজ বাদ দেওয়া হয়েছে';

  @override
  String diagConnectingThrough(String city) {
    return '$city দিয়ে সংযোগ হচ্ছে';
  }

  @override
  String get diagVerifying => 'ট্রাফিক যাচাই হচ্ছে';

  @override
  String get diagNoInternet => 'এই মুহূর্তে আপনার ফোনে ইন্টারনেট নেই।';

  @override
  String get diagCutOff =>
      'আপনার নেটওয়ার্ক এই মুহূর্তে আন্তর্জাতিক ইন্টারনেটে পৌঁছাতে পারছে না। আবার চেষ্টা করতে ট্যাপ করুন।';

  @override
  String get diagNothingOpen =>
      'এই মুহূর্তে সব পথ বন্ধ। আবার চেষ্টা করতে ট্যাপ করুন।';

  @override
  String get homeTryingAgain =>
      'এই মুহূর্তে সব পথ বন্ধ। একটু পরে আবার চেষ্টা করা হবে।';

  @override
  String get homeCutOffTryingAgain =>
      'আপনার নেটওয়ার্ক এই মুহূর্তে আন্তর্জাতিক ইন্টারনেটে পৌঁছাতে পারছে না। একটু পরে আবার চেষ্টা করা হবে।';

  @override
  String get homeOfflineTryingAgain =>
      'এই মুহূর্তে আপনার ফোনে ইন্টারনেট নেই। একটু পরে আবার চেষ্টা করা হবে।';

  @override
  String get diagPathFailed =>
      'পথটি খোলা ছিল, কিন্তু টানেল চালু হয়নি। আবার চেষ্টা করতে ট্যাপ করুন।';

  @override
  String get openVpnSettings => 'VPN সেটিংস খুলুন';

  @override
  String get killSwitchTitle => 'VPN ছাড়া ইন্টারনেট ব্লক করুন';

  @override
  String get killSwitchSubtitle =>
      'Fortiva সংযুক্ত না থাকলে Android এই ফোনের সব ইন্টারনেট ব্লক করতে পারে।';

  @override
  String get killSwitchSteps =>
      'Android-এর VPN সেটিংসে Fortiva VPN-এর পাশের গিয়ার আইকনে ট্যাপ করুন। \"সর্বদা-চালু VPN\" চালু করুন, তারপর \"VPN বিহীন সংযোগগুলি ব্লক করুন\"।';

  @override
  String get killSwitchUndo =>
      'এটি চালু থাকলে Fortiva সংযোগ না হওয়া পর্যন্ত অন্য অ্যাপে ইন্টারনেট থাকে না। এটি বাদ দিতে সেখানে \"VPN বিহীন সংযোগগুলি ব্লক করুন\" বন্ধ করুন।';

  @override
  String get yourServer => 'আপনার সার্ভার';

  @override
  String get yourServerCaption =>
      'Fortiva চালায়, অ্যাক্সেস তথ্য শুধু এই ডিভাইসের।';

  @override
  String get ourServer => 'আমাদের সার্ভার';

  @override
  String get ourServerCaption =>
      'Fortiva চালায়, সবাই একসাথে ব্যবহার করে। আপনার অ্যাক্সেস তৈরি হওয়া পর্যন্ত এটি চলে।';

  @override
  String get communityServer => 'কমিউনিটি সার্ভার';

  @override
  String get communityServerCaption =>
      'অন্যদের শেয়ার করা একটি পাবলিক সার্ভার। Fortiva এটি চালায় না।';

  @override
  String communityServerNumber(String n) {
    return 'কমিউনিটি সার্ভার $n';
  }

  @override
  String get myServersTitle => 'আপনার সার্ভার';

  @override
  String get myServersExplainer =>
      'প্রতিটি Fortiva ডিভাইস প্রতিটি লোকেশনে আমাদের সার্ভারে নিজের অ্যাক্সেস তথ্য পায়। এগুলো শুধু এই ইনস্টলের। কোনো অ্যাকাউন্ট লাগে না।';

  @override
  String get myServersInUse => 'ব্যবহার হচ্ছে';

  @override
  String get myServersEmpty => 'এখনও কোনো সার্ভার দেওয়া হয়নি';

  @override
  String get myServersRetry => 'আবার চেষ্টা করুন';

  @override
  String get myServersPlaceUnavailable =>
      'এই লোকেশনটি এখন পাওয়া যাচ্ছে না। পরে আবার চেষ্টা করুন।';

  @override
  String get myServersBlockedTitle => 'আপনি আজকের ডেটা ব্যবহার করে ফেলেছেন';

  @override
  String get myServersBlockedWait =>
      'আপনার দৈনিক ডেটা নিজে থেকেই রিসেট হয়। একটু পরে আবার দেখুন।';

  @override
  String myServersMoved(String place) {
    return 'এখন $place ব্যবহার হচ্ছে';
  }

  @override
  String get copyLink => 'লিংক কপি করুন';

  @override
  String get linkCopied => 'লিংক কপি হয়েছে';

  @override
  String quotaUsedToday(String used, String limit) {
    return 'আজ $limit-এর মধ্যে $used ব্যবহার হয়েছে';
  }

  @override
  String get quotaUsedUp => 'দৈনিক ডেটা শেষ';

  @override
  String get quotaUnlimited => 'সীমাহীন ডেটা';

  @override
  String get quotaDaily => 'দৈনিক ডেটা';

  @override
  String get quotaLimitReached => 'দৈনিক সীমায় পৌঁছে গেছেন';

  @override
  String quotaLeftOf(String left, String limit) {
    return '$limit-এর মধ্যে $left বাকি';
  }

  @override
  String get quotaResetsShortly => 'শিগগিরই রিসেট হবে';

  @override
  String quotaResetsInHours(int hours) {
    return '$hours ঘণ্টা পর রিসেট হবে';
  }

  @override
  String quotaResetsInMinutes(int minutes) {
    return '$minutes মিনিট পর রিসেট হবে';
  }

  @override
  String get myServersSubtitle => 'আমাদের সার্ভারে এই ডিভাইসের অ্যাক্সেস তথ্য';

  @override
  String get sharedServersTitle => 'শেয়ার করা সার্ভার';

  @override
  String get sharedServersSubtitle =>
      'পাবলিক লোকেশন, বিকল্প হিসেবে ব্যবহার হয়';

  @override
  String get tabOfficial => 'আমাদের সার্ভার';

  @override
  String get noOfficialServers => 'এই মুহূর্তে কোনো Fortiva সার্ভার নেই';

  @override
  String get inviteTitle => 'বন্ধুদের আমন্ত্রণ জানান';

  @override
  String get inviteSubtitle => 'বাড়তি দৈনিক ডেটা পান';

  @override
  String get inviteYourCode => 'আপনার আমন্ত্রণ কোড';

  @override
  String get inviteShareAction => 'আমন্ত্রণ শেয়ার করুন';

  @override
  String get inviteCopyAction => 'কোড কপি করুন';

  @override
  String get inviteCodeCopied => 'কোড কপি হয়েছে';

  @override
  String inviteShareMessage(String code, String url) {
    return 'একটি ফ্রি VPN, যা আমার জন্য ভালো কাজ করে: Fortiva। সাইন আপ লাগে না।\nএই লিংক থেকে ইনস্টল করুন:\n$url\nআমার আমন্ত্রণ কোড: $code';
  }

  @override
  String get inviteHowItWorks => 'যেভাবে কাজ করে';

  @override
  String inviteHowItWorksBody(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'আলাদা আলাদা $days দিন',
      one: '$days দিন',
    );
    return 'আপনার কোড শেয়ার করুন। কেউ অ্যাপটি ইনস্টল করে কোডটি দিলে এবং $_temp0 VPN ব্যবহার করলে আপনার দৈনিক ডেটায় $amount যোগ হয়। এটি আপনার অ্যাকাউন্টে থেকে যায়।';
  }

  @override
  String inviteHowItWorksBodyNoAmount(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'আলাদা আলাদা $days দিন',
      one: '$days দিন',
    );
    return 'আপনার কোড শেয়ার করুন। কেউ অ্যাপটি ইনস্টল করে কোডটি দিলে এবং $_temp0 VPN ব্যবহার করলে আপনি প্রতিদিন আরও বেশি ডেটা পান। এটি আপনার অ্যাকাউন্টে থেকে যায়।';
  }

  @override
  String inviteHowItWorksBodyNoDays(String amount) {
    return 'আপনার কোড শেয়ার করুন। কেউ অ্যাপটি ইনস্টল করে কোডটি দিলে এবং কিছু সময় VPN ব্যবহার করলে আপনার দৈনিক ডেটায় $amount যোগ হয়। এটি আপনার অ্যাকাউন্টে থেকে যায়।';
  }

  @override
  String get inviteHowItWorksBodyNoAmountNoDays =>
      'আপনার কোড শেয়ার করুন। কেউ অ্যাপটি ইনস্টল করে কোডটি দিলে এবং কিছু সময় VPN ব্যবহার করলে আপনি প্রতিদিন আরও বেশি ডেটা পান। এটি আপনার অ্যাকাউন্টে থেকে যায়।';

  @override
  String inviteHowItWorksCap(String max) {
    return 'আমন্ত্রণ থেকে আপনি দিনে সর্বোচ্চ $max পেতে পারেন।';
  }

  @override
  String get inviteStatInvited => 'আমন্ত্রিত';

  @override
  String get inviteStatEarning => 'যোগ্য';

  @override
  String get inviteStatBonus => 'বোনাস ডেটা';

  @override
  String inviteBonusPerDay(String amount) {
    return 'দিনে +$amount';
  }

  @override
  String get inviteNoBonusYet => 'এখনও কোনো বোনাস নেই';

  @override
  String invitePendingNote(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countটি আমন্ত্রণ এখনও যোগ্য হয়নি',
      one: 'একটি আমন্ত্রণ এখনও যোগ্য হয়নি',
      zero: '',
    );
    return '$_temp0';
  }

  @override
  String inviteJoinedWith(String code) {
    return 'আপনি $code কোড দিয়ে যোগ দিয়েছেন';
  }

  @override
  String get inviteLoadFailed => 'আপনার আমন্ত্রণ কোড লোড করা যায়নি';

  @override
  String get inviteRetry => 'আবার চেষ্টা করুন';

  @override
  String get inviteHaveCodeTitle => 'আমন্ত্রণ কোড আছে?';

  @override
  String inviteHaveCodeSubtitle(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: 'প্রথম $hours ঘণ্টার মধ্যে এটি দিন',
      one: 'প্রথম ঘণ্টার মধ্যে এটি দিন',
    );
    return '$_temp0';
  }

  @override
  String get inviteHaveCodeSubtitleNoHours => 'ইনস্টল করার পর শিগগিরই এটি দিন';

  @override
  String get inviteEnterCodeHint => 'আমন্ত্রণ কোড';

  @override
  String get inviteApplyAction => 'জমা দিন';

  @override
  String get inviteNotNowAction => 'এখন নয়';

  @override
  String inviteClaimAccepted(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'আলাদা আলাদা $days দিন',
      one: '$days দিন',
    );
    return 'আমন্ত্রণ গ্রহণ করা হয়েছে। আজ থেকে $_temp0 VPN ব্যবহার করলে এটি গণনায় আসবে।';
  }

  @override
  String get inviteClaimAcceptedNoDays =>
      'আমন্ত্রণ গ্রহণ করা হয়েছে। আজ থেকে কিছু সময় VPN ব্যবহার করলে এটি গণনায় আসবে।';

  @override
  String get inviteClaimAlready =>
      'এই ডিভাইসে আগেই একটি আমন্ত্রণ কোড ব্যবহার হয়েছে';

  @override
  String get inviteClaimRejected =>
      'কোডটি কাজ করেনি। দেখে নিয়ে আবার চেষ্টা করুন';

  @override
  String get inviteClaimNetwork => 'সার্ভারে পৌঁছানো যায়নি। আবার চেষ্টা করুন';

  @override
  String get inviteCardTitle =>
      'Fortiva কি আপনার জন্য ভালো কাজ করছে? এটি বন্ধুকে পাঠান';

  @override
  String get inviteCardBody =>
      'ইনস্টল লিংকটি পাঠান, যাতে তারাও ফ্রিতে সংযোগ করতে পারে।';

  @override
  String inviteCardReward(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'আপনার বন্ধু Fortiva ব্যবহার শুরু করলে আপনি $days দিনের প্রিমিয়াম পাবেন।',
      one:
          'আপনার বন্ধু Fortiva ব্যবহার শুরু করলে আপনি $days দিনের প্রিমিয়াম পাবেন।',
    );
    return '$_temp0';
  }

  @override
  String get inviteCardRewardNoAmount =>
      'আপনার বন্ধু Fortiva ব্যবহার শুরু করলে আপনি উপহার হিসেবে প্রিমিয়াম পাবেন।';

  @override
  String get inviteSendTelegram => 'Telegram';

  @override
  String get inviteSendWhatsApp => 'WhatsApp';

  @override
  String get inviteCopyLink => 'লিংক কপি করুন';

  @override
  String get inviteOtherApps => 'অন্যান্য অ্যাপ';

  @override
  String get inviteLinkCopied => 'আমন্ত্রণ বার্তা কপি হয়েছে';

  @override
  String get invitePasteBody =>
      'আপনার বন্ধুর বার্তা থেকে কোডটি কপি করে এখানে পেস্ট করুন।';

  @override
  String get invitePasteAction => 'পেস্ট করুন';

  @override
  String get inviteErrorTooLate =>
      'এই ফোনে আমন্ত্রণ কোড দেওয়ার সময় পার হয়ে গেছে।';

  @override
  String get inviteErrorUnknown =>
      'এই কোডটি আমরা খুঁজে পাইনি। আপনার বন্ধুর বার্তা থেকে আবার কপি করুন।';

  @override
  String get inviteErrorOwnCode => 'এটি আপনার নিজের কোড। আপনার বন্ধুর কোড দিন।';

  @override
  String get inviteErrorMutual =>
      'আপনি আর আপনার বন্ধু একে অপরকে আমন্ত্রণ জানাতে পারবেন না।';

  @override
  String inviteHowItWorksPremium(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'Fortiva ব্যবহার শুরু করা প্রতিটি বন্ধুর জন্য আপনি $days দিনের প্রিমিয়ামও পান।',
      one:
          'Fortiva ব্যবহার শুরু করা প্রতিটি বন্ধুর জন্য আপনি $days দিনের প্রিমিয়ামও পান।',
    );
    return '$_temp0';
  }

  @override
  String inviteHowItWorksPremiumCap(int max) {
    String _temp0 = intl.Intl.pluralLogic(
      max,
      locale: localeName,
      other: 'আমন্ত্রণ থেকে আপনি সর্বোচ্চ $max দিনের প্রিমিয়াম পেতে পারেন।',
      one: 'আমন্ত্রণ থেকে আপনি সর্বোচ্চ $max দিনের প্রিমিয়াম পেতে পারেন।',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeLive =>
      'আপনার বন্ধুরা Fortiva ব্যবহার করতে থাকলে আপনার বোনাস চালু থাকে। কোনো বন্ধু থেমে গেলে আপনার বোনাস কমে যেতে পারে।';

  @override
  String inviteTreeNext(String amount) {
    return 'আপনার পরের বন্ধু যোগ্য হলে এবং সক্রিয় থাকলে দিনে $amount যোগ করে।';
  }

  @override
  String inviteTreeKept(String amount) {
    return 'আপনার বোনাস দিনে $amount-এর কম হয় না, যা আগের আমন্ত্রণ থেকে পাওয়া বোনাস। আপনার কোনো আমন্ত্রণ সরানো হলে তবেই এই পরিমাণ কমতে পারে।';
  }

  @override
  String get inviteTreeSlotsTitle => 'আপনার স্লট';

  @override
  String get inviteTreeSlotActive => 'সক্রিয়';

  @override
  String get inviteTreeSlotNotActive => 'এখন সক্রিয় নয়';

  @override
  String get inviteTreeSlotEmpty => 'খালি স্লট';

  @override
  String inviteTreePaysNow(String amount) {
    return 'এখন দিনে +$amount';
  }

  @override
  String inviteTreePairFull(String amount) {
    return 'দুজনই সক্রিয় হলে দিনে +$amount';
  }

  @override
  String get inviteTreeNothingYet => 'এখনও কিছু নয়';

  @override
  String get inviteTreeFriendsTitle => 'আপনার স্লটের মাধ্যমে';

  @override
  String get inviteTreeRowFriends => 'আপনার স্লটে';

  @override
  String inviteTreeRowSteps(int steps) {
    String _temp0 = intl.Intl.pluralLogic(
      steps,
      locale: localeName,
      other: '$steps ধাপ দূরে',
      one: '$steps ধাপ দূরে',
    );
    return '$_temp0';
  }

  @override
  String inviteTreeRowPeople(int people, int active) {
    String _temp0 = intl.Intl.pluralLogic(
      people,
      locale: localeName,
      other: '$people জন',
      one: '$people জন',
    );
    return '$_temp0, $active জন সক্রিয়';
  }

  @override
  String inviteTreeHowSlots(int slots) {
    String _temp0 = intl.Intl.pluralLogic(
      slots,
      locale: localeName,
      other:
          'আপনার কোড শেয়ার করুন। প্রথমে যোগ্য হওয়া $slots জন বন্ধু জোড়ায় জোড়ায় আপনার স্লট পূরণ করবে।',
      one:
          'আপনার কোড শেয়ার করুন। যে বন্ধু প্রথমে যোগ্য হবে, সে আপনার স্লটটি পূরণ করবে।',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeHowSlotsNoNumber =>
      'আপনার কোড শেয়ার করুন। প্রথমে যোগ্য হওয়া বন্ধুরা জোড়ায় জোড়ায় আপনার স্লট পূরণ করে।';

  @override
  String get inviteTreeHowPair =>
      'কোনো জোড়ার দুজনই সক্রিয় থাকলে সেটি বেশি ডেটা যোগ করে।';

  @override
  String get inviteTreeHowFriendsSlots =>
      'আপনার স্লট পূর্ণ হলে, পরে যোগ্য হওয়া বন্ধুরা পরের খালি স্লটগুলো নেয়, যেগুলো আপনার থেকে আরও দূরে। তারাও আপনার জন্য ডেটা যোগ করে, যত দূরে তত কম।';

  @override
  String get inviteTreeHowOthers =>
      'আপনার প্রথম জোড়ায় এমন মানুষও আসতে পারে, যাদের আপনি আমন্ত্রণ জানাননি। তারাও একইভাবে আপনার জন্য ডেটা যোগ করে।';

  @override
  String inviteTreeHowActive(int days, int window) {
    String _temp0 = intl.Intl.pluralLogic(
      window,
      locale: localeName,
      other: '$window দিনের',
      one: '$window দিনের',
    );
    String _temp1 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days দিন',
      one: '$days দিন',
    );
    return 'বন্ধু তখনই সক্রিয়, যখন সে গত $_temp0 মধ্যে অন্তত $_temp1 VPN ব্যবহার করেছে।';
  }

  @override
  String get inviteTreeHowActiveNoNumber =>
      'বন্ধু যতক্ষণ VPN ব্যবহার করতে থাকে, ততক্ষণ সে সক্রিয়।';

  @override
  String inviteTreeHowCap(String max) {
    return 'আমন্ত্রণ দিনে সর্বোচ্চ $max যোগ করতে পারে।';
  }

  @override
  String get inviteTreeHowCapNoAmount =>
      'আমন্ত্রণ যতটা যোগ করতে পারে, তার একটি দৈনিক সীমা আছে।';

  @override
  String get inviteTreeIntroTitle => 'বন্ধুরা যেভাবে ডেটা যোগ করে';

  @override
  String get inviteTreeIntroOpen => 'ধাপে ধাপে দেখান';

  @override
  String inviteTreeIntroStep(int current, int total) {
    return 'ধাপ $current/$total';
  }

  @override
  String get inviteTreeIntroSkip => 'এড়িয়ে যান';

  @override
  String get inviteTreeIntroNext => 'পরবর্তী';

  @override
  String get inviteTreeIntroBack => 'পেছনে';

  @override
  String get inviteTreeIntroDone => 'শেষ';

  @override
  String get inviteTreeIntroYou => 'আপনি';

  @override
  String get inviteTreeIntroSlotsTitle =>
      'বন্ধুরা জোড়ায় জোড়ায় আপনার স্লট পূরণ করে';

  @override
  String get inviteTreeIntroSlotsArt =>
      'আপনি, আপনার আমন্ত্রণ কোড, আর জোড়ায় জোড়ায় আপনার স্লট। প্রতিটি স্লটে দেখা যায় সেটি খালি কি না, অথবা এর মানুষটি এখন সক্রিয় কি না।';

  @override
  String get inviteTreeIntroPairTitle =>
      'দুজনই সক্রিয় থাকলে জোড়াটি সবচেয়ে বেশি যোগ করে';

  @override
  String inviteTreeIntroPairBoth(String full, String one) {
    return 'আপনার প্রথম জোড়ার দুজনই সক্রিয় থাকলে এটি দিনে $full যোগ করে। তাদের শুধু একজন সক্রিয় থাকলে এটি দিনে $one যোগ করে।';
  }

  @override
  String inviteTreeIntroPairBothOnly(String full) {
    return 'আপনার প্রথম জোড়ার দুজনই সক্রিয় থাকলে এটি দিনে $full যোগ করে। তাদের শুধু একজন সক্রিয় থাকলে এটি কিছুই যোগ করে না।';
  }

  @override
  String inviteTreeIntroPairNoOne(String full) {
    return 'আপনার প্রথম জোড়ার দুজনই সক্রিয় থাকলে এটি দিনে $full যোগ করে। তাদের শুধু একজন সক্রিয় থাকলে এটি কম যোগ করে।';
  }

  @override
  String get inviteTreeIntroPairOthersLess =>
      'আপনার অন্য জোড়াগুলো কম যোগ করে।';

  @override
  String inviteTreeIntroAdds(String amount) {
    return 'দিনে +$amount';
  }

  @override
  String get inviteTreeIntroYourFriend => 'আপনার বন্ধু';

  @override
  String get inviteTreeIntroTotalTitle => 'বন্ধুদের থেকে আপনার ডেটা';

  @override
  String get inviteTreeIntroTotalNow => 'এখন বন্ধুদের থেকে';

  @override
  String get inviteTreeIntroTotalMost => 'আমন্ত্রণ সর্বোচ্চ যতটা যোগ করতে পারে';

  @override
  String get inviteTreeIntroTotalKept => 'আগের আমন্ত্রণ থেকে রাখা';

  @override
  String inviteTreeIntroTotalReach(String max) {
    return 'ফ্রি ডেটা আর বন্ধুদের ডেটা মিলে দিনে $max পর্যন্ত হতে পারে।';
  }

  @override
  String inviteTreeIntroPerDay(String amount) {
    return 'দিনে $amount';
  }

  @override
  String inviteTreeSheetNext(String amount) {
    return 'আপনার পরের বন্ধু যোগ্য হলে এবং সক্রিয় থাকলে দিনে $amount যোগ করে। এটি আজকের ডেটায় যোগ হয় না।';
  }

  @override
  String get inviteTreeHero => 'বন্ধুরা আপনার দৈনিক ডেটায় যোগ করে';

  @override
  String inviteTreePremiumEach(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'আপনার কোড দিয়ে যোগ্য হওয়া প্রতিটি বন্ধু আপনার জন্য $days দিনের প্রিমিয়ামও যোগ করে।',
      one:
          'আপনার কোড দিয়ে যোগ্য হওয়া প্রতিটি বন্ধু আপনার জন্য $days দিনের প্রিমিয়ামও যোগ করে।',
    );
    return '$_temp0';
  }

  @override
  String inviteTreePremiumCap(int max) {
    String _temp0 = intl.Intl.pluralLogic(
      max,
      locale: localeName,
      other: 'আমন্ত্রণ সর্বোচ্চ $max দিনের প্রিমিয়াম যোগ করতে পারে।',
      one: 'আমন্ত্রণ সর্বোচ্চ $max দিনের প্রিমিয়াম যোগ করতে পারে।',
    );
    return '$_temp0';
  }

  @override
  String inviteTreeIntroSlotsBody(int slots) {
    String _temp0 = intl.Intl.pluralLogic(
      slots,
      locale: localeName,
      other:
          'আপনার কোড দিয়ে যোগ দেওয়া বন্ধুরা আপনার দৈনিক ডেটায় যোগ করতে পারে। তাদের জন্য আপনার $slotsটি স্লট আছে। প্রতিটি স্লটে একজন বন্ধু থাকে, আর স্লটগুলো জোড়ায় জোড়ায় থাকে। আপনার প্রথম জোড়া আগে পূরণ হয়। আপনার স্লট পূর্ণ হলেও আরও বন্ধু যোগ দিতে পারে।',
      one:
          'আপনার কোড দিয়ে যোগ দেওয়া বন্ধুরা আপনার দৈনিক ডেটায় যোগ করতে পারে। তাদের জন্য আপনার $slotsটি স্লট আছে। প্রতিটি স্লটে একজন বন্ধু থাকে, আর স্লটগুলো জোড়ায় জোড়ায় থাকে। আপনার প্রথম জোড়া আগে পূরণ হয়। আপনার স্লট পূর্ণ হলেও আরও বন্ধু যোগ দিতে পারে।',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroSlotsBodyNoNumber =>
      'আপনার কোড দিয়ে যোগ দেওয়া বন্ধুরা আপনার দৈনিক ডেটায় যোগ করতে পারে। তাদের জন্য আপনার স্লট আছে। প্রতিটি স্লটে একজন বন্ধু থাকে, আর স্লটগুলো জোড়ায় জোড়ায় থাকে। আপনার প্রথম জোড়া আগে পূরণ হয়। আপনার স্লট পূর্ণ হলেও আরও বন্ধু যোগ দিতে পারে।';

  @override
  String get inviteTreeIntroJoinTitle => 'বন্ধু যেভাবে একটি স্লট নেয়';

  @override
  String inviteTreeIntroJoinCode(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other:
          'Fortiva ইনস্টল করার $hours ঘণ্টার মধ্যে আপনার বন্ধুকে তার আমন্ত্রণ স্ক্রিনে আপনার কোড দিতে হবে।',
      one:
          'Fortiva ইনস্টল করার $hours ঘণ্টার মধ্যে আপনার বন্ধুকে তার আমন্ত্রণ স্ক্রিনে আপনার কোড দিতে হবে।',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroJoinCodeNoNumber =>
      'Fortiva ইনস্টল করার পর শিগগিরই আপনার বন্ধুকে তার আমন্ত্রণ স্ক্রিনে আপনার কোড দিতে হবে।';

  @override
  String inviteTreeIntroJoinQualify(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'এরপর তাকে আলাদা আলাদা $days দিন VPN ব্যবহার করতে হবে। তখন সে যোগ্য হয় এবং পরের খালি স্লটটি নেয়।',
      one:
          'এরপর তাকে $days দিন VPN ব্যবহার করতে হবে। তখন সে যোগ্য হয় এবং পরের খালি স্লটটি নেয়।',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroJoinQualifyNoNumber =>
      'এরপর তাকে কিছু সময় VPN ব্যবহার করতে হবে। তখন সে যোগ্য হয় এবং পরের খালি স্লটটি নেয়।';

  @override
  String get inviteTreeIntroJoinPlay =>
      'সে আপনার লিংক দিয়ে Google Play থেকে ইনস্টল করলে কোডটি তার হয়ে আপনাআপনি দেওয়া হয়ে যায়।';

  @override
  String get inviteTreeIntroJoinWaiting =>
      'যোগ্য না হওয়া পর্যন্ত আপনার আমন্ত্রণ স্ক্রিন তাকে \"আমন্ত্রিত\"-তে গোনে, কিন্তু এখনও \"যোগ্য\"-তে নয়।';

  @override
  String get inviteTreeIntroJoinStepCode => 'আপনার কোড দেয়';

  @override
  String get inviteTreeIntroJoinStepUse => 'VPN ব্যবহার করে';

  @override
  String get inviteTreeIntroJoinStepSlot => 'একটি স্লট নেয়';

  @override
  String get inviteTreeIntroJoinArt =>
      'বন্ধু আপনার কোড দেয়, আলাদা আলাদা দিনে VPN ব্যবহার করে, তারপর পরের খালি স্লটটি নেয়।';

  @override
  String get inviteTreeIntroPairsBody =>
      'প্রতিটি জোড়া আপনার জন্য ডেটা যোগ করতে পারে। জোড়ার দুজনই সক্রিয় থাকলে এটি সবচেয়ে বেশি যোগ করে।';

  @override
  String get inviteTreeIntroPairsCaption =>
      'প্রতিটি জোড়া দিনে আপনার ডেটায় যতটা যোগ করে';

  @override
  String get inviteTreeIntroBothActive => 'দুজনই সক্রিয়';

  @override
  String get inviteTreeIntroOneActive => 'একজন সক্রিয়';

  @override
  String inviteTreeIntroPlus(String amount) {
    return '+$amount';
  }

  @override
  String get inviteTreeIntroNothing => 'কিছুই না';

  @override
  String get inviteTreeIntroPairNow =>
      'চিহ্নিত পরিমাণগুলো হলো আপনার জোড়াগুলো এখন যা যোগ করছে।';

  @override
  String get inviteTreeIntroPairsArt =>
      'আপনার জোড়াগুলো, আর প্রতিটি জোড়া দিনে কতটা যোগ করে যখন দুজনই সক্রিয়, আর যখন একজন সক্রিয়।';

  @override
  String get inviteTreeIntroActiveTitle =>
      'বন্ধু সক্রিয় থাকা পর্যন্ত ডেটা যোগ করে';

  @override
  String get inviteTreeIntroActiveStops =>
      'কোনো বন্ধু Fortiva ব্যবহার বন্ধ করলে তার জোড়া কম যোগ করে, আর আপনার বোনাস কমে যেতে পারে। তার স্লট তার কাছেই থাকে। সে আবার Fortiva ব্যবহার করলে তার জোড়া আবার বেশি যোগ করে।';

  @override
  String get inviteTreeIntroActiveFar =>
      'আরও দূরের যারা আপনার জন্য ডেটা যোগ করে, তারাও শুধু সক্রিয় থাকা পর্যন্তই গণনায় আসে।';

  @override
  String get inviteTreeIntroActiveArt =>
      'এমন একটি জোড়া, যেখানে একজন বন্ধু Fortiva ব্যবহার বন্ধ করেছে। জোড়াটি এখন কম যোগ করে।';

  @override
  String get inviteTreeIntroFullTitle => 'আপনার স্লট পূর্ণ হলে';

  @override
  String get inviteTreeIntroFullBody =>
      'আপনার সব স্লট ভরে গেলে আপনার পরের বন্ধু আপনার স্লটের কারও প্রথম জোড়ায় যায়, আপনার প্রথম স্লট থেকে ক্রমানুসারে। সেই জোড়া ওই মানুষটির জন্য ডেটা যোগ করে, আর আপনার জন্য কিছুটা কম।';

  @override
  String get inviteTreeIntroFullLess =>
      'স্লট যত দূরে, আপনার জন্য তত কম যোগ করে। খুব দূরের স্লট কিছুই যোগ করে না।';

  @override
  String get inviteTreeIntroNextFriend => 'আপনার পরের বন্ধু';

  @override
  String get inviteTreeIntroLaterFriend => 'পরের কোনো বন্ধু';

  @override
  String get inviteTreeIntroFullArt =>
      'পরের কোনো বন্ধু আপনার স্লটের কারও প্রথম জোড়ার একটি খালি স্লট নেয়। সেই জোড়া ওই মানুষটির জন্য ডেটা যোগ করে, আর আপনার জন্য কিছুটা কম।';

  @override
  String get inviteTreeIntroOthersTitle =>
      'আপনার প্রথম জোড়ায় এমন মানুষও থাকতে পারে, যাদের আপনি আমন্ত্রণ জানাননি';

  @override
  String get inviteTreeIntroOthersWhy =>
      'আপনি একজন বন্ধুর কোড দিয়ে যোগ দিয়েছেন। তার স্লট পূর্ণ হলে তার পরের বন্ধুরা আপনার প্রথম জোড়ার একটি খালি স্লট নিতে পারে। অন্যদের বন্ধুরাও পারে। যে-ই এটি নিক, সে আপনার নিজের বন্ধুদের মতোই আপনার জন্য ডেটা যোগ করে।';

  @override
  String get inviteTreeIntroOthersYours =>
      'আপনার নিজের বন্ধুরা আপনার অন্য খালি স্লটগুলো পূরণ করে, আর তারপর আরও দূরের খালি স্লট।';

  @override
  String get inviteTreeIntroNotInvited => 'আপনি আমন্ত্রণ জানাননি';

  @override
  String get inviteTreeIntroOthersArt =>
      'আপনার প্রথম জোড়ার একটি উদাহরণ, যেখানে আপনার আমন্ত্রণ জানানো একজন বন্ধু আর আপনার আমন্ত্রণ না জানানো একজন মানুষ আছে। সক্রিয় থাকা পর্যন্ত দুজনই আপনার জন্য ডেটা যোগ করে।';

  @override
  String get inviteTreeIntroShareTitle =>
      'যে বন্ধুরা Fortiva ব্যবহার করবে, তাদের আমন্ত্রণ জানান';

  @override
  String get inviteTreeIntroShareBody =>
      'বন্ধু শুধু সক্রিয় থাকা পর্যন্তই আপনার জন্য ডেটা যোগ করে। যে বন্ধুদের VPN দরকার, তাদের আপনার আমন্ত্রণ পাঠান।';

  @override
  String get inviteTreeQaTitle => 'প্রশ্ন ও উত্তর';

  @override
  String get inviteTreeQaCountQ =>
      'আমার বন্ধু আমার কোড দিয়েছে। সে কখন একটি স্লট নেবে?';

  @override
  String get inviteTreeQaCountDay =>
      'কোনো দিন তখনই গণনায় আসে, যখন সে সেদিন VPN দিয়ে কিছু ডেটা ব্যবহার করে। শুধু অ্যাপ খোলা যথেষ্ট নয়। এই দিনগুলোর কোনো শেষ সময়সীমা নেই।';

  @override
  String get inviteTreeQaCountOther =>
      'যে ফোনে আগেই একটি কোড দেওয়া হয়েছে, সেখানে আর কোনো কোড দেওয়া যায় না। আপনি আর আপনার বন্ধু একে অপরের কোড দিতে পারবেন না।';

  @override
  String get inviteTreeQaDownQ => 'আমার বোনাস কেন কমে গেল?';

  @override
  String get inviteTreeQaDownA =>
      'আপনার জন্য ডেটা যোগ করে এমন কেউ এখন সক্রিয় নয়। সে আপনার স্লটের কোনো বন্ধু হতে পারে, অথবা আরও দূরের কেউ। সে আবার Fortiva ব্যবহার করলে আবার ডেটা যোগ করবে।';

  @override
  String get inviteTreeQaDownLater =>
      'কোনো বন্ধু থেমে গেলেও কিছু সময় সে সক্রিয় হিসেবে গণনায় থাকে। তাই সে থামার কিছু সময় পরে আপনার বোনাস কমতে পারে।';

  @override
  String get inviteTreeQaDownRemoved =>
      'কোনো আমন্ত্রণ সরানো হলেও আপনার বোনাস কমতে পারে, যেমন সেই বন্ধু যখন তার Fortiva অ্যাকাউন্ট মুছে ফেলে।';

  @override
  String get inviteTreeQaFullQ => 'আমার স্লট পূর্ণ হলে কী হয়?';

  @override
  String get inviteTreeQaFullFurther =>
      'সেই প্রথম জোড়াগুলোও পূর্ণ হলে আপনার পরের বন্ধু আরও দূরে যায়, সেই জোড়াগুলোর কারও প্রথম জোড়ায়। সেই জোড়া ওই মানুষটির জন্য ডেটা যোগ করে, আর আপনার জন্য এবং আপনাদের মাঝের প্রত্যেকের জন্য কিছুটা কম।';

  @override
  String get inviteTreeQaFriendsQ =>
      'আমার বন্ধুদের বন্ধুরা কি আমার জন্য ডেটা যোগ করে?';

  @override
  String get inviteTreeQaFriendsA =>
      'তাদের কেউ কেউ করে। আপনার স্লটের প্রত্যেক মানুষের প্রথম জোড়া ওই মানুষটির জন্য ডেটা যোগ করে, আর আপনার জন্য কিছুটা কম। তাদের অন্য জোড়াগুলো শুধু তাদের জন্যই ডেটা যোগ করে। আরও দূরে শুধু প্রথম জোড়াগুলো আপনার জন্য ডেটা যোগ করে, আর যত দূরে, তত কম, শেষে কিছুই না।';

  @override
  String get inviteTreeQaOthersQ =>
      'আমার স্লটে যাদের আমি আমন্ত্রণ জানাইনি, তারা কারা?';

  @override
  String get inviteTreeQaOthersA =>
      'তারা এমন কারও বন্ধু, যার স্লট পূর্ণ, যেমন যিনি আপনাকে আমন্ত্রণ জানিয়েছেন। তারা আপনার প্রথম জোড়ার একটি খালি স্লট নিয়েছে, আর আপনি তাদের বেছে নিতে বা সরাতে পারবেন না। তারা আপনার নিজের বন্ধুদের মতোই আপনার জন্য ডেটা যোগ করে।';

  @override
  String get inviteTreeQaSumQ =>
      'আমার বোনাস আমন্ত্রণ স্ক্রিনের পরিমাণগুলো থেকে আলাদা কেন?';

  @override
  String get inviteTreeQaSumA =>
      '\"আপনার স্লটের মাধ্যমে\"-এর প্রতিটি সারি দেখায়, সেই সারির মানুষেরা এখন কতটা যোগ করছে। আপনার বোনাস হলো তাদের মোট যোগফল, সীমা পর্যন্ত।';

  @override
  String get inviteTreeQaSlotQ =>
      'আমি কি কোনো স্লট খালি করতে পারি, বা কে সেটি নেবে তা বেছে নিতে পারি?';

  @override
  String get inviteTreeQaSlotA =>
      'না। কোনো বন্ধু Fortiva ব্যবহার বন্ধ করলেও তার স্লট তার কাছেই থাকে। তার আমন্ত্রণ সরানো হলে তবেই তার স্লট আবার খালি হয়, যেমন সে যখন তার Fortiva অ্যাকাউন্ট মুছে ফেলে। খালি স্লট ক্রমানুসারে পূরণ হয়, আর কে সেটি নেবে তা কেউ বেছে নিতে পারে না।';

  @override
  String get inviteTreeQaPrivacyQ =>
      'আমি Fortiva ব্যবহার করি কি না, আমার বন্ধুরা কি তা দেখতে পারে?';

  @override
  String get inviteTreeQaPrivacyA =>
      'আপনি কোনো বন্ধুর কোড দিয়ে যোগ দিলে, আপনি যার স্লটে আছেন সে দেখতে পারে আপনি \"সক্রিয়\" নাকি \"এখন সক্রিয় নয়\"। অন্যরা শুধু দেখে কতজন সক্রিয়, কে সক্রিয় তা নয়। আমন্ত্রণ স্ক্রিন কখনও কারও নাম, ফোন বা কে কতটা ব্যবহার করে তা দেখায় না।';

  @override
  String get inviteTreeQaLimitQ => 'কোনো সীমা আছে কি?';

  @override
  String get inviteTreeQaLimitMore =>
      'আপনার আমন্ত্রণ ততটা যোগ করে ফেললে, আরও বন্ধু আর বেশি ডেটা যোগ করে না।';

  @override
  String get inviteTreeQaKeptQ => 'আমার আগের বোনাসের কী হবে?';

  @override
  String get inviteTreeQaKeptMore =>
      'আগের আমন্ত্রণের বোনাস আপনার বন্ধুরা এখন যা যোগ করছে তার চেয়ে বেশি হলে, আপনি সেই বোনাসটিই পান। দুটো একসাথে যোগ হয় না।';

  @override
  String get inviteTreeQaKeptRemoved =>
      'কোনো আমন্ত্রণ সরানো হয় যখন সেই বন্ধু তার Fortiva অ্যাকাউন্ট মুছে ফেলে, অথবা অপব্যবহারের কারণে Fortiva সেটি বাতিল করে।';

  @override
  String get inviteTreeQaChangedQ => 'আমন্ত্রণে কী বদলেছে?';

  @override
  String get inviteTreeQaChangedA =>
      'আগে যোগ্য হওয়া প্রতিটি বন্ধু একটি নির্দিষ্ট পরিমাণ ডেটা যোগ করত। এখন বন্ধুরা সক্রিয় থাকা পর্যন্ত আপনার স্লট ও জোড়ার মাধ্যমে ডেটা যোগ করে, আর আপনার বোনাস কমতেও পারে।';

  @override
  String get inviteTreeQaPremiumQ => 'আমন্ত্রণ কি প্রিমিয়ামের দিন যোগ করে?';

  @override
  String get inviteTreeQaPremiumOwn =>
      'আপনার বন্ধু কোন স্লট নিল, তাতে কিছু যায় আসে না। যাদের আপনি আমন্ত্রণ জানাননি, তারা প্রিমিয়ামের দিন যোগ করে না।';

  @override
  String get inviteTreeQaGetsQ => 'আমার বন্ধু কি কিছু পায়?';

  @override
  String get inviteTreeQaGetsA =>
      'আপনার কোড দেওয়ার জন্য নয়। সবার মতো তারও নিজের কোড আর স্লট আছে, আর তার কোড দিয়ে যোগ দেওয়া বন্ধুরা তার জন্য ডেটা যোগ করে। সে যোগ্য হলে তার প্রথম জোড়াতেও এমন মানুষ থাকতে পারে, যাদের সে আমন্ত্রণ জানায়নি, আর তারাও তার জন্য ডেটা যোগ করে।';

  @override
  String get inviteTreeQaGetsSee =>
      'সে আপনার স্লটে থাকলে আপনি দেখতে পারেন সে \"সক্রিয়\" নাকি \"এখন সক্রিয় নয়\"। আপনি কখনও তার নাম বা সে কতটা ব্যবহার করে তা দেখেন না।';

  @override
  String get inviteTreeKeptFloor =>
      'আপনার বোনাস এখন আগের আমন্ত্রণ থেকে রাখা পরিমাণ। আপনার বন্ধুরা মিলে এর চেয়ে বেশি যোগ করলে এটি বাড়বে।';

  @override
  String inviteTreeIntroTotalUpTo(String most, String total) {
    return 'বন্ধুরা দিনে সর্বোচ্চ $most যোগ করতে পারে। আপনার ফ্রি ডেটা আর বন্ধুদের ডেটা মিলে দিনে $total পর্যন্ত হতে পারে।';
  }

  @override
  String get inviteTreeIntroPairsOrder =>
      'আপনার প্রথম জোড়া সবচেয়ে বেশি যোগ করে। পরের প্রতিটি জোড়া কম যোগ করে।';

  @override
  String get inviteTreeIntroInvitedYou => 'আপনাকে আমন্ত্রণ জানিয়েছে';

  @override
  String get inviteTreeIntroGuide => 'ধাপে ধাপে গাইড';

  @override
  String get inviteTreeQaCostQ => 'আমার কারণে কি আমার বন্ধুর কোনো ডেটা কমে?';

  @override
  String get inviteTreeQaCostA =>
      'না। বন্ধু আপনার জন্য যা যোগ করে, তা তার নিজের ডেটা থেকে কাটা হয় না। আপনার কারণে তার দৈনিক ডেটা বদলায় না।';

  @override
  String get inviteTreeQaStartQ => 'বন্ধুর কাছ থেকে ডেটা কখন শুরু হয়?';

  @override
  String get inviteTreeQaStartA =>
      'আপনার বন্ধু কোনো স্লটে এসে সক্রিয় হলেই। আপনার বোনাস দিনের মধ্যেই হালনাগাদ হয়, তাই একই দিনে একটু পরেই এটি বাড়ে। আপনার বন্ধু যোগ্য না হওয়া পর্যন্ত সে কিছুই যোগ করে না।';

  @override
  String get inviteTreeQaPhoneQ =>
      'আমার বন্ধু Fortiva আবার ইনস্টল করলে বা ফোন বদলালে কী হবে?';

  @override
  String get inviteTreeQaPhoneA =>
      'একই ফোনে আবার ইনস্টল করলে Fortiva সাধারণত ফোনটিকে চিনতে পারে, আর কিছুই বদলায় না। নতুন ফোন Fortiva-র কাছে নতুন। স্লটটি তখনও পুরোনো ফোনের থাকে, আর পুরোনো ফোন আর ব্যবহার না হলে এটি সক্রিয় নয় হিসেবে গণ্য হয়।';

  @override
  String get premiumSourceInvite => 'আপনার আমন্ত্রণ থেকে';

  @override
  String quotaBonusIncluded(String amount) {
    return '$amount আমন্ত্রণ বোনাসসহ';
  }

  @override
  String get updateTitle => 'আপডেট পাওয়া যাচ্ছে';

  @override
  String get updateRequiredTitle => 'আপডেট করা দরকার';

  @override
  String updateBody(String version) {
    return 'Fortiva $version এসেছে। সর্বশেষ সমাধানগুলো পেতে আপডেট করুন।';
  }

  @override
  String get updateRequiredBody =>
      'এই ভার্সন আর সমর্থিত নয়। Fortiva ব্যবহার চালিয়ে যেতে আপডেট করুন।';

  @override
  String updateTvDownloader(String address) {
    return 'এই টিভিতে সর্বশেষ ভার্সন ইনস্টল করতে Downloader অ্যাপটি খুলে $address লিখুন।';
  }

  @override
  String get updateNow => 'আপডেট করুন';

  @override
  String get updateLater => 'পরে';

  @override
  String get updateDownloading => 'আপডেট ডাউনলোড হচ্ছে...';

  @override
  String get updateInstalling =>
      'আপডেট ইনস্টল হচ্ছে। Fortiva একটু পরেই আবার খুলবে।';

  @override
  String get updateFromPlay => 'Google Play';

  @override
  String get updateFromTelegram => 'Telegram চ্যানেল';

  @override
  String get updateConnect => 'সংযোগ করুন';

  @override
  String get updateConnectHint =>
      'Google Play বা Telegram না খুললে আগে সংযোগ করুন-এ ট্যাপ করুন।';

  @override
  String get updateConnected => 'আপনি সংযুক্ত। এখন আপডেটটি ডাউনলোড করুন।';

  @override
  String get updateReconnect => 'কাজ করছে না? আবার সংযোগ করুন';

  @override
  String get updateDisconnect => 'সংযোগ বিচ্ছিন্ন করুন';

  @override
  String get updateDisconnectHint =>
      'আপনার সাধারণ ইন্টারনেটে আপডেট ডাউনলোড করতে সংযোগ বিচ্ছিন্ন করুন-এ ট্যাপ করুন।';

  @override
  String get updateNotCarrying =>
      'আপনি সংযুক্ত, কিন্তু কিছুই আসা-যাওয়া করছে না। আবার সংযোগ করুন চেষ্টা করুন, অথবা আপনার সাধারণ ইন্টারনেট ব্যবহার করতে সংযোগ বিচ্ছিন্ন করুন-এ ট্যাপ করুন।';

  @override
  String get diagVerdictNoInternet =>
      'আপনার ফোনে ইন্টারনেট সংযোগ নেই। সেটি ফিরে না আসা পর্যন্ত Fortiva সংযোগ করতে পারবে না।';

  @override
  String get diagVerdictCutOff =>
      'আপনার নেটওয়ার্ক এই মুহূর্তে আন্তর্জাতিক ইন্টারনেটে পৌঁছাতে পারছে না। কয়েক মিনিট পর আবার চেষ্টা করুন।';

  @override
  String get diagVerdictNeedsPermission =>
      'Fortiva-র VPN চালানোর অনুমতি নেই, অথবা অন্য কোনো VPN অ্যাপ সর্বদা-চালু হিসেবে সেট করা আছে।';

  @override
  String get diagVerdictNeedsPermissionIos =>
      'Fortiva-র VPN চালানোর অনুমতি নেই। আবার চেষ্টা করুন, আর জিজ্ঞেস করলে অনুমতি দিন।';

  @override
  String get diagVerdictServerUnreachable =>
      'আপনার নেটওয়ার্ক থেকে এই সার্ভারে পৌঁছানো যাচ্ছে না। হয় এটি এখানে ব্লক করা, নয়তো বন্ধ আছে।';

  @override
  String get diagVerdictBlockedTls =>
      'এই সার্ভারের সাথে সংযোগ তৈরি হওয়ার সময়ই কেটে দেওয়া হচ্ছে। ফিল্টারিং দেখতে এমনই হয়।';

  @override
  String get diagVerdictThrottled =>
      'সার্ভার প্রতিটি যাচাইয়ে সাড়া দিয়েছে, তবুও টানেল দিয়ে কিছুই যায়নি। সংযোগটি ধীর করে দেওয়া হচ্ছে।';

  @override
  String get diagVerdictNoWayThrough =>
      'এই মুহূর্তে এই নেটওয়ার্কে কোনো পথ পাওয়া যায়নি। পরে আবার চেষ্টা করুন, অথবা অন্য নেটওয়ার্কে সংযোগ করুন, যেমন মোবাইল ডেটা বা Wi-Fi।';

  @override
  String get diagVerdictNoInterface =>
      'এই ডিভাইস Fortiva-কে VPN সংযোগ চালু করতে দেয়নি। ডিভাইসটি রিস্টার্ট করে আবার চেষ্টা করুন। তাতেও কাজ না হলে এই ডিভাইস হয়তো VPN অ্যাপ চালাতে দেয় না।';

  @override
  String get diagCheckInternet => 'আপনার ইন্টারনেট দেখুন';

  @override
  String diagTryServer(String server) {
    return '$server-এ নতুন করে খোঁজা শুরু করুন';
  }

  @override
  String get diagTryAnotherServer => 'অন্য সার্ভার চেষ্টা করুন';

  @override
  String get diagDetails => 'বিস্তারিত';

  @override
  String get diagDetailsHide => 'বিস্তারিত লুকান';

  @override
  String privateDnsWarning(String host) {
    return 'প্রাইভেট DNS চালু আছে ($host), তাই কিছু সাইট না-ও খুলতে পারে। ফোনের সেটিংস থেকে প্রাইভেট DNS বন্ধ করুন।';
  }

  @override
  String get openNetworkSettings => 'নেটওয়ার্ক সেটিংস খুলুন';

  @override
  String testPointStatus(String time, int open, int total) {
    return 'পরীক্ষার পয়েন্ট · শেষ যাচাই $time · $totalটির মধ্যে $openটি দরজা খোলা';
  }

  @override
  String get messagesTooltip => 'বার্তা';

  @override
  String get inboxTitle => 'বার্তা';

  @override
  String get inboxEmpty => 'এই মুহূর্তে কোনো বার্তা নেই।';

  @override
  String get messageClose => 'বন্ধ করুন';

  @override
  String get supportTitle => 'সাপোর্ট';

  @override
  String get supportTooltip => 'সাপোর্টের সাথে চ্যাট করুন';

  @override
  String get supportAskAction => 'সাপোর্টকে জিজ্ঞেস করুন';

  @override
  String get supportContactSubtitle => 'অ্যাপেই আমাদের সাথে চ্যাট করুন';

  @override
  String get supportAutomaticNotice =>
      'উত্তরগুলো আপনাআপনি লেখা হয় এবং ভুল হতে পারে।';

  @override
  String get supportStaffNotice =>
      'আপনাআপনি উত্তর আপাতত বন্ধ আছে। আপনার বার্তা আমাদের টিমের কাছে যায়।';

  @override
  String get supportAiNoticeTitle => 'এখানে AI উত্তর দেয়';

  @override
  String get supportAiNoticeBody =>
      'উত্তরগুলো লেখে একটি AI সেবা, যা আমাদের হয়ে কাজ করে। এটি আপনার প্রশ্ন, এই চ্যাট এবং আপনার ডিভাইস ও সংযোগ সম্পর্কে তথ্য পায়।';

  @override
  String get supportAiNoticeTeam =>
      'আপনার বার্তা শুধু আমাদের টিমকে পাঠাতে \"এখন নয়\"-এ ট্যাপ করুন।';

  @override
  String get supportAiNoticeNotNow => 'এখন নয়';

  @override
  String get supportAiNoticeAgree => 'সম্মতি দিন';

  @override
  String get supportAiTeamOnlyLine =>
      'আপনার বার্তা শুধু আমাদের টিম পড়ে। AI-কে জিজ্ঞেস করতে এখানে ট্যাপ করুন।';

  @override
  String get supportAiAgreedLine =>
      'AI আপনার বার্তার উত্তর দেয়। সেগুলো শুধু আমাদের টিমকে পাঠাতে এখানে ট্যাপ করুন।';

  @override
  String get supportAiToTeamLine =>
      'আপনার বার্তা শুধু আমাদের টিমকে পাঠাতে এখানে ট্যাপ করুন।';

  @override
  String get supportInputHint => 'আপনার প্রশ্ন লিখুন';

  @override
  String get supportInputHintTeam => 'আমাদের টিমকে লিখুন';

  @override
  String get supportSend => 'পাঠান';

  @override
  String supportQuotaLeft(int remaining, int limit) {
    return 'আজ $limitটির মধ্যে $remainingটি প্রশ্ন বাকি';
  }

  @override
  String supportWaitIn(String time) {
    return 'আপনি $time পরে আবার জিজ্ঞেস করতে পারবেন।';
  }

  @override
  String supportDurationHours(int hours, int minutes) {
    return '$hours ঘণ্টা $minutes মিনিট';
  }

  @override
  String supportDurationMinutes(int minutes) {
    return '$minutes মিনিট';
  }

  @override
  String get supportNewConversation => 'নতুন কথোপকথন';

  @override
  String get supportSending => 'পাঠানো হচ্ছে';

  @override
  String get supportNotSent => 'পাঠানো হয়নি। আবার চেষ্টা করতে ট্যাপ করুন।';

  @override
  String get supportRateUp => 'কাজে লেগেছে';

  @override
  String get supportRateDown => 'কাজে লাগেনি';

  @override
  String get supportRatedDown => 'ধন্যবাদ। আমাদের টিম এই উত্তরটি দেখবে।';

  @override
  String get supportCopied => 'কপি হয়েছে';

  @override
  String get supportTeamLabel => 'Fortiva টিম';

  @override
  String get supportUnavailable => 'এই মুহূর্তে চ্যাট পাওয়া যাচ্ছে না।';

  @override
  String get supportOpenTelegram => 'Telegram-এ আমাদের বার্তা পাঠান';

  @override
  String get supportGenericError =>
      'কিছু একটা সমস্যা হয়েছে। অনুগ্রহ করে আবার চেষ্টা করুন।';

  @override
  String supportCodeTooLong(int max) {
    return 'আপনার বার্তা অনেক লম্বা। এটি $max অক্ষরের কম রাখুন।';
  }

  @override
  String get supportCodeEmpty => 'আপনার বার্তা খালি।';

  @override
  String get supportCodeWaitReply =>
      'অনুগ্রহ করে আপনার আগের প্রশ্নের উত্তরের জন্য অপেক্ষা করুন।';

  @override
  String get supportCodeSlowDown =>
      'আপনি খুব দ্রুত বার্তা পাঠাচ্ছেন। অনুগ্রহ করে একটু অপেক্ষা করুন।';

  @override
  String get supportCodeQuotaDay => 'আপনি আজকের সব প্রশ্ন করে ফেলেছেন।';

  @override
  String get supportCodePaused => 'আপনাআপনি উত্তর আপাতত থামানো আছে।';

  @override
  String get supportCodeBusy =>
      'আমাদের সহকারী এই মুহূর্তে ব্যস্ত। অনুগ্রহ করে কয়েক মিনিট পর আবার চেষ্টা করুন।';

  @override
  String get supportCodeGreeting =>
      'হ্যালো! Fortiva নিয়ে আমি কীভাবে সাহায্য করতে পারি?';

  @override
  String get supportCodeGibberish =>
      'দুঃখিত, আমি বুঝতে পারিনি। অনুগ্রহ করে আপনার প্রশ্নটি আবার লিখুন।';

  @override
  String get supportCodeRedacted =>
      'আমরা আপনার বার্তা থেকে ব্যক্তিগত তথ্য ও লিংক সরিয়ে দিয়েছি।';

  @override
  String get supportCodeRedactedEmpty =>
      'আপনার বার্তায় শুধু ব্যক্তিগত তথ্য বা লিংক ছিল, তাই এটি পাঠানো হয়নি। অনুগ্রহ করে সমস্যাটি কথায় লিখুন।';

  @override
  String get supportCodeOffTopic =>
      'আমি শুধু Fortiva ব্যবহার নিয়ে প্রশ্নে সাহায্য করতে পারি।';

  @override
  String get supportCodeAbuse =>
      'চলুন সম্মান রেখে কথা বলি। আমি Fortiva নিয়ে আপনাকে সাহায্য করতেই আছি।';

  @override
  String get supportCodeAiUnavailable =>
      'সহকারী এবার উত্তর দিতে পারেনি। অনুগ্রহ করে একটু পরে আবার চেষ্টা করুন।';

  @override
  String get supportCodeToStaff =>
      'আমাদের টিমের কাছে পাঠানো হয়েছে। তাদের উত্তর এখানে দেখা যাবে।';

  @override
  String get supportCodeTicketOpened =>
      'আমরা আপনার প্রশ্ন আমাদের টিমের কাছে পাঠিয়েছি। তাদের উত্তর এখানে দেখা যাবে।';

  @override
  String get supportCodeNotSent =>
      'এই বার্তাটি পাঠানো যায়নি। এখনও সাহায্য দরকার হলে আবার লিখুন।';

  @override
  String get supportAssistantSubtitle => 'AI সহকারী';

  @override
  String get supportThinkingReading => 'আপনার প্রশ্ন পড়া হচ্ছে';

  @override
  String get supportThinkingSearching => 'উত্তর খোঁজা হচ্ছে';

  @override
  String get supportThinkingWriting => 'উত্তর লেখা হচ্ছে';

  @override
  String get supportThinkingStill => 'এখনও কাজ চলছে, অপেক্ষার জন্য ধন্যবাদ';

  @override
  String get supportSuggestConnect => 'আমি সংযোগ করতে পারছি না';

  @override
  String get supportSuggestData => 'আজ আমার কতটা ডেটা আছে?';

  @override
  String get supportSuggestSlow => 'আমার সংযোগ ধীর';

  @override
  String get supportSuggestBusy => 'এখন কি ভিড় বেশি?';

  @override
  String get supportSuggestPremium => 'আমি কীভাবে প্রিমিয়াম পাব?';

  @override
  String get supportWithTeam => 'এই কথোপকথন এখন আমাদের টিমের সাথে।';

  @override
  String get supportTryAgainSoon => 'কয়েক মিনিট পর আবার চেষ্টা করুন।';

  @override
  String supportDurationWholeHours(int hours) {
    return '$hours ঘণ্টা';
  }

  @override
  String get supportUnreadReply => 'নতুন উত্তর';

  @override
  String get premiumTitle => 'প্রিমিয়াম';

  @override
  String get premiumTileSubtitle => 'দৈনিক সীমা ছাড়া সীমাহীন ডেটা';

  @override
  String get premiumTileActive => 'প্রিমিয়াম চালু আছে';

  @override
  String get premiumGetUnlimited => 'সীমাহীন নিন';

  @override
  String get premiumHeadline => 'সীমাহীন ডেটা নিন';

  @override
  String get premiumPitch =>
      'প্রিমিয়াম দৈনিক সীমা তুলে দেয়, তাই এটি শেষ না হওয়া পর্যন্ত আপনি যত খুশি ডেটা ব্যবহার করতে পারেন।';

  @override
  String get premiumActiveTitle => 'প্রিমিয়াম চালু আছে';

  @override
  String premiumActiveUntil(String date) {
    return '$date পর্যন্ত সীমাহীন ডেটা';
  }

  @override
  String get premiumActiveNoDate => 'সীমাহীন ডেটা';

  @override
  String get premiumRenews => 'Google Play-এর মাধ্যমে নিজে থেকেই নবায়ন হয়';

  @override
  String get premiumPlayOtherDevices =>
      'Google Play-এর মাধ্যমে আপনার অন্য ডিভাইসেও কাজ করে। শুধু সেখানে Fortiva খুলুন।';

  @override
  String get premiumSourceKey => 'প্রিমিয়াম কী দিয়ে চালু করা হয়েছে';

  @override
  String get premiumSourceGooglePlay =>
      'Google Play-এর মাধ্যমে পরিশোধ করা হয়েছে';

  @override
  String get premiumSourceManual => 'Fortiva টিমের উপহার';

  @override
  String get premiumSourceEvent => 'ইভেন্টের উপহার';

  @override
  String get premiumYourKey => 'আপনার প্রিমিয়াম কী';

  @override
  String get premiumKeyHint =>
      'এই প্রিমিয়াম কী নিরাপদে রাখুন। প্রিমিয়াম অন্য ফোনে নিতে সেখানে এটি দিন।';

  @override
  String premiumKeyHintDevices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countটি ডিভাইসে',
      one: '$countটি ডিভাইসে',
    );
    return 'এই প্রিমিয়াম কী নিরাপদে রাখুন। এটি একসাথে $_temp0 কাজ করে: প্রতিটিতে এটি দিন।';
  }

  @override
  String premiumKeyMoves(int count, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days দিনে',
      one: '$days দিনে',
    );
    String _temp1 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'সর্বোচ্চ $count বার',
      one: 'একবার',
    );
    return 'একটি প্রিমিয়াম কী $_temp0 $_temp1 অন্য ফোনে নেওয়া যায়।';
  }

  @override
  String get premiumKeyMovesNoNumber =>
      'একটি প্রিমিয়াম কী সীমিত কয়েকবারই অন্য ফোনে নেওয়া যায়।';

  @override
  String get premiumCopy => 'কপি করুন';

  @override
  String get premiumCopied => 'কপি হয়েছে';

  @override
  String get premiumChoosePlan => 'একটি প্ল্যান বেছে নিন';

  @override
  String premiumPlanDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days দিনের সীমাহীন ডেটা',
      one: '$days দিনের সীমাহীন ডেটা',
    );
    return '$_temp0';
  }

  @override
  String get premiumPlanNoDays => 'সীমাহীন ডেটা';

  @override
  String get premiumBuy => 'কিনুন';

  @override
  String get premiumPlayUnavailable =>
      'এই মুহূর্তে Google Play পাওয়া যাচ্ছে না। পরে আবার চেষ্টা করুন।';

  @override
  String get premiumPlayPending =>
      'আপনার পেমেন্ট Google Play-তে অপেক্ষমাণ। এটি সম্পন্ন হলেই প্রিমিয়াম শুরু হবে।';

  @override
  String get premiumPlayConfirming => 'আপনার কেনাকাটা নিশ্চিত করা হচ্ছে...';

  @override
  String get premiumPlayRetrying =>
      'আপনার পেমেন্ট হয়ে গেছে, কিন্তু আমরা এখনও এটি নিশ্চিত করতে পারিনি। আমরা চেষ্টা চালিয়ে যাব, তাই আপনাকে আবার পেমেন্ট করতে হবে না।';

  @override
  String get premiumPlayRefused =>
      'আমরা এই কেনাকাটা নিশ্চিত করতে পারিনি। আপনার টাকা কাটা হয়ে থাকলে সাপোর্টে যোগাযোগ করুন।';

  @override
  String get premiumPlayNotAvailable =>
      'এই মুহূর্তে এই ফোনে প্রিমিয়াম পাওয়া যাচ্ছে না। আপনার টাকা কাটা হয়ে থাকলে সাপোর্টে যোগাযোগ করুন।';

  @override
  String get premiumNotAvailable =>
      'এই মুহূর্তে এই ফোনে প্রিমিয়াম পাওয়া যাচ্ছে না।';

  @override
  String get premiumPlayFailed => 'কেনাকাটা সম্পন্ন হয়নি। আবার চেষ্টা করুন।';

  @override
  String get premiumNowOn => 'প্রিমিয়াম চালু হয়েছে। সীমাহীন ডেটা উপভোগ করুন।';

  @override
  String get premiumRestore => 'কেনাকাটা ফিরিয়ে আনুন';

  @override
  String get premiumRestoreDone => 'আপনার কেনাকাটা এই ফোনে ফিরিয়ে আনা হয়েছে।';

  @override
  String get premiumRestoreNone =>
      'ফিরিয়ে আনার মতো কোনো কেনাকাটা Google Play-তে নেই।';

  @override
  String get premiumRestoreFailed =>
      'আপনার কেনাকাটা ফিরিয়ে আনা যায়নি। পরে আবার চেষ্টা করুন।';

  @override
  String get premiumRestoreDevicesFull =>
      'এই কেনাকাটা ইতিমধ্যে যত ডিভাইসে চালু থাকতে পারে, ততগুলোতেই চালু আছে। \"সাপোর্ট\"-এ লিখুন, আমরা সাহায্য করব।';

  @override
  String premiumRenewsDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'প্রতি $count দিনে চার্জ করা হয়। আপনি বাতিল না করা পর্যন্ত নিজে থেকেই নবায়ন হয়।',
      one:
          'প্রতিদিন চার্জ করা হয়। আপনি বাতিল না করা পর্যন্ত নিজে থেকেই নবায়ন হয়।',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'প্রতি $count সপ্তাহে চার্জ করা হয়। আপনি বাতিল না করা পর্যন্ত নিজে থেকেই নবায়ন হয়।',
      one:
          'প্রতি সপ্তাহে চার্জ করা হয়। আপনি বাতিল না করা পর্যন্ত নিজে থেকেই নবায়ন হয়।',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'প্রতি $count মাসে চার্জ করা হয়। আপনি বাতিল না করা পর্যন্ত নিজে থেকেই নবায়ন হয়।',
      one:
          'প্রতি মাসে চার্জ করা হয়। আপনি বাতিল না করা পর্যন্ত নিজে থেকেই নবায়ন হয়।',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'প্রতি $count বছরে চার্জ করা হয়। আপনি বাতিল না করা পর্যন্ত নিজে থেকেই নবায়ন হয়।',
      one:
          'প্রতি বছর চার্জ করা হয়। আপনি বাতিল না করা পর্যন্ত নিজে থেকেই নবায়ন হয়।',
    );
    return '$_temp0';
  }

  @override
  String get premiumRenewsNoPeriod =>
      'আপনি বাতিল না করা পর্যন্ত নিজে থেকেই নবায়ন হয়।';

  @override
  String get premiumOfferFree => 'ফ্রি';

  @override
  String premiumOfferFirstDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'প্রথম $count দিনের জন্য',
      one: 'প্রথম দিনের জন্য',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'প্রথম $count সপ্তাহের জন্য',
      one: 'প্রথম সপ্তাহের জন্য',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'প্রথম $count মাসের জন্য',
      one: 'প্রথম মাসের জন্য',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'প্রথম $count বছরের জন্য',
      one: 'প্রথম বছরের জন্য',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferThen(String price) {
    return 'এরপর $price।';
  }

  @override
  String premiumOfferSave(int percent) {
    return '$percent% সাশ্রয়';
  }

  @override
  String premiumTermMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'মাস',
      one: 'মাস',
    );
    return '$_temp0';
  }

  @override
  String premiumTermDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'দিন',
      one: 'দিন',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferPercentOff(int percent) {
    return '$percent% ছাড়';
  }

  @override
  String premiumOfferEnds(String date) {
    return 'অফার শেষ $date';
  }

  @override
  String premiumCostsDays(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'প্রিমিয়ামের দাম প্রতি $count দিনে $price।',
      one: 'প্রিমিয়ামের দাম দিনে $price।',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsWeeks(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'প্রিমিয়ামের দাম প্রতি $count সপ্তাহে $price।',
      one: 'প্রিমিয়ামের দাম সপ্তাহে $price।',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'প্রিমিয়ামের দাম প্রতি $count মাসে $price।',
      one: 'প্রিমিয়ামের দাম মাসে $price।',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsYears(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'প্রিমিয়ামের দাম প্রতি $count বছরে $price।',
      one: 'প্রিমিয়ামের দাম বছরে $price।',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'শুধু প্রথম $count দিন',
      one: 'শুধু প্রথম দিন',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'শুধু প্রথম $count সপ্তাহ',
      one: 'শুধু প্রথম সপ্তাহ',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'শুধু প্রথম $count মাস',
      one: 'শুধু প্রথম মাস',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'শুধু প্রথম $count বছর',
      one: 'শুধু প্রথম বছর',
    );
    return '$_temp0';
  }

  @override
  String premiumPerMonth(String price) {
    return 'মাসে $price';
  }

  @override
  String get premiumLowestPerMonth => 'মাসপ্রতি সবচেয়ে কম দাম';

  @override
  String premiumLessThanMonthly(int percent) {
    return 'মাসে মাসে দেওয়ার চেয়ে $percent% কম';
  }

  @override
  String premiumStepFirstDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'প্রথম $count দিন',
      one: 'প্রথম দিন',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'প্রথম $count সপ্তাহ',
      one: 'প্রথম সপ্তাহ',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'প্রথম $count মাস',
      one: 'প্রথম মাস',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'প্রথম $count বছর',
      one: 'প্রথম বছর',
    );
    return '$_temp0';
  }

  @override
  String premiumStepAfterMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'এরপর প্রতি $count মাসে',
      one: 'এরপর প্রতি মাসে',
    );
    return '$_temp0';
  }

  @override
  String premiumStepAfterYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'এরপর প্রতি $count বছরে',
      one: 'এরপর প্রতি বছর',
    );
    return '$_temp0';
  }

  @override
  String get premiumStepUntilCancel => 'আপনি বাতিল না করা পর্যন্ত';

  @override
  String premiumBuyTerm(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$price-এ $count মাস কিনুন',
      one: '$price-এ $count মাস কিনুন',
    );
    return '$_temp0';
  }

  @override
  String premiumBuyFor(String price) {
    return '$price-এ কিনুন';
  }

  @override
  String get premiumBuyFreeTrial => 'ফ্রি ট্রায়াল শুরু করুন';

  @override
  String premiumThenRenewsMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'এরপর প্রতি $count মাসে $price। নিজে থেকেই নবায়ন হয়।',
      one: 'এরপর প্রতি মাসে $price। নিজে থেকেই নবায়ন হয়।',
    );
    return '$_temp0';
  }

  @override
  String premiumThenRenewsYears(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'এরপর প্রতি $count বছরে $price। নিজে থেকেই নবায়ন হয়।',
      one: 'এরপর প্রতি বছর $price। নিজে থেকেই নবায়ন হয়।',
    );
    return '$_temp0';
  }

  @override
  String premiumBarRenewsMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'প্রতি $count মাসে নবায়ন হয়।',
      one: 'প্রতি মাসে নবায়ন হয়।',
    );
    return '$_temp0';
  }

  @override
  String premiumBarRenewsYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'প্রতি $count বছরে নবায়ন হয়।',
      one: 'প্রতি বছর নবায়ন হয়।',
    );
    return '$_temp0';
  }

  @override
  String get premiumCancelAnytime =>
      'যেকোনো সময় Google Play-তে বাতিল করতে পারেন।';

  @override
  String get premiumLoadingPrices => 'দাম লোড হচ্ছে';

  @override
  String get premiumPlayCancelNote =>
      'আপনি যেকোনো সময় Google Play-তে বাতিল করতে পারেন। যে সময়ের জন্য টাকা দিয়েছেন, তার শেষ পর্যন্ত প্রিমিয়াম চালু থাকে।';

  @override
  String get premiumManageSubscription => 'সাবস্ক্রিপশন পরিচালনা বা বাতিল করুন';

  @override
  String get premiumCurrentPlan => 'বর্তমান প্ল্যান';

  @override
  String get premiumPlaySubscribed =>
      'আপনার ইতিমধ্যে একটি Google Play সাবস্ক্রিপশন আছে। Google Play-তে এটি পরিচালনা বা বাতিল করুন।';

  @override
  String get premiumChangeTitle => 'আপনার প্ল্যান বদলান';

  @override
  String get premiumChangeNote =>
      'আপনি যে প্ল্যান বাছবেন, Google Play আপনার সাবস্ক্রিপশন সেটিতে বদলে দেবে। নিশ্চিত করার আগে এটি দাম আর কবে শুরু হবে তা দেখায়।';

  @override
  String get premiumPlayChangeLater =>
      'হয়ে গেছে। আপনার বর্তমান প্ল্যান নবায়ন হলে নতুন প্ল্যান শুরু হবে।';

  @override
  String get premiumPlayChangeWaiting =>
      'আপনার বর্তমান প্ল্যান নবায়ন হলে নতুন প্ল্যান শুরু হবে।';

  @override
  String get premiumEnterCode => 'কোড দিন';

  @override
  String get premiumKeyChip => 'প্রিমিয়াম কী';

  @override
  String get premiumNeedsPlayVersion =>
      'Google Play-এর মাধ্যমে কিনতে Fortiva-র Google Play ভার্সন লাগবে।';

  @override
  String get premiumBuyOnWebsite => 'ওয়েবসাইটে কিনুন';

  @override
  String get premiumBuyOnWebsiteHint =>
      'প্রিমিয়াম কী পেতে আমাদের ওয়েবসাইটে পেমেন্ট করুন, তারপর এখানে সেটি দিন।';

  @override
  String get premiumOff => 'এই মুহূর্তে প্রিমিয়াম বিক্রি হচ্ছে না।';

  @override
  String get premiumLoadFailed =>
      'প্রিমিয়াম লোড করা যায়নি। ইন্টারনেট সংযোগ দেখে আবার চেষ্টা করুন।';

  @override
  String get premiumRetry => 'আবার চেষ্টা করুন';

  @override
  String get redeemTitle => 'কোড দিন';

  @override
  String get redeemSubtitle => 'প্রিমিয়াম কী বা উপহার কোড';

  @override
  String get redeemHint => 'কোড';

  @override
  String get redeemApply => 'জমা দিন';

  @override
  String get redeemCancel => 'বাতিল';

  @override
  String get redeemInvalid =>
      'এটি কোড বলে মনে হচ্ছে না। দেখে নিয়ে আবার চেষ্টা করুন।';

  @override
  String get redeemUnknown =>
      'এই কোডটি আমাদের জানা নেই। দেখে নিয়ে আবার চেষ্টা করুন।';

  @override
  String get redeemExpired => 'এই কোডের মেয়াদ শেষ হয়ে গেছে।';

  @override
  String get redeemRevoked => 'এই কোডটি আর বৈধ নয়।';

  @override
  String get redeemMovedTooOften =>
      'এই প্রিমিয়াম কী সম্প্রতি অনেকবার অন্য ফোনে নেওয়া হয়েছে। পরে আবার চেষ্টা করুন।';

  @override
  String get redeemDevicesFull =>
      'এই প্রিমিয়াম কী যতগুলো ডিভাইসে কাজ করে, সবগুলোতেই ইতিমধ্যে চালু আছে। এর কোনোটি হারিয়ে গেলে বা বদলালে \"সাপোর্ট\"-এ লিখুন, আমরা তার জায়গা খালি করে দেব।';

  @override
  String get redeemExhausted => 'এই কোডটি পুরোপুরি ব্যবহার হয়ে গেছে।';

  @override
  String get redeemAlreadyUsed => 'এই ফোনে এই কোডটি আগেই ব্যবহার হয়েছে।';

  @override
  String get redeemUnmetered =>
      'এই ফোনে আগে থেকেই সীমাহীন ডেটা আছে, তাই এই কোডের দরকার নেই।';

  @override
  String get redeemRateLimited =>
      'অনেকবার চেষ্টা করা হয়েছে। একটু অপেক্ষা করে আবার চেষ্টা করুন।';

  @override
  String get redeemUnavailable =>
      'এটি এই মুহূর্তে পাওয়া যাচ্ছে না। পরে আবার চেষ্টা করুন।';

  @override
  String get redeemNetwork =>
      'সার্ভারে পৌঁছানো যায়নি। ইন্টারনেট সংযোগ দেখে আবার চেষ্টা করুন।';

  @override
  String get redeemFailed => 'কোডটি কাজ করেনি। দেখে নিয়ে আবার চেষ্টা করুন।';

  @override
  String get redeemMoved => 'প্রিমিয়াম এই ফোনে চলে এসেছে।';

  @override
  String redeemPromo(String amount) {
    return 'কোড গ্রহণ করা হয়েছে। $amount বাড়তি ডেটা যোগ হয়েছে।';
  }

  @override
  String get redeemPromoNoAmount =>
      'কোড গ্রহণ করা হয়েছে। বাড়তি ডেটা যোগ হয়েছে।';

  @override
  String get tvScanTitle => 'আপনার ফোনে খুলুন';

  @override
  String get tvScanBody => 'আপনার ফোনের ক্যামেরা এই কোডের দিকে ধরুন।';

  @override
  String get refresh => 'রিফ্রেশ';

  @override
  String get premiumNotNow => 'এখন নয়';

  @override
  String get premiumLimitSheetTitle => 'আজকের ডেটা শেষ';

  @override
  String get premiumLimitWait => 'রিসেটের জন্য অপেক্ষা করুন';

  @override
  String get premiumLimitInvite => 'আরও ডেটার জন্য বন্ধুদের আমন্ত্রণ জানান';

  @override
  String premiumLimitInviteNext(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'আলাদা আলাদা $days দিন',
      one: '$days দিন',
    );
    return 'আপনার পরের বন্ধু $_temp0 Fortiva ব্যবহার করলে দিনে $amount যোগ করে। এটি আজকের ডেটায় যোগ হয় না।';
  }

  @override
  String premiumLimitInviteNextNoDays(String amount) {
    return 'আপনার পরের বন্ধু কিছু সময় Fortiva ব্যবহার করলে দিনে $amount যোগ করে। এটি আজকের ডেটায় যোগ হয় না।';
  }

  @override
  String get premiumLimitInviteNoAmount =>
      'আপনার আমন্ত্রণ জানানো বন্ধুরা Fortiva ব্যবহার শুরু করলে আপনার দৈনিক ডেটায় যোগ করে। এটি আজকের ডেটায় যোগ হয় না।';

  @override
  String get premiumLimitInvitesFull =>
      'আপনার আমন্ত্রণ ইতিমধ্যে যতটা সম্ভব, ততটা ডেটা যোগ করছে।';

  @override
  String get premiumLimitSeeInvites => 'আপনার আমন্ত্রণ দেখুন';

  @override
  String get premiumLimitShareAgain => 'আরেকজন বন্ধুর সাথে শেয়ার করুন';

  @override
  String get premiumLimitHaveKey => 'আমার কাছে প্রিমিয়াম কী আছে';

  @override
  String get premiumNoDailyLimit => 'প্রিমিয়ামে কোনো দৈনিক সীমা নেই।';

  @override
  String get premiumCalmTitle => 'দৈনিক সীমা ছাড়া চান?';

  @override
  String get premiumCalmBody =>
      'প্রিমিয়াম আপনাকে সীমাহীন ডেটা দেয়। আপনার ফ্রি প্ল্যান যেমন আছে তেমনই থাকে।';

  @override
  String get premiumNextStepTitle => 'পরের ধাপ প্রিমিয়াম';

  @override
  String get premiumNextStepBody =>
      'আপনি ইতিমধ্যে সবচেয়ে বেশি ফ্রি ডেটা পাচ্ছেন। প্রিমিয়ামে কোনো দৈনিক সীমা নেই।';

  @override
  String get premiumLockedTag => 'প্রিমিয়াম';

  @override
  String premiumLockedTitle(String place) {
    return 'প্রিমিয়াম দিয়ে $place খুলুন';
  }

  @override
  String get premiumLockedBody =>
      'এই লোকেশনটি প্রিমিয়ামের জন্য। আপনার ফ্রি সার্ভার একই থাকে।';

  @override
  String get premiumHeadlineLimit => 'কোনো দৈনিক সীমা নেই';

  @override
  String premiumHeadlineLocked(String place) {
    return 'প্রিমিয়াম দিয়ে $place খুলুন';
  }

  @override
  String get premiumFreeStays =>
      'প্রিমিয়াম ছাড়াও ফ্রি প্ল্যান কাজ করতে থাকে।';

  @override
  String premiumEndsOn(String date) {
    return '$date তারিখে প্রিমিয়াম শেষ হবে';
  }

  @override
  String get premiumRenewBody =>
      'সীমাহীন ডেটা রাখতে নবায়ন করুন। নবায়ন করলে আপনার বর্তমান শেষ তারিখের পরে সময় যোগ হয়।';

  @override
  String premiumEndedOn(String date) {
    return '$date তারিখে প্রিমিয়াম শেষ হয়েছে। আপনার ফ্রি প্ল্যান ফিরে এসেছে।';
  }

  @override
  String get premiumRenew => 'নবায়ন করুন';

  @override
  String get noticeChannelName => 'Fortiva-র বার্তা';

  @override
  String get noticeChannelDescription => 'Fortiva টিমের খবর ও বার্তা';

  @override
  String get noticesSettingTitle => 'নোটিফিকেশন';

  @override
  String get noticesSettingOn =>
      'চালু। অ্যাপ বন্ধ থাকলেও Fortiva টিমের বার্তা আপনার কাছে পৌঁছাতে পারে।';

  @override
  String get noticesSettingOff =>
      'বন্ধ। অ্যাপ বন্ধ থাকলেও Fortiva টিমের বার্তা পেতে এগুলো চালু করুন।';

  @override
  String get noticesOffCard =>
      'অ্যাপ বন্ধ থাকলেও Fortiva টিমের বার্তা পেতে নোটিফিকেশন চালু করুন।';

  @override
  String get noticesTurnOn => 'চালু করুন';

  @override
  String get backgroundCard =>
      'অ্যাপ বন্ধ থাকলে আপনার ফোন Fortiva টিমের বার্তা আটকে রাখতে পারে। বার্তা যেন আপনার কাছে পৌঁছায়, সেজন্য Fortiva-কে ব্যাকগ্রাউন্ডে চলতে দিন।';

  @override
  String get backgroundHint =>
      'পরের স্ক্রিনে Fortiva বেছে নিন (তালিকায় না থাকলে সব অ্যাপ দেখান)। তারপর এর ব্যাটারি ব্যবহার সীমাবদ্ধ নয় করুন, অথবা এটিকে ব্যাকগ্রাউন্ডে চালু হতে ও চলতে দিন।';

  @override
  String get backgroundAllow => 'অনুমতি দিন';

  @override
  String get backgroundNotNow => 'এখন নয়';

  @override
  String get backgroundSettingTitle => 'অ্যাপ বন্ধ থাকলে বার্তা';

  @override
  String get backgroundSettingSubtitle =>
      'অ্যাপ বন্ধ থাকলেও বার্তা যেন আপনার কাছে পৌঁছায়, সেজন্য Fortiva-কে ব্যাকগ্রাউন্ডে চলতে দিন।';

  @override
  String get backgroundCardData =>
      'অ্যাপ বন্ধ থাকলে আপনার ফোনের ডেটা সেভার Fortiva টিমের বার্তা আটকে দিতে পারে।';

  @override
  String get backgroundHintData =>
      'পরের স্ক্রিনে সীমাহীন ডেটা ব্যবহার চালু করুন।';

  @override
  String get apnGuideTitle => 'এই সিমে আরও স্থির সংযোগ';

  @override
  String get apnGuideBody =>
      'আপনার ফোন এই সিমে IPv6 ব্যবহার করছে না। এটি চালু করলে Fortiva-র সংযুক্ত থাকা সহজ হয়।';

  @override
  String get apnGuideShowMe => 'কীভাবে করবেন দেখান';

  @override
  String get apnGuideNotNow => 'এখন নয়';

  @override
  String get apnGuideSheetTitle => 'এই সিমের জন্য IPv6 চালু করুন';

  @override
  String apnGuideStepOpen(String button) {
    return '\"$button\"-এ ট্যাপ করুন (অথবা যান সেটিংস > সংযোগ > মোবাইল নেটওয়ার্ক > অ্যাক্সেস পয়েন্টের নাম)।';
  }

  @override
  String apnGuideStepAccessPoint(String apn) {
    return 'যে অ্যাক্সেস পয়েন্ট ব্যবহার হচ্ছে ($apn), সেটিতে ট্যাপ করুন।';
  }

  @override
  String get apnGuideStepAccessPointAny =>
      'যে অ্যাক্সেস পয়েন্ট ব্যবহার হচ্ছে, সেটিতে ট্যাপ করুন।';

  @override
  String get apnGuideStepProtocol =>
      '\"APN প্রোটোকল\"-এ ট্যাপ করে \"IPv4/IPv6\" বেছে নিন।';

  @override
  String get apnGuideStepSave =>
      'সংরক্ষণ করুন (Samsung-এ: তিন বিন্দুর মেনু, তারপর সংরক্ষণ)।';

  @override
  String get apnGuideStepRestart => 'মোবাইল ডেটা বন্ধ করে আবার চালু করুন।';

  @override
  String get apnGuideUndo =>
      'মোবাইল ডেটা কাজ করা বন্ধ করলে APN প্রোটোকল আবার IPv4-এ ফিরিয়ে দিন।';

  @override
  String get apnGuideOpenSettings => 'APN সেটিংস খুলুন';

  @override
  String get homeStallSearching =>
      'সংযোগটি কাজ করা বন্ধ করেছে। অন্য পথ খোঁজা হচ্ছে।';

  @override
  String get homeStalled => 'সংযুক্ত, কিন্তু কোনো ডেটা আসা-যাওয়া করছে না';

  @override
  String get peerShareTitle => 'বন্ধুকে সংযোগে সাহায্য করুন';

  @override
  String get peerShareSubtitle => 'Fortiva-র যা দরকার, তা বন্ধুর ফোনে দিন';

  @override
  String get peerShareBody =>
      'বন্ধুর Fortiva সংযোগ করতে না পারলে তার ফোন আপনার ফোন থেকে দরকারি জিনিস নিতে পারে। এটি ইন্টারনেট ছাড়াই কাজ করে।';

  @override
  String peerShareSteps(String action) {
    return 'তার ফোনের Fortiva-তে সেটিংস খুলে $action-এ ট্যাপ করতে বলুন। তারপর এই কোডগুলো একটি একটি করে তাকে দেখান, অথবা এটি তাকে পাঠান।';
  }

  @override
  String get peerShareLoading => 'সবচেয়ে নতুন কপি আনা হচ্ছে';

  @override
  String get peerShareNothing =>
      'এই ফোনে দেওয়ার মতো সাম্প্রতিক কিছু নেই। পরে আবার চেষ্টা করুন।';

  @override
  String peerShareCodeOf(int current, int total) {
    return 'কোড $current/$total';
  }

  @override
  String get peerSharePrevious => 'পেছনে';

  @override
  String get peerShareNext => 'পরবর্তী';

  @override
  String get peerShareCopy => 'কপি করুন';

  @override
  String get peerShareSend => 'পাঠান';

  @override
  String get peerShareCopied =>
      'কপি হয়েছে। বন্ধুকে একটি বার্তায় এটি পেস্ট করে পাঠান।';

  @override
  String get peerReceiveTitle => 'বন্ধুর কাছ থেকে সাহায্য নিন';

  @override
  String get peerReceiveSubtitle => 'যখন আর কিছুতেই সংযোগ হয় না';

  @override
  String peerReceiveBody(String action) {
    return 'যে বন্ধুর Fortiva সংযোগ করতে পারে, তাকে Fortiva-তে সেটিংস খুলে $action-এ ট্যাপ করতে বলুন। তারপর নিচের যেকোনো উপায়ে তার ফোন থেকে এটি নিন।';
  }

  @override
  String peerReceiveBodyIos(String action, String copy) {
    return 'যে বন্ধুর Android বা কম্পিউটারে Fortiva আছে, তাকে Fortiva-তে সেটিংস খুলে $action-এ ট্যাপ করতে বলুন। তারপর তাকে $copy-এ ট্যাপ করে লেখাটি আপনাকে বার্তায় পাঠাতে বলুন, আর সেটি এলে এখানে পেস্ট করুন।';
  }

  @override
  String get peerReceivePhotograph => 'তার কোডগুলোর ছবি তুলুন';

  @override
  String get peerReceivePhotographNext => 'পরের কোডের ছবি তুলুন';

  @override
  String peerReceiveProgress(int have, int total) {
    return '$totalটির মধ্যে $haveটি কোড পড়া হয়েছে';
  }

  @override
  String get peerReceiveFile => 'তার পাঠানো ফাইল খুলুন';

  @override
  String get peerReceivePaste => 'তার পাঠানো জিনিস পেস্ট করুন';

  @override
  String get peerReceiveNoCode =>
      'ওই ছবিতে কোনো কোড পাওয়া যায়নি। পুরো কোডটি দেখা যায় এমনভাবে ফোনটি আরও কাছে ধরুন।';

  @override
  String get peerReceiveRefused =>
      'Fortiva এটি ব্যবহার করতে পারছে না। আপনার বন্ধুকে আবার পাঠাতে বলুন।';

  @override
  String get peerReceiveNotNewer =>
      'এটি বা এর চেয়ে নতুন কিছু আপনার কাছে আগেই আছে। আবার সংযোগের চেষ্টা করুন, অথবা অন্য কোনো বন্ধুকে বলুন।';

  @override
  String get peerReceiveTaken => 'হয়ে গেছে। সংযোগ করতে বোতামে ট্যাপ করুন।';

  @override
  String get peerReceiveUnavailable =>
      'এই ফোন এটি করতে পারে না। অন্য উপায়ে চেষ্টা করুন।';

  @override
  String get peerReceiveNothingToPaste =>
      'এখনও কিছু কপি করা হয়নি। আপনার বন্ধুর পাঠানো জিনিস কপি করে আবার এখানে ট্যাপ করুন।';

  @override
  String get peerOfferBody =>
      'এখনও সংযোগ হচ্ছে না? যে বন্ধুর Fortiva কাজ করে, সে তার ফোন থেকে সাহায্য করতে পারে।';

  @override
  String get peerOfferBodyIos =>
      'এখনও সংযোগ হচ্ছে না? যে বন্ধুর Android বা কম্পিউটারে Fortiva আছে, সে সাহায্য করতে পারে।';

  @override
  String get peerReceiveAgain =>
      'এই কোডটি আপনার কাছে আগেই আছে। আপনার বন্ধুকে পরেরটি দেখাতে বলুন।';

  @override
  String get peerReceivePasteNotOurs =>
      'আপনি যা কপি করেছেন তা Fortiva-র নয়। আপনার বন্ধুর পুরো বার্তাটি কপি করে আবার চেষ্টা করুন।';

  @override
  String peerReceiveNoPhoto(String action) {
    return 'ক্যামেরা ছবিটি ফেরত দেয়নি। ক্যামেরা অ্যাপ দিয়ে ছবি তুলুন, তারপর $action-এ ট্যাপ করুন।';
  }

  @override
  String get peerReceiveFileHint =>
      'মেসেঞ্জার থেকে আসা ফাইল হয়তো আগে ডাউনলোড ফোল্ডারে সংরক্ষণ করতে হবে।';

  @override
  String get homeTryingBackup =>
      'আর কিছুতে সংযোগ হয়নি। এখন একটি ব্যাকআপ নেটওয়ার্ক চেষ্টা করা হচ্ছে।';

  @override
  String get homeConnectedBackup => 'একটি ব্যাকআপ নেটওয়ার্কের মাধ্যমে সংযুক্ত';

  @override
  String get backupNetwork => 'ব্যাকআপ নেটওয়ার্ক';

  @override
  String get backupNetworkTitle => 'ব্যাকআপ নেটওয়ার্ক';

  @override
  String get backupNetworkCaption =>
      'আর কিছুতে সংযোগ না হলে ব্যবহার হয়। এটি আমাদের সার্ভারের চেয়ে ধীর হতে পারে।';

  @override
  String get backupNetworkPlace => 'লোকেশন নিজে থেকে বেছে নেওয়া হয়েছে';

  @override
  String get speedTestStart => 'পরীক্ষা শুরু করুন';

  @override
  String get speedTestAgain => 'আবার পরীক্ষা করুন';

  @override
  String get speedTestRunning => 'পরীক্ষা চলছে';

  @override
  String get speedTestIdle => 'এই মুহূর্তে আপনার সংযোগ কত দ্রুত, তা দেখুন।';

  @override
  String get speedTestPhasePing => 'সাড়া দেওয়ার সময় যাচাই হচ্ছে';

  @override
  String get speedTestPhaseDownload => 'ডাউনলোডের গতি মাপা হচ্ছে';

  @override
  String get speedTestPhaseUpload => 'আপলোডের গতি মাপা হচ্ছে';

  @override
  String get speedTestDone => 'পরীক্ষা শেষ';

  @override
  String get speedTestFailed =>
      'পরীক্ষাটি শেষ করা যায়নি। আপনার ইন্টারনেট দেখে আবার চেষ্টা করুন।';

  @override
  String get speedTestUnit => 'Mbps';

  @override
  String get ipAddressLabel => 'IP ঠিকানা';

  @override
  String get ipCopied => 'ঠিকানা কপি হয়েছে';

  @override
  String get ipLocation => 'লোকেশন';

  @override
  String get ipProvider => 'ইন্টারনেট প্রোভাইডার';

  @override
  String get ipOrganization => 'প্রতিষ্ঠান';

  @override
  String get ipTimeZone => 'টাইম জোন';

  @override
  String get ipCoordinates => 'স্থানাঙ্ক';

  @override
  String get ipCheckFailed => 'আপনার ঠিকানা যাচাই করা যায়নি';

  @override
  String get historyAverage => 'গড় সংযোগ';

  @override
  String get historyRecentDays => 'সাম্প্রতিক দিনগুলো';

  @override
  String yesterdayAt(String time) {
    return 'গতকাল $time';
  }

  @override
  String dateAt(String date, String time) {
    return '$date, $time';
  }

  @override
  String durationSeconds(int seconds) {
    return '$seconds সেকেন্ড';
  }

  @override
  String get stageOwn => 'Fortiva সার্ভার';

  @override
  String get stageCommunity => 'কমিউনিটি সার্ভার';

  @override
  String get stageCommunityIos => 'Fortiva-র শেয়ার করা সার্ভার';

  @override
  String stageProgress(int n, int total) {
    return 'ধাপ $n/$total';
  }

  @override
  String get stageTryingOwn => 'Fortiva সার্ভার চেষ্টা করা হচ্ছে';

  @override
  String get stageTryingCommunity => 'কমিউনিটি সার্ভার চেষ্টা করা হচ্ছে';

  @override
  String get stageTryingCommunityIos =>
      'Fortiva-র শেয়ার করা সার্ভার চেষ্টা করা হচ্ছে';

  @override
  String get stageOwnFailedTryingCommunity =>
      'এখানে Fortiva সার্ভারে সংযোগ হয়নি। কমিউনিটি সার্ভার চেষ্টা করা হচ্ছে।';

  @override
  String get stageOwnFailedTryingCommunityIos =>
      'এখানে আপনার সার্ভারে সংযোগ হয়নি। Fortiva-র শেয়ার করা সার্ভার চেষ্টা করা হচ্ছে।';

  @override
  String stageLastWorked(String server) {
    return 'শেষ যে সার্ভার কাজ করেছিল: $server';
  }

  @override
  String stageTriedBlocked(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countটি পথ চেষ্টা করা হয়েছে, এখানে বন্ধ',
      one: '$countটি পথ চেষ্টা করা হয়েছে, এখানে বন্ধ',
    );
    return '$_temp0';
  }

  @override
  String stageTriedFailed(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countটি পথ চেষ্টা করা হয়েছে, কোনোটিতে সংযোগ হয়নি',
      one: '$countটি পথ চেষ্টা করা হয়েছে, সংযোগ হয়নি',
    );
    return '$_temp0';
  }

  @override
  String get stageNotConnected => 'সংযোগ হয়নি';

  @override
  String get stageConnected => 'এখানে সংযোগ হয়েছে';

  @override
  String get stageSkipped => 'এবার বাদ দেওয়া হয়েছে';

  @override
  String stageMoreToCheck(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'আরও $countটি পথ যাচাই বাকি',
      one: 'আরও $countটি পথ যাচাই বাকি',
    );
    return '$_temp0';
  }

  @override
  String stageNextTry(String stage, String time) {
    return '$time পরে $stage দিয়ে পরের চেষ্টা শুরু হবে';
  }

  @override
  String get searchSlowHint =>
      'এতে এক-দুই মিনিট লাগতে পারে। খোঁজা থামাতে বোতামে ট্যাপ করুন।';

  @override
  String get searchStopped => 'খোঁজা থামানো হয়েছে';

  @override
  String get homeConnectedCommunity =>
      'একটি কমিউনিটি সার্ভারের মাধ্যমে সংযুক্ত';

  @override
  String get stageGettingServers => 'আপনার সার্ভার আনা হচ্ছে';

  @override
  String stageNextTryStarting(String stage) {
    return '$stage দিয়ে পরের চেষ্টা শুরু হচ্ছে';
  }

  @override
  String get vpnPermissionDenied =>
      'VPN সংযোগের জন্য Android অনুমতি পায়নি। আবার চেষ্টা করুন, আর Android জিজ্ঞেস করলে \"ঠিক আছে\" বেছে নিন।';

  @override
  String vpnPermissionBlockedBy(String app) {
    return '$app সর্বদা-চালু VPN হিসেবে সেট করা আছে, তাই Android অন্য কোনো VPN চালু হতে দেবে না। VPN সেটিংস খুলুন, $app-এর জন্য সর্বদা-চালু বন্ধ করুন, তারপর আবার চেষ্টা করুন।';
  }

  @override
  String get vpnPermissionBlocked =>
      'Android VPN অনুমতির অনুরোধটি বন্ধ করে দিয়েছে। অন্য কোনো VPN অ্যাপ সর্বদা-চালু হিসেবে সেট করা থাকলে VPN সেটিংস থেকে সেটি বন্ধ করুন, তারপর আবার চেষ্টা করুন।';

  @override
  String get vpnPermissionUnavailable =>
      'এই ডিভাইস VPN অনুমতির অনুরোধ দেখায়নি। অন্য কোনো VPN অ্যাপ সর্বদা-চালু হিসেবে সেট করা থাকলে সেটি বন্ধ করুন। কিছু টিভি বক্স VPN অ্যাপ একেবারেই চালাতে দেয় না।';

  @override
  String get vpnPermissionGrantedNoLink =>
      'Android VPN সংযোগের অনুমতি দিয়েছে। সংযোগ করতে আবার চেষ্টা করুন।';

  @override
  String get vpnPermissionTryAgain => 'আবার চেষ্টা করুন';

  @override
  String get trayOpen => 'Fortiva VPN খুলুন';

  @override
  String get trayQuit => 'Fortiva VPN বন্ধ করুন';

  @override
  String get trayStillRunning =>
      'Fortiva VPN এখনও চলছে। এটি খুলতে, সংযোগ বিচ্ছিন্ন করতে বা বন্ধ করতে এর আইকন ব্যবহার করুন।';

  @override
  String get eventGiftTitle => 'আপনার জন্য একটি উপহার';

  @override
  String eventGiftBody(String amount, String date) {
    return '$date পর্যন্ত প্রতিদিন $amount অতিরিক্ত ডেটা পান।';
  }

  @override
  String get eventGiftButton => 'আপনার উপহার নিন';

  @override
  String eventGiftAdded(String amount, String date) {
    return 'উপহার যোগ হয়েছে: $date পর্যন্ত প্রতিদিন $amount অতিরিক্ত ডেটা।';
  }

  @override
  String get eventGiftWaiting => 'আপনার উপহার অপেক্ষা করছে';

  @override
  String get eventGiftGetIt => 'নিন';

  @override
  String get eventGiftTryAgain => 'উপহারটি যোগ হয়নি। আবার চেষ্টা করুন।';

  @override
  String get eventGiftClose => 'বন্ধ করুন';

  @override
  String eventGiftQuotaPart(String amount) {
    return '$amount দৈনিক উপহারসহ';
  }

  @override
  String eventGiftDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days দিন',
    );
    return '$_temp0';
  }

  @override
  String eventGiftPremiumBody(String days, String date) {
    return '$days প্রিমিয়াম পান। আপনার বর্তমান প্রিমিয়াম শেষ হলে এটি শুরু হবে। $date পর্যন্ত উপহারটি নেওয়া যাবে।';
  }

  @override
  String eventGiftPremiumAdded(String days) {
    return 'উপহার যোগ হয়েছে: $days প্রিমিয়াম।';
  }

  @override
  String eventGiftPremiumUntil(String date) {
    return 'আপনার প্রিমিয়াম এখন $date পর্যন্ত চলবে।';
  }

  @override
  String codeTermsTitle(String code) {
    return 'কোড $code';
  }

  @override
  String codeGiftLine(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'প্রতিদিন $amount বাড়তি ডেটা, $days দিনের জন্য',
      one: 'প্রতিদিন $amount বাড়তি ডেটা, ১ দিনের জন্য',
    );
    return '$_temp0';
  }

  @override
  String codeGiftDaily(String amount) {
    return 'প্রতিদিন $amount বাড়তি ডেটা';
  }

  @override
  String codeDiscountLine(int percent) {
    return 'প্রিমিয়ামে $percent% ছাড়';
  }

  @override
  String codeDiscountMonths(int percent, int months) {
    String _temp0 = intl.Intl.pluralLogic(
      months,
      locale: localeName,
      other: 'প্রথম $months মাস প্রিমিয়ামে $percent% ছাড়',
      one: 'প্রথম মাসে প্রিমিয়ামে $percent% ছাড়',
    );
    return '$_temp0';
  }

  @override
  String codeBuyBy(String date) {
    return 'ছাড় পেতে $date-এর মধ্যে প্রিমিয়াম কিনুন।';
  }

  @override
  String get codeNewSubscribers =>
      'শুধু যদি আপনার আগে কখনো প্রিমিয়াম না থাকে।';

  @override
  String get codeNothingHere =>
      'এই কোড এই ডিভাইসে কিছু যোগ করে না। এটি দিলে এর নির্মাতাকে সমর্থন করা হয়।';

  @override
  String codeUntil(String date) {
    return 'আপনি $date পর্যন্ত এই কোড দিতে পারবেন।';
  }

  @override
  String codeTermsChange(String date) {
    return 'এর শর্ত $date-এ বদলাবে।';
  }

  @override
  String get codeEnded => 'এই কোডের মেয়াদ শেষ।';

  @override
  String get codePaused => 'এই কোড এখন বন্ধ আছে। পরে আবার চেষ্টা করুন।';

  @override
  String get codeNotStarted => 'এই কোড এখনো শুরু হয়নি।';

  @override
  String get codeAlreadyUsed => 'এই ডিভাইস ইতিমধ্যে এই কোড ব্যবহার করছে।';

  @override
  String get codeOneOnly =>
      'এই ডিভাইস ইতিমধ্যে অন্য একজন নির্মাতার কোড ব্যবহার করছে।';

  @override
  String get codeNotEligible =>
      'এই কোড শুধু Fortiva-র নতুন ব্যবহারকারীদের জন্য।';

  @override
  String get codeApplied => 'কোড প্রয়োগ হয়েছে।';

  @override
  String codeAppliedGift(String amount, String date) {
    return 'কোড প্রয়োগ হয়েছে। $date পর্যন্ত প্রতিদিন $amount বাড়তি ডেটা।';
  }

  @override
  String codeAppliedDiscount(int percent, String date) {
    return 'কোড প্রয়োগ হয়েছে। $date পর্যন্ত প্রিমিয়ামে $percent% ছাড়।';
  }

  @override
  String get creatorCodeEnter => 'নির্মাতার কোড দিন';

  @override
  String get creatorCodeLine => 'কোনো ভিডিও বা পোস্টের কোড';

  @override
  String yourCodeTitle(String code) {
    return 'আপনার কোড: $code';
  }

  @override
  String yourCodeGift(String amount, String date) {
    return '$date পর্যন্ত প্রতিদিন $amount বাড়তি ডেটা';
  }

  @override
  String yourCodeDiscount(int percent, String date) {
    return '$date পর্যন্ত প্রিমিয়ামে $percent% ছাড়';
  }

  @override
  String get yourCodeSupports => 'আপনি এই কোডের নির্মাতাকে সমর্থন করছেন।';

  @override
  String get codeOfferLine => 'আপনার নির্মাতার কোডসহ দাম।';

  @override
  String codeOfferNextMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'তারপর আরও $count মাস প্রতি মাসে $price।',
      one: 'তারপর আরও ১ মাস $price।',
    );
    return '$_temp0';
  }

  @override
  String get codeOfferNotHere =>
      'আপনার নির্মাতার কোডসহ দাম এখানে পাওয়া যাচ্ছে না। এটি সাধারণ দাম।';

  @override
  String get codeOfferNotHereDiscount =>
      'আপনার নির্মাতার কোডসহ দাম এখানে পাওয়া যাচ্ছে না।';
}
