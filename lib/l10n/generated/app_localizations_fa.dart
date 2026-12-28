// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Persian (`fa`).
class SFa extends S {
  SFa([String locale = 'fa']) : super(locale);

  @override
  String get appTitle => 'Fortiva VPN';

  @override
  String get statusDisconnected => 'وصل نیست';

  @override
  String get statusConnecting => 'در حال اتصال';

  @override
  String get statusConnected => 'وصل شد';

  @override
  String get statusDisconnecting => 'در حال قطع';

  @override
  String get statusError => 'خطا';

  @override
  String get statusVerifying => 'در حال بررسی...';

  @override
  String get disconnect => 'قطع اتصال';

  @override
  String get connectBtn => 'اتصال';

  @override
  String get disconnectBtn => 'قطع اتصال';

  @override
  String get pleaseWait => 'لطفاً صبر کنید';

  @override
  String get locationLabel => 'موقعیت';

  @override
  String get selectServer => 'یک موقعیت انتخاب کنید';

  @override
  String get serverLocation => 'موقعیت';

  @override
  String placeCityCountry(String city, String country) {
    return '$city، $country';
  }

  @override
  String get searchServers => 'جستجوی سرور';

  @override
  String get locationsTitle => 'موقعیت‌ها';

  @override
  String get sortLatency => 'مرتب‌سازی: تأخیر';

  @override
  String get sortAZ => 'مرتب‌سازی: الف-ی';

  @override
  String get sortedByLatency => 'بر اساس تأخیر مرتب شده';

  @override
  String get sortedAZ => 'مرتب شده الفبایی';

  @override
  String get pingAll => 'تست همه';

  @override
  String get pinging => 'در حال پینگ...';

  @override
  String get ping => 'پینگ';

  @override
  String get stop => 'توقف';

  @override
  String get fastestServer => 'سریع‌ترین';

  @override
  String get timeout => 'وقفه';

  @override
  String get tabCommunity => 'عمومی';

  @override
  String get tabFree => 'رایگان';

  @override
  String get tabPremium => 'ویژه';

  @override
  String get noCommunityServers => 'هنوز سرور عمومی وجود ندارد';

  @override
  String get communityLoadFailed => 'این فهرست بارگذاری نشد';

  @override
  String get communityRetry => 'دوباره تلاش کنید';

  @override
  String get officialTabExplainer =>
      'این سرورها را خود Fortiva اداره و نگهداری می‌کند و بین همه کاربران اپ مشترک است. از اینجا شروع کنید.';

  @override
  String get communityTabExplainer =>
      'سرورهای عمومی که دیگران به اشتراک گذاشته‌اند. ممکن است مشکلی نداشته باشند، اما فورتیوا آن‌ها را اداره نمی‌کند. سرعت و در دسترس بودنشان متفاوت است.';

  @override
  String get noFreeServers => 'هنوز سرور رایگان وجود ندارد';

  @override
  String get noPremiumServers => 'هنوز سرور ویژه وجود ندارد';

  @override
  String noResultsFor(String query) {
    return 'نتیجه‌ای برای «$query» یافت نشد';
  }

  @override
  String get proBadge => 'ویژه';

  @override
  String get freeBadge => 'رایگان';

  @override
  String get settings => 'تنظیمات';

  @override
  String get connection => 'اتصال';

  @override
  String get dnsConfiguration => 'DNS';

  @override
  String get customDns => 'استفاده از DNS دلخواه';

  @override
  String get blockAdultTitle => 'مسدود کردن محتوای بزرگسالان';

  @override
  String get blockAdultSubtitle =>
      'سایت‌های شناخته‌شدهٔ بزرگسالان تا وقتی فورتیوا وصل است باز نمی‌شوند. با تغییر این گزینه، فورتیوا دوباره وصل می‌شود.';

  @override
  String get directCountryTitle => 'سایت‌های یک کشور بدون VPN';

  @override
  String get directCountrySubtitle =>
      'سایت‌ها و آدرس‌های کشوری که انتخاب می‌کنید مستقیم باز می‌شوند و از فورتیوا رد نمی‌شوند. سریع‌تر باز می‌شوند، سایت‌هایی که بازدیدکنندهٔ خارج از کشور را نمی‌پذیرند هم کار می‌کنند و از سهمیهٔ شما کم نمی‌شوند. ارائه‌دهندهٔ اینترنت شما این بازدیدها را می‌بیند. بقیهٔ ترافیک از فورتیوا رد می‌شود.';

  @override
  String get directCountryOff => 'خاموش';

  @override
  String get directCountryOffDetail => 'همه چیز از فورتیوا رد می‌شود';

  @override
  String get directCountryPickTitle => 'انتخاب کشور';

  @override
  String get directCountrySearch => 'جستجوی کشور';

  @override
  String get directCountryDeviceRegion => 'منطقهٔ این دستگاه';

  @override
  String get directCountryNoMatch => 'کشوری پیدا نشد';

  @override
  String get about => 'درباره';

  @override
  String get privacyPolicy => 'سیاست حفظ حریم خصوصی';

  @override
  String get contactUs => 'تماس با ما';

  @override
  String get rateOnGooglePlay => 'امتیاز به فورتیوا در گوگل پلی';

  @override
  String get website => 'وب‌سایت';

  @override
  String get copyright => '© ۲۰۲۶ Fortiva';

  @override
  String get version => 'نسخه';

  @override
  String get language => 'زبان';

  @override
  String get languageSubtitle => 'زبان نمایش برنامه';

  @override
  String get whatIsDns => 'DNS چیست؟';

  @override
  String get dnsExplanation =>
      'DNS نام سایت‌ها را به آدرسی تبدیل می‌کند که دستگاه شما می‌تواند به آن وصل شود. انتخاب DNS دیگر می‌تواند باعث شود سایت‌ها سریع‌تر باز شوند و به باز شدن سایت‌های مسدود کمک کند.';

  @override
  String get configuration => 'تنظیمات';

  @override
  String get primaryDns => 'DNS اصلی';

  @override
  String get primaryDnsHint => 'پیش‌فرض: 1.1.1.1';

  @override
  String get secondaryDns => 'DNS دوم (اختیاری)';

  @override
  String get secondaryDnsHint => 'پیش‌فرض: 8.8.8.8';

  @override
  String get saveConfiguration => 'ذخیره';

  @override
  String get dnsSaved => 'تنظیمات DNS ذخیره شد';

  @override
  String get invalidPrimaryDns => 'آدرس DNS اصلی معتبر نیست';

  @override
  String get invalidSecondaryDns => 'آدرس DNS دوم معتبر نیست';

  @override
  String get statistics => 'تاریخچه';

  @override
  String get overview => 'نمای کلی';

  @override
  String get connectionsLabel => 'اتصال‌ها';

  @override
  String get totalTime => 'مدت اتصال';

  @override
  String get dataUsage => 'مصرف داده';

  @override
  String get uploaded => 'آپلود شده';

  @override
  String get downloaded => 'دانلود شده';

  @override
  String get total => 'مجموع';

  @override
  String lastUpdated(String date) {
    return 'آخرین به‌روزرسانی: $date';
  }

  @override
  String today(String time) {
    return 'امروز ساعت $time';
  }

  @override
  String get yesterday => 'دیروز';

  @override
  String daysAgo(int count) {
    return '$count روز پیش';
  }

  @override
  String get noDataYet => 'هنوز داده‌ای وجود ندارد';

  @override
  String get connectToStart => 'برای شروع ثبت، وصل شوید';

  @override
  String get errorConnectionFailed => 'اتصال برقرار نشد';

  @override
  String get errorServerNotWorking =>
      'این موقعیت کار نمی‌کند، یکی دیگر را امتحان کنید';

  @override
  String get errorServerNotForwarding =>
      'این موقعیت ترافیک را عبور نمی‌دهد، یکی دیگر را امتحان کنید';

  @override
  String get errorUnexpected => 'خطای غیرمنتظره';

  @override
  String get errorDisconnectionFailed => 'قطع اتصال انجام نشد';

  @override
  String get errorFailedToRegister => 'ثبت دستگاه ناموفق';

  @override
  String get ipInformation => 'بررسی آی‌پی من';

  @override
  String get connectionAnalytics => 'تاریخچه';

  @override
  String get recentSessions => 'اتصال‌های اخیر';

  @override
  String get speedTest => 'تست سرعت';

  @override
  String get startTest => 'شروع تست';

  @override
  String get download => 'دانلود';

  @override
  String get upload => 'آپلود';

  @override
  String get testingViaVpn => 'تست از طریق VPN';

  @override
  String get testingDirect => 'تست اتصال مستقیم';

  @override
  String get splitTunneling => 'تونل تقسیم';

  @override
  String get splitTunnelingDescription =>
      'دسته‌بندی‌های برنامه‌هایی که از تونل VPN عبور می‌کنند را انتخاب کنید.';

  @override
  String get enableSplitTunneling => 'فعال‌سازی تونل تقسیم';

  @override
  String get splitTunnelActive => 'برنامه‌های انتخاب شده VPN را دور می‌زنند';

  @override
  String get splitTunnelInactive => 'تمام ترافیک از VPN عبور می‌کند';

  @override
  String get bypassVpnFor => 'عبور از VPN برای';

  @override
  String get tools => 'ابزارها';

  @override
  String get settingsGeneral => 'عمومی';

  @override
  String get shareDiagnosticsTitle => 'اشتراک‌گذاری اطلاعات عیب‌یابی اتصال';

  @override
  String get shareDiagnosticsBody =>
      'گزارش اتصال‌ها، اپراتور و کشور شما، مدل گوشی و نسخه اندروید، اینکه به گفتهٔ گوگل پلی برنامه را از کجا پیدا کرده‌اید، اینکه پیام‌ها، پیشنهادهای پریمیوم و کارت دعوت ما را دیده‌اید یا روی آن‌ها زده‌اید، اینکه برنامه چه زمانی از گوگل پلی درخواست امتیاز کرده است، اینکه گوگل پلی روی گوشی شما پریمیوم می‌فروشد یا نه، و اینکه وقتی خواستید پریمیوم بخرید چه شد فرستاده می‌شود. تا وقتی این گزینه روشن است، برنامه در پس‌زمینه سرورها را هم آزمایش می‌کند، از جمله سرورهای عمومی که دیگران به اشتراک گذاشته‌اند. با خاموش کردنش این آزمایش‌ها متوقف می‌شوند. ما هرگز صفحه‌هایی را که باز می‌کنید یا چیزی را که می‌فرستید نمی‌بینیم.';

  @override
  String get shareDiagnosticsBodyIos =>
      'گزارش اتصال‌ها، کشور شما، مدل دستگاه و نسخه سیستم‌عامل، و اینکه پیام‌ها و کارت دعوت ما را دیده‌اید یا روی آن‌ها زده‌اید فرستاده می‌شود. تا وقتی این گزینه روشن است، برنامه در پس‌زمینه سرورها را هم آزمایش می‌کند. با خاموش کردنش این آزمایش‌ها متوقف می‌شوند. ما هرگز صفحه‌هایی را که باز می‌کنید یا چیزی را که می‌فرستید نمی‌بینیم.';

  @override
  String get shareDiagnosticsBodyDesktop =>
      'گزارش اتصال‌ها، کشور شما، و اینکه پیام‌ها، پیشنهادهای پریمیوم و کارت دعوت ما را دیده‌اید یا روی آن‌ها کلیک کرده‌اید فرستاده می‌شود. تا وقتی این گزینه روشن است، برنامه در پس‌زمینه سرورها را هم آزمایش می‌کند، از جمله سرورهای عمومی که دیگران به اشتراک گذاشته‌اند. با خاموش کردنش این آزمایش‌ها متوقف می‌شوند. ما هرگز صفحه‌هایی را که باز می‌کنید یا چیزی را که می‌فرستید نمی‌بینیم.';

  @override
  String get firstRunDataTitle => 'حریم خصوصی شما';

  @override
  String get firstRunDataIntro =>
      'برای اجرای سرویس، این‌ها را جمع‌آوری می‌کنیم:';

  @override
  String get firstRunDataDevice => 'یک شناسه برای این دستگاه، و نسخه برنامه';

  @override
  String get firstRunDataPlace => 'زبان و کشور شما';

  @override
  String get firstRunDataUsage =>
      'حجمی که مصرف می‌کنید، برای محاسبهٔ سهمیهٔ روزانه';

  @override
  String get firstRunDataTyped =>
      'آنچه برای پشتیبانی می‌نویسید، و کدهایی که وارد می‌کنید';

  @override
  String get firstRunDataPurchases =>
      'خریدهای پریمیومی که در برنامه انجام می‌دهید';

  @override
  String get firstRunDataDiagnosticsOn =>
      'به‌طور پیش‌فرض روشن است. هر وقت بخواهید می‌توانید آن را در تنظیمات خاموش کنید.';

  @override
  String get firstRunDataContinue => 'ادامه';

  @override
  String firstRunDataTerms(String terms) {
    return 'با ادامه دادن، $terms را می‌پذیرید';
  }

  @override
  String get firstRunDataTermsLink => 'شرایط استفاده از خدمات';

  @override
  String get security => 'امنیت';

  @override
  String get privacyDashboard => 'داشبورد حریم خصوصی';

  @override
  String get privacyDashboardSubtitle => 'آدرس آی‌پی شما و موقعیت آن';

  @override
  String get connectionAnalyticsSubtitle => 'تاریخچه جلسات و نمودارها';

  @override
  String get speedTestSubtitle => 'سرعت اتصال خود را تست کنید';

