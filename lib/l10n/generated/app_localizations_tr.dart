// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Turkish (`tr`).
class STr extends S {
  STr([String locale = 'tr']) : super(locale);

  @override
  String get appTitle => 'Fortiva VPN';

  @override
  String get statusDisconnected => 'Bağlantı kesildi';

  @override
  String get statusConnecting => 'Bağlanıyor';

  @override
  String get statusConnected => 'Bağlandı';

  @override
  String get statusDisconnecting => 'Bağlantı kesiliyor';

  @override
  String get statusError => 'Hata';

  @override
  String get statusVerifying => 'Doğrulanıyor...';

  @override
  String get disconnect => 'Bağlantıyı Kes';

  @override
  String get connectBtn => 'BAĞLAN';

  @override
  String get disconnectBtn => 'KES';

  @override
  String get pleaseWait => 'LÜTFEN BEKLEYİN';

  @override
  String get locationLabel => 'Konum:';

  @override
  String get selectServer => 'Sunucu Seç';

  @override
  String get serverLocation => 'Sunucu Konumu';

  @override
  String placeCityCountry(String city, String country) {
    return '$city, $country';
  }

  @override
  String get searchServers => 'Sunucu ara';

  @override
  String get locationsTitle => 'Konumlar';

  @override
  String get sortLatency => 'Sıralama: Gecikme';

  @override
  String get sortAZ => 'Sıralama: A-Z';

  @override
  String get sortedByLatency => 'Gecikmeye göre sıralandı';

  @override
  String get sortedAZ => 'A–Z sıralandı';

  @override
  String get pingAll => 'Tümünü Pingle';

  @override
  String get pinging => 'Pingleniyor...';

  @override
  String get ping => 'Ping';

  @override
  String get stop => 'Durdur';

  @override
  String get fastestServer => 'EN HIZLI SUNUCU';

  @override
  String get timeout => 'zaman aşımı';

  @override
  String get tabCommunity => 'Topluluk';

  @override
  String get tabFree => 'Ücretsiz';

  @override
  String get tabPremium => 'Premium';

  @override
  String get noCommunityServers => 'Topluluk sunucusu yok';

  @override
  String get communityLoadFailed => 'Bu liste yüklenemedi';

  @override
  String get communityRetry => 'Yeniden dene';

  @override
  String get officialTabExplainer =>
      'Fortiva tarafından işletilir ve çevrimiçi tutulur. Uygulamayı kullanan herkesle paylaşılır. Buradan başlayın.';

  @override
  String get communityTabExplainer =>
      'Başkalarının paylaştığı herkese açık sunucular. Hiçbir sorunları olmayabilir, ancak Fortiva bunları işletmez. Hız ve erişilebilirlik değişebilir.';

  @override
  String get noFreeServers => 'Ücretsiz sunucu yok';

  @override
  String get noPremiumServers => 'Premium sunucu yok';

  @override
  String noResultsFor(String query) {
    return '\"$query\" için sonuç bulunamadı';
  }

  @override
  String get proBadge => 'PRO';

  @override
  String get freeBadge => 'ÜCRETSİZ';

  @override
  String get settings => 'Ayarlar';

  @override
  String get connection => 'Bağlantı';

  @override
  String get dnsConfiguration => 'DNS Yapılandırması';

  @override
  String get customDns => 'Özel DNS sunucuları';

  @override
  String get blockAdultTitle => 'Yetişkin içeriğini engelle';

  @override
  String get blockAdultSubtitle =>
      'Fortiva bağlıyken bilinen yetişkin siteleri açılmaz. Bunu değiştirdiğinizde Fortiva yeniden bağlanır.';

  @override
  String get directCountryTitle => 'Bir ülkenin siteleri VPN\'siz';

  @override
  String get directCountrySubtitle =>
      'Seçtiğiniz ülkedeki siteler ve adresler Fortiva üzerinden değil, doğrudan açılır. Daha hızlı yüklenir, yurt dışından gelen ziyaretçileri reddeden siteler çalışır ve kotanızdan düşmez. İnternet sağlayıcınız bu ziyaretleri görebilir. Geri kalan her şey Fortiva\'dan geçer.';

  @override
  String get directCountryOff => 'Kapalı';

  @override
  String get directCountryOffDetail => 'Her şey Fortiva\'dan geçer';

  @override
  String get directCountryPickTitle => 'Ülke seçin';

  @override
  String get directCountrySearch => 'Ülke ara';

  @override
  String get directCountryDeviceRegion => 'Bu cihazın bölgesi';

  @override
  String get directCountryNoMatch => 'Eşleşen ülke yok';

  @override
  String get about => 'Hakkında';

  @override
  String get privacyPolicy => 'Gizlilik Politikası';

  @override
  String get contactUs => 'Bize Ulaşın';

  @override
  String get rateOnGooglePlay => 'Fortiva\'yı Google Play\'de değerlendirin';

  @override
  String get website => 'Web Sitesi';

  @override
  String get copyright => '© 2026 Fortiva';

  @override
  String get version => 'Sürüm';

  @override
  String get language => 'Dil';

  @override
  String get languageSubtitle => 'Uygulama dili';

  @override
  String get whatIsDns => 'DNS Nedir?';

  @override
  String get dnsExplanation =>
      'DNS, web sitesi adlarını cihazınızın ulaşabileceği adreslere çevirir. Farklı bir DNS kullanmak sitelerin daha hızlı açılmasını sağlayabilir ve sağlayıcınızın engellediği sitelere ulaşmanıza yardımcı olabilir.';

  @override
  String get configuration => 'Yapılandırma';

  @override
  String get primaryDns => 'Birincil DNS';

  @override
  String get primaryDnsHint => 'Varsayılan: 1.1.1.1';

  @override
  String get secondaryDns => 'İkincil DNS (Opsiyonel)';

  @override
  String get secondaryDnsHint => 'Varsayılan: 8.8.8.8';

  @override
  String get saveConfiguration => 'Yapılandırmayı Kaydet';

  @override
  String get dnsSaved => 'DNS Yapılandırması Kaydedildi';

  @override
  String get invalidPrimaryDns => 'Geçersiz Birincil DNS IP adresi';

  @override
  String get invalidSecondaryDns => 'Geçersiz İkincil DNS IP adresi';

  @override
  String get statistics => 'İstatistikler';

  @override
  String get overview => 'GENEL BAKIŞ';

  @override
  String get connectionsLabel => 'Bağlantılar';

  @override
  String get totalTime => 'Toplam Süre';

  @override
  String get dataUsage => 'VERİ KULLANIMI';

  @override
  String get uploaded => 'Yüklenen';

  @override
  String get downloaded => 'İndirilen';

  @override
  String get total => 'Toplam';

  @override
  String lastUpdated(String date) {
    return 'Son güncelleme: $date';
  }

  @override
  String today(String time) {
    return 'Bugün saat $time';
  }

  @override
  String get yesterday => 'Dün';

  @override
  String daysAgo(int count) {
    return '$count gün önce';
  }

  @override
  String get noDataYet => 'Henüz veri yok';

  @override
  String get connectToStart => 'İzlemeyi başlatmak için VPN\'e bağlanın';

  @override
  String get errorConnectionFailed => 'Bağlantı başarısız';

  @override
  String get errorServerNotWorking =>
      'Sunucu çalışmıyor — başka birini deneyin';

  @override
  String get errorServerNotForwarding => 'Sunucu trafiği iletmiyor';

  @override
  String get errorUnexpected => 'Beklenmeyen hata';

  @override
  String get errorDisconnectionFailed => 'Bağlantı kesme başarısız';

  @override
  String get errorFailedToRegister => 'Cihaz kaydı başarısız';

  @override
  String get ipInformation => 'IP Bilgisi';

  @override
  String get connectionAnalytics => 'Bağlantı Analitiği';

  @override
  String get recentSessions => 'Son Oturumlar';

  @override
  String get speedTest => 'Hız Testi';

  @override
  String get startTest => 'Testi Başlat';

  @override
  String get download => 'İndirme';

  @override
  String get upload => 'Yükleme';

  @override
  String get testingViaVpn => 'VPN üzerinden test';

  @override
  String get testingDirect => 'Doğrudan bağlantı testi';

  @override
  String get splitTunneling => 'Bölünmüş Tünel';

  @override
  String get splitTunnelingDescription =>
      'VPN tünelini atlayan uygulama kategorilerini seçin. Dışladığınız uygulamalar VPN yerine normal internet bağlantınızı kullanacaktır.';

  @override
  String get enableSplitTunneling => 'Bölünmüş Tüneli Etkinleştir';

  @override
  String get splitTunnelActive => 'Seçili uygulamalar VPN\'ı atlar';

  @override
  String get splitTunnelInactive => 'Tüm trafik VPN\'dan geçer';

  @override
  String get bypassVpnFor => 'VPN\'ı atla';

  @override
  String get tools => 'Araçlar';

  @override
  String get settingsGeneral => 'Genel';

  @override
  String get shareDiagnosticsTitle => 'Bağlantı tanılamalarını paylaş';

  @override
  String get shareDiagnosticsBody =>
      'Bağlantı raporları, operatörünüz ve ülkeniz, telefon modeli ve Android sürümü, Google Play\'e göre uygulamayı nereden bulduğunuz, mesajlarımızı, Premium tekliflerimizi ve davet kartımızı görüp görmediğiniz ya da onlara dokunup dokunmadığınız, uygulamanın Google Play üzerinden ne zaman değerlendirme istediği, Google Play\'in telefonunuzda Premium satıp satmadığı ve Premium\'u satın almaya çalıştığınızda ne olduğu gönderilir. Açık olduğu sürece uygulama arka planda sunucuları da test eder; bunlara başkalarının paylaştığı herkese açık sunucular da dahildir. Kapatmak bu testleri durdurur. Açtığınız sayfaları veya gönderdiklerinizi asla görmeyiz.';

  @override
  String get shareDiagnosticsBodyIos =>
      'Bağlantı raporları, ülkeniz, cihaz modeli ve sistem sürümü, ayrıca mesajlarımızı ve davet kartımızı görüp görmediğiniz ya da onlara dokunup dokunmadığınız gönderilir. Açık olduğu sürece uygulama arka planda sunucuları da test eder. Kapatmak bu testleri durdurur. Açtığınız sayfaları veya gönderdiklerinizi asla görmeyiz.';

  @override
  String get shareDiagnosticsBodyDesktop =>
      'Bağlantı raporları, ülkeniz, ayrıca mesajlarımızı, Premium tekliflerimizi ve davet kartımızı görüp görmediğiniz ya da onlara tıklayıp tıklamadığınız gönderilir. Açık olduğu sürece uygulama arka planda sunucuları da test eder; bunlara başkalarının paylaştığı herkese açık sunucular da dahildir. Kapatmak bu testleri durdurur. Açtığınız sayfaları veya gönderdiklerinizi asla görmeyiz.';

  @override
  String get firstRunDataTitle => 'Gizliliğiniz';

  @override
  String get firstRunDataIntro => 'Hizmeti sunabilmek için şunları topluyoruz:';

  @override
  String get firstRunDataDevice =>
      'Bu cihaz için bir kimlik ve uygulama sürümü';

  @override
  String get firstRunDataPlace => 'Diliniz ve ülkeniz';

  @override
  String get firstRunDataUsage =>
      'Günlük veriniz için ne kadar veri kullandığınız';

  @override
  String get firstRunDataTyped => 'Desteğe yazdıklarınız ve girdiğiniz kodlar';

  @override
  String get firstRunDataPurchases =>
      'Uygulamada yaptığınız Premium satın alımları';

  @override
  String get firstRunDataDiagnosticsOn =>
      'Varsayılan olarak açıktır. İstediğiniz zaman Ayarlar\'dan kapatabilirsiniz.';

  @override
  String get firstRunDataContinue => 'Devam';

  @override
  String firstRunDataTerms(String terms) {
    return 'Devam ederek $terms\'nı kabul etmiş olursunuz';
  }

  @override
  String get firstRunDataTermsLink => 'Hizmet Koşulları';

  @override
  String get security => 'Güvenlik';

  @override
  String get privacyDashboard => 'Gizlilik Panosu';

  @override
  String get privacyDashboardSubtitle => 'IP adresiniz ve konumu';

  @override
  String get connectionAnalyticsSubtitle => 'Oturum geçmişi ve grafikler';

  @override
  String get speedTestSubtitle => 'Bağlantı hızınızı test edin';

  @override
  String get splitTunnelingSubtitle => 'Uygulama VPN yönlendirmesi';

  @override
  String get splashTagline => 'Nerede olursanız olun, özel erişim';

  @override
  String get openSourceLicence => 'Açık kaynak lisansı';

  @override
  String get sourceOfferTitle => 'Açık kaynak lisansı';

  @override
  String get sourceOfferBody =>
      'Fortiva VPN, GNU General Public License v3 kapsamında özgür bir yazılımdır. Xray-core ve diğer açık kaynak projeleri üzerine kuruludur.\n\nYüklediğiniz sürümün eksiksiz kaynak koduna erişme hakkınız vardır. Talep etmek için uygulama sürümünüzü belirterek admin@fortivavpn.com adresine e-posta gönderin. Bu teklif, bu sürümü aldığınız tarihten itibaren üç yıl geçerlidir.';

  @override
  String get close => 'Kapat';

  @override
  String get account => 'Hesap';

  @override
  String get deleteAccount => 'Hesabı sil';

  @override
  String get deleteAccountSubtitle =>
      'Bu cihazı ve verilerinizi kalıcı olarak kaldırın';

  @override
  String get deleteAccountConfirmTitle => 'Hesabınız silinsin mi?';

  @override
  String get deleteAccountConfirmBody =>
      'Bu işlem cihaz kaydınızı, sunucularımızda bu cihaz için oluşturulan kimlik bilgilerini ve destek sohbetindeki mesajlarınızı kaldırır. Bu telefondaki bağlantı geçmişi de silinir.\n\nGeri alınamaz. Uygulamayı yeniden açarak istediğiniz zaman baştan başlayabilirsiniz.';

  @override
  String deleteAccountConfirmRetention(int days) {
    return 'Hesap kaydınız hemen silinir. Sunucu kayıtlarımızdaki kopyalar $days gün içinde temizlenir.';
  }

  @override
  String get deleteAccountConfirmRetentionNoDays =>
      'Hesap kaydınız hemen silinir. Sunucu kayıtlarımızdaki kopyalar daha sonra, gizlilik politikamızdaki sürelere göre temizlenir.';

  @override
  String get deleteAccountCancel => 'Hesabımı koru';

  @override
  String get deleteAccountConfirm => 'Sil';

  @override
  String get deleteAccountInProgress => 'Hesabınız siliniyor';

  @override
  String get deleteAccountDone => 'Hesabınız silindi.';

  @override
  String get deleteAccountFailed =>
      'Hesabınız silinemedi. Bağlantınızı kontrol edip tekrar deneyin.';

  @override
  String get homeTapToConnect => 'Bağlanmak için dokunun';

  @override
  String get homeChecking => 'Bağlantı kontrol ediliyor';

  @override
  String get homePreparing => 'Erişiminiz hazırlanıyor';

  @override
  String get homeDisconnecting => 'Bağlantı kesiliyor';

  @override
  String get homeFindingPath => 'Yol aranıyor';

  @override
  String get diagCheckingInternet => 'İnternetiniz kontrol ediliyor';

  @override
  String get diagInternationalCut => 'Bu ağda uluslararası internet kesik';

  @override
  String diagPathRow(String city, int n) {
    return '$city, yol $n';
  }

  @override
  String get diagOpen => 'açık';

  @override
  String get diagBlocked => 'engelli';

  @override
  String get diagSkipped => 'bugün atlandı';

  @override
  String diagConnectingThrough(String city) {
    return '$city üzerinden bağlanılıyor';
  }

  @override
  String get diagVerifying => 'Trafik doğrulanıyor';

  @override
  String get diagNoInternet => 'Telefonunuzda şu anda internet yok.';

  @override
  String get diagCutOff =>
      'Ağınız şu anda uluslararası internete erişemiyor. Yeniden denemek için dokunun.';

  @override
  String get diagNothingOpen =>
      'Şu anda tüm yollar engelli. Yeniden denemek için dokunun.';

  @override
  String get homeTryingAgain =>
      'Şu anda tüm yollar engelli. Birazdan yeniden denenecek.';

  @override
  String get homeCutOffTryingAgain =>
      'Ağınız şu anda uluslararası internete erişemiyor. Birazdan yeniden denenecek.';

  @override
  String get homeOfflineTryingAgain =>
      'Telefonunuzda şu anda internet yok. Birazdan yeniden denenecek.';

  @override
  String get diagPathFailed =>
      'Yol açıktı ama tünel kurulamadı. Yeniden denemek için dokunun.';

  @override
  String get openVpnSettings => 'VPN ayarlarını aç';

  @override
  String get killSwitchTitle => 'VPN olmadan interneti engelle';

  @override
  String get killSwitchSubtitle =>
      'Fortiva bağlı değilken Android bu telefondaki tüm interneti engelleyebilir.';

  @override
  String get killSwitchSteps =>
      'Android\'in VPN ayarlarında Fortiva VPN uygulamasının yanındaki dişli simgesine dokunun. \"Her zaman açık VPN\" seçeneğini, ardından \"VPN\'si olmayan bağlantıları engelle\" seçeneğini açın.';

  @override
  String get killSwitchUndo =>
      'Bu açıkken Fortiva bağlanana kadar diğer uygulamaların interneti olmaz. Geri almak için oradaki \"VPN\'si olmayan bağlantıları engelle\" seçeneğini kapatın.';

  @override
  String get yourServer => 'SUNUCUNUZ';

  @override
  String get yourServerCaption =>
      'Fortiva tarafından işletilir, kimlik bilgileri yalnızca bu cihaza aittir.';

  @override
  String get ourServer => 'SUNUCUMUZ';

  @override
  String get ourServerCaption =>
      'Fortiva tarafından işletilir ve herkesle paylaşılır. Erişiminiz hazır olana kadar kullanılır.';

  @override
  String get communityServer => 'TOPLULUK SUNUCUSU';

  @override
  String get communityServerCaption =>
      'Başkalarının paylaştığı herkese açık bir sunucu. Fortiva bunu işletmez.';

  @override
  String communityServerNumber(String n) {
    return 'Topluluk sunucusu $n';
  }

  @override
  String get myServersTitle => 'Sunucularınız';

  @override
  String get myServersExplainer =>
      'Her Fortiva cihazı, her konumda sunucularımızda kendi kimlik bilgilerini alır. Bu bilgiler yalnızca bu kuruluma aittir. Hesap gerekmez.';

  @override
  String get myServersInUse => 'Kullanımda';

  @override
  String get myServersEmpty => 'Henüz sunucu atanmadı';

  @override
  String get myServersRetry => 'Yeniden dene';

  @override
  String get myServersPlaceUnavailable =>
      'Bu konum şu anda kullanılamıyor. Daha sonra tekrar deneyin.';

  @override
  String get myServersBlockedTitle => 'Bugünkü verinizi kullandınız';

  @override
  String get myServersBlockedWait =>
      'Kotanız otomatik olarak yenilenir. Birazdan tekrar bakın.';

  @override
  String myServersMoved(String place) {
    return 'Şimdi $place kullanılıyor';
  }

  @override
  String get copyLink => 'Bağlantıyı kopyala';

  @override
  String get linkCopied => 'Bağlantı kopyalandı';

  @override
  String quotaUsedToday(String used, String limit) {
    return 'Bugün $limit içinden $used kullanıldı';
  }

  @override
  String get quotaUsedUp => 'Günlük veri tükendi';

  @override
  String get quotaUnlimited => 'Sınırsız veri';

  @override
  String get quotaDaily => 'Günlük veri';

  @override
  String get quotaLimitReached => 'Günlük sınıra ulaşıldı';

  @override
  String quotaLeftOf(String left, String limit) {
    return '$limit içinden $left kaldı';
  }

  @override
  String get quotaResetsShortly => 'Birazdan yenilenir';

  @override
  String quotaResetsInHours(int hours) {
    return '$hours saat sonra yenilenir';
  }

  @override
  String quotaResetsInMinutes(int minutes) {
    return '$minutes dakika sonra yenilenir';
  }

  @override
  String get myServersSubtitle =>
      'Bu cihazın sunucularımızdaki kimlik bilgileri';

  @override
  String get sharedServersTitle => 'Paylaşılan sunucular';

  @override
  String get sharedServersSubtitle =>
      'Yedek olarak kullanılan herkese açık konumlar';

  @override
  String get tabOfficial => 'Sunucularımız';

  @override
  String get noOfficialServers => 'Şu anda Fortiva sunucusu yok';

  @override
  String get inviteTitle => 'Arkadaşlarını davet et';

  @override
  String get inviteSubtitle => 'Her gün daha fazla veri kazan';

  @override
  String get inviteYourCode => 'Davet kodun';

  @override
  String get inviteShareAction => 'Daveti paylaş';

  @override
  String get inviteCopyAction => 'Kodu kopyala';

  @override
  String get inviteCodeCopied => 'Kod kopyalandı';

  @override
  String inviteShareMessage(String code, String url) {
    return 'Bende iyi çalışan ücretsiz bir VPN: Fortiva. Kayıt gerekmiyor.\nBu bağlantıdan kur:\n$url\nDavet kodum: $code';
  }

  @override
  String get inviteHowItWorks => 'Nasıl çalışır';