  @override
  String get splitTunnelingSubtitle => 'مسیریابی VPN برنامه‌ها';

  @override
  String get splashTagline => 'دسترسی آزاد و امن، هر جا که هستید';

  @override
  String get openSourceLicence => 'مجوز متن‌باز';

  @override
  String get sourceOfferTitle => 'مجوز متن‌باز';

  @override
  String get sourceOfferBody =>
      'فورتیوا نرم‌افزار آزاد است و تحت مجوز GNU GPL نسخه ۳ منتشر می‌شود. این برنامه بر پایه Xray-core و چند پروژه متن‌باز دیگر ساخته شده است.\n\nشما حق دارید کد کامل همان نسخه‌ای را که نصب کرده‌اید دریافت کنید. برای درخواست، شماره نسخه برنامه را به admin@fortivavpn.com ایمیل کنید. این پیشنهاد تا سه سال از تاریخ دریافت این نسخه معتبر است.';

  @override
  String get close => 'بستن';

  @override
  String get account => 'حساب کاربری';

  @override
  String get deleteAccount => 'حذف حساب کاربری';

  @override
  String get deleteAccountSubtitle =>
      'این دستگاه و داده‌های شما برای همیشه پاک می‌شود';

  @override
  String get deleteAccountConfirmTitle => 'حساب کاربری خود را حذف می‌کنید؟';

  @override
  String get deleteAccountConfirmBody =>
      'با این کار ثبت دستگاه شما، اطلاعات ورودی‌ای که برای این دستگاه روی سرورهای ما ساخته شده و پیام‌های گفتگوی شما با پشتیبانی حذف می‌شود. سابقه اتصال روی همین گوشی هم پاک می‌شود.\n\nاین کار برگشت‌پذیر نیست. هر وقت خواستید می‌توانید دوباره برنامه را باز کنید و از نو شروع کنید.';

  @override
  String deleteAccountConfirmRetention(int days) {
    return 'پرونده حساب شما بی‌درنگ حذف می‌شود. نسخه‌های موجود در گزارش‌های سرورهای ما ظرف $days روز پاک می‌شوند.';
  }

  @override
  String get deleteAccountConfirmRetentionNoDays =>
      'پرونده حساب شما بی‌درنگ حذف می‌شود. نسخه‌های موجود در گزارش‌های سرورهای ما بعداً، در مهلتی که سیاست حریم خصوصی ما تعیین کرده است، پاک می‌شوند.';

  @override
  String get deleteAccountCancel => 'حساب من بماند';

  @override
  String get deleteAccountConfirm => 'حذف';

  @override
  String get deleteAccountInProgress => 'در حال حذف حساب کاربری';

  @override
  String get deleteAccountDone => 'حساب کاربری شما حذف شد.';

  @override
  String get deleteAccountFailed =>
      'حذف حساب انجام نشد. اتصال خود را بررسی کنید و دوباره تلاش کنید.';

  @override
  String get homeTapToConnect => 'برای اتصال ضربه بزنید';

  @override
  String get homeChecking => 'در حال بررسی اتصال';

  @override
  String get homePreparing => 'در حال آماده‌سازی دسترسی شما';

  @override
  String get homeDisconnecting => 'در حال قطع اتصال';

  @override
  String get homeFindingPath => 'در حال یافتن مسیر';

  @override
  String get diagCheckingInternet => 'بررسی اینترنت گوشی';

  @override
  String get diagInternationalCut => 'اینترنت بین‌الملل روی این شبکه قطع است';

  @override
  String diagPathRow(String city, int n) {
    return '$city، مسیر $n';
  }

  @override
  String get diagOpen => 'باز';

  @override
  String get diagBlocked => 'مسدود';

  @override
  String get diagSkipped => 'امروز رد شد';

  @override
  String diagConnectingThrough(String city) {
    return 'اتصال از طریق $city';
  }

  @override
  String get diagVerifying => 'بررسی عبور ترافیک';

  @override
  String get diagNoInternet => 'گوشی شما الان به اینترنت وصل نیست.';

  @override
  String get diagCutOff =>
      'شبکه شما الان به اینترنت بین‌الملل دسترسی ندارد. برای تلاش دوباره ضربه بزنید.';

  @override
  String get diagNothingOpen =>
      'همه مسیرها الان مسدود هستند. برای تلاش دوباره ضربه بزنید.';

  @override
  String get homeTryingAgain =>
      'همه مسیرها الان مسدود هستند. کمی بعد دوباره تلاش می‌کنیم.';

  @override
  String get homeCutOffTryingAgain =>
      'شبکه شما الان به اینترنت بین‌الملل دسترسی ندارد. کمی بعد دوباره تلاش می‌کنیم.';

  @override
  String get homeOfflineTryingAgain =>
      'گوشی شما الان به اینترنت وصل نیست. کمی بعد دوباره تلاش می‌کنیم.';

  @override
  String get diagPathFailed =>
      'مسیر باز بود ولی تونل برقرار نشد. برای تلاش دوباره ضربه بزنید.';

  @override
  String get openVpnSettings => 'باز کردن تنظیمات VPN';

  @override
  String get killSwitchTitle => 'مسدود کردن اینترنت بدون VPN';

  @override
  String get killSwitchSubtitle =>
      'اندروید می‌تواند تا وقتی فورتیوا وصل نیست، همهٔ اینترنت این گوشی را مسدود کند.';

  @override
  String get killSwitchSteps =>
      'در تنظیمات VPN اندروید، روی چرخ‌دندهٔ کنار Fortiva VPN بزنید. «VPN همیشه روشن» و بعد «اتصالات مسدود‌شده بدون VPN» را روشن کنید.';

  @override
  String get killSwitchUndo =>
      'تا وقتی روشن است، برنامه‌های دیگر تا وصل شدن فورتیوا اینترنت ندارند. برای برگرداندنش، همان‌جا «اتصالات مسدود‌شده بدون VPN» را خاموش کنید.';

  @override
  String get yourServer => 'سرور شما';

  @override
  String get yourServerCaption =>
      'توسط Fortiva اداره می‌شود، با اطلاعات ورودی فقط برای همین دستگاه.';

  @override
  String get ourServer => 'سرور ما';

  @override
  String get ourServerCaption =>
      'توسط Fortiva اداره می‌شود و بین همه مشترک است. تا آماده شدن دسترسی شما استفاده می‌شود.';

  @override
  String get communityServer => 'سرور عمومی';

  @override
  String get communityServerCaption =>
      'سرور عمومی‌ای که دیگران به اشتراک گذاشته‌اند. فورتیوا آن را اداره نمی‌کند.';

  @override
  String communityServerNumber(String n) {
    return 'سرور عمومی $n';
  }

  @override
  String get myServersTitle => 'سرورهای شما';

  @override
  String get myServersExplainer =>
      'هر دستگاه Fortiva در هر موقعیت، اطلاعات ورودی مخصوص خودش را روی سرورهای ما دارد. این اطلاعات فقط به همین نصب تعلق دارد. نیازی به حساب کاربری نیست.';

  @override
  String get myServersInUse => 'در حال استفاده';

  @override
  String get myServersEmpty => 'هنوز سروری اختصاص داده نشده است';

  @override
  String get myServersRetry => 'دوباره تلاش کنید';

  @override
  String get myServersPlaceUnavailable =>
      'این موقعیت الان در دسترس نیست. بعداً دوباره امتحان کنید.';

  @override
  String get myServersBlockedTitle => 'حجم امروز شما تمام شده است';

  @override
  String get myServersBlockedWait =>
      'سهمیه شما به‌طور خودکار ریست می‌شود. کمی بعد دوباره سر بزنید.';

  @override
  String myServersMoved(String place) {
    return 'اکنون از $place استفاده می‌شود';
  }

  @override
  String get copyLink => 'کپی لینک';

  @override
  String get linkCopied => 'لینک کپی شد';

  @override
  String quotaUsedToday(String used, String limit) {
    return '$used از $limit امروز مصرف شده';
  }

  @override
  String get quotaUsedUp => 'حجم روزانه تمام شد';

  @override
  String get quotaUnlimited => 'حجم نامحدود';

  @override
  String get quotaDaily => 'حجم روزانه';

  @override
  String get quotaLimitReached => 'به سقف روزانه رسیدید';

  @override
  String quotaLeftOf(String left, String limit) {
    return '$left از $limit باقی مانده';
  }

  @override
  String get quotaResetsShortly => 'به‌زودی ریست می‌شود';

  @override
  String quotaResetsInHours(int hours) {
    return 'تا $hours ساعت دیگر ریست می‌شود';
  }

  @override
  String quotaResetsInMinutes(int minutes) {
    return 'تا $minutes دقیقه دیگر ریست می‌شود';
  }

  @override
  String get myServersSubtitle => 'اطلاعات ورودی این دستگاه روی سرورهای ما';

  @override
  String get sharedServersTitle => 'سرورهای مشترک';

  @override
  String get sharedServersSubtitle =>
      'موقعیت‌های عمومی، به‌عنوان گزینه پشتیبان';

  @override
  String get tabOfficial => 'سرورهای ما';

  @override
  String get noOfficialServers => 'در حال حاضر سرور Fortiva موجود نیست';

  @override
  String get inviteTitle => 'دعوت از دوستان';

  @override
  String get inviteSubtitle => 'دیتای روزانه بیشتری بگیرید';

  @override
  String get inviteYourCode => 'کد دعوت شما';

  @override
  String get inviteShareAction => 'اشتراک‌گذاری دعوت';

  @override
  String get inviteCopyAction => 'کپی کد';

  @override
  String get inviteCodeCopied => 'کد کپی شد';

  @override
  String inviteShareMessage(String code, String url) {
    return 'یه فیلترشکن رایگان که برای من خوب کار می‌کنه: فورتیوا. ثبت‌نام نمی‌خواد.\nاز این لینک نصبش کن:\n$url\nکد دعوت من: $code';
  }

  @override
  String get inviteHowItWorks => 'چطور کار می‌کند';