  @override
  String inviteHowItWorksBody(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days farklı gün',
      one: '$days gün',
    );
    return 'Kodunu paylaş. Biri uygulamayı kurup kodu girdiğinde ve VPN\'i $_temp0 kullandığında günlük verine $amount eklenir ve hesabında kalır.';
  }

  @override
  String inviteHowItWorksBodyNoAmount(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days farklı gün',
      one: '$days gün',
    );
    return 'Kodunu paylaş. Biri uygulamayı kurup kodu girdiğinde ve VPN\'i $_temp0 kullandığında günlük verin artar ve bu artış hesabında kalır.';
  }

  @override
  String inviteHowItWorksBodyNoDays(String amount) {
    return 'Kodunu paylaş. Biri uygulamayı kurup kodu girdiğinde ve VPN\'i bir süre kullandığında günlük verine $amount eklenir ve hesabında kalır.';
  }

  @override
  String get inviteHowItWorksBodyNoAmountNoDays =>
      'Kodunu paylaş. Biri uygulamayı kurup kodu girdiğinde ve VPN\'i bir süre kullandığında günlük verin artar ve bu artış hesabında kalır.';

  @override
  String inviteHowItWorksCap(String max) {
    return 'Davetlerden günde en fazla $max kazanabilirsin.';
  }

  @override
  String get inviteStatInvited => 'Davet edilen';

  @override
  String get inviteStatEarning => 'Onaylanan';

  @override
  String get inviteStatBonus => 'Bonus veri';

  @override
  String inviteBonusPerDay(String amount) {
    return 'Günde +$amount';
  }

  @override
  String get inviteNoBonusYet => 'Henüz bonus yok';

  @override
  String invitePendingNote(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count davet henüz onaylanmadı',
      one: '1 davet henüz onaylanmadı',
      zero: '',
    );
    return '$_temp0';
  }

  @override
  String inviteJoinedWith(String code) {
    return '$code koduyla katıldın';
  }

  @override
  String get inviteLoadFailed => 'Davet kodun yüklenemedi';

  @override
  String get inviteRetry => 'Tekrar dene';

  @override
  String get inviteHaveCodeTitle => 'Davet kodun var mı?';

  @override
  String inviteHaveCodeSubtitle(int hours) {
    return 'İlk $hours saat içinde gir';
  }

  @override
  String get inviteHaveCodeSubtitleNoHours => 'Kurulumdan kısa süre sonra gir';

  @override
  String get inviteEnterCodeHint => 'Davet kodu';

  @override
  String get inviteApplyAction => 'Uygula';

  @override
  String get inviteNotNowAction => 'Şimdi değil';

  @override
  String inviteClaimAccepted(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days farklı gün',
      one: '$days gün',
    );
    return 'Davet kabul edildi. Bugünden itibaren VPN\'i $_temp0 kullandığında davet sayılır.';
  }

  @override
  String get inviteClaimAcceptedNoDays =>
      'Davet kabul edildi. Bugünden itibaren VPN\'i bir süre kullandığında davet sayılır.';

  @override
  String get inviteClaimAlready => 'Bu cihaz zaten bir davet kodu kullandı';

  @override
  String get inviteClaimRejected =>
      'Bu kod işe yaramadı. Kontrol edip tekrar dene';

  @override
  String get inviteClaimNetwork => 'Sunucuya ulaşılamadı. Tekrar dene';

  @override
  String get inviteCardTitle =>
      'Fortiva senin için iyi çalışıyor mu? Arkadaşına gönder';

  @override
  String get inviteCardBody =>
      'Kurulum bağlantısını arkadaşına gönder, o da ücretsiz bağlansın.';

  @override
  String inviteCardReward(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'Arkadaşın Fortiva\'yı kullanmaya başladığında $days günlük Premium alırsın.',
      one:
          'Arkadaşın Fortiva\'yı kullanmaya başladığında $days günlük Premium alırsın.',
    );
    return '$_temp0';
  }

  @override
  String get inviteCardRewardNoAmount =>
      'Arkadaşın Fortiva\'yı kullanmaya başladığında hediye olarak Premium alırsın.';

  @override
  String get inviteSendTelegram => 'Telegram';

  @override
  String get inviteSendWhatsApp => 'WhatsApp';

  @override
  String get inviteCopyLink => 'Bağlantıyı kopyala';

  @override
  String get inviteOtherApps => 'Diğer uygulamalar';

  @override
  String get inviteLinkCopied => 'Davet mesajı kopyalandı';

  @override
  String get invitePasteBody =>
      'Arkadaşının mesajındaki kodu kopyala ve buraya yapıştır.';

  @override
  String get invitePasteAction => 'Yapıştır';

  @override
  String get inviteErrorTooLate =>
      'Bu telefonda davet kodu girme süresi doldu.';

  @override
  String get inviteErrorUnknown =>
      'Bu kodu bulamadık. Arkadaşının mesajından tekrar kopyala.';

  @override
  String get inviteErrorOwnCode =>
      'Bu senin kendi kodun. Arkadaşının kodunu gir.';

  @override
  String get inviteErrorMutual =>
      'Sen ve arkadaşın birbirinizi davet edemezsiniz.';

  @override
  String inviteHowItWorksPremium(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'Fortiva\'yı kullanmaya başlayan her arkadaşın sana ayrıca $days günlük Premium kazandırır.',
      one:
          'Fortiva\'yı kullanmaya başlayan her arkadaşın sana ayrıca $days günlük Premium kazandırır.',
    );
    return '$_temp0';
  }

  @override
  String inviteHowItWorksPremiumCap(int max) {
    String _temp0 = intl.Intl.pluralLogic(
      max,
      locale: localeName,
      other: 'Davetlerden en fazla $max günlük Premium kazanabilirsin.',
      one: 'Davetlerden en fazla $max günlük Premium kazanabilirsin.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeLive =>
      'Bonusun, arkadaşların Fortiva\'yı kullanmaya devam ettiği sürece sürer. Bir arkadaş bırakırsa bonusun düşebilir.';

  @override
  String inviteTreeNext(String amount) {
    return 'Sıradaki arkadaşın onaylanıp aktif olduğunda günde $amount ekler.';
  }

  @override
  String inviteTreeKept(String amount) {
    return 'Bonusun günde $amount altına düşmez; bu, önceki davetlerinden gelen bonusun. Bu miktar yalnızca davetlerinden biri kaldırılırsa düşebilir.';
  }

  @override
  String get inviteTreeSlotsTitle => 'Yerlerin';

  @override
  String get inviteTreeSlotActive => 'Aktif';

  @override
  String get inviteTreeSlotNotActive => 'Şu an aktif değil';

  @override
  String get inviteTreeSlotEmpty => 'Boş yer';

  @override
  String inviteTreePaysNow(String amount) {
    return 'Şu an günde +$amount';
  }

  @override
  String inviteTreePairFull(String amount) {
    return 'İkisi de aktif olunca günde +$amount';
  }

  @override
  String get inviteTreeNothingYet => 'Henüz bir şey yok';

  @override
  String get inviteTreeFriendsTitle => 'Yerlerin üzerinden';

  @override
  String get inviteTreeRowFriends => 'Senin yerlerinde';

  @override
  String inviteTreeRowSteps(int steps) {
    String _temp0 = intl.Intl.pluralLogic(
      steps,
      locale: localeName,
      other: '$steps adım uzakta',
    );
    return '$_temp0';
  }

  @override
  String inviteTreeRowPeople(int people, int active) {
    String _temp0 = intl.Intl.pluralLogic(
      people,
      locale: localeName,
      other: '$people kişi',
      one: '$people kişi',
    );
    return '$_temp0, $active aktif';
  }

  @override
  String inviteTreeHowSlots(int slots) {
    String _temp0 = intl.Intl.pluralLogic(
      slots,
      locale: localeName,
      other:
          'Kodunu paylaş. Onaylanan ilk $slots arkadaş, senin yerlerini çiftler halinde doldurur.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeHowSlotsNoNumber =>
      'Kodunu paylaş. Onaylanan ilk arkadaşlar, senin yerlerini çiftler halinde doldurur.';

  @override
  String get inviteTreeHowPair =>
      'Bir çift, ikisi de aktif olduğunda daha fazla veri ekler.';

  @override
  String get inviteTreeHowFriendsSlots =>
      'Yerlerin dolunca, sonra onaylanan arkadaşların bir sonraki boş yerlere, senden daha uzağa geçer. Onlar da sana veri ekler, ne kadar uzaklarsa o kadar az.';

  @override
  String get inviteTreeHowOthers =>
      'İlk çiftine senin davet etmediğin kişiler de yerleşebilir. Onlar da sana aynı şekilde veri ekler.';

  @override
  String inviteTreeHowActive(int days, int window) {
    return 'Bir arkadaş, son $window gün içinde en az $days gün VPN\'i kullandıysa aktif sayılır.';
  }

  @override
  String get inviteTreeHowActiveNoNumber =>
      'Bir arkadaş, VPN\'i kullanmaya devam ettiği sürece aktif sayılır.';

  @override
  String inviteTreeHowCap(String max) {
    return 'Davetler günde en fazla $max ekleyebilir.';
  }

  @override
  String get inviteTreeHowCapNoAmount =>
      'Davetlerin ekleyebileceği verinin günlük bir sınırı var.';

  @override
  String get inviteTreeIntroTitle => 'Arkadaşlar nasıl veri ekler';

  @override
  String get inviteTreeIntroOpen => 'Adım adım göster';

  @override
  String inviteTreeIntroStep(int current, int total) {
    return 'Adım $current/$total';
  }

  @override
  String get inviteTreeIntroSkip => 'Geç';

  @override
  String get inviteTreeIntroNext => 'İleri';

  @override
  String get inviteTreeIntroBack => 'Geri';

  @override
  String get inviteTreeIntroDone => 'Tamam';

  @override
  String get inviteTreeIntroYou => 'Sen';

  @override
  String get inviteTreeIntroSlotsTitle =>
      'Arkadaşlar yerlerini çiftler halinde doldurur';

  @override
  String get inviteTreeIntroSlotsArt =>
      'Sen, davet kodun ve çiftler halinde yerlerin. Her yer boş mu, yoksa içindeki kişi aktif mi ya da şu an aktif değil mi, onu gösterir.';

  @override
  String get inviteTreeIntroPairTitle =>
      'Bir çift, ikisi de aktif olunca en çok veriyi ekler';

  @override
  String inviteTreeIntroPairBoth(String full, String one) {
    return 'İlk çiftindeki arkadaşların ikisi de aktifken bu çift günde $full ekler. Yalnızca biri aktifken günde $one ekler.';
  }

  @override
  String inviteTreeIntroPairBothOnly(String full) {
    return 'İlk çiftindeki arkadaşların ikisi de aktifken bu çift günde $full ekler. Yalnızca biri aktifken hiçbir şey eklemez.';
  }

  @override
  String inviteTreeIntroPairNoOne(String full) {
    return 'İlk çiftindeki arkadaşların ikisi de aktifken bu çift günde $full ekler. Yalnızca biri aktifken daha az ekler.';
  }

  @override
  String get inviteTreeIntroPairOthersLess => 'Diğer çiftlerin daha az ekler.';

  @override
  String inviteTreeIntroAdds(String amount) {
    return 'Günde +$amount';
  }

  @override
  String get inviteTreeIntroYourFriend => 'Arkadaşın';

  @override
  String get inviteTreeIntroTotalTitle => 'Arkadaşlardan gelen verin';

  @override
  String get inviteTreeIntroTotalNow => 'Şu an arkadaşlardan';

  @override
  String get inviteTreeIntroTotalMost => 'Davetlerin ekleyebileceği en fazla';

  @override
  String get inviteTreeIntroTotalKept => 'Önceki davetlerden korunan';

  @override
  String inviteTreeIntroTotalReach(String max) {
    return 'Ücretsiz veri ve arkadaşlardan gelen veri birlikte günde $max değerine ulaşabilir.';
  }

  @override
  String inviteTreeIntroPerDay(String amount) {
    return 'Günde $amount';
  }

  @override
  String inviteTreeSheetNext(String amount) {
    return 'Sıradaki arkadaşın onaylanıp aktif olduğunda günde $amount ekler. Bugünkü veriye eklenmez.';
  }

  @override
  String get inviteTreeHero => 'Arkadaşlar günlük verini artırır';

  @override
  String inviteTreePremiumEach(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'Kodunla onaylanan her arkadaş senin için $days günlük Premium da ekler.',
      one:
          'Kodunla onaylanan her arkadaş senin için $days günlük Premium da ekler.',
    );
    return '$_temp0';
  }

  @override
  String inviteTreePremiumCap(int max) {
    String _temp0 = intl.Intl.pluralLogic(
      max,
      locale: localeName,
      other: 'Davetler en fazla $max günlük Premium ekleyebilir.',
      one: 'Davetler en fazla $max günlük Premium ekleyebilir.',
    );
    return '$_temp0';
  }

  @override
  String inviteTreeIntroSlotsBody(int slots) {
    String _temp0 = intl.Intl.pluralLogic(
      slots,
      locale: localeName,
      other:
          'Kodunla katılan arkadaşlar günlük verine ekleme yapabilir. Onlar için $slots yerin var. Her yerde bir arkadaş olur ve yerler çiftler halindedir. Önce ilk çiftin dolar. Yerlerin dolduğunda da daha fazla arkadaş katılabilir.',
      one:
          'Kodunla katılan arkadaşlar günlük verine ekleme yapabilir. Onlar için $slots yerin var. Her yerde bir arkadaş olur ve yerler çiftler halindedir. Önce ilk çiftin dolar. Yerlerin dolduğunda da daha fazla arkadaş katılabilir.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroSlotsBodyNoNumber =>
      'Kodunla katılan arkadaşlar günlük verine ekleme yapabilir. Onlar için yerlerin var. Her yerde bir arkadaş olur ve yerler çiftler halindedir. Önce ilk çiftin dolar. Yerlerin dolduğunda da daha fazla arkadaş katılabilir.';

  @override
  String get inviteTreeIntroJoinTitle => 'Bir arkadaş bir yere nasıl yerleşir';

  @override
  String inviteTreeIntroJoinCode(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other:
          'Arkadaşın, Fortiva\'yı kurduktan sonraki $hours saat içinde kodunu kendi davet ekranına girmelidir.',
      one:
          'Arkadaşın, Fortiva\'yı kurduktan sonraki $hours saat içinde kodunu kendi davet ekranına girmelidir.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroJoinCodeNoNumber =>
      'Arkadaşın, Fortiva\'yı kurduktan kısa süre sonra kodunu kendi davet ekranına girmelidir.';

  @override
  String inviteTreeIntroJoinQualify(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'Bundan sonra VPN\'i $days farklı gün kullanmalıdır. Sonra onaylanır ve sıradaki boş yeri alır.',
      one:
          'Bundan sonra VPN\'i $days gün kullanmalıdır. Sonra onaylanır ve sıradaki boş yeri alır.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroJoinQualifyNoNumber =>
      'Bundan sonra VPN\'i bir süre kullanmalıdır. Sonra onaylanır ve sıradaki boş yeri alır.';

  @override
  String get inviteTreeIntroJoinPlay =>
      'Fortiva\'yı senin bağlantınla Google Play\'den kurarsa kod onun için girilir.';

  @override
  String get inviteTreeIntroJoinWaiting =>
      'Onaylanana kadar davet ekranın onu \"Davet edilen\" sayısına katar, ama henüz \"Onaylanan\" sayısına katmaz.';

  @override
  String get inviteTreeIntroJoinStepCode => 'Kodunu girer';

  @override
  String get inviteTreeIntroJoinStepUse => 'VPN\'i kullanır';

  @override
  String get inviteTreeIntroJoinStepSlot => 'Bir yere yerleşir';

  @override
  String get inviteTreeIntroJoinArt =>
      'Bir arkadaş kodunu girer, VPN\'i farklı günlerde kullanır ve ardından sıradaki boş yeri alır.';

  @override
  String get inviteTreeIntroPairsBody =>
      'Her çift senin için veri ekleyebilir. İçindeki kişilerin ikisi de aktif olduğunda en çok ekler.';

  @override
  String get inviteTreeIntroPairsCaption => 'Her çiftin verine günde eklediği';

  @override
  String get inviteTreeIntroBothActive => 'İkisi de aktif';

  @override
  String get inviteTreeIntroOneActive => 'Biri aktif';

  @override
  String inviteTreeIntroPlus(String amount) {
    return '+$amount';
  }

  @override
  String get inviteTreeIntroNothing => 'Hiç';

  @override
  String get inviteTreeIntroPairNow =>
      'Vurgulanan miktarlar çiftlerinin şu an eklediği miktarlardır.';

  @override
  String get inviteTreeIntroPairsArt =>
      'Çiftlerin ve her birinin, içindeki kişilerin ikisi de aktifken ve biri aktifken günde eklediği.';

  @override
  String get inviteTreeIntroActiveTitle =>
      'Bir arkadaş aktif olduğu sürece veri ekler';

  @override
  String get inviteTreeIntroActiveStops =>
      'Bir arkadaş Fortiva\'yı kullanmayı bırakırsa çifti daha az ekler ve bonusun düşebilir. Yeri onda kalır. Fortiva\'yı yeniden kullandığında çifti yine daha fazla ekler.';

  @override
  String get inviteTreeIntroActiveFar =>
      'Senin için veri ekleyen daha uzaktaki kişiler de yalnızca aktif oldukları sürece sayılır.';

  @override
  String get inviteTreeIntroActiveArt =>
      'Bir arkadaşın Fortiva\'yı kullanmayı bıraktığı bir çift. Bu çift artık daha az ekler.';

  @override
  String get inviteTreeIntroFullTitle => 'Yerlerin dolduğunda';

  @override
  String get inviteTreeIntroFullBody =>
      'Tüm yerlerin dolduğunda sıradaki arkadaşın, yerlerindeki birinin ilk çiftine girer; sıra ilk yerinden başlar. O çift o kişi için veri ekler, senin için daha az.';

  @override
  String get inviteTreeIntroFullLess =>
      'Bir yer ne kadar uzaksa senin için o kadar az ekler. Çok uzaktaki yerler hiçbir şey eklemez.';

  @override
  String get inviteTreeIntroNextFriend => 'Sıradaki arkadaşın';

  @override
  String get inviteTreeIntroLaterFriend => 'Sonraki bir arkadaş';

  @override
  String get inviteTreeIntroFullArt =>
      'Sonraki bir arkadaş, yerlerindeki birinin ilk çiftindeki boş yeri alır. O çift o kişi için veri ekler, senin için daha az.';

  @override
  String get inviteTreeIntroOthersTitle =>
      'İlk çiftinde davet etmediğin kişiler olabilir';

  @override
  String get inviteTreeIntroOthersWhy =>
      'Bir arkadaşının koduyla katıldın. Onun yerleri dolduğunda, sıradaki arkadaşları senin ilk çiftindeki boş yeri alabilir. Başka kişilerin arkadaşları da alabilir. Kim alırsa alsın, senin kendi arkadaşların gibi senin için veri ekler.';

  @override
  String get inviteTreeIntroOthersYours =>
      'Kendi arkadaşların diğer boş yerlerini, ardından daha uzaktaki boş yerleri doldurur.';

  @override
  String get inviteTreeIntroNotInvited => 'Senin davet etmediğin';

  @override
  String get inviteTreeIntroOthersArt =>
      'İlk çiftine bir örnek: davet ettiğin bir arkadaş ve davet etmediğin bir kişi. İkisi de aktif oldukları sürece senin için veri ekler.';

  @override
  String get inviteTreeIntroShareTitle =>
      'Fortiva\'yı kullanacak arkadaşlarını davet et';

  @override
  String get inviteTreeIntroShareBody =>
      'Bir arkadaş yalnızca aktif olduğu sürece senin için veri ekler. Davetini VPN\'e ihtiyacı olan arkadaşlarına gönder.';

  @override
  String get inviteTreeQaTitle => 'Sorular ve yanıtlar';

  @override
  String get inviteTreeQaCountQ =>
      'Arkadaşım kodumu girdi. Ne zaman bir yere yerleşir?';

  @override
  String get inviteTreeQaCountDay =>
      'Bir gün, ancak o gün VPN üzerinden biraz veri kullanırsa sayılır. Uygulamayı açmak yetmez. Bu günler için bir son tarih yoktur.';

  @override
  String get inviteTreeQaCountOther =>
      'Daha önce kod girmiş bir telefon başka bir kod giremez. Sen ve bir arkadaşın birbirinizin kodunu giremezsiniz.';

  @override
  String get inviteTreeQaDownQ => 'Bonusum neden düştü?';

  @override
  String get inviteTreeQaDownA =>
      'Senin için veri ekleyen biri şu an aktif değil. Yerlerindeki bir arkadaş ya da daha uzaktaki biri olabilir. Fortiva\'yı yeniden kullandığında yine veri ekler.';

  @override
  String get inviteTreeQaDownLater =>
      'Kullanmayı bırakan bir arkadaş bir süre daha aktif sayılır. Bu yüzden bonusun, o bıraktıktan bir süre sonra düşebilir.';

  @override
  String get inviteTreeQaDownRemoved =>
      'Bir davet kaldırıldığında da bonusun düşebilir; örneğin o arkadaş Fortiva hesabını sildiğinde.';

  @override
  String get inviteTreeQaFullQ => 'Yerlerim dolunca ne olur?';

  @override
  String get inviteTreeQaFullFurther =>
      'O ilk çiftler de dolduğunda sıradaki arkadaşın daha uzağa, o çiftlerdeki birinin ilk çiftine girer. O çift o kişi için veri ekler; sana ve aranızdaki her kişiye daha küçük miktarlar ekler.';

  @override
  String get inviteTreeQaFriendsQ =>
      'Arkadaşlarımın arkadaşları benim için veri ekler mi?';

  @override
  String get inviteTreeQaFriendsA =>
      'Bazıları ekler. Yerlerindeki her kişinin ilk çifti o kişi için veri ekler, senin için daha küçük bir miktar. Onların diğer çiftleri yalnızca kendileri için veri ekler. Daha uzakta yalnızca ilk çiftler senin için veri ekler ve ne kadar uzaktaysalar o kadar az ekler, sonunda hiç eklemez.';

  @override
  String get inviteTreeQaOthersQ =>
      'Yerlerimdeki, davet etmediğim kişiler kim?';

  @override
  String get inviteTreeQaOthersA =>
      'Yerleri dolu olan birinin arkadaşları; örneğin seni davet eden kişinin. İlk çiftindeki boş yeri aldılar; onları seçemez ya da çıkaramazsın. Senin kendi arkadaşların gibi senin için veri eklerler.';

  @override
  String get inviteTreeQaSumQ =>
      'Bonusum neden davet ekranındaki miktarlardan farklı?';

  @override
  String get inviteTreeQaSumA =>
      '\"Yerlerin üzerinden\" bölümündeki her satır, o satırdaki kişilerin şu an ne kadar eklediğini gösterir. Bonusun bunların toplamıdır, sınıra kadar.';

  @override
  String get inviteTreeQaSlotQ =>
      'Bir yeri boşaltabilir ya da onu kimin alacağını seçebilir miyim?';

  @override
  String get inviteTreeQaSlotA =>
      'Hayır. Bir arkadaş Fortiva\'yı kullanmayı bıraksa da yeri onda kalır. Yeri ancak daveti kaldırıldığında yeniden boşalır; örneğin Fortiva hesabını sildiğinde. Boş yerler sırayla dolar ve kimse onları kimin alacağını seçemez.';

  @override
  String get inviteTreeQaPrivacyQ =>
      'Arkadaşlarım Fortiva\'yı kullanıp kullanmadığımı görebilir mi?';

  @override
  String get inviteTreeQaPrivacyA =>
      'Bir arkadaşının koduyla katıldıysan, yerlerinde bulunduğun kişi senin aktif mi yoksa şu an aktif değil mi olduğunu görebilir. Diğerleri yalnızca kaç kişinin aktif olduğunu görür, kim olduğunu değil. Davet ekranı hiç kimsenin adını, telefonunu ya da kullanımını göstermez.';

  @override
  String get inviteTreeQaLimitQ => 'Bir sınır var mı?';

  @override
  String get inviteTreeQaLimitMore =>
      'Davetlerin bu kadar eklediğinde, daha fazla arkadaş daha fazla veri eklemez.';

  @override
  String get inviteTreeQaKeptQ => 'Zaten olan bonusuma ne olacak?';

  @override
  String get inviteTreeQaKeptMore =>
      'Önceki davetlerinden gelen bonus, arkadaşlarının şu an eklediğinden fazlaysa onun yerine o bonusu alırsın. İkisi toplanmaz.';

  @override
  String get inviteTreeQaKeptRemoved =>
      'Bir davet, o arkadaş Fortiva hesabını sildiğinde ya da Fortiva onu kötüye kullanım nedeniyle iptal ettiğinde kaldırılır.';

  @override
  String get inviteTreeQaChangedQ => 'Davetlerde ne değişti?';

  @override
  String get inviteTreeQaChangedA =>
      'Önceden onaylanan her arkadaş sabit miktarda veri eklerdi. Artık arkadaşlar aktif oldukları sürece yerlerin ve çiftlerin üzerinden veri ekler ve bonusun düşebilir.';

  @override
  String get inviteTreeQaPremiumQ => 'Davetler Premium gün de ekler mi?';

  @override
  String get inviteTreeQaPremiumOwn =>
      'Arkadaşının hangi yeri aldığı fark etmez. Davet etmediğin kişiler Premium gün eklemez.';

  @override
  String get inviteTreeQaGetsQ => 'Arkadaşım bir şey alır mı?';

  @override
  String get inviteTreeQaGetsA =>
      'Kodunu girdiği için hayır. Herkes gibi onun da kendi kodu ve yerleri var; onun koduyla katılan arkadaşlar onun için veri ekler. Onaylandıktan sonra onun ilk çiftinde de davet etmediği kişiler olabilir ve onlar da onun için veri ekler.';

  @override
  String get inviteTreeQaGetsSee =>
      'Senin yerlerindeyse, aktif mi yoksa şu an aktif değil mi olduğunu görebilirsin. Adını ya da kullanımını asla görmezsin.';

  @override
  String get inviteTreeKeptFloor =>
      'Bonusun şu an önceki davetlerinden korunan miktar kadar. Arkadaşların birlikte bundan fazlasını eklediğinde artar.';

  @override
  String inviteTreeIntroTotalUpTo(String most, String total) {
    return 'Arkadaşlar günde en fazla $most ekleyebilir. Ücretsiz verin ve arkadaşlardan gelen veri birlikte günde $total değerine ulaşabilir.';
  }

  @override
  String get inviteTreeIntroPairsOrder =>
      'En çok ilk çiftin ekler. Sonraki her çift daha az ekler.';

  @override
  String get inviteTreeIntroInvitedYou => 'Seni davet eden';

  @override
  String get inviteTreeIntroGuide => 'Adım adım anlatım';

  @override
  String get inviteTreeQaCostQ => 'Arkadaşım benim yüzümden veri kaybeder mi?';

  @override
  String get inviteTreeQaCostA =>
      'Hayır. Bir arkadaşın senin için eklediği veri kendi verisinden düşülmez. Onun günlük verisi senin yüzünden değişmez.';

  @override
  String get inviteTreeQaStartQ =>
      'Bir arkadaşın verisi ne zaman eklenmeye başlar?';

  @override
  String get inviteTreeQaStartA =>
      'Arkadaşın bir yere yerleşip aktif olduğu anda. Bonusun gün içinde güncellenir, bu yüzden kısa süre sonra, aynı gün artar. Arkadaşın onaylanana kadar hiçbir şey eklemez.';

  @override
  String get inviteTreeQaPhoneQ =>
      'Arkadaşım Fortiva\'yı yeniden yüklerse veya telefonunu değiştirirse ne olur?';

  @override
  String get inviteTreeQaPhoneA =>
      'Aynı telefona yeniden yüklerse Fortiva telefonu genelde yeniden tanır ve hiçbir şey değişmez. Yeni bir telefon Fortiva için yenidir. Yer eski telefona ait olmaya devam eder ve eski telefon artık kullanılmadığında aktif değil sayılır.';

  @override
  String get premiumSourceInvite => 'Davetlerinizle kazanıldı';

  @override
  String quotaBonusIncluded(String amount) {
    return '$amount davet bonusu dahil';
  }

  @override
  String get updateTitle => 'Güncelleme mevcut';

  @override
  String get updateRequiredTitle => 'Güncelleme gerekli';

  @override
  String updateBody(String version) {
    return 'Fortiva $version yayınlandı. En yeni düzeltmeler için güncelleyin.';
  }

  @override
  String get updateRequiredBody =>
      'Bu sürüm artık desteklenmiyor. Fortiva\'yı kullanmaya devam etmek için güncelleyin.';

  @override
  String updateTvDownloader(String address) {
    return 'Bu televizyonda Downloader uygulamasını açın ve en yeni sürümü yüklemek için $address yazın.';
  }

  @override
  String get updateNow => 'Güncelle';

  @override
  String get updateLater => 'Daha sonra';

  @override
  String get updateDownloading => 'Güncelleme indiriliyor...';

  @override
  String get updateInstalling =>
      'Güncelleme yükleniyor. Fortiva birazdan yeniden açılacak.';

  @override
  String get updateFromPlay => 'Google Play';

  @override
  String get updateFromTelegram => 'Telegram kanalı';

  @override
  String get updateConnect => 'Bağlan';

  @override
  String get updateConnectHint =>
      'Google Play veya Telegram açılmıyorsa önce Bağlan\'a dokunun.';

  @override
  String get updateConnected => 'Bağlandınız. Güncellemeyi şimdi indirin.';

  @override
  String get updateReconnect => 'Çalışmıyor mu? Yeniden bağlan';

  @override
  String get updateDisconnect => 'Bağlantıyı kes';

  @override
  String get updateDisconnectHint =>
      'Güncellemeyi normal internetinizle indirmek için Bağlantıyı kes\'e dokunun.';

  @override
  String get updateNotCarrying =>
      'Bağlısınız ama hiçbir şey açılmıyor. Yeniden bağlanmayı deneyin ya da normal internetinizi kullanmak için Bağlantıyı kes\'e dokunun.';

  @override
  String get diagVerdictNoInternet =>
      'Telefonunuzun internet bağlantısı yok. Bağlantı geri gelene kadar Fortiva bağlanamaz.';

  @override
  String get diagVerdictCutOff =>
      'Ağınız şu anda uluslararası internete erişemiyor. Birkaç dakika sonra yeniden deneyin.';

  @override
  String get diagVerdictNeedsPermission =>
      'Fortiva\'nın VPN çalıştırma izni yok ya da başka bir VPN uygulaması her zaman açık olarak ayarlanmış.';

  @override
  String get diagVerdictNeedsPermissionIos =>
      'Fortiva\'nın VPN çalıştırma izni yok. Yeniden deneyin ve sorulduğunda izin verin.';

  @override
  String get diagVerdictServerUnreachable =>
      'Bu sunucuya ağınızdan ulaşılamıyor. Ya burada engellenmiş ya da kapalı.';

  @override
  String get diagVerdictBlockedTls =>
      'Bu sunucuya bağlantı, kurulurken kesiliyor. Filtreleme tam olarak böyle görünür.';

  @override
  String get diagVerdictThrottled =>
      'Sunucu her kontrole yanıt verdi ama tünelden yine de hiçbir şey geçmedi. Bağlantı yavaşlatılıyor.';

  @override
  String get diagVerdictNoWayThrough =>
      'Şu anda bu ağ üzerinden geçecek bir yol bulunamadı. Daha sonra yeniden deneyin ya da mobil veri veya Wi-Fi gibi başka bir ağdan bağlanın.';

  @override
  String get diagVerdictNoInterface =>
      'Bu cihaz Fortiva\'nın VPN bağlantısı başlatmasına izin vermedi. Cihazı yeniden başlatıp tekrar deneyin. Bu işe yaramazsa, bu cihaz VPN uygulamalarına izin vermiyor olabilir.';

  @override
  String get diagCheckInternet => 'İnternetinizi kontrol edin';

  @override
  String diagTryServer(String server) {
    return '$server ile yeni arama';
  }

  @override
  String get diagTryAnotherServer => 'Başka bir sunucu deneyin';

  @override
  String get diagDetails => 'Ayrıntılar';

  @override
  String get diagDetailsHide => 'Ayrıntıları gizle';

  @override
  String privateDnsWarning(String host) {
    return 'Özel DNS açık ($host), bu yüzden bazı siteler açılmayabilir. Telefonunuzun ayarlarından Özel DNS\'i kapatın.';
  }

  @override
  String get openNetworkSettings => 'Ağ ayarlarını aç';

  @override
  String testPointStatus(String time, int open, int total) {
    return 'Test noktası · son kontrol $time · $total yoldan $open açık';
  }

  @override
  String get messagesTooltip => 'Mesajlar';

  @override
  String get inboxTitle => 'Mesajlar';

  @override
  String get inboxEmpty => 'Şu anda mesaj yok.';

  @override
  String get messageClose => 'Kapat';

  @override
  String get supportTitle => 'Destek';

  @override
  String get supportTooltip => 'Destekle sohbet edin';

  @override
  String get supportAskAction => 'Desteğe sorun';

  @override
  String get supportContactSubtitle => 'Uygulama içinden bizimle yazışın';

  @override
  String get supportAutomaticNotice =>
      'Yanıtlar otomatik olarak yazılır ve yanlış olabilir.';

  @override
  String get supportStaffNotice =>
      'Otomatik yanıtlar şu anda kapalı. Mesajlarınız ekibimize gider.';

  @override
  String get supportAiNoticeTitle => 'Burada yapay zekâ yanıtlar';

  @override
  String get supportAiNoticeBody =>
      'Yanıtları bizim adımıza çalışan bir yapay zekâ hizmeti yazar. Sorunuzu, bu sohbeti ve cihazınız ile bağlantınızla ilgili bilgileri alır.';

  @override
  String get supportAiNoticeTeam =>
      'Mesajlarınızı yalnızca ekibimize göndermek için \"Şimdi değil\"e dokunun.';

  @override
  String get supportAiNoticeNotNow => 'Şimdi değil';

  @override
  String get supportAiNoticeAgree => 'Kabul ediyorum';

  @override
  String get supportAiTeamOnlyLine =>
      'Mesajlarınızı yalnızca ekibimiz okur. Yapay zekâya sormak için buraya dokunun.';

  @override
  String get supportAiAgreedLine =>
      'Mesajlarınızı yapay zekâ yanıtlar. Yalnızca ekibimize göndermek için buraya dokunun.';

  @override
  String get supportAiToTeamLine =>
      'Mesajlarınızı yalnızca ekibimize göndermek için buraya dokunun.';

  @override
  String get supportInputHint => 'Sorunuzu yazın';

  @override
  String get supportInputHintTeam => 'Ekibimize yazın';

  @override
  String get supportSend => 'Gönder';

  @override
  String supportQuotaLeft(int remaining, int limit) {
    return 'Bugün $limit sorudan $remaining tanesi kaldı';
  }

  @override
  String supportWaitIn(String time) {
    return '$time sonra yeniden sorabilirsiniz.';
  }

  @override
  String supportDurationHours(int hours, int minutes) {
    return '$hours sa $minutes dk';
  }

  @override
  String supportDurationMinutes(int minutes) {
    return '$minutes dk';
  }

  @override
  String get supportNewConversation => 'Yeni sohbet';

  @override
  String get supportSending => 'Gönderiliyor';

  @override
  String get supportNotSent => 'Gönderilemedi. Yeniden denemek için dokunun.';

  @override
  String get supportRateUp => 'Faydalı';

  @override
  String get supportRateDown => 'Faydalı değil';

  @override
  String get supportRatedDown => 'Teşekkürler. Ekibimiz bu yanıtı inceleyecek.';

  @override
  String get supportCopied => 'Kopyalandı';

  @override
  String get supportTeamLabel => 'Fortiva ekibi';

  @override
  String get supportUnavailable => 'Sohbet şu anda kullanılamıyor.';

  @override
  String get supportOpenTelegram => 'Bize Telegram\'dan yazın';

  @override
  String get supportGenericError => 'Bir sorun oluştu. Lütfen yeniden deneyin.';

  @override
  String supportCodeTooLong(int max) {
    return 'Mesajınız çok uzun. Lütfen $max karakterin altında tutun.';
  }

  @override
  String get supportCodeEmpty => 'Mesajınız boş.';

  @override
  String get supportCodeWaitReply =>
      'Lütfen önceki sorunuzun yanıtını bekleyin.';

  @override
  String get supportCodeSlowDown =>
      'Çok hızlı mesaj gönderiyorsunuz. Lütfen biraz bekleyin.';

  @override
  String get supportCodeQuotaDay => 'Bugünkü tüm sorularınızı kullandınız.';

  @override
  String get supportCodePaused => 'Otomatik yanıtlar şimdilik durduruldu.';

  @override
  String get supportCodeBusy =>
      'Asistanımız şu anda meşgul. Birkaç dakika sonra yeniden deneyin.';

  @override
  String get supportCodeGreeting =>
      'Merhaba! Fortiva konusunda size nasıl yardımcı olabilirim?';

  @override
  String get supportCodeGibberish =>
      'Üzgünüm, anlayamadım. Lütfen sorunuzu yeniden yazın.';

  @override
  String get supportCodeRedacted =>
      'Mesajınızdaki kişisel bilgileri ve bağlantıları kaldırdık.';

  @override
  String get supportCodeRedactedEmpty =>
      'Mesajınızda yalnızca kişisel bilgiler veya bağlantılar vardı, bu yüzden gönderilmedi. Lütfen sorunu kelimelerle anlatın.';

  @override
  String get supportCodeOffTopic =>
      'Yalnızca Fortiva\'nın kullanımıyla ilgili sorularda yardımcı olabilirim.';

  @override
  String get supportCodeAbuse =>
      'Saygılı kalalım. Fortiva konusunda yardımcı olmak için buradayım.';

  @override
  String get supportCodeAiUnavailable =>
      'Asistan bu sefer yanıt veremedi. Biraz sonra yeniden deneyin.';

  @override
  String get supportCodeToStaff =>
      'Ekibimize gönderildi. Yanıtları burada görünecek.';

  @override
  String get supportCodeTicketOpened =>
      'Sorunuzu ekibimize ilettik. Yanıtları burada görünecek.';

  @override
  String get supportCodeNotSent =>
      'Bu mesaj gönderilemedi. Hâlâ yardıma ihtiyacınız varsa yeniden yazın.';

  @override
  String get supportAssistantSubtitle => 'Yapay zekâ asistanı';

  @override
  String get supportThinkingReading => 'Sorunuzu okuyorum';

  @override
  String get supportThinkingSearching => 'Cevabı arıyorum';

  @override
  String get supportThinkingWriting => 'Cevabı yazıyorum';

  @override
  String get supportThinkingStill =>
      'Hâlâ üzerinde çalışıyorum, beklediğiniz için teşekkürler';

  @override
  String get supportSuggestConnect => 'Bağlanamıyorum';

  @override
  String get supportSuggestData => 'Bugün ne kadar verim var?';

  @override
  String get supportSuggestSlow => 'Bağlantım yavaş';

  @override
  String get supportSuggestBusy => 'Şu an yoğun mu?';

  @override
  String get supportSuggestPremium => 'Premium\'u nasıl alırım?';

  @override
  String get supportWithTeam => 'Bu konuşma artık ekibimizde.';

  @override
  String get supportTryAgainSoon => 'Birkaç dakika sonra yeniden deneyin.';

  @override
  String supportDurationWholeHours(int hours) {
    return '$hours sa';
  }

  @override
  String get supportUnreadReply => 'Yeni yanıt var';

  @override
  String get premiumTitle => 'Premium';

  @override
  String get premiumTileSubtitle => 'Sınırsız veri, günlük sınır yok';

  @override
  String get premiumTileActive => 'Premium açık';

  @override
  String get premiumGetUnlimited => 'Sınırsız alın';

  @override
  String get premiumHeadline => 'Sınırsız veri alın';

  @override
  String get premiumPitch =>
      'Premium günlük sınırı kaldırır; süresi bitene kadar istediğiniz kadar veri kullanabilirsiniz.';

  @override
  String get premiumActiveTitle => 'Premium açık';

  @override
  String premiumActiveUntil(String date) {
    return '$date tarihine kadar sınırsız veri';
  }

  @override
  String get premiumActiveNoDate => 'Sınırsız veri';

  @override
  String get premiumRenews => 'Google Play üzerinden otomatik olarak yenilenir';

  @override
  String get premiumPlayOtherDevices =>
      'Google Play üzerinden diğer cihazlarınızda da çalışır. Orada Fortiva\'yı açmanız yeterli.';

  @override
  String get premiumSourceKey => 'Anahtarla etkinleştirildi';

  @override
  String get premiumSourceGooglePlay => 'Google Play üzerinden ödendi';

  @override
  String get premiumSourceManual => 'Fortiva ekibinden bir hediye';

  @override
  String get premiumSourceEvent => 'Etkinlik hediyesi';

  @override
  String get premiumYourKey => 'Anahtarınız';

  @override
  String get premiumKeyHint =>
      'Bu anahtarı saklayın. Premium\'u başka bir telefona taşımak için anahtarı orada girin.';

  @override
  String premiumKeyHintDevices(int count) {
    return 'Bu anahtarı saklayın. Aynı anda $count cihazda çalışır: anahtarı her birinde girin.';
  }

  @override
  String premiumKeyMoves(int count, int days) {
    return 'Bir anahtar $days gün içinde en fazla $count kez başka bir telefona taşınabilir.';
  }

  @override
  String get premiumKeyMovesNoNumber =>
      'Bir anahtar başka bir telefona yalnızca sınırlı sayıda taşınabilir.';

  @override
  String get premiumCopy => 'Kopyala';

  @override
  String get premiumCopied => 'Kopyalandı';

  @override
  String get premiumChoosePlan => 'Bir plan seçin';

  @override
  String premiumPlanDays(int days) {
    return '$days gün sınırsız veri';
  }

  @override
  String get premiumPlanNoDays => 'Sınırsız veri';

  @override
  String get premiumBuy => 'Satın al';

  @override
  String get premiumPlayUnavailable =>
      'Google Play şu anda kullanılamıyor. Daha sonra tekrar deneyin.';

  @override
  String get premiumPlayPending =>
      'Ödemeniz Google Play\'de beklemede. Tamamlanır tamamlanmaz Premium başlar.';

  @override
  String get premiumPlayConfirming => 'Satın alma onaylanıyor...';

  @override
  String get premiumPlayRetrying =>
      'Ödeme yapıldı ama henüz onaylayamadık. Denemeye devam edeceğiz, tekrar ödemenize gerek yok.';

  @override
  String get premiumPlayRefused =>
      'Bu satın almayı onaylayamadık. Sizden ücret alındıysa destekle iletişime geçin.';

  @override
  String get premiumPlayNotAvailable =>
      'Premium şu anda bu telefonda kullanılamıyor. Sizden ücret alındıysa destekle iletişime geçin.';

  @override
  String get premiumNotAvailable =>
      'Premium şu anda bu telefonda kullanılamıyor.';

  @override
  String get premiumPlayFailed => 'Satın alma tamamlanmadı. Tekrar deneyin.';

  @override
  String get premiumNowOn => 'Premium açık. Sınırsız verinin keyfini çıkarın.';

  @override
  String get premiumRestore => 'Satın alımları geri yükle';

  @override
  String get premiumRestoreDone => 'Satın alımınız bu telefonda geri yüklendi.';

  @override
  String get premiumRestoreNone =>
      'Google Play\'de geri yüklenecek bir satın alım yok.';

  @override
  String get premiumRestoreFailed =>
      'Satın alım geri yüklenemedi. Daha sonra tekrar deneyin.';

  @override
  String get premiumRestoreDevicesFull =>
      'Bu satın alım zaten olabileceği en fazla cihazda kullanılıyor. «Destek» bölümünden bize yazın, yardımcı olalım.';

  @override
  String premiumRenewsDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Her $count günde bir ücretlendirilir. İptal edene kadar otomatik olarak yenilenir.',
      one:
          'Her gün ücretlendirilir. İptal edene kadar otomatik olarak yenilenir.',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Her $count haftada bir ücretlendirilir. İptal edene kadar otomatik olarak yenilenir.',
      one:
          'Her hafta ücretlendirilir. İptal edene kadar otomatik olarak yenilenir.',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Her $count ayda bir ücretlendirilir. İptal edene kadar otomatik olarak yenilenir.',
      one:
          'Her ay ücretlendirilir. İptal edene kadar otomatik olarak yenilenir.',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Her $count yılda bir ücretlendirilir. İptal edene kadar otomatik olarak yenilenir.',
      one:
          'Her yıl ücretlendirilir. İptal edene kadar otomatik olarak yenilenir.',
    );
    return '$_temp0';
  }

  @override
  String get premiumRenewsNoPeriod =>
      'İptal edene kadar otomatik olarak yenilenir.';

  @override
  String get premiumOfferFree => 'Ücretsiz';

  @override
  String premiumOfferFirstDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ilk $count gün için',
      one: 'ilk gün için',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ilk $count hafta için',
      one: 'ilk hafta için',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ilk $count ay için',
      one: 'ilk ay için',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ilk $count yıl için',
      one: 'ilk yıl için',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferThen(String price) {
    return 'Sonrasında $price.';
  }

  @override
  String premiumOfferSave(int percent) {
    return '%$percent tasarruf';
  }

  @override
  String premiumTermMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ay',
    );
    return '$_temp0';
  }

  @override
  String premiumTermDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'gün',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferPercentOff(int percent) {
    return '%$percent indirim';
  }

  @override
  String premiumOfferEnds(String date) {
    return 'Kampanya $date tarihinde bitiyor';
  }

  @override
  String premiumCostsDays(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Premium\'un fiyatı $count günde bir $price.',
      one: 'Premium\'un fiyatı günde $price.',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsWeeks(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Premium\'un fiyatı $count haftada bir $price.',
      one: 'Premium\'un fiyatı haftada $price.',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Premium\'un fiyatı $count ayda bir $price.',
      one: 'Premium\'un fiyatı ayda $price.',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsYears(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Premium\'un fiyatı $count yılda bir $price.',
      one: 'Premium\'un fiyatı yılda $price.',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Sadece ilk $count gün',
      one: 'Sadece ilk gün',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Sadece ilk $count hafta',
      one: 'Sadece ilk hafta',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Sadece ilk $count ay',
      one: 'Sadece ilk ay',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Sadece ilk $count yıl',
      one: 'Sadece ilk yıl',
    );
    return '$_temp0';
  }

  @override
  String premiumPerMonth(String price) {
    return 'Aylık $price';
  }

  @override
  String get premiumLowestPerMonth => 'En düşük aylık fiyat';

  @override
  String premiumLessThanMonthly(int percent) {
    return 'Aylık ödemeye göre %$percent daha ucuz';
  }

  @override
  String premiumStepFirstDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'İlk $count gün',
      one: 'İlk gün',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'İlk $count hafta',
      one: 'İlk hafta',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'İlk $count ay',
      one: 'İlk ay',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'İlk $count yıl',
      one: 'İlk yıl',
    );
    return '$_temp0';
  }

  @override
  String premiumStepAfterMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Sonrasında $count ayda bir',
      one: 'Sonrasında her ay',
    );
    return '$_temp0';
  }

  @override
  String premiumStepAfterYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Sonrasında $count yılda bir',
      one: 'Sonrasında her yıl',
    );
    return '$_temp0';
  }

  @override
  String get premiumStepUntilCancel => 'İptal edene kadar';

  @override
  String premiumBuyTerm(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ay için $price öde',
    );
    return '$_temp0';
  }

  @override
  String premiumBuyFor(String price) {
    return '$price öde';
  }

  @override
  String get premiumBuyFreeTrial => 'Ücretsiz denemeyi başlat';

  @override
  String premiumThenRenewsMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Sonrasında $count ayda bir $price. Otomatik olarak yenilenir.',
      one: 'Sonrasında ayda $price. Otomatik olarak yenilenir.',
    );
    return '$_temp0';
  }

  @override
  String premiumThenRenewsYears(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Sonrasında $count yılda bir $price. Otomatik olarak yenilenir.',
      one: 'Sonrasında yılda $price. Otomatik olarak yenilenir.',
    );
    return '$_temp0';
  }

  @override
  String premiumBarRenewsMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ayda bir yenilenir.',
      one: 'Her ay yenilenir.',
    );
    return '$_temp0';
  }

  @override
  String premiumBarRenewsYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count yılda bir yenilenir.',
      one: 'Her yıl yenilenir.',
    );
    return '$_temp0';
  }

  @override
  String get premiumCancelAnytime =>
      'İstediğiniz zaman Google Play\'den iptal edin.';

  @override
  String get premiumLoadingPrices => 'Fiyatlar yükleniyor';

  @override
  String get premiumPlayCancelNote =>
      'Google Play\'den istediğiniz zaman iptal edebilirsiniz. Premium, ödediğiniz sürenin sonuna kadar açık kalır.';

  @override
  String get premiumManageSubscription => 'Aboneliği yönet veya iptal et';

  @override
  String get premiumCurrentPlan => 'Mevcut plan';

  @override
  String get premiumPlaySubscribed =>
      'Zaten bir Google Play aboneliğiniz var. Google Play\'den yönetebilir veya iptal edebilirsiniz.';

  @override
  String get premiumChangeTitle => 'Planınızı değiştirin';

  @override
  String get premiumChangeNote =>
      'Google Play aboneliğinizi seçtiğiniz plana geçirir. Onaylamadan önce fiyatı ve ne zaman başlayacağını gösterir.';

  @override
  String get premiumPlayChangeLater =>
      'Tamam. Yeni planınız, mevcut planınız yenilendiğinde başlar.';

  @override
  String get premiumPlayChangeWaiting =>
      'Yeni planınız, mevcut planınız yenilendiğinde başlar.';

  @override
  String get premiumEnterCode => 'Kod girin';

  @override
  String get premiumKeyChip => 'Premium anahtarı';

  @override
  String get premiumNeedsPlayVersion =>
      'Google Play üzerinden satın almak için Fortiva\'nın Google Play sürümü gerekir.';

  @override
  String get premiumBuyOnWebsite => 'Web sitesinden satın al';

  @override
  String get premiumBuyOnWebsiteHint =>
      'Premium anahtarı almak için web sitemizde ödeme yapın, ardından anahtarı buraya girin.';

  @override
  String get premiumOff => 'Premium şu anda satışta değil.';

  @override
  String get premiumLoadFailed =>
      'Premium yüklenemedi. Bağlantınızı kontrol edip tekrar deneyin.';

  @override
  String get premiumRetry => 'Tekrar deneyin';

  @override
  String get redeemTitle => 'Kod girin';

  @override
  String get redeemSubtitle => 'Premium anahtarı ya da hediye kodu';

  @override
  String get redeemHint => 'Kod';

  @override
  String get redeemApply => 'Uygula';

  @override
  String get redeemCancel => 'İptal';

  @override
  String get redeemInvalid =>
      'Bu bir koda benzemiyor. Kontrol edip tekrar deneyin.';

  @override
  String get redeemUnknown =>
      'Bu kodu tanımıyoruz. Kontrol edip tekrar deneyin.';

  @override
  String get redeemExpired => 'Bu kodun süresi dolmuş.';

  @override
  String get redeemRevoked => 'Bu kod artık geçerli değil.';

  @override
  String get redeemMovedTooOften =>
      'Bu anahtar son zamanlarda telefonlar arasında çok sık taşındı. Daha sonra tekrar deneyin.';

  @override
  String get redeemDevicesFull =>
      'Bu anahtar, çalıştığı tüm cihazlarda zaten kullanılıyor. Bunlardan biri kaybolduysa ya da değiştirdiyseniz «Destek» bölümünden bize yazın, yerini boşaltalım.';

  @override
  String get redeemExhausted => 'Bu kodun kullanım hakkı bitti.';

  @override
  String get redeemAlreadyUsed => 'Bu telefon bu kodu zaten kullandı.';

  @override
  String get redeemUnmetered =>
      'Bu telefonda zaten sınırsız veri var, bu koda gerek yok.';

  @override
  String get redeemRateLimited =>
      'Çok fazla deneme yapıldı. Biraz bekleyip tekrar deneyin.';

  @override
  String get redeemUnavailable =>
      'Bu özellik şu anda kullanılamıyor. Daha sonra tekrar deneyin.';

  @override
  String get redeemNetwork =>
      'Sunucuya ulaşılamadı. Bağlantınızı kontrol edip tekrar deneyin.';

  @override
  String get redeemFailed =>
      'Bu kod işe yaramadı. Kontrol edip tekrar deneyin.';

  @override
  String get redeemMoved => 'Premium bu telefona taşındı.';

  @override
  String redeemPromo(String amount) {
    return 'Kod kabul edildi. $amount ek veri eklendi.';
  }

  @override
  String get redeemPromoNoAmount => 'Kod kabul edildi. Ek veri eklendi.';

  @override
  String get tvScanTitle => 'Telefonunda aç';

  @override
  String get tvScanBody => 'Telefonunun kamerasını bu koda tut.';

  @override
  String get refresh => 'Yenile';

  @override
  String get premiumNotNow => 'Şimdi değil';

  @override
  String get premiumLimitSheetTitle => 'Bugünkü veriniz bitti';

  @override
  String get premiumLimitWait => 'Yenilenmesini bekleyin';

  @override
  String get premiumLimitInvite =>
      'Daha fazla veri için arkadaşlarınızı davet edin';

  @override
  String premiumLimitInviteNext(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days farklı gün',
      one: '$days gün',
    );
    return 'Sıradaki arkadaşın Fortiva\'yı $_temp0 kullanınca günde $amount ekler. Bu, bugünkü verine eklenmez.';
  }

  @override
  String premiumLimitInviteNextNoDays(String amount) {
    return 'Sıradaki arkadaşın Fortiva\'yı bir süre kullanınca günde $amount ekler. Bu, bugünkü verine eklenmez.';
  }

  @override
  String get premiumLimitInviteNoAmount =>
      'Davet ettiğin arkadaşlar Fortiva\'yı kullanmaya başlayınca günlük verini artırır. Bu, bugünkü verine eklenmez.';

  @override
  String get premiumLimitInvitesFull =>
      'Davetlerin zaten ekleyebileceği en fazla veriyi ekliyor.';

  @override
  String get premiumLimitSeeInvites => 'Davetlerini gör';

  @override
  String get premiumLimitShareAgain => 'Başka bir arkadaşla paylaş';

  @override
  String get premiumLimitHaveKey => 'Premium anahtarım var';

  @override
  String get premiumNoDailyLimit => 'Premium\'da günlük sınır yok.';

  @override
  String get premiumCalmTitle => 'Günlük sınırdan kurtulmak ister misiniz?';

  @override
  String get premiumCalmBody =>
      'Premium ile sınırsız veriniz olur. Ücretsiz planınız olduğu gibi kalır.';

  @override
  String get premiumNextStepTitle => 'Sıradaki adım Premium';

  @override
  String get premiumNextStepBody =>
      'Zaten en fazla ücretsiz veriye sahipsiniz. Premium\'da günlük sınır yok.';

  @override
  String get premiumLockedTag => 'Premium';

  @override
  String premiumLockedTitle(String place) {
    return '$place konumunun kilidini Premium ile açın';
  }

  @override
  String get premiumLockedBody =>
      'Bu konum Premium\'a özel. Ücretsiz sunucularınız aynı kalır.';

  @override
  String get premiumHeadlineLimit => 'Günlük sınır yok';

  @override
  String premiumHeadlineLocked(String place) {
    return '$place konumunun kilidini Premium ile açın';
  }

  @override
  String get premiumFreeStays =>
      'Ücretsiz plan Premium olmadan da çalışmaya devam eder.';

  @override
  String premiumEndsOn(String date) {
    return 'Premium $date tarihinde bitiyor';
  }

  @override
  String get premiumRenewBody =>
      'Sınırsız veriyi korumak için yenileyin. Yenileme, süreyi mevcut bitiş tarihinize ekler.';

  @override
  String premiumEndedOn(String date) {
    return 'Premium $date tarihinde bitti. Ücretsiz planınız geri döndü.';
  }

  @override
  String get premiumRenew => 'Yenile';

  @override
  String get noticeChannelName => 'Fortiva\'dan mesajlar';

  @override
  String get noticeChannelDescription =>
      'Fortiva ekibinden haberler ve mesajlar';

  @override
  String get noticesSettingTitle => 'Bildirimler';

  @override
  String get noticesSettingOn =>
      'Açık. Fortiva ekibinin mesajları uygulama kapalıyken de size ulaşabilir.';

  @override
  String get noticesSettingOff =>
      'Kapalı. Fortiva ekibinin mesajlarını uygulama kapalıyken de almak için açın.';

  @override
  String get noticesOffCard =>
      'Fortiva ekibinin mesajlarını uygulama kapalıyken de almak için bildirimleri açın.';

  @override
  String get noticesTurnOn => 'Aç';

  @override
  String get backgroundCard =>
      'Telefonunuz, uygulama kapalıyken Fortiva ekibinin mesajlarını bekletebilir. Mesajların size ulaşması için Fortiva\'nın arka planda çalışmasına izin verin.';

  @override
  String get backgroundHint =>
      'Sonraki ekranda Fortiva\'yı seçin (listede yoksa tüm uygulamaları gösterin). Ardından pil kullanımını Kısıtlanmamış yapın ya da otomatik başlamasına ve arka planda çalışmasına izin verin.';

  @override
  String get backgroundAllow => 'İzin ver';

  @override
  String get backgroundNotNow => 'Şimdi değil';

  @override
  String get backgroundSettingTitle => 'Uygulama kapalıyken mesajlar';

  @override
  String get backgroundSettingSubtitle =>
      'Uygulama kapalıyken de mesajların size ulaşması için Fortiva\'nın arka planda çalışmasına izin verin.';

  @override
  String get backgroundCardData =>
      'Telefonunuzdaki Veri Tasarrufu, uygulama kapalıyken Fortiva ekibinin mesajlarını engelleyebilir.';

  @override
  String get backgroundHintData =>
      'Sonraki ekranda Kısıtlanmamış veri kullanımını açın.';

  @override
  String get apnGuideTitle => 'Bu SIM\'de daha kararlı bağlantı';

  @override
  String get apnGuideBody =>
      'Telefonunuz bu SIM\'de IPv6 kullanmıyor. Açmanız, Fortiva\'nın bağlı kalmasına yardımcı olur.';

  @override
  String get apnGuideShowMe => 'Nasıl yapılacağını göster';

  @override
  String get apnGuideNotNow => 'Şimdi değil';

  @override
  String get apnGuideSheetTitle => 'Bu SIM için IPv6\'yı açın';

  @override
  String apnGuideStepOpen(String button) {
    return '\"$button\" seçeneğine dokunun (veya Ayarlar > Bağlantılar > Mobil ağlar > Erişim Noktası Adları\'na gidin).';
  }

  @override
  String apnGuideStepAccessPoint(String apn) {
    return 'Kullanılan erişim noktasına ($apn) dokunun.';
  }

  @override
  String get apnGuideStepAccessPointAny =>
      'Kullanılan erişim noktasına dokunun.';

  @override
  String get apnGuideStepProtocol =>
      '\"APN protokolü\" seçeneğine dokunun ve \"IPv4/IPv6\" seçin.';

  @override
  String get apnGuideStepSave =>
      'Kaydedin (Samsung\'da: üç nokta menüsü, ardından \"Kaydet\").';

  @override
  String get apnGuideStepRestart => 'Mobil veriyi kapatıp yeniden açın.';

  @override
  String get apnGuideUndo =>
      'Mobil veri çalışmayı bırakırsa APN protokolünü yeniden IPv4 yapın.';

  @override
  String get apnGuideOpenSettings => 'APN ayarlarını aç';

  @override
  String get homeStallSearching =>
      'Bağlantı çalışmayı bıraktı. Başka bir yol aranıyor.';

  @override
  String get homeStalled => 'Bağlı, ancak veri geçmiyor';

  @override
  String get peerShareTitle => 'Arkadaşının bağlanmasına yardım et';

  @override
  String get peerShareSubtitle =>
      'Fortiva\'nın ihtiyacı olanı arkadaşının telefonuna aktar';

  @override
  String get peerShareBody =>
      'Arkadaşınızın Fortiva\'sı bağlanamıyorsa, telefonu ihtiyacı olanı sizin telefonunuzdan alabilir. Bu, internet olmadan da çalışır.';

  @override
  String peerShareSteps(String action) {
    return 'Arkadaşınızın telefonunda Fortiva\'daki Ayarlar\'ı açın ve \"$action\" seçeneğine dokunun. Sonra bu kodları ona sırayla gösterin ya da bunu ona gönderin.';
  }

  @override
  String get peerShareLoading => 'En yeni kopya alınıyor';

  @override
  String get peerShareNothing =>
      'Bu telefonda aktarılacak yeni bir şey yok. Daha sonra tekrar deneyin.';

  @override
  String peerShareCodeOf(int current, int total) {
    return 'Kod $current / $total';
  }

  @override
  String get peerSharePrevious => 'Önceki';

  @override
  String get peerShareNext => 'Sonraki';

  @override
  String get peerShareCopy => 'Kopyala';

  @override
  String get peerShareSend => 'Gönder';

  @override
  String get peerShareCopied =>
      'Kopyalandı. Arkadaşınıza göndereceğiniz mesaja yapıştırın.';

  @override
  String get peerReceiveTitle => 'Arkadaşından yardım al';

  @override
  String get peerReceiveSubtitle => 'Başka yolla bağlanamadığında';

  @override
  String peerReceiveBody(String action) {
    return 'Fortiva\'sı bağlanan arkadaşınızdan Fortiva\'daki Ayarlar\'ı açıp \"$action\" seçeneğine dokunmasını isteyin. Sonra aşağıdaki yollardan biriyle bunu onun telefonundan alın.';
  }

  @override
  String peerReceiveBodyIos(String action, String copy) {
    return 'Android\'de veya bilgisayarda Fortiva\'sı olan arkadaşınızdan Fortiva\'daki Ayarlar\'ı açıp \"$action\" seçeneğine dokunmasını isteyin. Sonra ondan \"$copy\" düğmesine dokunup metni size bir mesajla göndermesini isteyin ve gelince buraya yapıştırın.';
  }

  @override
  String get peerReceivePhotograph => 'Kodların fotoğrafını çek';

  @override
  String get peerReceivePhotographNext => 'Sonraki kodun fotoğrafını çek';

  @override
  String peerReceiveProgress(int have, int total) {
    return '$total koddan $have tanesi okundu';
  }

  @override
  String get peerReceiveFile => 'Gönderilen dosyayı aç';

  @override
  String get peerReceivePaste => 'Gönderileni yapıştır';

  @override
  String get peerReceiveNoCode =>
      'Bu fotoğrafta kod bulunamadı. Telefonu yaklaştırın ve kodun tamamının göründüğünden emin olun.';

  @override
  String get peerReceiveRefused =>
      'Fortiva bunu kullanamıyor. Arkadaşınızdan tekrar göndermesini isteyin.';

  @override
  String get peerReceiveNotNewer =>
      'Bu ya da daha yenisi sizde zaten var. Yeniden bağlanmayı deneyin ya da diğer arkadaşlarınızdan yardım isteyin.';

  @override
  String get peerReceiveTaken => 'Tamamlandı. Bağlanmak için düğmeye dokunun.';

  @override
  String get peerReceiveUnavailable =>
      'Bu telefon bunu yapamıyor. Başka bir yol deneyin.';

  @override
  String get peerReceiveNothingToPaste =>
      'Henüz bir şey kopyalanmadı. Arkadaşınızın gönderdiğini kopyalayın, sonra buraya tekrar dokunun.';

  @override
  String get peerOfferBody =>
      'Hâlâ bağlanamıyor musunuz? Fortiva\'sı çalışan arkadaşınız kendi telefonundan yardım edebilir.';

  @override
  String get peerOfferBodyIos =>
      'Hâlâ bağlanamıyor musunuz? Android\'de veya bilgisayarda Fortiva\'sı olan arkadaşınız yardım edebilir.';

  @override
  String get peerReceiveAgain =>
      'Bu kod sizde zaten var. Arkadaşınızdan sonraki kodu göstermesini isteyin.';

  @override
  String get peerReceivePasteNotOurs =>
      'Kopyaladığınız şey Fortiva\'dan değil. Arkadaşınızın mesajının tamamını kopyalayın, sonra tekrar deneyin.';

  @override
  String peerReceiveNoPhoto(String action) {
    return 'Fotoğraf kameradan gelmedi. Fotoğrafı kamera uygulamasıyla çekin, sonra \"$action\" düğmesine dokunun.';
  }

  @override
  String get peerReceiveFileHint =>
      'Mesajlaşma uygulamasından gelen dosyayı önce İndirilenler klasörüne kaydetmeniz gerekebilir.';

  @override
  String get homeTryingBackup =>
      'Başka hiçbir şey bağlanmadı. Şimdi yedek bir ağ deneniyor.';

  @override
  String get homeConnectedBackup => 'Yedek bir ağ üzerinden bağlandı';

  @override
  String get backupNetwork => 'YEDEK AĞ';

  @override
  String get backupNetworkTitle => 'Yedek ağ';

  @override
  String get backupNetworkCaption =>
      'Başka hiçbir şey bağlanmadığında kullanılır. Sunucularımızdan daha yavaş olabilir.';

  @override
  String get backupNetworkPlace => 'Konum otomatik seçilir';

  @override
  String get speedTestStart => 'Testi başlat';

  @override
  String get speedTestAgain => 'Tekrar test et';

  @override
  String get speedTestRunning => 'Test ediliyor';

  @override
  String get speedTestIdle =>
      'Bağlantınızın şu anda ne kadar hızlı olduğunu görün.';

  @override
  String get speedTestPhasePing => 'Yanıt süresi kontrol ediliyor';

  @override
  String get speedTestPhaseDownload => 'İndirme hızı ölçülüyor';

  @override
  String get speedTestPhaseUpload => 'Yükleme hızı ölçülüyor';

  @override
  String get speedTestDone => 'Test tamamlandı';

  @override
  String get speedTestFailed =>
      'Test tamamlanamadı. İnternetinizi kontrol edip tekrar deneyin.';

  @override
  String get speedTestUnit => 'Mbps';

  @override
  String get ipAddressLabel => 'IP adresi';

  @override
  String get ipCopied => 'Adres kopyalandı';

  @override
  String get ipLocation => 'Konum';

  @override
  String get ipProvider => 'İnternet sağlayıcısı';

  @override
  String get ipOrganization => 'Kuruluş';

  @override
  String get ipTimeZone => 'Saat dilimi';

  @override
  String get ipCoordinates => 'Koordinatlar';

  @override
  String get ipCheckFailed => 'Adresiniz kontrol edilemedi';

  @override
  String get historyAverage => 'Ortalama';

  @override
  String get historyRecentDays => 'Son günler';

  @override
  String yesterdayAt(String time) {
    return 'Dün saat $time';
  }

  @override
  String dateAt(String date, String time) {
    return '$date saat $time';
  }

  @override
  String durationSeconds(int seconds) {
    return '$seconds sn';
  }

  @override
  String get stageOwn => 'Fortiva sunucuları';

  @override
  String get stageCommunity => 'Topluluk sunucuları';

  @override
  String get stageCommunityIos => 'Paylaşılan Fortiva sunucuları';

  @override
  String stageProgress(int n, int total) {
    return 'Aşama $n / $total';
  }

  @override
  String get stageTryingOwn => 'Fortiva sunucuları deneniyor';

  @override
  String get stageTryingCommunity => 'Topluluk sunucuları deneniyor';

  @override
  String get stageTryingCommunityIos =>
      'Paylaşılan Fortiva sunucuları deneniyor';

  @override
  String get stageOwnFailedTryingCommunity =>
      'Fortiva sunucuları burada bağlanmadı. Şimdi topluluk sunucuları deneniyor.';

  @override
  String get stageOwnFailedTryingCommunityIos =>
      'Sunucularınız burada bağlanmadı. Şimdi paylaşılan Fortiva sunucuları deneniyor.';

  @override
  String stageLastWorked(String server) {
    return 'En son çalışan sunucu: $server';
  }

  @override
  String stageTriedBlocked(int count) {
    return '$count yol denendi, burada engelli';
  }

  @override
  String stageTriedFailed(int count) {
    return '$count yol denendi, hiçbiri bağlanmadı';
  }

  @override
  String get stageNotConnected => 'Bağlanmadı';

  @override
  String get stageConnected => 'Burada bağlandı';

  @override
  String get stageSkipped => 'Bu sefer atlandı';

  @override
  String stageMoreToCheck(int count) {
    return '$count yol daha denenecek';
  }

  @override
  String stageNextTry(String stage, String time) {
    return 'Sonraki deneme $time sonra, $stage ile başlayacak';
  }

  @override
  String get searchSlowHint =>
      'Bu bir iki dakika sürebilir. Aramayı durdurmak için düğmeye dokunun.';

  @override
  String get searchStopped => 'Arama durduruldu';

  @override
  String get homeConnectedCommunity =>
      'Bir topluluk sunucusu üzerinden bağlandı';

  @override
  String get stageGettingServers => 'Sunucularınız alınıyor';

  @override
  String stageNextTryStarting(String stage) {
    return 'Sonraki deneme şimdi $stage ile başlıyor';
  }

  @override
  String get vpnPermissionDenied =>
      'Android, VPN bağlantısı için onay almadı. Yeniden deneyin ve Android sorduğunda \"Tamam\"ı seçin.';

  @override
  String vpnPermissionBlockedBy(String app) {
    return '$app \"Her zaman açık VPN\" olarak ayarlı, bu yüzden Android başka bir VPN\'in başlamasına izin vermiyor. VPN ayarlarını açın, $app için \"Her zaman açık VPN\" seçeneğini kapatın ve yeniden deneyin.';
  }

  @override
  String get vpnPermissionBlocked =>
      'Android, VPN izni isteğini kapattı. Başka bir VPN uygulaması \"Her zaman açık VPN\" olarak ayarlıysa VPN ayarlarından bunu kapatın ve yeniden deneyin.';

  @override
  String get vpnPermissionUnavailable =>
      'Bu cihaz VPN izni isteğini göstermedi. Başka bir VPN uygulaması \"Her zaman açık VPN\" olarak ayarlıysa bunu kapatın. Bazı TV kutuları VPN uygulamalarına hiç izin vermez.';

  @override
  String get vpnPermissionGrantedNoLink =>
      'Android VPN bağlantısına izin verdi. Bağlanmak için yeniden deneyin.';

  @override
  String get vpnPermissionTryAgain => 'Yeniden dene';

  @override
  String get trayOpen => 'Fortiva VPN\'i aç';

  @override
  String get trayQuit => 'Fortiva VPN\'den çık';

  @override
  String get trayStillRunning =>
      'Fortiva VPN çalışmaya devam ediyor. Açmak, bağlantıyı kesmek veya çıkmak için simgesini kullanın.';

  @override
  String get eventGiftTitle => 'Size bir hediye';

  @override
  String eventGiftBody(String amount, String date) {
    return '$date tarihine kadar her gün $amount ek veri alın.';
  }

  @override
  String get eventGiftButton => 'Hediyenizi alın';

  @override
  String eventGiftAdded(String amount, String date) {
    return 'Hediye eklendi: $date tarihine kadar her gün $amount ek veri.';
  }

  @override
  String get eventGiftWaiting => 'Hediyeniz sizi bekliyor';

  @override
  String get eventGiftGetIt => 'Al';

  @override
  String get eventGiftTryAgain => 'Hediye eklenmedi. Yeniden deneyin.';

  @override
  String get eventGiftClose => 'Kapat';

  @override
  String eventGiftQuotaPart(String amount) {
    return '$amount günlük hediye dahil';
  }

  @override
  String eventGiftDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days gün',
    );
    return '$_temp0';
  }

  @override
  String eventGiftPremiumBody(String days, String date) {
    return '$days Premium alın. Mevcut Premium süreniz bitince başlar. Hediyeyi $date tarihine kadar alabilirsiniz.';
  }

  @override
  String eventGiftPremiumAdded(String days) {
    return 'Hediye eklendi: $days Premium.';
  }

  @override
  String eventGiftPremiumUntil(String date) {
    return 'Premium süreniz artık $date tarihine kadar.';
  }

  @override
  String codeTermsTitle(String code) {
    return '$code kodu';
  }

  @override
  String codeGiftLine(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: 'Günde $amount ek veri, $days gün boyunca',
      one: 'Günde $amount ek veri, 1 gün boyunca',
    );
    return '$_temp0';
  }

  @override
  String codeGiftDaily(String amount) {
    return 'Günde $amount ek veri';
  }

  @override
  String codeDiscountLine(int percent) {
    return 'Premium\'da %$percent indirim';
  }

  @override
  String codeDiscountMonths(int percent, int months) {
    String _temp0 = intl.Intl.pluralLogic(
      months,
      locale: localeName,
      other: 'İlk $months ay Premium\'da %$percent indirim',
      one: 'İlk ay Premium\'da %$percent indirim',
    );
    return '$_temp0';
  }

  @override
  String codeBuyBy(String date) {
    return 'İndirim için Premium\'u $date tarihine kadar satın alın.';
  }

  @override
  String get codeNewSubscribers =>
      'Yalnızca daha önce hiç Premium\'unuz olmadıysa.';

  @override
  String get codeNothingHere =>
      'Bu kod bu cihaza bir şey eklemez. Girmek, kodun sahibini destekler.';

  @override
  String codeUntil(String date) {
    return 'Bu kodu $date tarihine kadar girebilirsiniz.';
  }

  @override
  String codeTermsChange(String date) {
    return 'Koşulları $date tarihinde değişiyor.';
  }

  @override
  String get codeEnded => 'Bu kodun süresi doldu.';

  @override
  String get codePaused => 'Bu kod duraklatıldı. Daha sonra tekrar deneyin.';

  @override
  String get codeNotStarted => 'Bu kod henüz başlamadı.';

  @override
  String get codeAlreadyUsed => 'Bu cihaz bu kodu zaten kullanıyor.';

  @override
  String get codeOneOnly =>
      'Bu cihaz zaten başka bir içerik üreticisinin kodunu kullanıyor.';

  @override
  String get codeNotEligible =>
      'Bu kod yalnızca Fortiva\'nın yeni kullanıcıları için.';

  @override
  String get codeApplied => 'Kod uygulandı.';

  @override
  String codeAppliedGift(String amount, String date) {
    return 'Kod uygulandı. $date tarihine kadar günde $amount ek veri.';
  }

  @override
  String codeAppliedDiscount(int percent, String date) {
    return 'Kod uygulandı. $date tarihine kadar Premium\'da %$percent indirim.';
  }

  @override
  String get creatorCodeEnter => 'İçerik üreticisi kodu girin';

  @override
  String get creatorCodeLine => 'Bir videodan veya gönderiden kod';

  @override
  String yourCodeTitle(String code) {
    return 'Kodunuz: $code';
  }

  @override
  String yourCodeGift(String amount, String date) {
    return '$date tarihine kadar günde $amount ek veri';
  }

  @override
  String yourCodeDiscount(int percent, String date) {
    return '$date tarihine kadar Premium\'da %$percent indirim';
  }

  @override
  String get yourCodeSupports => 'Bu kodun sahibini destekliyorsunuz.';

  @override
  String get codeOfferLine => 'İçerik üreticinizin koduyla fiyat.';

  @override
  String codeOfferNextMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Sonra $count ay daha ayda $price.',
      one: 'Sonra 1 ay daha $price.',
    );
    return '$_temp0';
  }

  @override
  String get codeOfferNotHere =>
      'İçerik üreticinizin koduyla fiyat burada kullanılamıyor. Bu normal fiyattır.';

  @override
  String get codeOfferNotHereDiscount =>
      'İçerik üreticinizin koduyla fiyat burada kullanılamıyor.';
}