  @override
  String inviteHowItWorksBody(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days روز مختلف',
      one: '$days روز',
    );
    return 'کدتان را به اشتراک بگذارید. وقتی کسی برنامه را نصب کند، کد را وارد کند و در $_temp0 از وی‌پی‌ان استفاده کند، $amount به دیتای روزانه شما اضافه می‌شود و همیشه باقی می‌ماند.';
  }

  @override
  String inviteHowItWorksBodyNoAmount(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days روز مختلف',
      one: '$days روز',
    );
    return 'کدتان را به اشتراک بگذارید. وقتی کسی برنامه را نصب کند، کد را وارد کند و در $_temp0 از وی‌پی‌ان استفاده کند، دیتای روزانه شما بیشتر می‌شود و همیشه باقی می‌ماند.';
  }

  @override
  String inviteHowItWorksBodyNoDays(String amount) {
    return 'کدتان را به اشتراک بگذارید. وقتی کسی برنامه را نصب کند، کد را وارد کند و مدتی از وی‌پی‌ان استفاده کند، $amount به دیتای روزانه شما اضافه می‌شود و همیشه باقی می‌ماند.';
  }

  @override
  String get inviteHowItWorksBodyNoAmountNoDays =>
      'کدتان را به اشتراک بگذارید. وقتی کسی برنامه را نصب کند، کد را وارد کند و مدتی از وی‌پی‌ان استفاده کند، دیتای روزانه شما بیشتر می‌شود و همیشه باقی می‌ماند.';

  @override
  String inviteHowItWorksCap(String max) {
    return 'از دعوت دوستان حداکثر $max در روز می‌گیرید.';
  }

  @override
  String get inviteStatInvited => 'دعوت‌شده';

  @override
  String get inviteStatEarning => 'واجد شرایط';

  @override
  String get inviteStatBonus => 'دیتای پاداش';

  @override
  String inviteBonusPerDay(String amount) {
    return '+$amount در روز';
  }

  @override
  String get inviteNoBonusYet => 'هنوز پاداشی ندارید';

  @override
  String invitePendingNote(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count دعوت هنوز واجد شرایط نشده‌اند',
      one: '۱ دعوت هنوز واجد شرایط نشده است',
      zero: '',
    );
    return '$_temp0';
  }

  @override
  String inviteJoinedWith(String code) {
    return 'شما با کد $code وارد شدید';
  }

  @override
  String get inviteLoadFailed => 'کد دعوت شما بارگذاری نشد';

  @override
  String get inviteRetry => 'تلاش دوباره';

  @override
  String get inviteHaveCodeTitle => 'کد دعوت دارید؟';

  @override
  String inviteHaveCodeSubtitle(int hours) {
    return 'آن را در $hours ساعت اول وارد کنید';
  }

  @override
  String get inviteHaveCodeSubtitleNoHours => 'آن را کمی پس از نصب وارد کنید';

  @override
  String get inviteEnterCodeHint => 'کد دعوت';

  @override
  String get inviteApplyAction => 'اعمال';

  @override
  String get inviteNotNowAction => 'الان نه';

  @override
  String inviteClaimAccepted(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days روز مختلف',
      one: '$days روز',
    );
    return 'دعوت پذیرفته شد. وقتی از امروز در $_temp0 از وی‌پی‌ان استفاده کنید، دعوت حساب می‌شود.';
  }

  @override
  String get inviteClaimAcceptedNoDays =>
      'دعوت پذیرفته شد. وقتی از امروز مدتی از وی‌پی‌ان استفاده کنید، دعوت حساب می‌شود.';

  @override
  String get inviteClaimAlready =>
      'این دستگاه قبلاً از یک کد دعوت استفاده کرده است';

  @override
  String get inviteClaimRejected =>
      'این کد کار نکرد. آن را بررسی و دوباره تلاش کنید';

  @override
  String get inviteClaimNetwork =>
      'ارتباط با سرور برقرار نشد. دوباره تلاش کنید';

  @override
  String get inviteCardTitle => 'فورتیوا برات خوب کار کرد؟ برای دوستت بفرست';

  @override
  String get inviteCardBody => 'لینک نصب رو بفرست تا اونم رایگان وصل بشه.';

  @override
  String inviteCardReward(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'وقتی دوستت از فورتیوا استفاده کنه، $days روز پریمیوم می‌گیری.',
    );
    return '$_temp0';
  }

  @override
  String get inviteCardRewardNoAmount =>
      'وقتی دوستت از فورتیوا استفاده کنه، پریمیوم هدیه می‌گیری.';

  @override
  String get inviteSendTelegram => 'تلگرام';

  @override
  String get inviteSendWhatsApp => 'واتس‌اپ';

  @override
  String get inviteCopyLink => 'کپی لینک';

  @override
  String get inviteOtherApps => 'برنامه‌های دیگه';

  @override
  String get inviteLinkCopied => 'پیام دعوت کپی شد';

  @override
  String get invitePasteBody => 'کد رو از پیام دوستت کپی کن و اینجا بچسبون.';

  @override
  String get invitePasteAction => 'چسباندن';

  @override
  String get inviteErrorTooLate =>
      'زمان وارد کردن کد دعوت برای این گوشی تموم شده.';

  @override
  String get inviteErrorUnknown =>
      'این کد پیدا نشد. دوباره از پیام دوستت کپی کن.';

  @override
  String get inviteErrorOwnCode => 'این کد خودته. کد دوستت رو وارد کن.';

  @override
  String get inviteErrorMutual => 'تو و دوستت نمی‌تونید همدیگه رو دعوت کنید.';

  @override
  String inviteHowItWorksPremium(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'هر دوستی که از فورتیوا استفاده کنه، $days روز پریمیوم هم بهت می‌ده.',
    );
    return '$_temp0';
  }

  @override
  String inviteHowItWorksPremiumCap(int max) {
    String _temp0 = intl.Intl.pluralLogic(
      max,
      locale: localeName,
      other: 'از دعوت‌ها تا $max روز پریمیوم می‌تونی بگیری.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeLive =>
      'پاداش شما تا وقتی ادامه دارد که دوستانتان از فورتیوا استفاده کنند. اگر دوستی استفاده را کنار بگذارد، پاداش ممکن است کم شود.';

  @override
  String inviteTreeNext(String amount) {
    return 'دوست بعدی شما وقتی واجد شرایط و فعال شود، $amount در روز اضافه می‌کند.';
  }

  @override
  String inviteTreeKept(String amount) {
    return 'پاداش شما از $amount در روز کمتر نمی‌شود؛ این پاداشی است که از دعوت‌های قبلی داشتید. این مقدار فقط وقتی ممکن است کم شود که یکی از دعوت‌هایتان حذف شود.';
  }

  @override
  String get inviteTreeSlotsTitle => 'جایگاه‌های شما';

  @override
  String get inviteTreeSlotActive => 'فعال';

  @override
  String get inviteTreeSlotNotActive => 'فعلاً غیرفعال';

  @override
  String get inviteTreeSlotEmpty => 'جایگاه خالی';

  @override
  String inviteTreePaysNow(String amount) {
    return '+$amount در روز، اکنون';
  }

  @override
  String inviteTreePairFull(String amount) {
    return '+$amount در روز، وقتی هر دو فعال باشند';
  }

  @override
  String get inviteTreeNothingYet => 'هنوز چیزی نیست';

  @override
  String get inviteTreeFriendsTitle => 'از طریق جایگاه‌هایتان';

  @override
  String get inviteTreeRowFriends => 'در جایگاه‌های شما';

  @override
  String inviteTreeRowSteps(int steps) {
    String _temp0 = intl.Intl.pluralLogic(
      steps,
      locale: localeName,
      other: 'با $steps قدم فاصله',
    );
    return '$_temp0';
  }

  @override
  String inviteTreeRowPeople(int people, int active) {
    String _temp0 = intl.Intl.pluralLogic(
      people,
      locale: localeName,
      other: '$people نفر',
    );
    return '$_temp0، $active نفر فعال';
  }

  @override
  String inviteTreeHowSlots(int slots) {
    String _temp0 = intl.Intl.pluralLogic(
      slots,
      locale: localeName,
      other:
          'کدتان را به اشتراک بگذارید. $slots دوست اولی که واجد شرایط شوند، جایگاه‌های شما را جفت‌جفت پر می‌کنند.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeHowSlotsNoNumber =>
      'کدتان را به اشتراک بگذارید. اولین دوستانی که واجد شرایط شوند، جایگاه‌های شما را جفت‌جفت پر می‌کنند.';

  @override
  String get inviteTreeHowPair =>
      'هر جفت وقتی هر دوی آن‌ها فعال باشند، پاداش بیشتری می‌دهد.';

  @override
  String get inviteTreeHowFriendsSlots =>
      'وقتی جایگاه‌های شما پر شود، دوستان بعدی‌تان که واجد شرایط شوند جایگاه‌های خالی بعدی را می‌گیرند که از شما دورترند. آن‌ها هم به دیتای شما اضافه می‌کنند، ولی هرچه دورتر باشند، کمتر.';

  @override
  String get inviteTreeHowOthers =>
      'جفت اول شما ممکن است با کسانی پر شود که دعوتشان نکرده‌اید. آن‌ها هم به همین شکل به دیتای شما اضافه می‌کنند.';

  @override
  String inviteTreeHowActive(int days, int window) {
    return 'هر دوست تا وقتی فعال حساب می‌شود که در $window روز گذشته، دست‌کم در $days روز از وی‌پی‌ان استفاده کرده باشد.';
  }

  @override
  String get inviteTreeHowActiveNoNumber =>
      'هر دوست تا وقتی فعال حساب می‌شود که به استفاده از وی‌پی‌ان ادامه دهد.';

  @override
  String inviteTreeHowCap(String max) {
    return 'دعوت‌ها می‌توانند تا $max در روز به دیتای شما اضافه کنند.';
  }

  @override
  String get inviteTreeHowCapNoAmount => 'پاداش دعوت در روز سقف مشخصی دارد.';

  @override
  String get inviteTreeIntroTitle => 'دوستان چگونه به دیتای شما اضافه می‌کنند';

  @override
  String get inviteTreeIntroOpen => 'نمایش گام‌به‌گام';

  @override
  String inviteTreeIntroStep(int current, int total) {
    return 'گام $current از $total';
  }

  @override
  String get inviteTreeIntroSkip => 'رد شدن';

  @override
  String get inviteTreeIntroNext => 'بعدی';

  @override
  String get inviteTreeIntroBack => 'قبلی';

  @override
  String get inviteTreeIntroDone => 'تمام';

  @override
  String get inviteTreeIntroYou => 'شما';

  @override
  String get inviteTreeIntroSlotsTitle =>
      'دوستان، جایگاه‌های شما را جفت‌جفت پر می‌کنند';

  @override
  String get inviteTreeIntroSlotsArt =>
      'شما، کد دعوتتان و جایگاه‌هایتان به شکل جفت‌جفت. هر جایگاه نشان می‌دهد خالی است، یا کسی که در آن است فعال است یا فعلاً غیرفعال.';

  @override
  String get inviteTreeIntroPairTitle =>
      'هر جفت وقتی هر دوی آن‌ها فعال باشند، بیشترین دیتا را اضافه می‌کند';

  @override
  String inviteTreeIntroPairBoth(String full, String one) {
    return 'اگر هر دوی دوستان جفت اول شما فعال باشند، این جفت $full در روز اضافه می‌کند. اگر فقط یکی از آن‌ها فعال باشد، $one در روز اضافه می‌کند.';
  }

  @override
  String inviteTreeIntroPairBothOnly(String full) {
    return 'اگر هر دوی دوستان جفت اول شما فعال باشند، این جفت $full در روز اضافه می‌کند. اگر فقط یکی از آن‌ها فعال باشد، چیزی اضافه نمی‌کند.';
  }

  @override
  String inviteTreeIntroPairNoOne(String full) {
    return 'اگر هر دوی دوستان جفت اول شما فعال باشند، این جفت $full در روز اضافه می‌کند. اگر فقط یکی از آن‌ها فعال باشد، کمتر اضافه می‌کند.';
  }

  @override
  String get inviteTreeIntroPairOthersLess =>
      'جفت‌های دیگر شما کمتر اضافه می‌کنند.';

  @override
  String inviteTreeIntroAdds(String amount) {
    return '+$amount در روز';
  }

  @override
  String get inviteTreeIntroYourFriend => 'دوست شما';

  @override
  String get inviteTreeIntroTotalTitle => 'دیتای شما از دوستان';

  @override
  String get inviteTreeIntroTotalNow => 'از دوستان، اکنون';

  @override
  String get inviteTreeIntroTotalMost => 'سقف دیتای دعوت‌ها';

  @override
  String get inviteTreeIntroTotalKept => 'حفظ‌شده از دعوت‌های قبلی';

  @override
  String inviteTreeIntroTotalReach(String max) {
    return 'دیتای رایگان به‌همراه دیتای دوستان می‌تواند به $max در روز برسد.';
  }

  @override
  String inviteTreeIntroPerDay(String amount) {
    return '$amount در روز';
  }

  @override
  String inviteTreeSheetNext(String amount) {
    return 'دوست بعدی شما وقتی واجد شرایط و فعال شود، $amount در روز اضافه می‌کند. این مقدار به حجم امروز اضافه نمی‌شود.';
  }

  @override
  String get inviteTreeHero => 'دوستان به دیتای روزانهٔ شما اضافه می‌کنند';

  @override
  String inviteTreePremiumEach(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'هر دوستی که با کد شما واجد شرایط شود، $days روز پریمیوم هم برای شما اضافه می‌کند.',
    );
    return '$_temp0';
  }

  @override
  String inviteTreePremiumCap(int max) {
    String _temp0 = intl.Intl.pluralLogic(
      max,
      locale: localeName,
      other: 'دعوت‌ها می‌توانند تا $max روز پریمیوم به شما بدهند.',
    );
    return '$_temp0';
  }

  @override
  String inviteTreeIntroSlotsBody(int slots) {
    String _temp0 = intl.Intl.pluralLogic(
      slots,
      locale: localeName,
      other:
          'دوستانی که با کد شما وارد می‌شوند، می‌توانند به دیتای روزانهٔ شما اضافه کنند. شما $slots جایگاه برای آن‌ها دارید. در هر جایگاه یک دوست قرار می‌گیرد و جایگاه‌ها جفت‌جفت هستند. جفت اول شما زودتر از بقیه پر می‌شود. حتی وقتی جایگاه‌هایتان پر شود، باز هم دوستان دیگری می‌توانند با کد شما وارد شوند.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroSlotsBodyNoNumber =>
      'دوستانی که با کد شما وارد می‌شوند، می‌توانند به دیتای روزانهٔ شما اضافه کنند. شما برای آن‌ها جایگاه‌هایی دارید. در هر جایگاه یک دوست قرار می‌گیرد و جایگاه‌ها جفت‌جفت هستند. جفت اول شما زودتر از بقیه پر می‌شود. حتی وقتی جایگاه‌هایتان پر شود، باز هم دوستان دیگری می‌توانند با کد شما وارد شوند.';

  @override
  String get inviteTreeIntroJoinTitle => 'دوست شما چگونه جایگاه می‌گیرد';

  @override
  String inviteTreeIntroJoinCode(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other:
          'دوستتان باید تا $hours ساعت پس از نصب فورتیوا، کد شما را در صفحهٔ دعوت خودش وارد کند.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroJoinCodeNoNumber =>
      'دوستتان باید کمی پس از نصب فورتیوا، کد شما را در صفحهٔ دعوت خودش وارد کند.';

  @override
  String inviteTreeIntroJoinQualify(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'پس از آن، باید در $days روز مختلف از وی‌پی‌ان استفاده کند. آن‌وقت واجد شرایط می‌شود و جایگاه خالی بعدی را می‌گیرد.',
      one:
          'پس از آن، باید در $days روز از وی‌پی‌ان استفاده کند. آن‌وقت واجد شرایط می‌شود و جایگاه خالی بعدی را می‌گیرد.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroJoinQualifyNoNumber =>
      'پس از آن، باید مدتی از وی‌پی‌ان استفاده کند. آن‌وقت واجد شرایط می‌شود و جایگاه خالی بعدی را می‌گیرد.';

  @override
  String get inviteTreeIntroJoinPlay =>
      'اگر دوستتان فورتیوا را با لینک شما از گوگل پلی نصب کند، کد خودبه‌خود برایش وارد می‌شود.';

  @override
  String get inviteTreeIntroJoinWaiting =>
      'تا وقتی واجد شرایط نشده، صفحهٔ دعوت شما او را در «دعوت‌شده» می‌شمارد، اما هنوز در «واجد شرایط» نه.';

  @override
  String get inviteTreeIntroJoinStepCode => 'کد شما را وارد می‌کند';

  @override
  String get inviteTreeIntroJoinStepUse => 'از وی‌پی‌ان استفاده می‌کند';

  @override
  String get inviteTreeIntroJoinStepSlot => 'جایگاه می‌گیرد';

  @override
  String get inviteTreeIntroJoinArt =>
      'دوستی کد شما را وارد می‌کند، در روزهای مختلف از وی‌پی‌ان استفاده می‌کند و سپس جایگاه خالی بعدی را می‌گیرد.';

  @override
  String get inviteTreeIntroPairsBody =>
      'هر جفت می‌تواند برای شما دیتا اضافه کند. وقتی هر دوی آن‌ها فعال باشند، بیشترین دیتا را اضافه می‌کند.';

  @override
  String get inviteTreeIntroPairsCaption =>
      'آنچه هر جفت در روز به دیتای شما اضافه می‌کند';

  @override
  String get inviteTreeIntroBothActive => 'هر دو فعال';

  @override
  String get inviteTreeIntroOneActive => 'یکی فعال';

  @override
  String inviteTreeIntroPlus(String amount) {
    return '+$amount';
  }

  @override
  String get inviteTreeIntroNothing => 'هیچ';

  @override
  String get inviteTreeIntroPairNow =>
      'مقدارهای برجسته همان چیزی است که جفت‌های شما اکنون اضافه می‌کنند.';

  @override
  String get inviteTreeIntroPairsArt =>
      'جفت‌های شما و آنچه هر کدام در روز اضافه می‌کند، وقتی هر دوی آن‌ها فعال باشند و وقتی یکی فعال باشد.';

  @override
  String get inviteTreeIntroActiveTitle =>
      'هر دوست تا وقتی فعال است، دیتا اضافه می‌کند';

  @override
  String get inviteTreeIntroActiveStops =>
      'اگر دوستی استفاده از فورتیوا را کنار بگذارد، جفتش کمتر اضافه می‌کند و پاداش شما ممکن است کم شود. جایگاهش را نگه می‌دارد. وقتی دوباره از فورتیوا استفاده کند، جفتش دوباره بیشتر اضافه می‌کند.';

  @override
  String get inviteTreeIntroActiveFar =>
      'کسانی که دورترند و برای شما دیتا اضافه می‌کنند هم فقط تا وقتی فعال باشند به حساب می‌آیند.';

  @override
  String get inviteTreeIntroActiveArt =>
      'جفتی که یکی از دوستانش استفاده از فورتیوا را کنار گذاشته است. این جفت حالا کمتر اضافه می‌کند.';

  @override
  String get inviteTreeIntroFullTitle => 'وقتی جایگاه‌های شما پر شود';

  @override
  String get inviteTreeIntroFullBody =>
      'وقتی همهٔ جایگاه‌های شما گرفته شود، دوست بعدی‌تان به جفت اول یکی از کسانی می‌رود که در جایگاه‌های شما هستند، به ترتیب از جایگاه اول شما. آن جفت برای آن شخص دیتا اضافه می‌کند و برای شما کمتر.';

  @override
  String get inviteTreeIntroFullLess =>
      'هرچه جایگاهی دورتر باشد، برای شما کمتر اضافه می‌کند. جایگاه‌های خیلی دور چیزی اضافه نمی‌کنند.';

  @override
  String get inviteTreeIntroNextFriend => 'دوست بعدی شما';

  @override
  String get inviteTreeIntroLaterFriend => 'دوستی که بعداً بیاید';

  @override
  String get inviteTreeIntroFullArt =>
      'دوستی که بعداً بیاید، جایگاه خالی‌ای را در جفت اول یکی از کسانی می‌گیرد که در جایگاه‌های شما هستند. آن جفت برای آن شخص دیتا اضافه می‌کند و برای شما کمتر.';

  @override
  String get inviteTreeIntroOthersTitle =>
      'جفت اول شما ممکن است کسانی را داشته باشد که دعوتشان نکرده‌اید';

  @override
  String get inviteTreeIntroOthersWhy =>
      'شما با کد یکی از دوستانتان وارد شدید. وقتی جایگاه‌های او پر شود، دوستان بعدی‌اش می‌توانند جایگاه خالی‌ای در جفت اول شما بگیرند. دوستانِ دیگران هم می‌توانند. هر کسی که آن را بگیرد، درست مانند دوستان خودتان برای شما دیتا اضافه می‌کند.';

  @override
  String get inviteTreeIntroOthersYours =>
      'دوستان خودتان جایگاه‌های خالی دیگرتان را پر می‌کنند و پس از آن، جایگاه‌های خالی دورتر را.';

  @override
  String get inviteTreeIntroNotInvited => 'شما دعوتش نکرده‌اید';

  @override
  String get inviteTreeIntroOthersArt =>
      'نمونه‌ای از جفت اول شما، با دوستی که دعوتش کرده‌اید و کسی که دعوتش نکرده‌اید. هر دوی آن‌ها تا وقتی فعال باشند، برای شما دیتا اضافه می‌کنند.';

  @override
  String get inviteTreeIntroShareTitle =>
      'دوستانی را دعوت کنید که از فورتیوا استفاده کنند';

  @override
  String get inviteTreeIntroShareBody =>
      'هر دوست فقط تا وقتی فعال است برای شما دیتا اضافه می‌کند. دعوتتان را برای دوستانی بفرستید که به وی‌پی‌ان نیاز دارند.';

  @override
  String get inviteTreeQaTitle => 'پرسش‌ها و پاسخ‌ها';

  @override
  String get inviteTreeQaCountQ =>
      'دوستم کد من را وارد کرده است. چه زمانی جایگاه می‌گیرد؟';

  @override
  String get inviteTreeQaCountDay =>
      'روزی حساب می‌شود که در آن روز مقداری دیتا از طریق وی‌پی‌ان مصرف کند. باز کردن برنامه کافی نیست. برای این روزها مهلتی وجود ندارد.';

  @override
  String get inviteTreeQaCountOther =>
      'گوشی‌ای که قبلاً کدی وارد کرده، نمی‌تواند کد دیگری وارد کند. شما و دوستتان نمی‌توانید کد همدیگر را وارد کنید.';

  @override
  String get inviteTreeQaDownQ => 'چرا پاداشم کم شد؟';

  @override
  String get inviteTreeQaDownA =>
      'کسی که برای شما دیتا اضافه می‌کند، اکنون فعال نیست. ممکن است دوستی در جایگاه‌های شما باشد یا کسی دورتر. وقتی دوباره از فورتیوا استفاده کند، دوباره دیتا اضافه می‌کند.';

  @override
  String get inviteTreeQaDownLater =>
      'دوستی که استفاده را کنار می‌گذارد، تا مدتی هنوز فعال حساب می‌شود. برای همین پاداش شما ممکن است مدتی بعد از کنار گذاشتنش کم شود.';

  @override
  String get inviteTreeQaDownRemoved =>
      'وقتی دعوتی حذف شود هم پاداش شما ممکن است کم شود؛ مثلاً وقتی آن دوست حساب فورتیوای خود را حذف کند.';

  @override
  String get inviteTreeQaFullQ => 'وقتی جایگاه‌هایم پر شود چه می‌شود؟';

  @override
  String get inviteTreeQaFullFurther =>
      'وقتی آن جفت‌های اول هم پر شوند، دوست بعدی‌تان دورتر می‌رود: به جفت اول یکی از کسانی که در آن جفت‌ها هستند. آن جفت برای آن شخص دیتا اضافه می‌کند و مقدار کمتری برای شما و برای هر کسی که میان شما و اوست.';

  @override
  String get inviteTreeQaFriendsQ =>
      'آیا دوستانِ دوستانم هم برای من دیتا اضافه می‌کنند؟';

  @override
  String get inviteTreeQaFriendsA =>
      'بعضی از آن‌ها بله. جفت اول هر کسی که در جایگاه‌های شماست، برای همان شخص دیتا اضافه می‌کند و مقدار کمتری برای شما. جفت‌های دیگرشان فقط برای خودشان دیتا اضافه می‌کنند. دورتر هم فقط جفت‌های اول برای شما دیتا اضافه می‌کنند، و هرچه دورتر باشند کمتر، تا جایی که دیگر چیزی اضافه نکنند.';

  @override
  String get inviteTreeQaOthersQ =>
      'کسانی که در جایگاه‌های من هستند و دعوتشان نکرده‌ام چه کسانی‌اند؟';

  @override
  String get inviteTreeQaOthersA =>
      'آن‌ها دوستان کسی هستند که جایگاه‌هایش پر است؛ مثلاً کسی که شما را دعوت کرد. آن‌ها جایگاه خالی‌ای در جفت اول شما گرفته‌اند و شما نمی‌توانید آن‌ها را انتخاب یا حذف کنید. آن‌ها درست مانند دوستان خودتان برای شما دیتا اضافه می‌کنند.';

  @override
  String get inviteTreeQaSumQ => 'چرا پاداشم با مقدارهای صفحهٔ دعوت فرق دارد؟';

  @override
  String get inviteTreeQaSumA =>
      'هر ردیفِ «از طریق جایگاه‌هایتان» نشان می‌دهد افراد آن ردیف اکنون چقدر اضافه می‌کنند. پاداش شما جمع آن‌هاست، تا سقف مشخص.';

  @override
  String get inviteTreeQaSlotQ =>
      'آیا می‌توانم جایگاهی را خالی کنم یا انتخاب کنم چه کسی آن را بگیرد؟';

  @override
  String get inviteTreeQaSlotA =>
      'نه. هر دوست حتی وقتی استفاده از فورتیوا را کنار بگذارد، جایگاهش را نگه می‌دارد. جایگاهش فقط وقتی دوباره خالی می‌شود که دعوتش حذف شود؛ مثلاً وقتی حساب فورتیوای خود را حذف کند. جایگاه‌های خالی به ترتیب پر می‌شوند و هیچ‌کس نمی‌تواند انتخاب کند چه کسی آن‌ها را بگیرد.';

  @override
  String get inviteTreeQaPrivacyQ =>
      'آیا دوستانم می‌توانند ببینند که از فورتیوا استفاده می‌کنم یا نه؟';

  @override
  String get inviteTreeQaPrivacyA =>
      'اگر با کد یکی از دوستانتان وارد شده‌اید، کسی که در جایگاه‌های او هستید می‌بیند که شما «فعال» هستید یا «فعلاً غیرفعال». بقیه فقط تعداد افراد فعال را می‌بینند، نه اینکه چه کسانی هستند. صفحهٔ دعوت هرگز نام، گوشی یا میزان مصرف کسی را نشان نمی‌دهد.';

  @override
  String get inviteTreeQaLimitQ => 'آیا سقفی وجود دارد؟';

  @override
  String get inviteTreeQaLimitMore =>
      'وقتی دعوت‌هایتان به این مقدار برسند، دوستان بیشتر دیتای بیشتری اضافه نمی‌کنند.';

  @override
  String get inviteTreeQaKeptQ => 'پاداشی که اکنون دارم چه می‌شود؟';

  @override
  String get inviteTreeQaKeptMore =>
      'وقتی پاداش دعوت‌های قبلی‌تان از دیتایی که دوستانتان اکنون اضافه می‌کنند بیشتر باشد، همان پاداش را می‌گیرید. این دو با هم جمع نمی‌شوند.';

  @override
  String get inviteTreeQaKeptRemoved =>
      'دعوت وقتی حذف می‌شود که آن دوست حساب فورتیوای خود را حذف کند، یا فورتیوا آن را به دلیل سوءاستفاده لغو کند.';

  @override
  String get inviteTreeQaChangedQ => 'در دعوت‌ها چه چیزی تغییر کرده است؟';

  @override
  String get inviteTreeQaChangedA =>
      'پیش‌تر، هر دوستی که واجد شرایط می‌شد مقدار ثابتی دیتا اضافه می‌کرد. اکنون دوستان تا وقتی فعال باشند، از طریق جایگاه‌ها و جفت‌های شما دیتا اضافه می‌کنند و پاداش شما ممکن است کم شود.';

  @override
  String get inviteTreeQaPremiumQ =>
      'آیا دعوت‌ها روز پریمیوم هم اضافه می‌کنند؟';

  @override
  String get inviteTreeQaPremiumOwn =>
      'فرقی نمی‌کند دوستتان کدام جایگاه را بگیرد. کسانی که دعوتشان نکرده‌اید روز پریمیوم اضافه نمی‌کنند.';

  @override
  String get inviteTreeQaGetsQ => 'آیا دوستم چیزی می‌گیرد؟';

  @override
  String get inviteTreeQaGetsA =>
      'برای وارد کردن کد شما، نه. او هم مثل همه کد و جایگاه‌های خودش را دارد و دوستانی که با کد او وارد شوند، برای او دیتا اضافه می‌کنند. وقتی واجد شرایط شود، جفت اولش هم ممکن است کسانی را داشته باشد که دعوتشان نکرده است و آن‌ها هم برای او دیتا اضافه می‌کنند.';

  @override
  String get inviteTreeQaGetsSee =>
      'اگر در جایگاه‌های شما باشد، می‌توانید ببینید «فعال» است یا «فعلاً غیرفعال». هرگز نام او یا میزان مصرفش را نمی‌بینید.';

  @override
  String get inviteTreeKeptFloor =>
      'پاداش شما اکنون همان مقداری است که از دعوت‌های قبلی‌تان نگه داشته شده است. وقتی دوستانتان روی هم بیشتر از این مقدار اضافه کنند، پاداشتان بیشتر می‌شود.';

  @override
  String inviteTreeIntroTotalUpTo(String most, String total) {
    return 'دوستان می‌توانند تا $most در روز اضافه کنند. دیتای رایگان شما و دیتای دوستان روی هم می‌تواند به $total در روز برسد.';
  }

  @override
  String get inviteTreeIntroPairsOrder =>
      'جفت اول شما بیشترین دیتا را اضافه می‌کند. هر جفت بعدی کمتر اضافه می‌کند.';

  @override
  String get inviteTreeIntroInvitedYou => 'دعوت‌کنندهٔ شما';

  @override
  String get inviteTreeIntroGuide => 'راهنمای گام‌به‌گام';

  @override
  String get inviteTreeQaCostQ => 'آیا دوستم به‌خاطر من دیتایی از دست می‌دهد؟';

  @override
  String get inviteTreeQaCostA =>
      'نه. دیتایی که دوستتان برای شما اضافه می‌کند از دیتای خود او کم نمی‌شود. دیتای روزانهٔ او به‌خاطر شما تغییری نمی‌کند.';

  @override
  String get inviteTreeQaStartQ => 'دیتای یک دوست از کی اضافه می‌شود؟';

  @override
  String get inviteTreeQaStartA =>
      'از وقتی که دوستتان در یک جایگاه قرار بگیرد و فعال باشد. پاداش شما در طول روز به‌روز می‌شود، پس کمی بعد از آن و در همان روز بیشتر می‌شود. تا وقتی دوستتان واجد شرایط نشده، چیزی اضافه نمی‌کند.';

  @override
  String get inviteTreeQaPhoneQ =>
      'اگر دوستم فورتیوا را دوباره نصب کند یا گوشی‌اش را عوض کند چه می‌شود؟';

  @override
  String get inviteTreeQaPhoneA =>
      'اگر روی همان گوشی دوباره نصب کند، فورتیوا معمولاً گوشی را دوباره می‌شناسد و چیزی تغییر نمی‌کند. فورتیوا گوشی تازه را گوشی جدیدی می‌شناسد. جایگاه همچنان مال گوشی قبلی است و وقتی از گوشی قبلی دیگر استفاده نشود، «فعلاً غیرفعال» حساب می‌شود.';

  @override
  String get premiumSourceInvite => 'هدیه دعوت از دوستان';

  @override
  String quotaBonusIncluded(String amount) {
    return 'شامل $amount پاداش دعوت';
  }

  @override
  String get updateTitle => 'نسخه جدید اومده';

  @override
  String get updateRequiredTitle => 'باید به‌روزرسانی کنی';

  @override
  String updateBody(String version) {
    return 'نسخه $version فورتیوا منتشر شد. برای آخرین اصلاح‌ها به‌روزرسانی کن.';
  }

  @override
  String get updateRequiredBody =>
      'این نسخه دیگه پشتیبانی نمی‌شه. برای ادامه استفاده، به‌روزرسانی کن.';

  @override
  String updateTvDownloader(String address) {
    return 'روی این تلویزیون، برنامه Downloader رو باز کن و $address رو تایپ کن تا جدیدترین نسخه نصب بشه.';
  }

  @override
  String get updateNow => 'به‌روزرسانی';

  @override
  String get updateLater => 'بعداً';

  @override
  String get updateDownloading => 'در حال دانلود به‌روزرسانی...';

  @override
  String get updateInstalling =>
      'به‌روزرسانی در حال نصب است. Fortiva چند لحظه دیگر دوباره باز می‌شود.';

  @override
  String get updateFromPlay => 'گوگل پلی';

  @override
  String get updateFromTelegram => 'کانال تلگرام';

  @override
  String get updateConnect => 'اتصال';

  @override
  String get updateConnectHint =>
      'اگه گوگل پلی یا تلگرام باز نمی‌شه، اول روی اتصال بزن.';

  @override
  String get updateConnected => 'وصل شدی. حالا به‌روزرسانی رو دانلود کن.';

  @override
  String get updateReconnect => 'کار نمی‌کنه؟ دوباره وصل شو';

  @override
  String get updateDisconnect => 'قطع اتصال';

  @override
  String get updateDisconnectHint =>
      'روی قطع اتصال بزن تا به‌روزرسانی رو با اینترنت معمولی‌ت دانلود کنی.';

  @override
  String get updateNotCarrying =>
      'وصلی، ولی چیزی باز نمی‌شه. دوباره وصل شو، یا روی قطع اتصال بزن تا با اینترنت معمولی‌ت ادامه بدی.';

  @override
  String get diagVerdictNoInternet =>
      'گوشی شما به اینترنت وصل نیست. تا وصل نشود، فورتیوا هم وصل نمی‌شود.';

  @override
  String get diagVerdictCutOff =>
      'شبکه شما الان به اینترنت بین‌الملل دسترسی ندارد. چند دقیقه دیگر دوباره امتحان کنید.';

  @override
  String get diagVerdictNeedsPermission =>
      'فورتیوا اجازه اجرای VPN را ندارد، یا یک برنامه VPN دیگر روی حالت همیشه روشن است.';

  @override
  String get diagVerdictNeedsPermissionIos =>
      'فورتیوا اجازه اجرای VPN را ندارد. دوباره تلاش کنید و وقتی از شما پرسیده شد، اجازه دهید.';

  @override
  String get diagVerdictServerUnreachable =>
      'این سرور از شبکه شما در دسترس نیست. یا اینجا مسدود است یا خودش خاموش است.';

  @override
  String get diagVerdictBlockedTls =>
      'ارتباط با این سرور وسط برقرار شدن قطع می‌شود. این نشانه فیلترینگ است.';

  @override
  String get diagVerdictThrottled =>
      'سرور به همه بررسی‌ها جواب داد ولی تونل چیزی رد نکرد. سرعت ارتباط پایین آورده شده است.';

  @override
  String get diagVerdictNoWayThrough =>
      'الان راهی برای عبور از این شبکه پیدا نشد. بعداً دوباره امتحان کنید، یا با شبکه دیگری مثل داده تلفن همراه یا وای‌فای وصل شوید.';

  @override
  String get diagVerdictNoInterface =>
      'این دستگاه اجازه نداد فورتیوا اتصال VPN را شروع کند. دستگاه را راه‌اندازی مجدد کنید و دوباره امتحان کنید. اگر فایده نداشت، شاید این دستگاه اجازهٔ اجرای برنامهٔ VPN را ندهد.';

  @override
  String get diagCheckInternet => 'اینترنت را بررسی کنید';

  @override
  String diagTryServer(String server) {
    return 'جستجوی تازه با $server';
  }

  @override
  String get diagTryAnotherServer => 'سرور دیگری را امتحان کنید';

  @override
  String get diagDetails => 'جزئیات';

  @override
  String get diagDetailsHide => 'بستن جزئیات';

  @override
  String privateDnsWarning(String host) {
    return 'DNS خصوصی گوشیت روشنه ($host) و برای همین بعضی سایت‌ها باز نمی‌شن. از تنظیمات گوشی DNS خصوصی رو خاموش کن.';
  }

  @override
  String get openNetworkSettings => 'باز کردن تنظیمات شبکه';

  @override
  String testPointStatus(String time, int open, int total) {
    return 'نقطه‌ی آزمایش · آخرین بررسی $time · $open از $total مسیر باز';
  }

  @override
  String get messagesTooltip => 'پیام‌ها';

  @override
  String get inboxTitle => 'پیام‌ها';

  @override
  String get inboxEmpty => 'فعلاً پیامی نیست.';

  @override
  String get messageClose => 'بستن';

  @override
  String get supportTitle => 'پشتیبانی';

  @override
  String get supportTooltip => 'گفتگو با پشتیبانی';

  @override
  String get supportAskAction => 'از پشتیبانی بپرس';

  @override
  String get supportContactSubtitle => 'همین‌جا توی برنامه با ما گفتگو کن';

  @override
  String get supportAutomaticNotice =>
      'جواب‌ها خودکار نوشته می‌شن و ممکنه اشتباه باشن.';

  @override
  String get supportStaffNotice =>
      'فعلاً جواب خودکار خاموشه. پیام‌هات به تیم ما می‌رسه.';

  @override
  String get supportAiNoticeTitle => 'اینجا هوش مصنوعی جواب می‌ده';

  @override
  String get supportAiNoticeBody =>
      'جواب‌ها رو یه سرویس هوش مصنوعی می‌نویسه که از طرف ما کار می‌کنه. سؤالت، همین گفتگو و اطلاعاتی درباره‌ی دستگاه و اتصالت رو می‌گیره.';

  @override
  String get supportAiNoticeTeam =>
      'برای اینکه پیام‌هات فقط به تیم ما برسه، «الان نه» رو بزن.';

  @override
  String get supportAiNoticeNotNow => 'الان نه';

  @override
  String get supportAiNoticeAgree => 'موافقم';

  @override
  String get supportAiTeamOnlyLine =>
      'فقط تیم ما پیام‌هات رو می‌خونه. برای پرسیدن از هوش مصنوعی، اینجا رو بزن.';

  @override
  String get supportAiAgreedLine =>
      'هوش مصنوعی به پیام‌هات جواب می‌ده. برای اینکه فقط به تیم ما برسن، اینجا رو بزن.';

  @override
  String get supportAiToTeamLine =>
      'برای اینکه پیام‌هات فقط به تیم ما برسه، اینجا رو بزن.';

  @override
  String get supportInputHint => 'سؤالت رو بنویس';

  @override
  String get supportInputHintTeam => 'برای تیم ما بنویس';

  @override
  String get supportSend => 'ارسال';

  @override
  String supportQuotaLeft(int remaining, int limit) {
    return '$remaining از $limit سؤال امروز باقی مونده';
  }

  @override
  String supportWaitIn(String time) {
    return '$time دیگه می‌تونی دوباره بپرسی.';
  }

  @override
  String supportDurationHours(int hours, int minutes) {
    return '$hours ساعت و $minutes دقیقه';
  }

  @override
  String supportDurationMinutes(int minutes) {
    return '$minutes دقیقه';
  }

  @override
  String get supportNewConversation => 'گفتگوی تازه';

  @override
  String get supportSending => 'در حال ارسال';

  @override
  String get supportNotSent => 'ارسال نشد. برای تلاش دوباره بزن.';

  @override
  String get supportRateUp => 'مفید بود';

  @override
  String get supportRateDown => 'مفید نبود';

  @override
  String get supportRatedDown => 'ممنون. تیم ما این جواب رو بررسی می‌کنه.';

  @override
  String get supportCopied => 'کپی شد';

  @override
  String get supportTeamLabel => 'تیم Fortiva';

  @override
  String get supportUnavailable => 'گفتگو الان در دسترس نیست.';

  @override
  String get supportOpenTelegram => 'توی تلگرام بهمون پیام بده';

  @override
  String get supportGenericError => 'یه مشکلی پیش اومد. دوباره امتحان کن.';

  @override
  String supportCodeTooLong(int max) {
    return 'پیامت خیلی طولانیه. کمتر از $max حرف بنویس.';
  }

  @override
  String get supportCodeEmpty => 'پیامت خالیه.';

  @override
  String get supportCodeWaitReply => 'لطفاً صبر کن تا جواب سؤال قبلیت بیاد.';

  @override
  String get supportCodeSlowDown =>
      'پیام‌ها رو خیلی سریع می‌فرستی. یه کم صبر کن.';

  @override
  String get supportCodeQuotaDay => 'همه‌ی سؤال‌های امروزت رو پرسیدی.';

  @override
  String get supportCodePaused => 'فعلاً جواب خودکار متوقف شده.';

  @override
  String get supportCodeBusy =>
      'دستیار ما الان خیلی سرش شلوغه. چند دقیقه دیگه دوباره امتحان کن.';

  @override
  String get supportCodeGreeting =>
      'سلام! چطور می‌تونم توی استفاده از Fortiva کمکت کنم؟';

  @override
  String get supportCodeGibberish =>
      'ببخشید، متوجه نشدم. لطفاً سؤالت رو دوباره بنویس.';

  @override
  String get supportCodeRedacted =>
      'اطلاعات شخصی و لینک‌ها رو از پیامت حذف کردیم.';

  @override
  String get supportCodeRedactedEmpty =>
      'پیامت فقط اطلاعات شخصی یا لینک داشت، برای همین فرستاده نشد. لطفاً مشکل رو با کلمه‌ها توضیح بده.';

  @override
  String get supportCodeOffTopic =>
      'من فقط می‌تونم توی سؤال‌های مربوط به استفاده از Fortiva کمک کنم.';

  @override
  String get supportCodeAbuse =>
      'بیا محترمانه حرف بزنیم. من اینجام که توی Fortiva کمکت کنم.';

  @override
  String get supportCodeAiUnavailable =>
      'دستیار این بار نتونست جواب بده. کمی بعد دوباره امتحان کن.';

  @override
  String get supportCodeToStaff =>
      'برای تیم ما فرستاده شد. جوابشون همین‌جا میاد.';

  @override
  String get supportCodeTicketOpened =>
      'سؤالت رو به تیم ما سپردیم. جوابشون همین‌جا میاد.';

  @override
  String get supportCodeNotSent =>
      'این پیام فرستاده نشد. اگه هنوز کمک لازم داری، دوباره بنویسش.';

  @override
  String get supportAssistantSubtitle => 'دستیار هوش مصنوعی';

  @override
  String get supportThinkingReading => 'دارم سؤالت رو می‌خونم';

  @override
  String get supportThinkingSearching => 'دنبال جواب می‌گردم';

  @override
  String get supportThinkingWriting => 'دارم جواب رو می‌نویسم';

  @override
  String get supportThinkingStill =>
      'هنوز دارم روش کار می‌کنم، ممنون که صبر می‌کنی';

  @override
  String get supportSuggestConnect => 'نمی‌تونم وصل بشم';

  @override
  String get supportSuggestData => 'امروز چقدر حجم دارم؟';

  @override
  String get supportSuggestSlow => 'اتصالم کنده';

  @override
  String get supportSuggestBusy => 'الان شلوغه؟';

  @override
  String get supportSuggestPremium => 'چطوری پریمیوم بگیرم؟';

  @override
  String get supportWithTeam => 'این گفتگو الان دست تیم ماست.';

  @override
  String get supportTryAgainSoon => 'چند دقیقه دیگه دوباره امتحان کن.';

  @override
  String supportDurationWholeHours(int hours) {
    return '$hours ساعت';
  }

  @override
  String get supportUnreadReply => 'جواب تازه داری';

  @override
  String get premiumTitle => 'پریمیوم';

  @override
  String get premiumTileSubtitle => 'حجم نامحدود، بدون سقف روزانه';

  @override
  String get premiumTileActive => 'پریمیوم فعال است';

  @override
  String get premiumGetUnlimited => 'حجم نامحدود بگیرید';

  @override
  String get premiumHeadline => 'حجم نامحدود بگیرید';

  @override
  String get premiumPitch =>
      'پریمیوم سقف روزانه را برمی‌دارد و تا وقتی اعتبارش تمام نشده، هر چقدر بخواهید استفاده می‌کنید.';

  @override
  String get premiumActiveTitle => 'پریمیوم فعال است';

  @override
  String premiumActiveUntil(String date) {
    return 'حجم نامحدود تا $date';
  }

  @override
  String get premiumActiveNoDate => 'حجم نامحدود';

  @override
  String get premiumRenews => 'از طریق گوگل پلی خودکار تمدید می‌شود';

  @override
  String get premiumPlayOtherDevices =>
      'از طریق گوگل پلی روی دستگاه‌های دیگرتان هم کار می‌کند. کافی است فورتیوا را آنجا باز کنید.';

  @override
  String get premiumSourceKey => 'با کلید فعال شده';

  @override
  String get premiumSourceGooglePlay => 'پرداخت از طریق گوگل پلی';

  @override
  String get premiumSourceManual => 'هدیه‌ای از طرف تیم فورتیوا';

  @override
  String get premiumSourceEvent => 'هدیه مناسبتی';

  @override
  String get premiumYourKey => 'کلید شما';

  @override
  String get premiumKeyHint =>
      'این کلید را جای امنی نگه دارید. با وارد کردنش در گوشی دیگری، پریمیوم به آن گوشی منتقل می‌شود.';

  @override
  String premiumKeyHintDevices(int count) {
    return 'این کلید را جای امنی نگه دارید. هم‌زمان روی $count دستگاه کار می‌کند. آن را روی هر کدام از آن‌ها وارد کنید.';
  }

  @override
  String premiumKeyMoves(int count, int days) {
    return 'هر کلید را می‌شود در هر $days روز، تا $count بار به گوشی دیگری منتقل کرد.';
  }

  @override
  String get premiumKeyMovesNoNumber =>
      'هر کلید را فقط به تعداد محدودی می‌شود به گوشی دیگری منتقل کرد.';

  @override
  String get premiumCopy => 'کپی';

  @override
  String get premiumCopied => 'کپی شد';

  @override
  String get premiumChoosePlan => 'طرح مورد نظرتان را انتخاب کنید';

  @override
  String premiumPlanDays(int days) {
    return '$days روز حجم نامحدود';
  }

  @override
  String get premiumPlanNoDays => 'حجم نامحدود';

  @override
  String get premiumBuy => 'خرید';

  @override
  String get premiumPlayUnavailable =>
      'گوگل پلی الان در دسترس نیست. کمی بعد دوباره امتحان کنید.';

  @override
  String get premiumPlayPending =>
      'پرداخت شما در گوگل پلی در انتظار است. به محض انجام شدن، پریمیوم فعال می‌شود.';

  @override
  String get premiumPlayConfirming => 'در حال تأیید خرید شما...';

  @override
  String get premiumPlayRetrying =>
      'پرداخت انجام شد، اما هنوز نتوانستیم تأییدش کنیم. خودمان دوباره تلاش می‌کنیم و لازم نیست دوباره پرداخت کنید.';

  @override
  String get premiumPlayRefused =>
      'نتوانستیم این خرید را تأیید کنیم. اگر از حسابتان پولی کم شده، با پشتیبانی تماس بگیرید.';

  @override
  String get premiumPlayNotAvailable =>
      'پریمیوم فعلاً برای این گوشی در دسترس نیست. اگر از حسابتان پولی کم شده، با پشتیبانی تماس بگیرید.';

  @override
  String get premiumNotAvailable =>
      'پریمیوم فعلاً برای این گوشی در دسترس نیست.';

  @override
  String get premiumPlayFailed => 'خرید انجام نشد. دوباره امتحان کنید.';

  @override
  String get premiumNowOn => 'پریمیوم فعال شد. از حجم نامحدود لذت ببرید.';

  @override
  String get premiumRestore => 'بازیابی خریدها';

  @override
  String get premiumRestoreDone => 'خرید شما روی این گوشی بازیابی شد.';

  @override
  String get premiumRestoreNone => 'گوگل پلی خریدی برای بازیابی ندارد.';

  @override
  String get premiumRestoreFailed =>
      'بازیابی خرید انجام نشد. کمی بعد دوباره امتحان کنید.';

  @override
  String get premiumRestoreDevicesFull =>
      'این خرید همین حالا روی بیشترین تعداد دستگاه ممکن فعال است. در «پشتیبانی» بنویسید تا کمکتان کنیم.';

  @override
  String premiumRenewsDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'هر $count روز یک بار پرداخت می‌شود. تا وقتی لغو نکنید، خودکار تمدید می‌شود.',
      one: 'هر روز پرداخت می‌شود. تا وقتی لغو نکنید، خودکار تمدید می‌شود.',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'هر $count هفته یک بار پرداخت می‌شود. تا وقتی لغو نکنید، خودکار تمدید می‌شود.',
      one: 'هر هفته پرداخت می‌شود. تا وقتی لغو نکنید، خودکار تمدید می‌شود.',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'هر $count ماه یک بار پرداخت می‌شود. تا وقتی لغو نکنید، خودکار تمدید می‌شود.',
      one: 'هر ماه پرداخت می‌شود. تا وقتی لغو نکنید، خودکار تمدید می‌شود.',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'هر $count سال یک بار پرداخت می‌شود. تا وقتی لغو نکنید، خودکار تمدید می‌شود.',
      one: 'هر سال پرداخت می‌شود. تا وقتی لغو نکنید، خودکار تمدید می‌شود.',
    );
    return '$_temp0';
  }

  @override
  String get premiumRenewsNoPeriod => 'تا وقتی لغو نکنید، خودکار تمدید می‌شود.';

  @override
  String get premiumOfferFree => 'رایگان';

  @override
  String premiumOfferFirstDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'برای $count روز اول',
      one: 'برای روز اول',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'برای $count هفتهٔ اول',
      one: 'برای هفتهٔ اول',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'برای $count ماه اول',
      one: 'برای ماه اول',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'برای $count سال اول',
      one: 'برای سال اول',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferThen(String price) {
    return 'بعد از آن $price.';
  }

  @override
  String premiumOfferSave(int percent) {
    return '$percent٪ صرفه‌جویی';
  }

  @override
  String premiumTermMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ماه',
    );
    return '$_temp0';
  }

  @override
  String premiumTermDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'روز',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferPercentOff(int percent) {
    return '$percent٪ تخفیف';
  }

  @override
  String premiumOfferEnds(String date) {
    return 'پایان پیشنهاد: $date';
  }

  @override
  String premiumCostsDays(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'قیمت پریمیوم هر $count روز $price است.',
      one: 'قیمت پریمیوم روزانه $price است.',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsWeeks(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'قیمت پریمیوم هر $count هفته $price است.',
      one: 'قیمت پریمیوم هفتگی $price است.',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'قیمت پریمیوم هر $count ماه $price است.',
      one: 'قیمت پریمیوم ماهانه $price است.',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsYears(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'قیمت پریمیوم هر $count سال $price است.',
      one: 'قیمت پریمیوم سالانه $price است.',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'فقط برای $count روز اول',
      one: 'فقط برای روز اول',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'فقط برای $count هفته اول',
      one: 'فقط برای هفته اول',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'فقط برای $count ماه اول',
      one: 'فقط برای ماه اول',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'فقط برای $count سال اول',
      one: 'فقط برای سال اول',
    );
    return '$_temp0';
  }

  @override
  String premiumPerMonth(String price) {
    return 'ماهانه $price';
  }

  @override
  String get premiumLowestPerMonth => 'کمترین قیمت ماهانه';

  @override
  String premiumLessThanMonthly(int percent) {
    return '$percent٪ ارزان‌تر از پرداخت ماهانه';
  }

  @override
  String premiumStepFirstDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count روز اول',
      one: 'روز اول',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count هفته اول',
      one: 'هفته اول',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ماه اول',
      one: 'ماه اول',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count سال اول',
      one: 'سال اول',
    );
    return '$_temp0';
  }

  @override
  String premiumStepAfterMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'بعد از آن، هر $count ماه',
      one: 'بعد از آن، هر ماه',
    );
    return '$_temp0';
  }

  @override
  String premiumStepAfterYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'بعد از آن، هر $count سال',
      one: 'بعد از آن، هر سال',
    );
    return '$_temp0';
  }

  @override
  String get premiumStepUntilCancel => 'تا وقتی لغو نکنید';

  @override
  String premiumBuyTerm(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'خرید $count ماه به قیمت $price',
    );
    return '$_temp0';
  }

  @override
  String premiumBuyFor(String price) {
    return 'خرید به قیمت $price';
  }

  @override
  String get premiumBuyFreeTrial => 'شروع دوره آزمایشی رایگان';

  @override
  String premiumThenRenewsMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'بعد از آن هر $count ماه $price. خودکار تمدید می‌شود.',
      one: 'بعد از آن هر ماه $price. خودکار تمدید می‌شود.',
    );
    return '$_temp0';
  }

  @override
  String premiumThenRenewsYears(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'بعد از آن هر $count سال $price. خودکار تمدید می‌شود.',
      one: 'بعد از آن هر سال $price. خودکار تمدید می‌شود.',
    );
    return '$_temp0';
  }

  @override
  String premiumBarRenewsMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'هر $count ماه تمدید می‌شود.',
      one: 'هر ماه تمدید می‌شود.',
    );
    return '$_temp0';
  }

  @override
  String premiumBarRenewsYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'هر $count سال تمدید می‌شود.',
      one: 'هر سال تمدید می‌شود.',
    );
    return '$_temp0';
  }

  @override
  String get premiumCancelAnytime =>
      'هر وقت بخواهید می‌توانید در گوگل پلی لغو کنید.';

  @override
  String get premiumLoadingPrices => 'در حال دریافت قیمت‌ها';

  @override
  String get premiumPlayCancelNote =>
      'هر وقت بخواهید می‌توانید اشتراک را در گوگل پلی لغو کنید. پریمیوم تا پایان مدتی که پولش را داده‌اید فعال می‌ماند.';

  @override
  String get premiumManageSubscription => 'مدیریت یا لغو اشتراک';

  @override
  String get premiumCurrentPlan => 'طرح فعلی';

  @override
  String get premiumPlaySubscribed =>
      'شما از قبل یک اشتراک گوگل پلی دارید. می‌توانید آن را در گوگل پلی مدیریت یا لغو کنید.';

  @override
  String get premiumChangeTitle => 'تغییر طرح';

  @override
  String get premiumChangeNote =>
      'گوگل پلی اشتراک شما را به طرحی که انتخاب می‌کنید تغییر می‌دهد. پیش از تأیید، قیمت و زمان شروع را نشان می‌دهد.';

  @override
  String get premiumPlayChangeLater =>
      'انجام شد. طرح جدید شما وقتی طرح فعلی تمدید شود شروع می‌شود.';

  @override
  String get premiumPlayChangeWaiting =>
      'طرح جدید شما وقتی طرح فعلی تمدید شود شروع می‌شود.';

  @override
  String get premiumEnterCode => 'وارد کردن کد';

  @override
  String get premiumKeyChip => 'کلید پریمیوم';

  @override
  String get premiumNeedsPlayVersion =>
      'برای خرید از طریق گوگل پلی به نسخه گوگل پلی فورتیوا نیاز دارید.';

  @override
  String get premiumBuyOnWebsite => 'خرید از سایت';

  @override
  String get premiumBuyOnWebsiteHint =>
      'در سایت ما پرداخت کنید تا کلید پریمیوم بگیرید، بعد آن را همین‌جا وارد کنید.';

  @override
  String get premiumOff => 'پریمیوم فعلاً فروخته نمی‌شود.';

  @override
  String get premiumLoadFailed =>
      'اطلاعات پریمیوم بارگذاری نشد. اتصالتان را بررسی کنید و دوباره امتحان کنید.';

  @override
  String get premiumRetry => 'دوباره امتحان کنید';

  @override
  String get redeemTitle => 'وارد کردن کد';

  @override
  String get redeemSubtitle => 'کلید پریمیوم یا کد هدیه';

  @override
  String get redeemHint => 'کد';

  @override
  String get redeemApply => 'اعمال';

  @override
  String get redeemCancel => 'انصراف';

  @override
  String get redeemInvalid =>
      'این شبیه کد نیست. آن را بررسی کنید و دوباره امتحان کنید.';

  @override
  String get redeemUnknown =>
      'این کد را نمی‌شناسیم. آن را بررسی کنید و دوباره امتحان کنید.';

  @override
  String get redeemExpired => 'اعتبار این کد تمام شده است.';

  @override
  String get redeemRevoked => 'این کد دیگر معتبر نیست.';

  @override
  String get redeemMovedTooOften =>
      'این کلید اخیراً بیش از حد بین گوشی‌ها جابه‌جا شده است. کمی بعد دوباره امتحان کنید.';

  @override
  String get redeemDevicesFull =>
      'این کلید روی همهٔ دستگاه‌هایی که برایش مجاز است فعال است. اگر یکی از آن‌ها گم شده یا عوضش کرده‌اید، در «پشتیبانی» بنویسید تا جایش را آزاد کنیم.';

  @override
  String get redeemExhausted => 'ظرفیت استفاده از این کد تمام شده است.';

  @override
  String get redeemAlreadyUsed => 'این گوشی قبلاً از این کد استفاده کرده است.';

  @override
  String get redeemUnmetered =>
      'این گوشی همین حالا حجم نامحدود دارد و به این کد نیازی ندارد.';

  @override
  String get redeemRateLimited =>
      'تعداد تلاش‌ها زیاد بود. کمی صبر کنید و دوباره امتحان کنید.';

  @override
  String get redeemUnavailable =>
      'این امکان الان در دسترس نیست. کمی بعد دوباره امتحان کنید.';

  @override
  String get redeemNetwork =>
      'ارتباط با سرور برقرار نشد. اتصالتان را بررسی کنید و دوباره امتحان کنید.';

  @override
  String get redeemFailed =>
      'این کد کار نکرد. آن را بررسی کنید و دوباره امتحان کنید.';

  @override
  String get redeemMoved => 'پریمیوم به این گوشی منتقل شد.';

  @override
  String redeemPromo(String amount) {
    return 'کد پذیرفته شد. $amount حجم اضافه به شما داده شد.';
  }

  @override
  String get redeemPromoNoAmount => 'کد پذیرفته شد. حجم اضافه به شما داده شد.';

  @override
  String get tvScanTitle => 'با گوشی باز کنید';

  @override
  String get tvScanBody => 'دوربین گوشی‌تان را روی این کد بگیرید.';

  @override
  String get refresh => 'تازه‌سازی';

  @override
  String get premiumNotNow => 'الان نه';

  @override
  String get premiumLimitSheetTitle => 'حجم امروزتان تمام شد';

  @override
  String get premiumLimitWait => 'صبر کنید تا ریست شود';

  @override
  String get premiumLimitInvite => 'دوستانتان را دعوت کنید و حجم بیشتری بگیرید';

  @override
  String premiumLimitInviteNext(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days روز مختلف',
      one: '$days روز',
    );
    return 'دوست بعدی که دعوت کنید، وقتی در $_temp0 از فورتیوا استفاده کند، $amount در روز به دیتای شما اضافه می‌کند. این مقدار به حجم امروز اضافه نمی‌شود.';
  }

  @override
  String premiumLimitInviteNextNoDays(String amount) {
    return 'دوست بعدی که دعوت کنید، وقتی مدتی از فورتیوا استفاده کند، $amount در روز به دیتای شما اضافه می‌کند. این مقدار به حجم امروز اضافه نمی‌شود.';
  }

  @override
  String get premiumLimitInviteNoAmount =>
      'دوستانی که دعوت می‌کنید، وقتی استفاده از فورتیوا را شروع کنند، به دیتای روزانهٔ شما اضافه می‌کنند. این مقدار به حجم امروز اضافه نمی‌شود.';

  @override
  String get premiumLimitInvitesFull =>
      'دعوت‌های شما هم‌اکنون بیشترین دیتای ممکن را اضافه می‌کنند.';

  @override
  String get premiumLimitSeeInvites => 'مشاهدهٔ دعوت‌ها';

  @override
  String get premiumLimitShareAgain => 'ارسال برای دوستی دیگر';

  @override
  String get premiumLimitHaveKey => 'کلید پریمیوم دارم';

  @override
  String get premiumNoDailyLimit => 'پریمیوم سقف روزانه ندارد.';

  @override
  String get premiumCalmTitle => 'می‌خواهید سقف روزانه نداشته باشید؟';

  @override
  String get premiumCalmBody =>
      'با پریمیوم حجم شما نامحدود می‌شود. طرح رایگانتان همان‌طور که هست می‌ماند.';

  @override
  String get premiumNextStepTitle => 'قدم بعدی: پریمیوم';

  @override
  String get premiumNextStepBody =>
      'شما همین حالا بیشترین حجم رایگان را دارید. پریمیوم سقف روزانه ندارد.';

  @override
  String get premiumLockedTag => 'پریمیوم';

  @override
  String premiumLockedTitle(String place) {
    return '$place را با پریمیوم باز کنید';
  }

  @override
  String get premiumLockedBody =>
      'این موقعیت مخصوص پریمیوم است. سرورهای رایگان شما تغییری نمی‌کنند.';

  @override
  String get premiumHeadlineLimit => 'بدون سقف روزانه';

  @override
  String premiumHeadlineLocked(String place) {
    return '$place را با پریمیوم باز کنید';
  }

  @override
  String get premiumFreeStays => 'طرح رایگان بدون پریمیوم هم کار می‌کند.';

  @override
  String premiumEndsOn(String date) {
    return 'پریمیوم شما $date تمام می‌شود';
  }

  @override
  String get premiumRenewBody =>
      'برای اینکه حجم نامحدود ادامه داشته باشد، تمدید کنید. مدت تمدید به تاریخ پایان فعلی اضافه می‌شود.';

  @override
  String premiumEndedOn(String date) {
    return 'پریمیوم شما $date تمام شد. طرح رایگانتان برگشت.';
  }

  @override
  String get premiumRenew => 'تمدید';

  @override
  String get noticeChannelName => 'پیام‌های Fortiva';

  @override
  String get noticeChannelDescription => 'خبرها و پیام‌های تیم Fortiva';

  @override
  String get noticesSettingTitle => 'اعلان‌ها';

  @override
  String get noticesSettingOn =>
      'روشن. پیام‌های تیم Fortiva حتی وقتی برنامه بسته است می‌تواند به شما برسد.';

  @override
  String get noticesSettingOff =>
      'خاموش. روشنش کنید تا پیام‌های تیم Fortiva حتی وقتی برنامه بسته است به شما برسد.';

  @override
  String get noticesOffCard =>
      'اعلان‌ها را روشن کنید تا پیام‌های تیم Fortiva حتی وقتی برنامه بسته است به شما برسد.';

  @override
  String get noticesTurnOn => 'روشن کردن';

  @override
  String get backgroundCard =>
      'ممکن است وقتی برنامه بسته است، گوشی شما جلوی رسیدن پیام‌های تیم Fortiva را بگیرد. اجازه دهید Fortiva در پس‌زمینه کار کند تا پیام‌ها به شما برسد.';

  @override
  String get backgroundHint =>
      'در صفحه بعد، Fortiva را انتخاب کنید (اگر در فهرست نیست، همه برنامه‌ها را نشان دهید). سپس مصرف باتری آن را روی «نامحدود» بگذارید یا اجازه دهید خودکار اجرا شود و در پس‌زمینه کار کند.';

  @override
  String get backgroundAllow => 'اجازه دادن';

  @override
  String get backgroundNotNow => 'الان نه';

  @override
  String get backgroundSettingTitle => 'پیام‌ها وقتی برنامه بسته است';

  @override
  String get backgroundSettingSubtitle =>
      'اجازه دهید Fortiva در پس‌زمینه کار کند تا پیام‌ها وقتی برنامه بسته است هم به شما برسد.';

  @override
  String get backgroundCardData =>
      'ممکن است «صرفه‌جویی داده» در گوشی شما وقتی برنامه بسته است جلوی رسیدن پیام‌های تیم Fortiva را بگیرد.';

  @override
  String get backgroundHintData => 'در صفحه بعد، «داده نامحدود» را روشن کنید.';

  @override
  String get apnGuideTitle => 'اتصال پایدارتر با این سیم‌کارت';

  @override
  String get apnGuideBody =>
      'گوشی شما روی این سیم‌کارت از IPv6 استفاده نمی‌کند. اگر روشنش کنید، فورتیوا بهتر وصل می‌ماند.';

  @override
  String get apnGuideShowMe => 'روشش را نشانم بده';

  @override
  String get apnGuideNotNow => 'الان نه';

  @override
  String get apnGuideSheetTitle => 'روشن کردن IPv6 برای این سیم‌کارت';

  @override
  String apnGuideStepOpen(String button) {
    return 'روی «$button» بزنید (یا بروید به تنظیمات > اتصالات > شبکه‌های تلفن همراه > نام‌های نقطه دسترسی).';
  }

  @override
  String apnGuideStepAccessPoint(String apn) {
    return 'روی نقطه دسترسی فعال ($apn) بزنید.';
  }

  @override
  String get apnGuideStepAccessPointAny => 'روی نقطه دسترسی فعال بزنید.';

  @override
  String get apnGuideStepProtocol =>
      'روی «پروتکل APN» بزنید و «IPv4/IPv6» را انتخاب کنید.';

  @override
  String get apnGuideStepSave =>
      'ذخیره کنید (در سامسونگ: منوی سه‌نقطه و بعد «ذخیره»).';

  @override
  String get apnGuideStepRestart =>
      'داده تلفن همراه را خاموش و دوباره روشن کنید.';

  @override
  String get apnGuideUndo =>
      'اگر داده تلفن همراه کار نکرد، «پروتکل APN» را به IPv4 برگردانید.';

  @override
  String get apnGuideOpenSettings => 'باز کردن تنظیمات APN';

  @override
  String get homeStallSearching =>
      'اتصال دیگر کار نمی‌کرد. در حال یافتن مسیر دیگری.';

  @override
  String get homeStalled => 'وصل است، اما داده‌ای رد و بدل نمی‌شود';

  @override
  String get peerShareTitle => 'کمک به اتصال دوست';

  @override
  String get peerShareSubtitle =>
      'چیزی را که Fortiva لازم دارد به گوشی دوستتان برسانید';

  @override
  String get peerShareBody =>
      'اگر Fortiva دوستتان وصل نمی‌شود، گوشی او می‌تواند چیزی را که لازم دارد از گوشی شما بگیرد. این کار بدون اینترنت هم انجام می‌شود.';

  @override
  String peerShareSteps(String action) {
    return 'روی گوشی دوستتان، «تنظیمات» را در خود Fortiva باز کنید و روی «$action» بزنید. بعد این کدها را یکی‌یکی به او نشان دهید یا برایش بفرستید.';
  }

  @override
  String get peerShareLoading => 'در حال دریافت تازه‌ترین نسخه';

  @override
  String get peerShareNothing =>
      'این گوشی فعلاً چیز تازه‌ای برای دادن به دوستتان ندارد. کمی بعد دوباره امتحان کنید.';

  @override
  String peerShareCodeOf(int current, int total) {
    return 'کد $current از $total';
  }

  @override
  String get peerSharePrevious => 'قبلی';

  @override
  String get peerShareNext => 'بعدی';

  @override
  String get peerShareCopy => 'کپی';

  @override
  String get peerShareSend => 'ارسال';

  @override
  String get peerShareCopied =>
      'کپی شد. آن را در پیامی برای دوستتان جای‌گذاری کنید.';

  @override
  String get peerReceiveTitle => 'کمک گرفتن از دوست';

  @override
  String get peerReceiveSubtitle => 'وقتی هیچ راه دیگری وصل نمی‌شود';

  @override
  String peerReceiveBody(String action) {
    return 'از دوستی که Fortiva روی گوشی‌اش وصل می‌شود بخواهید «تنظیمات» را در خود Fortiva باز کند و روی «$action» بزند. بعد با یکی از این روش‌ها آن را از گوشی او بگیرید.';
  }

  @override
  String peerReceiveBodyIos(String action, String copy) {
    return 'از دوستی که Fortiva را روی اندروید یا کامپیوتر دارد بخواهید «تنظیمات» را در خود Fortiva باز کند و روی «$action» بزند. بعد از او بخواهید روی «$copy» بزند و متن را در یک پیام برای شما بفرستد، و وقتی رسید، آن را اینجا جای‌گذاری کنید.';
  }

  @override
  String get peerReceivePhotograph => 'عکس گرفتن از کدهای دوستتان';

  @override
  String get peerReceivePhotographNext => 'عکس گرفتن از کد بعدی';

  @override
  String peerReceiveProgress(int have, int total) {
    return 'تا الان $have از $total کد خوانده شده است';
  }

  @override
  String get peerReceiveFile => 'باز کردن فایلی که دوستتان فرستاده';

  @override
  String get peerReceivePaste => 'جای‌گذاری متنی که دوستتان فرستاده';

  @override
  String get peerReceiveNoCode =>
      'در این عکس کدی پیدا نشد. گوشی را نزدیک‌تر بگیرید تا کل کد در کادر باشد.';

  @override
  String get peerReceiveRefused =>
      'این برای Fortiva قابل استفاده نیست. از دوستتان بخواهید دوباره آن را بفرستد.';

  @override
  String get peerReceiveNotNewer =>
      'این را از قبل دارید، یا نسخه جدیدتری از آن را. دوباره برای اتصال تلاش کنید، یا از دوست دیگری کمک بگیرید.';

  @override
  String get peerReceiveTaken => 'انجام شد. برای اتصال روی دکمه ضربه بزنید.';

  @override
  String get peerReceiveUnavailable =>
      'این کار روی این گوشی ممکن نیست. راه دیگری را امتحان کنید.';

  @override
  String get peerReceiveNothingToPaste =>
      'هنوز چیزی کپی نشده است. متنی را که دوستتان فرستاده کپی کنید، بعد دوباره اینجا ضربه بزنید.';

  @override
  String get peerOfferBody =>
      'هنوز وصل نمی‌شوید؟ دوستی که Fortiva روی گوشی‌اش کار می‌کند می‌تواند از گوشی خودش کمکتان کند.';

  @override
  String get peerOfferBodyIos =>
      'هنوز وصل نمی‌شوید؟ دوستی که Fortiva را روی اندروید یا کامپیوتر دارد می‌تواند کمکتان کند.';

  @override
  String get peerReceiveAgain =>
      'این کد قبلاً خوانده شده است. از دوستتان بخواهید کد بعدی را نشانتان دهد.';

  @override
  String get peerReceivePasteNotOurs =>
      'متنی که کپی کرده‌اید از Fortiva نیست. کل پیام دوستتان را کپی کنید، بعد دوباره امتحان کنید.';

  @override
  String peerReceiveNoPhoto(String action) {
    return 'عکس از دوربین به Fortiva نرسید. با برنامه دوربین گوشی از کد عکس بگیرید، بعد روی «$action» بزنید.';
  }

  @override
  String get peerReceiveFileHint =>
      'اگر فایل را در پیام‌رسان گرفته‌اید، شاید لازم باشد اول آن را در پوشه دانلودها ذخیره کنید.';

  @override
  String get homeTryingBackup =>
      'هیچ مسیر دیگری وصل نشد. حالا یک شبکه جایگزین را امتحان می‌کنیم.';

  @override
  String get homeConnectedBackup => 'از طریق شبکه جایگزین وصل شد';

  @override
  String get backupNetwork => 'شبکه جایگزین';

  @override
  String get backupNetworkTitle => 'شبکه جایگزین';

  @override
  String get backupNetworkCaption =>
      'وقتی هیچ گزینه دیگری وصل نشود از این شبکه استفاده می‌شود. ممکن است از سرورهای ما کندتر باشد.';

  @override
  String get backupNetworkPlace => 'موقعیت به‌صورت خودکار انتخاب می‌شود';

  @override
  String get speedTestStart => 'شروع تست';

  @override
  String get speedTestAgain => 'تست دوباره';

  @override
  String get speedTestRunning => 'در حال تست';

  @override
  String get speedTestIdle => 'ببینید سرعت اتصالتان همین حالا چقدر است.';

  @override
  String get speedTestPhasePing => 'در حال بررسی زمان پاسخ';

  @override
  String get speedTestPhaseDownload => 'در حال اندازه‌گیری سرعت دانلود';

  @override
  String get speedTestPhaseUpload => 'در حال اندازه‌گیری سرعت آپلود';

  @override
  String get speedTestDone => 'تست تمام شد';

  @override
  String get speedTestFailed =>
      'تست کامل نشد. اینترنت گوشی را بررسی کنید و دوباره امتحان کنید.';

  @override
  String get speedTestUnit => 'مگابیت بر ثانیه';

  @override
  String get ipAddressLabel => 'آدرس آی‌پی';

  @override
  String get ipCopied => 'آدرس کپی شد';

  @override
  String get ipLocation => 'موقعیت';

  @override
  String get ipProvider => 'سرویس‌دهنده اینترنت';

  @override
  String get ipOrganization => 'سازمان';

  @override
  String get ipTimeZone => 'منطقه زمانی';

  @override
  String get ipCoordinates => 'مختصات';

  @override
  String get ipCheckFailed => 'بررسی آدرس شما انجام نشد';

  @override
  String get historyAverage => 'میانگین هر اتصال';

  @override
  String get historyRecentDays => 'روزهای اخیر';

  @override
  String yesterdayAt(String time) {
    return 'دیروز ساعت $time';
  }

  @override
  String dateAt(String date, String time) {
    return '$date ساعت $time';
  }

  @override
  String durationSeconds(int seconds) {
    return '$seconds ثانیه';
  }

  @override
  String get stageOwn => 'سرورهای فورتیوا';

  @override
  String get stageCommunity => 'سرورهای عمومی';

  @override
  String get stageCommunityIos => 'سرورهای مشترک فورتیوا';

  @override
  String stageProgress(int n, int total) {
    return 'مرحله $n از $total';
  }

  @override
  String get stageTryingOwn => 'در حال امتحان سرورهای فورتیوا';

  @override
  String get stageTryingCommunity => 'در حال امتحان سرورهای عمومی';

  @override
  String get stageTryingCommunityIos => 'در حال امتحان سرورهای مشترک فورتیوا';

  @override
  String get stageOwnFailedTryingCommunity =>
      'سرورهای فورتیوا اینجا وصل نشدند. حالا سرورهای عمومی را امتحان می‌کنیم.';

  @override
  String get stageOwnFailedTryingCommunityIos =>
      'سرورهای شما اینجا وصل نشدند. حالا سرورهای مشترک فورتیوا را امتحان می‌کنیم.';

  @override
  String stageLastWorked(String server) {
    return 'آخرین سروری که کار کرد: $server';
  }

  @override
  String stageTriedBlocked(int count) {
    return '$count مسیر امتحان شد، اینجا مسدود است';
  }

  @override
  String stageTriedFailed(int count) {
    return '$count مسیر امتحان شد، هیچ‌کدام وصل نشد';
  }

  @override
  String get stageNotConnected => 'وصل نشد';

  @override
  String get stageConnected => 'اینجا وصل شد';

  @override
  String get stageSkipped => 'این بار امتحان نشد';

  @override
  String stageMoreToCheck(int count) {
    return '$count مسیر دیگر در نوبت بررسی';
  }

  @override
  String stageNextTry(String stage, String time) {
    return 'تلاش بعدی $time دیگر با $stage شروع می‌شود';
  }

  @override
  String get searchSlowHint =>
      'این کار ممکن است یکی دو دقیقه طول بکشد. برای توقف جستجو، دکمه را بزنید.';

  @override
  String get searchStopped => 'جستجو متوقف شد';

  @override
  String get homeConnectedCommunity => 'از طریق سرور عمومی وصل شد';

  @override
  String get stageGettingServers => 'در حال گرفتن سرورهای شما';

  @override
  String stageNextTryStarting(String stage) {
    return 'تلاش بعدی همین حالا با $stage شروع می‌شود';
  }

  @override
  String get vpnPermissionDenied =>
      'اندروید برای اتصال VPN تأیید نگرفت. دوباره تلاش کنید و وقتی اندروید پرسید، «تأیید» را بزنید.';

  @override
  String vpnPermissionBlockedBy(String app) {
    return '$app روی «VPN همیشه روشن» تنظیم شده است، پس اندروید اجازه نمی‌دهد VPN دیگری روشن شود. تنظیمات VPN را باز کنید، «VPN همیشه روشن» را برای $app خاموش کنید و دوباره تلاش کنید.';
  }

  @override
  String get vpnPermissionBlocked =>
      'اندروید درخواست اجازهٔ VPN را بست. اگر یک برنامهٔ VPN دیگر روی «VPN همیشه روشن» تنظیم شده است، آن را در تنظیمات VPN خاموش کنید و دوباره تلاش کنید.';

  @override
  String get vpnPermissionUnavailable =>
      'این دستگاه درخواست اجازهٔ VPN را نشان نداد. اگر یک برنامهٔ VPN دیگر روی «VPN همیشه روشن» تنظیم شده است، آن را خاموش کنید. بعضی از باکس‌های تلویزیون اصلاً اجازهٔ اجرای برنامهٔ VPN را نمی‌دهند.';

  @override
  String get vpnPermissionGrantedNoLink =>
      'اندروید اتصال VPN را اجازه داد. برای وصل شدن دوباره تلاش کنید.';

  @override
  String get vpnPermissionTryAgain => 'دوباره تلاش کنید';

  @override
  String get trayOpen => 'باز کردن Fortiva VPN';

  @override
  String get trayQuit => 'خروج از Fortiva VPN';

  @override
  String get trayStillRunning =>
      'Fortiva VPN هنوز در حال اجراست. با آیکون آن می‌توانید برنامه را باز کنید، اتصال را قطع کنید یا از آن خارج شوید.';

  @override
  String get eventGiftTitle => 'یک هدیه برای شما';

  @override
  String eventGiftBody(String amount, String date) {
    return 'تا $date هر روز $amount حجم اضافه بگیرید.';
  }

  @override
  String get eventGiftButton => 'هدیه‌تان را بگیرید';

  @override
  String eventGiftAdded(String amount, String date) {
    return 'هدیه اضافه شد: هر روز $amount حجم اضافه تا $date.';
  }

  @override
  String get eventGiftWaiting => 'هدیهٔ شما منتظر است';

  @override
  String get eventGiftGetIt => 'دریافت';

  @override
  String get eventGiftTryAgain => 'هدیه اضافه نشد. دوباره تلاش کنید.';

  @override
  String get eventGiftClose => 'بستن';

  @override
  String eventGiftQuotaPart(String amount) {
    return 'شامل $amount هدیهٔ روزانه';
  }

  @override
  String eventGiftDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days روز',
    );
    return '$_temp0';
  }

  @override
  String eventGiftPremiumBody(String days, String date) {
    return '$days پریمیوم هدیه بگیرید. بعد از تمام شدن پریمیوم فعلی‌تان شروع می‌شود. تا $date وقت دارید.';
  }

  @override
  String eventGiftPremiumAdded(String days) {
    return 'هدیه اضافه شد: $days پریمیوم.';
  }

  @override
  String eventGiftPremiumUntil(String date) {
    return 'پریمیوم شما حالا تا $date فعال است.';
  }

  @override
  String codeTermsTitle(String code) {
    return 'کد $code';
  }

  @override
  String codeGiftLine(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'روزانه $amount حجم بیشتر، به مدت $days روز',
      one: 'روزانه $amount حجم بیشتر، به مدت ۱ روز',
    );
    return '$_temp0';
  }

  @override
  String codeGiftDaily(String amount) {
    return 'روزانه $amount حجم بیشتر';
  }

  @override
  String codeDiscountLine(int percent) {
    return '$percent٪ تخفیف پریمیوم';
  }

  @override
  String codeDiscountMonths(int percent, int months) {
    String _temp0 = intl.Intl.pluralLogic(
      months,
      locale: localeName,
      other: '$percent٪ تخفیف پریمیوم برای $months ماه اول',
      one: '$percent٪ تخفیف پریمیوم برای ماه اول',
    );
    return '$_temp0';
  }

  @override
  String codeBuyBy(String date) {
    return 'برای گرفتن تخفیف، تا $date پریمیوم بخرید.';
  }

  @override
  String get codeNewSubscribers => 'فقط اگر هرگز پریمیوم نداشته‌اید.';

  @override
  String get codeNothingHere =>
      'این کد روی این دستگاه چیزی اضافه نمی‌کند. وارد کردن آن از سازنده‌اش حمایت می‌کند.';

  @override
  String codeUntil(String date) {
    return 'این کد را تا $date می‌توانید وارد کنید.';
  }

  @override
  String codeTermsChange(String date) {
    return 'شرایط آن از $date تغییر می‌کند.';
  }

  @override
  String get codeEnded => 'این کد تمام شده است.';

  @override
  String get codePaused => 'این کد فعلاً متوقف است. بعداً دوباره امتحان کنید.';

  @override
  String get codeNotStarted => 'این کد هنوز شروع نشده است.';

  @override
  String get codeAlreadyUsed =>
      'این دستگاه همین حالا از این کد استفاده می‌کند.';

  @override
  String get codeOneOnly => 'این دستگاه از کد سازنده دیگری استفاده می‌کند.';

  @override
  String get codeNotEligible => 'این کد فقط برای کاربران تازه فورتیوا است.';

  @override
  String get codeApplied => 'کد اعمال شد.';

  @override
  String codeAppliedGift(String amount, String date) {
    return 'کد اعمال شد. روزانه $amount حجم بیشتر تا $date.';
  }

  @override
  String codeAppliedDiscount(int percent, String date) {
    return 'کد اعمال شد. $percent٪ تخفیف پریمیوم تا $date.';
  }

  @override
  String get creatorCodeEnter => 'وارد کردن کد سازنده';

  @override
  String get creatorCodeLine => 'کدی از یک ویدیو یا پست';

  @override
  String yourCodeTitle(String code) {
    return 'کد شما: $code';
  }

  @override
  String yourCodeGift(String amount, String date) {
    return 'روزانه $amount حجم بیشتر تا $date';
  }

  @override
  String yourCodeDiscount(int percent, String date) {
    return '$percent٪ تخفیف پریمیوم تا $date';
  }

  @override
  String get yourCodeSupports => 'شما از سازنده این کد حمایت می‌کنید.';

  @override
  String get codeOfferLine => 'قیمت با کد سازنده شما.';

  @override
  String codeOfferNextMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'سپس ماهانه $price برای $count ماه دیگر.',
      one: 'سپس $price برای ۱ ماه دیگر.',
    );
    return '$_temp0';
  }

  @override
  String get codeOfferNotHere =>
      'قیمت با کد سازنده شما اینجا در دسترس نیست. این قیمت معمول است.';

  @override
  String get codeOfferNotHereDiscount =>
      'قیمت با کد سازنده شما اینجا در دسترس نیست.';
}
