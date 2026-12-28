// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for German (`de`).
class SDe extends S {
  SDe([String locale = 'de']) : super(locale);

  @override
  String get appTitle => 'Fortiva VPN';

  @override
  String get statusDisconnected => 'Getrennt';

  @override
  String get statusConnecting => 'Verbindet...';

  @override
  String get statusConnected => 'Verbunden';

  @override
  String get statusDisconnecting => 'Trenne...';

  @override
  String get statusError => 'Fehler';

  @override
  String get statusVerifying => 'Überprüfe...';

  @override
  String get disconnect => 'Trennen';

  @override
  String get connectBtn => 'VERBINDEN';

  @override
  String get disconnectBtn => 'TRENNEN';

  @override
  String get pleaseWait => 'BITTE WARTEN';

  @override
  String get locationLabel => 'Standort:';

  @override
  String get selectServer => 'Server wählen';

  @override
  String get serverLocation => 'Serverstandort';

  @override
  String placeCityCountry(String city, String country) {
    return '$city, $country';
  }

  @override
  String get searchServers => 'Server suchen';

  @override
  String get locationsTitle => 'Standorte';

  @override
  String get sortLatency => 'Sortierung: Latenz';

  @override
  String get sortAZ => 'Sortierung: A-Z';

  @override
  String get sortedByLatency => 'Nach Latenz sortiert';

  @override
  String get sortedAZ => 'Sortiert A–Z';

  @override
  String get pingAll => 'Alle anpingen';

  @override
  String get pinging => 'Pinge...';

  @override
  String get ping => 'Ping';

  @override
  String get stop => 'Stopp';

  @override
  String get fastestServer => 'SCHNELLSTER SERVER';

  @override
  String get timeout => 'Zeitüberschreitung';

  @override
  String get tabCommunity => 'Community';

  @override
  String get tabFree => 'Kostenlos';

  @override
  String get tabPremium => 'Premium';

  @override
  String get noCommunityServers => 'Keine Community-Server';

  @override
  String get communityLoadFailed => 'Diese Liste konnte nicht geladen werden';

  @override
  String get communityRetry => 'Erneut versuchen';

  @override
  String get officialTabExplainer =>
      'Von Fortiva betrieben und von uns online gehalten. Geteilt mit allen, die die App nutzen. Fang hier an.';

  @override
  String get communityTabExplainer =>
      'Öffentliche Server, die andere teilen. Sie können durchaus in Ordnung sein, aber Fortiva betreibt sie nicht. Geschwindigkeit und Verfügbarkeit variieren.';

  @override
  String get noFreeServers => 'Keine kostenlosen Server';

  @override
  String get noPremiumServers => 'Keine Premium-Server';

  @override
  String noResultsFor(String query) {
    return 'Keine Ergebnisse für \"$query\"';
  }

  @override
  String get proBadge => 'PRO';

  @override
  String get freeBadge => 'GRATIS';

  @override
  String get settings => 'Einstellungen';

  @override
  String get connection => 'Verbindung';

  @override
  String get dnsConfiguration => 'DNS-Konfiguration';

  @override
  String get customDns => 'Benutzerdefinierte DNS-Server';

  @override
  String get blockAdultTitle => 'Inhalte für Erwachsene blockieren';

  @override
  String get blockAdultSubtitle =>
      'Bekannte Seiten für Erwachsene öffnen sich nicht, solange Fortiva verbunden ist. Wenn du das änderst, verbindet sich Fortiva neu.';

  @override
  String get directCountryTitle => 'Seiten eines Landes ohne VPN';

  @override
  String get directCountrySubtitle =>
      'Seiten und Adressen im gewählten Land öffnen sich direkt, nicht über Fortiva. Sie laden schneller, Seiten, die Besucher aus dem Ausland ablehnen, funktionieren, und sie zählen nicht zu deinem Volumen. Dein Internetanbieter kann diese Aufrufe sehen. Alles andere bleibt in Fortiva.';

  @override
  String get directCountryOff => 'Aus';

  @override
  String get directCountryOffDetail => 'Alles läuft über Fortiva';

  @override
  String get directCountryPickTitle => 'Land wählen';

  @override
  String get directCountrySearch => 'Land suchen';

  @override
  String get directCountryDeviceRegion => 'Region dieses Geräts';

  @override
  String get directCountryNoMatch => 'Kein passendes Land';

  @override
  String get about => 'Über';

  @override
  String get privacyPolicy => 'Datenschutzrichtlinie';

  @override
  String get contactUs => 'Kontakt';

  @override
  String get rateOnGooglePlay => 'Fortiva bei Google Play bewerten';

  @override
  String get website => 'Webseite';

  @override
  String get copyright => '© 2026 Fortiva';

  @override
  String get version => 'Version';

  @override
  String get language => 'Sprache';

  @override
  String get languageSubtitle => 'App-Anzeigesprache';

  @override
  String get whatIsDns => 'Was ist DNS?';

  @override
  String get dnsExplanation =>
      'DNS wandelt die Namen von Websites in Adressen um, die dein Gerät erreichen kann. Mit einem anderen DNS können Websites schneller laden, und er kann dir helfen, Websites zu erreichen, die dein Anbieter sperrt.';

  @override
  String get configuration => 'Konfiguration';

  @override
  String get primaryDns => 'Primäres DNS';

  @override
  String get primaryDnsHint => 'Standard: 1.1.1.1';

  @override
  String get secondaryDns => 'Sekundäres DNS (Optional)';

  @override
  String get secondaryDnsHint => 'Standard: 8.8.8.8';

  @override
  String get saveConfiguration => 'Konfiguration speichern';

  @override
  String get dnsSaved => 'DNS-Konfiguration gespeichert';

  @override
  String get invalidPrimaryDns => 'Ungültige primäre DNS-IP-Adresse';

  @override
  String get invalidSecondaryDns => 'Ungültige sekundäre DNS-IP-Adresse';

  @override
  String get statistics => 'Statistiken';

  @override
  String get overview => 'ÜBERSICHT';

  @override
  String get connectionsLabel => 'Verbindungen';

  @override
  String get totalTime => 'Gesamtzeit';

  @override
  String get dataUsage => 'DATENVERBRAUCH';

  @override
  String get uploaded => 'Hochgeladen';

  @override
  String get downloaded => 'Heruntergeladen';

  @override
  String get total => 'Gesamt';

  @override
  String lastUpdated(String date) {
    return 'Zuletzt aktualisiert: $date';
  }

  @override
  String today(String time) {
    return 'Heute um $time';
  }

  @override
  String get yesterday => 'Gestern';

  @override
  String daysAgo(int count) {
    return 'Vor $count Tagen';
  }

  @override
  String get noDataYet => 'Noch keine Daten';

  @override
  String get connectToStart =>
      'Verbinde dich mit einem VPN, um das Tracking zu starten';

  @override
  String get errorConnectionFailed => 'Verbindung fehlgeschlagen';

  @override
  String get errorServerNotWorking =>
      'Server funktioniert nicht – versuche einen anderen';

  @override
  String get errorServerNotForwarding => 'Server leitet Traffic nicht weiter';

  @override
  String get errorUnexpected => 'Unerwarteter Fehler';

  @override
  String get errorDisconnectionFailed => 'Trennung fehlgeschlagen';

  @override
  String get errorFailedToRegister => 'Geräteregistrierung fehlgeschlagen';

  @override
  String get ipInformation => 'IP-Informationen';

  @override
  String get connectionAnalytics => 'Verbindungsanalyse';

  @override
  String get recentSessions => 'Letzte Sitzungen';

  @override
  String get speedTest => 'Geschwindigkeitstest';

  @override
  String get startTest => 'Test starten';

  @override
  String get download => 'Download';

  @override
  String get upload => 'Upload';

  @override
  String get testingViaVpn => 'Test über VPN';

  @override
  String get testingDirect => 'Direktverbindungstest';

  @override
  String get splitTunneling => 'Split-Tunneling';

  @override
  String get splitTunnelingDescription =>
      'Wählen Sie App-Kategorien, die den VPN-Tunnel umgehen. Ausgeschlossene Apps nutzen Ihre reguläre Internetverbindung.';

  @override
  String get enableSplitTunneling => 'Split-Tunneling aktivieren';

  @override
  String get splitTunnelActive => 'Ausgewählte Apps umgehen VPN';

  @override
  String get splitTunnelInactive => 'Gesamter Datenverkehr über VPN';

  @override
  String get bypassVpnFor => 'VPN umgehen für';

  @override
  String get tools => 'Tools';

  @override
  String get settingsGeneral => 'Allgemein';

  @override
  String get shareDiagnosticsTitle => 'Verbindungsdiagnose teilen';

  @override
  String get shareDiagnosticsBody =>
      'Sendet Verbindungsberichte, deinen Netzbetreiber und dein Land, das Handymodell, die Android-Version, wo du die App laut Google Play gefunden hast, ob du unsere Nachrichten, Premium-Angebote und die Einladungskarte gesehen oder angetippt hast, wann die App Google Play um eine Bewertung gebeten hat, ob Google Play auf deinem Handy Premium verkauft und was passiert ist, als du Premium kaufen wolltest. Solange die Option an ist, testet die App im Hintergrund auch Server, darunter öffentliche Server, die andere teilen. Wenn du sie ausschaltest, enden diese Tests. Wir sehen nie die Seiten, die du öffnest, oder was du sendest.';

  @override
  String get shareDiagnosticsBodyIos =>
      'Sendet Verbindungsberichte, dein Land, das Gerätemodell, die Systemversion und ob du unsere Nachrichten und die Einladungskarte gesehen oder angetippt hast. Solange die Option an ist, testet die App im Hintergrund auch Server. Wenn du sie ausschaltest, enden diese Tests. Wir sehen nie die Seiten, die du öffnest, oder was du sendest.';

  @override
  String get shareDiagnosticsBodyDesktop =>
      'Sendet Verbindungsberichte, dein Land und ob du unsere Nachrichten, Premium-Angebote und die Einladungskarte gesehen oder angeklickt hast. Solange die Option an ist, testet die App im Hintergrund auch Server, darunter öffentliche Server, die andere teilen. Wenn du sie ausschaltest, enden diese Tests. Wir sehen nie die Seiten, die du öffnest, oder was du sendest.';

  @override
  String get firstRunDataTitle => 'Deine Privatsphäre';

  @override
  String get firstRunDataIntro =>
      'Damit der Dienst funktioniert, erfassen wir:';

  @override
  String get firstRunDataDevice =>
      'Eine ID für dieses Gerät und die App-Version';

  @override
  String get firstRunDataPlace => 'Deine Sprache und dein Land';

  @override
  String get firstRunDataUsage =>
      'Wie viele Daten du verbrauchst, für dein tägliches Volumen';

  @override
  String get firstRunDataTyped =>
      'Was du an den Support schreibst, und Codes, die du eingibst';

  @override
  String get firstRunDataPurchases => 'Premium-Käufe, die du in der App machst';

  @override
  String get firstRunDataDiagnosticsOn =>
      'Standardmäßig an. Du kannst die Option jederzeit in den Einstellungen ausschalten.';

  @override
  String get firstRunDataContinue => 'Weiter';

  @override
  String firstRunDataTerms(String terms) {
    return 'Wenn du fortfährst, stimmst du den $terms zu';
  }

  @override
  String get firstRunDataTermsLink => 'Nutzungsbedingungen';

  @override
  String get security => 'Sicherheit';

  @override
  String get privacyDashboard => 'Datenschutz-Dashboard';

  @override
  String get privacyDashboardSubtitle => 'Deine IP-Adresse und ihr Standort';

  @override
  String get connectionAnalyticsSubtitle => 'Sitzungsverlauf & Diagramme';

  @override
  String get speedTestSubtitle => 'Testen Sie Ihre Verbindung';

  @override
  String get splitTunnelingSubtitle => 'App-VPN-Routing';

  @override
  String get splashTagline => 'Privater Zugang, wo immer du bist';

  @override
  String get openSourceLicence => 'Open-Source-Lizenz';

  @override
  String get sourceOfferTitle => 'Open-Source-Lizenz';

  @override
  String get sourceOfferBody =>
      'Fortiva VPN ist freie Software unter der GNU General Public License v3. Es baut auf Xray-core und anderen Open-Source-Projekten auf.\n\nDu hast Anspruch auf den vollständigen Quellcode der Version, die du installiert hast. Um ihn anzufordern, schreib eine E-Mail mit deiner App-Version an admin@fortivavpn.com. Dieses Angebot gilt drei Jahre ab dem Datum, an dem du diese Version erhalten hast.';

  @override
  String get close => 'Schließen';

  @override
  String get account => 'Konto';

  @override
  String get deleteAccount => 'Konto löschen';

  @override
  String get deleteAccountSubtitle =>
      'Dieses Gerät und deine Daten dauerhaft entfernen';

  @override
  String get deleteAccountConfirmTitle => 'Konto wirklich löschen?';

  @override
  String get deleteAccountConfirmBody =>
      'Damit werden die Registrierung deines Geräts, die für dieses Gerät angelegten Zugangsdaten auf unseren Servern und deine Nachrichten im Support-Chat entfernt. Auch der Verbindungsverlauf auf diesem Telefon wird gelöscht.\n\nDas lässt sich nicht rückgängig machen. Du kannst jederzeit neu beginnen, indem du die App wieder öffnest.';

  @override
  String deleteAccountConfirmRetention(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days Tagen',
      one: '$days Tag',
    );
    return 'Dein Kontodatensatz wird sofort entfernt. Kopien in unseren Serverprotokollen werden innerhalb von $_temp0 gelöscht.';
  }

  @override
  String get deleteAccountConfirmRetentionNoDays =>
      'Dein Kontodatensatz wird sofort entfernt. Kopien in unseren Serverprotokollen werden später gelöscht, innerhalb der Fristen in unserer Datenschutzerklärung.';

  @override
  String get deleteAccountCancel => 'Konto behalten';

  @override
  String get deleteAccountConfirm => 'Löschen';

  @override
  String get deleteAccountInProgress => 'Konto wird gelöscht';

  @override
  String get deleteAccountDone => 'Dein Konto wurde gelöscht.';

  @override
  String get deleteAccountFailed =>
      'Das Konto konnte nicht gelöscht werden. Prüfe deine Verbindung und versuche es erneut.';

  @override
  String get homeTapToConnect => 'Zum Verbinden tippen';

  @override
  String get homeChecking => 'Verbindung wird geprüft';

  @override
  String get homePreparing => 'Dein Zugang wird eingerichtet';

  @override
  String get homeDisconnecting => 'Verbindung wird getrennt';

  @override
  String get homeFindingPath => 'Weg wird gesucht';

  @override
  String get diagCheckingInternet => 'Internetverbindung wird geprüft';

  @override
  String get diagInternationalCut =>
      'Das internationale Internet ist in diesem Netz unterbrochen';

  @override
  String diagPathRow(String city, int n) {
    return '$city, Weg $n';
  }

  @override
  String get diagOpen => 'offen';

  @override
  String get diagBlocked => 'blockiert';

  @override
  String get diagSkipped => 'heute übersprungen';

  @override
  String diagConnectingThrough(String city) {
    return 'Verbindung über $city wird aufgebaut';
  }

  @override
  String get diagVerifying => 'Datenverkehr wird geprüft';

  @override
  String get diagNoInternet => 'Dein Handy hat gerade kein Internet.';

  @override
  String get diagCutOff =>
      'Dein Netz erreicht das internationale Internet gerade nicht. Tippe, um es erneut zu versuchen.';

  @override
  String get diagNothingOpen =>
      'Alle Wege sind gerade blockiert. Tippe, um es erneut zu versuchen.';

  @override
  String get homeTryingAgain =>
      'Alle Wege sind gerade blockiert. Wir versuchen es gleich erneut.';

  @override
  String get homeCutOffTryingAgain =>
      'Dein Netz erreicht das internationale Internet gerade nicht. Wir versuchen es gleich erneut.';

  @override
  String get homeOfflineTryingAgain =>
      'Dein Handy hat gerade kein Internet. Wir versuchen es gleich erneut.';

  @override
  String get diagPathFailed =>
      'Der Weg war offen, aber der Tunnel kam nicht zustande. Tippe, um es erneut zu versuchen.';

  @override
  String get openVpnSettings => 'VPN-Einstellungen öffnen';

  @override
  String get killSwitchTitle => 'Internet ohne VPN blockieren';

  @override
  String get killSwitchSubtitle =>
      'Android kann das gesamte Internet auf diesem Handy blockieren, solange Fortiva nicht verbunden ist.';

  @override
  String get killSwitchSteps =>
      'Tippe in den VPN-Einstellungen von Android auf das Zahnrad neben Fortiva VPN. Schalte \"Durchgehend aktives VPN\" ein, dann \"Verbindungen ohne VPN blockieren\".';

  @override
  String get killSwitchUndo =>
      'Solange das an ist, haben andere Apps kein Internet, bis Fortiva verbunden ist. Zum Rückgängigmachen schalte dort \"Verbindungen ohne VPN blockieren\" aus.';

  @override
  String get yourServer => 'DEIN SERVER';

  @override
  String get yourServerCaption =>
      'Von Fortiva betrieben, mit Zugangsdaten nur für dieses Gerät.';

  @override
  String get ourServer => 'UNSER SERVER';

  @override
  String get ourServerCaption =>
      'Von Fortiva betrieben und mit allen geteilt. Wird genutzt, bis dein Zugang bereit ist.';

  @override
  String get communityServer => 'COMMUNITY-SERVER';

  @override
  String get communityServerCaption =>
      'Ein öffentlicher Server, den andere teilen. Fortiva betreibt ihn nicht.';

  @override
  String communityServerNumber(String n) {
    return 'Community-Server $n';
  }

  @override
  String get myServersTitle => 'Deine Server';

  @override
  String get myServersExplainer =>
      'Jedes Fortiva-Gerät bekommt an jedem Standort eigene Zugangsdaten auf unseren Servern. Sie gehören nur zu dieser Installation. Ein Konto ist nicht nötig.';

  @override
  String get myServersInUse => 'In Verwendung';

  @override
  String get myServersEmpty => 'Noch keine Server zugewiesen';

  @override
  String get myServersRetry => 'Erneut versuchen';

  @override
  String get myServersPlaceUnavailable =>
      'Dieser Standort ist gerade nicht verfügbar. Versuche es später noch einmal.';

  @override
  String get myServersBlockedTitle =>
      'Du hast das heutige Datenvolumen aufgebraucht';

  @override
  String get myServersBlockedWait =>
      'Dein Volumen wird automatisch zurückgesetzt. Schau bald wieder vorbei.';

  @override
  String myServersMoved(String place) {
    return 'Jetzt wird $place verwendet';
  }

  @override
  String get copyLink => 'Link kopieren';

  @override
  String get linkCopied => 'Link kopiert';

  @override
  String quotaUsedToday(String used, String limit) {
    return '$used von $limit heute verbraucht';
  }

  @override
  String get quotaUsedUp => 'Tagesvolumen aufgebraucht';

  @override
  String get quotaUnlimited => 'Unbegrenztes Datenvolumen';

  @override
  String get quotaDaily => 'Tagesvolumen';

  @override
  String get quotaLimitReached => 'Tageslimit erreicht';

  @override
  String quotaLeftOf(String left, String limit) {
    return '$left von $limit übrig';
  }

  @override
  String get quotaResetsShortly => 'Wird gleich zurückgesetzt';

  @override
  String quotaResetsInHours(int hours) {
    return 'Wird in $hours Std. zurückgesetzt';
  }

  @override
  String quotaResetsInMinutes(int minutes) {
    return 'Wird in $minutes Min. zurückgesetzt';
  }

  @override
  String get myServersSubtitle =>
      'Die Zugangsdaten dieses Geräts auf unseren Servern';

  @override
  String get sharedServersTitle => 'Geteilte Server';

  @override
  String get sharedServersSubtitle => 'Öffentliche Standorte, als Reserve';

  @override
  String get tabOfficial => 'Unsere Server';

  @override
  String get noOfficialServers => 'Zurzeit keine Fortiva-Server';

  @override
  String get inviteTitle => 'Freunde einladen';

  @override
  String get inviteSubtitle => 'Mehr Datenvolumen pro Tag';

  @override
  String get inviteYourCode => 'Dein Einladungscode';

  @override
  String get inviteShareAction => 'Einladung teilen';

  @override
  String get inviteCopyAction => 'Code kopieren';

  @override
  String get inviteCodeCopied => 'Code kopiert';

  @override
  String inviteShareMessage(String code, String url) {
    return 'Ein kostenloses VPN, das bei mir gut läuft: Fortiva. Keine Anmeldung nötig.\nHier installieren:\n$url\nMein Einladungscode: $code';
  }

  @override
  String get inviteHowItWorks => 'So funktioniert es';

  @override
  String inviteHowItWorksBody(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days verschiedenen Tagen',
      one: '$days Tag',
    );
    return 'Teile deinen Code. Wenn jemand die App installiert, den Code eingibt und das VPN an $_temp0 nutzt, bekommst du $amount mehr Datenvolumen pro Tag. Das bleibt dauerhaft.';
  }

  @override
  String inviteHowItWorksBodyNoAmount(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days verschiedenen Tagen',
      one: '$days Tag',
    );
    return 'Teile deinen Code. Wenn jemand die App installiert, den Code eingibt und das VPN an $_temp0 nutzt, bekommst du mehr Datenvolumen pro Tag. Das bleibt dauerhaft.';
  }

  @override
  String inviteHowItWorksBodyNoDays(String amount) {
    return 'Teile deinen Code. Wenn jemand die App installiert, den Code eingibt und das VPN eine Weile nutzt, bekommst du $amount mehr Datenvolumen pro Tag. Das bleibt dauerhaft.';
  }

  @override
  String get inviteHowItWorksBodyNoAmountNoDays =>
      'Teile deinen Code. Wenn jemand die App installiert, den Code eingibt und das VPN eine Weile nutzt, bekommst du mehr Datenvolumen pro Tag. Das bleibt dauerhaft.';

  @override
  String inviteHowItWorksCap(String max) {
    return 'Über Einladungen bekommst du bis zu $max pro Tag.';
  }

  @override
  String get inviteStatInvited => 'Eingeladen';

  @override
  String get inviteStatEarning => 'Qualifiziert';

  @override
  String get inviteStatBonus => 'Bonusdaten';

  @override
  String inviteBonusPerDay(String amount) {
    return '+$amount pro Tag';
  }

  @override
  String get inviteNoBonusYet => 'Noch kein Bonus';

  @override
  String invitePendingNote(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count Einladungen sind noch nicht qualifiziert',
      one: '1 Einladung ist noch nicht qualifiziert',
      zero: '',
    );
    return '$_temp0';
  }

  @override
  String inviteJoinedWith(String code) {
    return 'Du bist mit dem Code $code beigetreten';
  }

  @override
  String get inviteLoadFailed => 'Einladungscode konnte nicht geladen werden';

  @override
  String get inviteRetry => 'Erneut versuchen';

  @override
  String get inviteHaveCodeTitle => 'Hast du einen Einladungscode?';

  @override
  String inviteHaveCodeSubtitle(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: 'Gib ihn in den ersten $hours Stunden ein',
      one: 'Gib ihn in der ersten Stunde ein',
    );
    return '$_temp0';
  }

  @override
  String get inviteHaveCodeSubtitleNoHours =>
      'Gib ihn bald nach der Installation ein';

  @override
  String get inviteEnterCodeHint => 'Einladungscode';

  @override
  String get inviteApplyAction => 'Anwenden';

  @override
  String get inviteNotNowAction => 'Später';

  @override
  String inviteClaimAccepted(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days verschiedenen Tagen',
      one: '$days Tag',
    );
    return 'Einladung angenommen. Sie zählt, sobald du das VPN ab heute an $_temp0 genutzt hast.';
  }

  @override
  String get inviteClaimAcceptedNoDays =>
      'Einladung angenommen. Sie zählt, sobald du das VPN ab heute eine Weile genutzt hast.';

  @override
  String get inviteClaimAlready =>
      'Dieses Gerät hat bereits einen Einladungscode verwendet';

  @override
  String get inviteClaimRejected =>
      'Dieser Code hat nicht funktioniert. Prüfe ihn und versuche es erneut';

  @override
  String get inviteClaimNetwork =>
      'Server nicht erreichbar. Versuche es erneut';

  @override
  String get inviteCardTitle =>
      'Läuft Fortiva gut bei dir? Schick es an deine Freunde';

  @override
  String get inviteCardBody =>
      'Schick deinen Freunden den Installationslink, damit auch sie sich kostenlos verbinden können.';

  @override
  String inviteCardReward(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'Sobald ein Freund anfängt, Fortiva zu nutzen, bekommst du $days Tage Premium.',
      one:
          'Sobald ein Freund anfängt, Fortiva zu nutzen, bekommst du $days Tag Premium.',
    );
    return '$_temp0';
  }

  @override
  String get inviteCardRewardNoAmount =>
      'Sobald ein Freund anfängt, Fortiva zu nutzen, bekommst du Premium geschenkt.';

  @override
  String get inviteSendTelegram => 'Telegram';

  @override
  String get inviteSendWhatsApp => 'WhatsApp';

  @override
  String get inviteCopyLink => 'Link kopieren';

  @override
  String get inviteOtherApps => 'Andere Apps';

  @override
  String get inviteLinkCopied => 'Einladungsnachricht kopiert';

  @override
  String get invitePasteBody =>
      'Kopiere den Code aus der Nachricht deines Freundes und füge ihn hier ein.';

  @override
  String get invitePasteAction => 'Einfügen';

  @override
  String get inviteErrorTooLate =>
      'Die Zeit für die Eingabe eines Einladungscodes auf diesem Handy ist abgelaufen.';

  @override
  String get inviteErrorUnknown =>
      'Wir konnten diesen Code nicht finden. Kopiere ihn erneut aus der Nachricht deines Freundes.';

  @override
  String get inviteErrorOwnCode =>
      'Das ist dein eigener Code. Gib den Code deines Freundes ein.';

  @override
  String get inviteErrorMutual =>
      'Du und dein Freund könnt euch nicht gegenseitig einladen.';

  @override
  String inviteHowItWorksPremium(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'Jeder Freund, der anfängt, Fortiva zu nutzen, bringt dir zusätzlich $days Tage Premium.',
      one:
          'Jeder Freund, der anfängt, Fortiva zu nutzen, bringt dir zusätzlich $days Tag Premium.',
    );
    return '$_temp0';
  }

  @override
  String inviteHowItWorksPremiumCap(int max) {
    String _temp0 = intl.Intl.pluralLogic(
      max,
      locale: localeName,
      other: 'Über Einladungen bekommst du bis zu $max Tage Premium.',
      one: 'Über Einladungen bekommst du bis zu $max Tag Premium.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeLive =>
      'Dein Bonus gilt, solange deine Freunde Fortiva weiter nutzen. Wenn ein Freund aufhört, kann dein Bonus sinken.';

  @override
  String inviteTreeNext(String amount) {
    return 'Dein nächster Freund bringt $amount pro Tag, sobald er qualifiziert und aktiv ist.';
  }

  @override
  String inviteTreeKept(String amount) {
    return 'Dein Bonus fällt nicht unter $amount pro Tag, den Bonus aus deinen früheren Einladungen. Dieser Wert kann nur sinken, wenn eine deiner Einladungen entfernt wird.';
  }

  @override
  String get inviteTreeSlotsTitle => 'Deine Plätze';

  @override
  String get inviteTreeSlotActive => 'Aktiv';

  @override
  String get inviteTreeSlotNotActive => 'Gerade nicht aktiv';

  @override
  String get inviteTreeSlotEmpty => 'Freier Platz';

  @override
  String inviteTreePaysNow(String amount) {
    return '+$amount pro Tag jetzt';
  }

  @override
  String inviteTreePairFull(String amount) {
    return '+$amount pro Tag, wenn beide aktiv sind';
  }

  @override
  String get inviteTreeNothingYet => 'Noch nichts';

  @override
  String get inviteTreeFriendsTitle => 'Über deine Plätze';

  @override
  String get inviteTreeRowFriends => 'Auf deinen Plätzen';

  @override
  String inviteTreeRowSteps(int steps) {
    String _temp0 = intl.Intl.pluralLogic(
      steps,
      locale: localeName,
      other: '$steps Schritte entfernt',
      one: '$steps Schritt entfernt',
    );
    return '$_temp0';
  }

  @override
  String inviteTreeRowPeople(int people, int active) {
    String _temp0 = intl.Intl.pluralLogic(
      people,
      locale: localeName,
      other: '$people Personen',
      one: '$people Person',
    );
    return '$_temp0, $active aktiv';
  }

  @override
  String inviteTreeHowSlots(int slots) {
    String _temp0 = intl.Intl.pluralLogic(
      slots,
      locale: localeName,
      other:
          'Teile deinen Code. Die ersten $slots Freunde, die sich qualifizieren, füllen deine Plätze paarweise.',
      one:
          'Teile deinen Code. Der erste Freund, der sich qualifiziert, füllt deinen Platz.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeHowSlotsNoNumber =>
      'Teile deinen Code. Die ersten Freunde, die sich qualifizieren, füllen deine Plätze paarweise.';

  @override
  String get inviteTreeHowPair =>
      'Ein Paar bringt mehr, wenn beide darin aktiv sind.';

  @override
  String get inviteTreeHowFriendsSlots =>
      'Wenn deine Plätze voll sind, nehmen deine nächsten Freunde, die sich qualifizieren, die nächsten freien Plätze, weiter von dir entfernt. Auch sie bringen dir zusätzliche Daten, umso weniger, je weiter sie entfernt sind.';

  @override
  String get inviteTreeHowOthers =>
      'Dein erstes Paar kann auch Leute aufnehmen, die du nicht eingeladen hast. Sie bringen dir genauso zusätzliche Daten.';

  @override
  String inviteTreeHowActive(int days, int window) {
    String _temp0 = intl.Intl.pluralLogic(
      window,
      locale: localeName,
      other: '$window Tagen',
      one: '$window Tag',
    );
    String _temp1 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days Tagen',
      one: '$days Tag',
    );
    return 'Ein Freund ist aktiv, solange er das VPN in den letzten $_temp0 an mindestens $_temp1 genutzt hat.';
  }

  @override
  String get inviteTreeHowActiveNoNumber =>
      'Ein Freund ist aktiv, solange er das VPN weiter nutzt.';

  @override
  String inviteTreeHowCap(String max) {
    return 'Einladungen bringen dir bis zu $max pro Tag.';
  }

  @override
  String get inviteTreeHowCapNoAmount =>
      'Was Einladungen pro Tag bringen, hat eine Obergrenze.';

  @override
  String get inviteTreeIntroTitle => 'Wie Freunde dir Daten bringen';

  @override
  String get inviteTreeIntroOpen => 'Schritt für Schritt zeigen';

  @override
  String inviteTreeIntroStep(int current, int total) {
    return 'Schritt $current von $total';
  }

  @override
  String get inviteTreeIntroSkip => 'Überspringen';

  @override
  String get inviteTreeIntroNext => 'Weiter';

  @override
  String get inviteTreeIntroBack => 'Zurück';

  @override
  String get inviteTreeIntroDone => 'Fertig';

  @override
  String get inviteTreeIntroYou => 'Du';

  @override
  String get inviteTreeIntroSlotsTitle =>
      'Freunde füllen deine Plätze paarweise';

  @override
  String get inviteTreeIntroSlotsArt =>
      'Du, dein Einladungscode und deine Plätze in Paaren. Jeder Platz zeigt, ob er frei ist oder ob die Person darauf aktiv oder gerade nicht aktiv ist.';

  @override
  String get inviteTreeIntroPairTitle =>
      'Ein Paar bringt am meisten, wenn beide aktiv sind';

  @override
  String inviteTreeIntroPairBoth(String full, String one) {
    return 'Wenn beide Freunde in deinem ersten Paar aktiv sind, bringt es $full pro Tag. Wenn nur einer von ihnen aktiv ist, bringt es $one pro Tag.';
  }

  @override
  String inviteTreeIntroPairBothOnly(String full) {
    return 'Wenn beide Freunde in deinem ersten Paar aktiv sind, bringt es $full pro Tag. Wenn nur einer von ihnen aktiv ist, bringt es nichts.';
  }

  @override
  String inviteTreeIntroPairNoOne(String full) {
    return 'Wenn beide Freunde in deinem ersten Paar aktiv sind, bringt es $full pro Tag. Wenn nur einer von ihnen aktiv ist, bringt es weniger.';
  }

  @override
  String get inviteTreeIntroPairOthersLess =>
      'Deine anderen Paare bringen weniger.';

  @override
  String inviteTreeIntroAdds(String amount) {
    return '+$amount pro Tag';
  }

  @override
  String get inviteTreeIntroYourFriend => 'Dein Freund';

  @override
  String get inviteTreeIntroTotalTitle => 'Deine Daten von Freunden';

  @override
  String get inviteTreeIntroTotalNow => 'Jetzt von Freunden';

  @override
  String get inviteTreeIntroTotalMost => 'Höchstens durch Einladungen';

  @override
  String get inviteTreeIntroTotalKept => 'Behalten aus früheren Einladungen';

  @override
  String inviteTreeIntroTotalReach(String max) {
    return 'Gratis-Daten und Daten von Freunden zusammen können $max pro Tag erreichen.';
  }

  @override
  String inviteTreeIntroPerDay(String amount) {
    return '$amount pro Tag';
  }

  @override
  String inviteTreeSheetNext(String amount) {
    return 'Dein nächster Freund bringt $amount pro Tag, sobald er qualifiziert und aktiv ist. Das kommt nicht zu den heutigen Daten dazu.';
  }

  @override
  String get inviteTreeHero => 'Freunde erweitern dein tägliches Datenvolumen';

  @override
  String inviteTreePremiumEach(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'Jeder Freund, der sich mit deinem Code qualifiziert, bringt dir außerdem $days Tage Premium.',
      one:
          'Jeder Freund, der sich mit deinem Code qualifiziert, bringt dir außerdem $days Tag Premium.',
    );
    return '$_temp0';
  }

  @override
  String inviteTreePremiumCap(int max) {
    String _temp0 = intl.Intl.pluralLogic(
      max,
      locale: localeName,
      other: 'Einladungen können bis zu $max Tage Premium bringen.',
      one: 'Einladungen können bis zu $max Tag Premium bringen.',
    );
    return '$_temp0';
  }

  @override
  String inviteTreeIntroSlotsBody(int slots) {
    String _temp0 = intl.Intl.pluralLogic(
      slots,
      locale: localeName,
      other:
          'Freunde, die mit deinem Code beitreten, können dein tägliches Datenvolumen erweitern. Du hast $slots Plätze für sie. Jeder Platz ist für einen Freund, und die Plätze kommen paarweise. Dein erstes Paar wird zuerst gefüllt. Auch wenn deine Plätze voll sind, können weitere Freunde beitreten.',
      one:
          'Freunde, die mit deinem Code beitreten, können dein tägliches Datenvolumen erweitern. Du hast $slots Platz für sie. Jeder Platz ist für einen Freund, und die Plätze kommen paarweise. Dein erstes Paar wird zuerst gefüllt. Auch wenn deine Plätze voll sind, können weitere Freunde beitreten.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroSlotsBodyNoNumber =>
      'Freunde, die mit deinem Code beitreten, können dein tägliches Datenvolumen erweitern. Du hast Plätze für sie. Jeder Platz ist für einen Freund, und die Plätze kommen paarweise. Dein erstes Paar wird zuerst gefüllt. Auch wenn deine Plätze voll sind, können weitere Freunde beitreten.';

  @override
  String get inviteTreeIntroJoinTitle => 'Wie ein Freund einen Platz bekommt';

  @override
  String inviteTreeIntroJoinCode(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other:
          'Dein Freund muss deinen Code innerhalb von $hours Stunden nach der Installation von Fortiva auf seinem Einladungsbildschirm eingeben.',
      one:
          'Dein Freund muss deinen Code innerhalb von $hours Stunde nach der Installation von Fortiva auf seinem Einladungsbildschirm eingeben.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroJoinCodeNoNumber =>
      'Dein Freund muss deinen Code kurz nach der Installation von Fortiva auf seinem Einladungsbildschirm eingeben.';

  @override
  String inviteTreeIntroJoinQualify(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'Danach muss er das VPN an $days verschiedenen Tagen nutzen. Dann ist er qualifiziert und bekommt den nächsten freien Platz.',
      one:
          'Danach muss er das VPN an $days Tag nutzen. Dann ist er qualifiziert und bekommt den nächsten freien Platz.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroJoinQualifyNoNumber =>
      'Danach muss er das VPN eine Weile nutzen. Dann ist er qualifiziert und bekommt den nächsten freien Platz.';

  @override
  String get inviteTreeIntroJoinPlay =>
      'Wenn er Fortiva über deinen Link aus Google Play installiert, wird der Code für ihn eingegeben.';

  @override
  String get inviteTreeIntroJoinWaiting =>
      'Bis er qualifiziert ist, zählt dein Einladungsbildschirm ihn bei \"Eingeladen\", aber noch nicht bei \"Qualifiziert\".';

  @override
  String get inviteTreeIntroJoinStepCode => 'Gibt deinen Code ein';

  @override
  String get inviteTreeIntroJoinStepUse => 'Nutzt das VPN';

  @override
  String get inviteTreeIntroJoinStepSlot => 'Bekommt einen Platz';

  @override
  String get inviteTreeIntroJoinArt =>
      'Ein Freund gibt deinen Code ein, nutzt das VPN an verschiedenen Tagen und bekommt dann den nächsten freien Platz.';

  @override
  String get inviteTreeIntroPairsBody =>
      'Jedes Paar kann dir Daten bringen. Es bringt am meisten, wenn beide darin aktiv sind.';

  @override
  String get inviteTreeIntroPairsCaption =>
      'Was jedes Paar deinem Datenvolumen pro Tag bringt';

  @override
  String get inviteTreeIntroBothActive => 'Beide aktiv';

  @override
  String get inviteTreeIntroOneActive => 'Einer aktiv';

  @override
  String inviteTreeIntroPlus(String amount) {
    return '+$amount';
  }

  @override
  String get inviteTreeIntroNothing => 'Nichts';

  @override
  String get inviteTreeIntroPairNow =>
      'Die hervorgehobenen Werte zeigen, was deine Paare gerade bringen.';

  @override
  String get inviteTreeIntroPairsArt =>
      'Deine Paare und was jedes pro Tag bringt, wenn beide darin aktiv sind und wenn einer aktiv ist.';

  @override
  String get inviteTreeIntroActiveTitle =>
      'Ein Freund bringt Daten, solange er aktiv ist';

  @override
  String get inviteTreeIntroActiveStops =>
      'Wenn ein Freund Fortiva nicht mehr nutzt, bringt sein Paar weniger und dein Bonus kann sinken. Er behält seinen Platz. Wenn er Fortiva wieder nutzt, bringt sein Paar wieder mehr.';

  @override
  String get inviteTreeIntroActiveFar =>
      'Leute weiter entfernt, die dir Daten bringen, zählen ebenfalls nur, solange sie aktiv sind.';

  @override
  String get inviteTreeIntroActiveArt =>
      'Ein Paar, in dem ein Freund Fortiva nicht mehr nutzt. Das Paar bringt jetzt weniger.';

  @override
  String get inviteTreeIntroFullTitle => 'Wenn deine Plätze voll sind';

  @override
  String get inviteTreeIntroFullBody =>
      'Wenn alle deine Plätze belegt sind, kommt dein nächster Freund in das erste Paar von jemandem auf deinen Plätzen, der Reihe nach ab deinem ersten Platz. Dieses Paar bringt dieser Person Daten, und dir weniger.';

  @override
  String get inviteTreeIntroFullLess =>
      'Je weiter entfernt ein Platz ist, desto weniger bringt er dir. Sehr weit entfernte Plätze bringen nichts.';

  @override
  String get inviteTreeIntroNextFriend => 'Dein nächster Freund';

  @override
  String get inviteTreeIntroLaterFriend => 'Ein späterer Freund';

  @override
  String get inviteTreeIntroFullArt =>
      'Ein späterer Freund bekommt einen freien Platz im ersten Paar von jemandem auf deinen Plätzen. Dieses Paar bringt dieser Person Daten, und dir weniger.';

  @override
  String get inviteTreeIntroOthersTitle =>
      'Dein erstes Paar kann Leute aufnehmen, die du nicht eingeladen hast';

  @override
  String get inviteTreeIntroOthersWhy =>
      'Du bist mit dem Code eines Freundes beigetreten. Wenn seine Plätze voll sind, können seine nächsten Freunde einen freien Platz in deinem ersten Paar bekommen. Freunde anderer Leute auch. Wer ihn auch bekommt, bringt dir genauso Daten wie deine eigenen Freunde.';

  @override
  String get inviteTreeIntroOthersYours =>
      'Deine eigenen Freunde füllen deine anderen freien Plätze und danach freie Plätze weiter entfernt.';

  @override
  String get inviteTreeIntroNotInvited => 'Nicht von dir eingeladen';

  @override
  String get inviteTreeIntroOthersArt =>
      'Ein Beispiel für dein erstes Paar mit einem Freund, den du eingeladen hast, und einer Person, die du nicht eingeladen hast. Beide bringen dir Daten, solange sie aktiv sind.';

  @override
  String get inviteTreeIntroShareTitle =>
      'Lade Freunde ein, die Fortiva nutzen werden';

  @override
  String get inviteTreeIntroShareBody =>
      'Ein Freund bringt dir nur Daten, solange er aktiv ist. Schick deine Einladung an Freunde, die ein VPN brauchen.';

  @override
  String get inviteTreeQaTitle => 'Fragen und Antworten';

  @override
  String get inviteTreeQaCountQ =>
      'Mein Freund hat meinen Code eingegeben. Wann bekommt er einen Platz?';

  @override
  String get inviteTreeQaCountDay =>
      'Es zählen nur Tage, an denen er etwas Daten über das VPN nutzt. Die App zu öffnen reicht nicht. Für diese Tage gibt es keine Frist.';

  @override
  String get inviteTreeQaCountOther =>
      'Ein Handy, auf dem schon ein Code eingegeben wurde, kann keinen anderen eingeben. Du und ein Freund könnt nicht gegenseitig eure Codes eingeben.';

  @override
  String get inviteTreeQaDownQ => 'Warum ist mein Bonus gesunken?';

  @override
  String get inviteTreeQaDownA =>
      'Jemand, der dir Daten bringt, ist gerade nicht aktiv. Das kann ein Freund auf deinen Plätzen sein oder jemand weiter entfernt. Wenn er Fortiva wieder nutzt, bringt er wieder Daten.';

  @override
  String get inviteTreeQaDownLater =>
      'Ein Freund, der aufhört, zählt noch eine Weile als aktiv. Darum kann dein Bonus erst eine Weile nach seinem Aufhören sinken.';

  @override
  String get inviteTreeQaDownRemoved =>
      'Dein Bonus kann auch sinken, wenn eine Einladung entfernt wird, zum Beispiel wenn dieser Freund sein Fortiva-Konto löscht.';

  @override
  String get inviteTreeQaFullQ => 'Was passiert, wenn meine Plätze voll sind?';

  @override
  String get inviteTreeQaFullFurther =>
      'Wenn auch diese ersten Paare voll sind, kommt dein nächster Freund weiter weg, in das erste Paar von jemandem in diesen Paaren. Dieses Paar bringt dieser Person Daten, und dir und jeder Person dazwischen kleinere Mengen.';

  @override
  String get inviteTreeQaFriendsQ =>
      'Bringen mir die Freunde meiner Freunde Daten?';

  @override
  String get inviteTreeQaFriendsA =>
      'Manche schon. Das erste Paar jeder Person auf deinen Plätzen bringt dieser Person Daten, und dir eine kleinere Menge. Ihre anderen Paare bringen nur ihnen selbst Daten. Weiter entfernt bringen dir nur erste Paare Daten, und je weiter entfernt sie sind, desto weniger, bis sie nichts mehr bringen.';

  @override
  String get inviteTreeQaOthersQ =>
      'Wer sind die Leute auf meinen Plätzen, die ich nicht eingeladen habe?';

  @override
  String get inviteTreeQaOthersA =>
      'Es sind Freunde von jemandem, dessen Plätze voll sind, zum Beispiel von der Person, die dich eingeladen hat. Sie haben einen freien Platz in deinem ersten Paar bekommen, und du kannst sie weder auswählen noch entfernen. Sie bringen dir genauso Daten wie deine eigenen Freunde.';

  @override
  String get inviteTreeQaSumQ =>
      'Warum unterscheidet sich mein Bonus von den Werten auf dem Einladungsbildschirm?';

  @override
  String get inviteTreeQaSumA =>
      'Jede Zeile unter \"Über deine Plätze\" zeigt, was die Leute in dieser Zeile gerade bringen. Dein Bonus ist ihre Summe, bis zum Limit.';

  @override
  String get inviteTreeQaSlotQ =>
      'Kann ich einen Platz freimachen oder wählen, wer ihn bekommt?';

  @override
  String get inviteTreeQaSlotA =>
      'Nein. Ein Freund behält seinen Platz, auch wenn er Fortiva nicht mehr nutzt. Sein Platz wird nur wieder frei, wenn seine Einladung entfernt wird, zum Beispiel wenn er sein Fortiva-Konto löscht. Freie Plätze werden der Reihe nach gefüllt, und niemand kann wählen, wer sie bekommt.';

  @override
  String get inviteTreeQaPrivacyQ =>
      'Können meine Freunde sehen, ob ich Fortiva nutze?';

  @override
  String get inviteTreeQaPrivacyA =>
      'Wenn du mit dem Code eines Freundes beigetreten bist, sieht die Person, auf deren Plätzen du bist, ob du aktiv oder gerade nicht aktiv bist. Andere sehen nur, wie viele Leute aktiv sind, nicht wer. Der Einladungsbildschirm zeigt nie Namen, Handy oder Verbrauch von jemandem.';

  @override
  String get inviteTreeQaLimitQ => 'Gibt es ein Limit?';

  @override
  String get inviteTreeQaLimitMore =>
      'Sobald deine Einladungen so viel bringen, bringen weitere Freunde nicht mehr Daten.';

  @override
  String get inviteTreeQaKeptQ =>
      'Was passiert mit dem Bonus, den ich schon habe?';

  @override
  String get inviteTreeQaKeptMore =>
      'Wenn der Bonus aus deinen früheren Einladungen größer ist als das, was deine Freunde gerade bringen, bekommst du stattdessen diesen Bonus. Beides wird nicht zusammengezählt.';

  @override
  String get inviteTreeQaKeptRemoved =>
      'Eine Einladung wird entfernt, wenn dieser Freund sein Fortiva-Konto löscht oder wenn Fortiva sie wegen Missbrauchs storniert.';

  @override
  String get inviteTreeQaChangedQ => 'Was hat sich bei Einladungen geändert?';

  @override
  String get inviteTreeQaChangedA =>
      'Früher hat jeder qualifizierte Freund eine feste Datenmenge gebracht. Jetzt bringen Freunde Daten, solange sie aktiv sind, über deine Plätze und Paare, und dein Bonus kann sinken.';

  @override
  String get inviteTreeQaPremiumQ => 'Bringen Einladungen Premium-Tage?';

  @override
  String get inviteTreeQaPremiumOwn =>
      'Es spielt keine Rolle, welchen Platz dein Freund bekommt. Leute, die du nicht eingeladen hast, bringen keine Premium-Tage.';

  @override
  String get inviteTreeQaGetsQ => 'Bekommt mein Freund etwas?';

  @override
  String get inviteTreeQaGetsA =>
      'Nicht für die Eingabe deines Codes. Wie alle hat er seinen eigenen Code und seine Plätze, und Freunde, die mit seinem Code beitreten, bringen ihm Daten. Sobald er qualifiziert ist, kann sein erstes Paar auch Leute aufnehmen, die er nicht eingeladen hat, und auch diese bringen ihm Daten.';

  @override
  String get inviteTreeQaGetsSee =>
      'Wenn er auf deinen Plätzen ist, siehst du, ob er aktiv oder gerade nicht aktiv ist. Seinen Namen oder Verbrauch siehst du nie.';

  @override
  String get inviteTreeKeptFloor =>
      'Dein Bonus entspricht gerade dem Wert aus deinen früheren Einladungen. Er steigt, sobald deine Freunde zusammen mehr als diesen Wert bringen.';

  @override
  String inviteTreeIntroTotalUpTo(String most, String total) {
    return 'Freunde können bis zu $most pro Tag bringen. Deine Gratis-Daten und die Daten von Freunden zusammen können $total pro Tag erreichen.';
  }

  @override
  String get inviteTreeIntroPairsOrder =>
      'Dein erstes Paar bringt am meisten. Jedes weitere Paar bringt weniger.';

  @override
  String get inviteTreeIntroInvitedYou => 'Hat dich eingeladen';

  @override
  String get inviteTreeIntroGuide => 'Schritt für Schritt';

  @override
  String get inviteTreeQaCostQ => 'Verliert mein Freund wegen mir Daten?';

  @override
  String get inviteTreeQaCostA =>
      'Nein. Was ein Freund dir bringt, wird nicht von seinen eigenen Daten abgezogen. Seine täglichen Daten ändern sich durch dich nicht.';

  @override
  String get inviteTreeQaStartQ => 'Ab wann bringt ein Freund Daten?';

  @override
  String get inviteTreeQaStartA =>
      'Sobald dein Freund einen Platz hat und aktiv ist. Dein Bonus wird über den Tag hinweg aktualisiert, er steigt also kurz danach, noch am selben Tag. Bis dein Freund qualifiziert ist, bringt er nichts.';

  @override
  String get inviteTreeQaPhoneQ =>
      'Was passiert, wenn mein Freund Fortiva neu installiert oder das Handy wechselt?';

  @override
  String get inviteTreeQaPhoneA =>
      'Nach einer Neuinstallation auf demselben Handy erkennt Fortiva das Handy meist wieder, und nichts ändert sich. Ein neues Handy ist für Fortiva neu. Der Platz gehört weiter dem alten Handy und zählt als nicht aktiv, sobald das alte Handy nicht mehr genutzt wird.';

  @override
  String get premiumSourceInvite => 'Durch deine Einladungen';

  @override
  String quotaBonusIncluded(String amount) {
    return 'inklusive $amount Einladungsbonus';
  }

  @override
  String get updateTitle => 'Update verfügbar';

  @override
  String get updateRequiredTitle => 'Update erforderlich';

  @override
  String updateBody(String version) {
    return 'Fortiva $version ist da. Aktualisiere für die neuesten Korrekturen.';
  }

  @override
  String get updateRequiredBody =>
      'Diese Version wird nicht mehr unterstützt. Aktualisiere, um Fortiva weiter zu nutzen.';

  @override
  String updateTvDownloader(String address) {
    return 'Öffne auf diesem Fernseher die App Downloader und gib $address ein, um die neueste Version zu installieren.';
  }

  @override
  String get updateNow => 'Aktualisieren';

  @override
  String get updateLater => 'Später';

  @override
  String get updateDownloading => 'Update wird heruntergeladen...';

  @override
  String get updateInstalling =>
      'Das Update wird installiert. Fortiva öffnet sich gleich wieder.';

  @override
  String get updateFromPlay => 'Google Play';

  @override
  String get updateFromTelegram => 'Telegram-Kanal';

  @override
  String get updateConnect => 'Verbinden';

  @override
  String get updateConnectHint =>
      'Wenn Google Play oder Telegram nicht öffnet, tippe zuerst auf Verbinden.';

  @override
  String get updateConnected =>
      'Du bist verbunden. Lade jetzt das Update herunter.';

  @override
  String get updateReconnect => 'Klappt nicht? Neu verbinden';

  @override
  String get updateDisconnect => 'Trennen';

  @override
  String get updateDisconnectHint =>
      'Tippe auf Trennen, um das Update über deine normale Internetverbindung zu laden.';

  @override
  String get updateNotCarrying =>
      'Du bist verbunden, aber es kommt nichts durch. Versuche, neu zu verbinden, oder tippe auf Trennen, um dein normales Internet zu nutzen.';

  @override
  String get diagVerdictNoInternet =>
      'Dein Handy hat keine Internetverbindung. Fortiva kann sich erst verbinden, wenn sie wieder da ist.';

  @override
  String get diagVerdictCutOff =>
      'Dein Netz erreicht das internationale Internet gerade nicht. Versuche es in ein paar Minuten erneut.';

  @override
  String get diagVerdictNeedsPermission =>
      'Fortiva hat keine Berechtigung, ein VPN auszuführen, oder eine andere VPN-App ist als durchgehend aktiv eingestellt.';

  @override
  String get diagVerdictNeedsPermissionIos =>
      'Fortiva hat keine Berechtigung, ein VPN auszuführen. Versuche es erneut und erlaube es, wenn du gefragt wirst.';

  @override
  String get diagVerdictServerUnreachable =>
      'Dieser Server ist aus deinem Netzwerk nicht erreichbar. Er ist entweder hier blockiert oder ausgefallen.';

  @override
  String get diagVerdictBlockedTls =>
      'Die Verbindung zu diesem Server wird beim Aufbau unterbrochen. So sieht Filterung aus.';

  @override
  String get diagVerdictThrottled =>
      'Der Server hat auf jede Prüfung geantwortet, und trotzdem kam durch den Tunnel nichts an. Die Verbindung wird gedrosselt.';

  @override
  String get diagVerdictNoWayThrough =>
      'Über dieses Netz kommt gerade keine Verbindung durch. Versuche es später erneut oder verbinde dich über ein anderes Netz, etwa mobile Daten oder WLAN.';

  @override
  String get diagVerdictNoInterface =>
      'Dieses Gerät hat Fortiva keine VPN-Verbindung starten lassen. Starte das Gerät neu und versuche es dann erneut. Wenn das nicht hilft, erlaubt dieses Gerät vielleicht keine VPN-Apps.';

  @override
  String get diagCheckInternet => 'Internetverbindung prüfen';

  @override
  String diagTryServer(String server) {
    return 'Neue Suche mit $server';
  }

  @override
  String get diagTryAnotherServer => 'Anderen Server versuchen';

  @override
  String get diagDetails => 'Einzelheiten';

  @override
  String get diagDetailsHide => 'Einzelheiten ausblenden';

  @override
  String privateDnsWarning(String host) {
    return 'Privates DNS ist aktiv ($host), deshalb öffnen sich manche Seiten nicht. Schalte privates DNS in den Einstellungen deines Handys aus.';
  }

  @override
  String get openNetworkSettings => 'Netzwerkeinstellungen öffnen';

  @override
  String testPointStatus(String time, int open, int total) {
    return 'Testpunkt · letzte Prüfung $time · $open von $total Wegen offen';
  }

  @override
  String get messagesTooltip => 'Nachrichten';

  @override
  String get inboxTitle => 'Nachrichten';

  @override
  String get inboxEmpty => 'Gerade keine Nachrichten.';

  @override
  String get messageClose => 'Schließen';

  @override
  String get supportTitle => 'Support';

  @override
  String get supportTooltip => 'Mit dem Support chatten';

  @override
  String get supportAskAction => 'Support fragen';

  @override
  String get supportContactSubtitle => 'Schreib uns direkt in der App';

  @override
  String get supportAutomaticNotice =>
      'Antworten werden automatisch geschrieben und können falsch sein.';

  @override
  String get supportStaffNotice =>
      'Automatische Antworten sind gerade aus. Deine Nachrichten gehen an unser Team.';

  @override
  String get supportAiNoticeTitle => 'Hier antwortet eine KI';

  @override
  String get supportAiNoticeBody =>
      'Die Antworten schreibt ein KI-Dienst, der in unserem Auftrag arbeitet. Er erhält deine Frage, diesen Chat und Angaben zu deinem Gerät und deiner Verbindung.';

  @override
  String get supportAiNoticeTeam =>
      'Tippe auf \"Nicht jetzt\", um deine Nachrichten nur an unser Team zu senden.';

  @override
  String get supportAiNoticeNotNow => 'Nicht jetzt';

  @override
  String get supportAiNoticeAgree => 'Zustimmen';

  @override
  String get supportAiTeamOnlyLine =>
      'Nur unser Team liest deine Nachrichten. Tippe hier, um die KI zu fragen.';

  @override
  String get supportAiAgreedLine =>
      'Die KI beantwortet deine Nachrichten. Tippe hier, um sie nur an unser Team zu senden.';

  @override
  String get supportAiToTeamLine =>
      'Tippe hier, um deine Nachrichten nur an unser Team zu senden.';

  @override
  String get supportInputHint => 'Schreib deine Frage';

  @override
  String get supportInputHintTeam => 'Schreib unserem Team';

  @override
  String get supportSend => 'Senden';

  @override
  String supportQuotaLeft(int remaining, int limit) {
    return 'Heute noch $remaining von $limit Fragen übrig';
  }

  @override
  String supportWaitIn(String time) {
    return 'Du kannst in $time wieder fragen.';
  }

  @override
  String supportDurationHours(int hours, int minutes) {
    return '$hours Std. $minutes Min.';
  }

  @override
  String supportDurationMinutes(int minutes) {
    return '$minutes Min.';
  }

  @override
  String get supportNewConversation => 'Neue Unterhaltung';

  @override
  String get supportSending => 'Wird gesendet';

  @override
  String get supportNotSent =>
      'Nicht gesendet. Tippe, um es erneut zu versuchen.';

  @override
  String get supportRateUp => 'Hilfreich';

  @override
  String get supportRateDown => 'Nicht hilfreich';

  @override
  String get supportRatedDown =>
      'Danke. Unser Team sieht sich diese Antwort an.';

  @override
  String get supportCopied => 'Kopiert';

  @override
  String get supportTeamLabel => 'Fortiva-Team';

  @override
  String get supportUnavailable => 'Der Chat ist gerade nicht verfügbar.';

  @override
  String get supportOpenTelegram => 'Schreib uns auf Telegram';

  @override
  String get supportGenericError =>
      'Etwas ist schiefgelaufen. Bitte versuch es noch einmal.';

  @override
  String supportCodeTooLong(int max) {
    return 'Deine Nachricht ist zu lang. Bitte bleib unter $max Zeichen.';
  }

  @override
  String get supportCodeEmpty => 'Deine Nachricht ist leer.';

  @override
  String get supportCodeWaitReply =>
      'Bitte warte auf die Antwort auf deine letzte Frage.';

  @override
  String get supportCodeSlowDown =>
      'Du sendest Nachrichten zu schnell. Bitte warte kurz.';

  @override
  String get supportCodeQuotaDay => 'Du hast alle Fragen für heute gestellt.';

  @override
  String get supportCodePaused =>
      'Automatische Antworten sind vorübergehend pausiert.';

  @override
  String get supportCodeBusy =>
      'Unser Assistent ist gerade ausgelastet. Versuch es in ein paar Minuten noch einmal.';

  @override
  String get supportCodeGreeting =>
      'Hallo! Wie kann ich dir mit Fortiva helfen?';

  @override
  String get supportCodeGibberish =>
      'Das habe ich leider nicht verstanden. Bitte schreib deine Frage noch einmal.';

  @override
  String get supportCodeRedacted =>
      'Wir haben persönliche Daten und Links aus deiner Nachricht entfernt.';

  @override
  String get supportCodeRedactedEmpty =>
      'Deine Nachricht enthielt nur persönliche Daten oder Links und wurde deshalb nicht gesendet. Bitte beschreib das Problem in Worten.';

  @override
  String get supportCodeOffTopic =>
      'Ich kann nur bei Fragen zur Nutzung von Fortiva helfen.';

  @override
  String get supportCodeAbuse =>
      'Bleiben wir respektvoll. Ich bin hier, um dir mit Fortiva zu helfen.';

  @override
  String get supportCodeAiUnavailable =>
      'Der Assistent konnte diesmal nicht antworten. Bitte versuch es gleich noch einmal.';

  @override
  String get supportCodeToStaff =>
      'An unser Team gesendet. Die Antwort erscheint hier.';

  @override
  String get supportCodeTicketOpened =>
      'Wir haben deine Frage an unser Team weitergegeben. Die Antwort erscheint hier.';

  @override
  String get supportCodeNotSent =>
      'Diese Nachricht konnte nicht gesendet werden. Schreib sie noch einmal, wenn du noch Hilfe brauchst.';

  @override
  String get supportAssistantSubtitle => 'KI-Assistent';

  @override
  String get supportThinkingReading => 'Ich lese deine Frage';

  @override
  String get supportThinkingSearching => 'Ich suche die Antwort';

  @override
  String get supportThinkingWriting => 'Ich schreibe die Antwort';

  @override
  String get supportThinkingStill => 'Bin noch dran, danke fürs Warten';

  @override
  String get supportSuggestConnect => 'Ich kann keine Verbindung herstellen';

  @override
  String get supportSuggestData => 'Wie viel Datenvolumen habe ich heute?';

  @override
  String get supportSuggestSlow => 'Meine Verbindung ist langsam';

  @override
  String get supportSuggestBusy => 'Ist es gerade ausgelastet?';

  @override
  String get supportSuggestPremium => 'Wie bekomme ich Premium?';

  @override
  String get supportWithTeam => 'Dieses Gespräch liegt jetzt bei unserem Team.';

  @override
  String get supportTryAgainSoon =>
      'Versuch es in ein paar Minuten noch einmal.';

  @override
  String supportDurationWholeHours(int hours) {
    return '$hours Std.';
  }

  @override
  String get supportUnreadReply => 'Neue Antwort';

  @override
  String get premiumTitle => 'Premium';

  @override
  String get premiumTileSubtitle => 'Unbegrenztes Datenvolumen ohne Tageslimit';

  @override
  String get premiumTileActive => 'Premium ist aktiv';

  @override
  String get premiumGetUnlimited => 'Unbegrenzt holen';

  @override
  String get premiumHeadline => 'Unbegrenztes Datenvolumen holen';

  @override
  String get premiumPitch =>
      'Premium hebt das Tageslimit auf. Du nutzt so viele Daten, wie du willst, bis es endet.';

  @override
  String get premiumActiveTitle => 'Premium ist aktiv';

  @override
  String premiumActiveUntil(String date) {
    return 'Unbegrenztes Datenvolumen bis $date';
  }

  @override
  String get premiumActiveNoDate => 'Unbegrenztes Datenvolumen';

  @override
  String get premiumRenews => 'Verlängert sich automatisch über Google Play';

  @override
  String get premiumPlayOtherDevices =>
      'Gilt über Google Play auch auf deinen anderen Geräten. Öffne dort einfach Fortiva.';

  @override
  String get premiumSourceKey => 'Mit einem Schlüssel aktiviert';

  @override
  String get premiumSourceGooglePlay => 'Über Google Play bezahlt';

  @override
  String get premiumSourceManual => 'Ein Geschenk vom Fortiva-Team';

  @override
  String get premiumSourceEvent => 'Ein Geschenk aus einer Aktion';

  @override
  String get premiumYourKey => 'Dein Schlüssel';

  @override
  String get premiumKeyHint =>
      'Bewahre diesen Schlüssel gut auf. Gib ihn auf einem anderen Handy ein, um Premium dorthin umzuziehen.';

  @override
  String premiumKeyHintDevices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count Geräten',
      one: '$count Gerät',
    );
    return 'Bewahre diesen Schlüssel gut auf. Er funktioniert auf $_temp0 gleichzeitig: Gib ihn auf jedem davon ein.';
  }

  @override
  String premiumKeyMoves(int count, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days Tagen',
      one: '$days Tag',
    );
    return 'Ein Schlüssel kann innerhalb von $_temp0 bis zu $count-mal auf ein anderes Handy umziehen.';
  }

  @override
  String get premiumKeyMovesNoNumber =>
      'Ein Schlüssel kann nur begrenzt oft auf ein anderes Handy umziehen.';

  @override
  String get premiumCopy => 'Kopieren';

  @override
  String get premiumCopied => 'Kopiert';

  @override
  String get premiumChoosePlan => 'Wähle einen Tarif';

  @override
  String premiumPlanDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days Tage unbegrenztes Datenvolumen',
      one: '$days Tag unbegrenztes Datenvolumen',
    );
    return '$_temp0';
  }

  @override
  String get premiumPlanNoDays => 'Unbegrenztes Datenvolumen';

  @override
  String get premiumBuy => 'Kaufen';

  @override
  String get premiumPlayUnavailable =>
      'Google Play ist gerade nicht verfügbar. Versuche es später noch einmal.';

  @override
  String get premiumPlayPending =>
      'Deine Zahlung ist bei Google Play noch ausstehend. Premium startet, sobald sie durch ist.';

  @override
  String get premiumPlayConfirming => 'Dein Kauf wird bestätigt...';

  @override
  String get premiumPlayRetrying =>
      'Deine Zahlung ist durch, aber wir konnten sie noch nicht bestätigen. Wir versuchen es weiter, du musst nicht noch einmal zahlen.';

  @override
  String get premiumPlayRefused =>
      'Wir konnten diesen Kauf nicht bestätigen. Falls dir Geld abgebucht wurde, wende dich an den Support.';

  @override
  String get premiumPlayNotAvailable =>
      'Premium ist auf diesem Handy gerade nicht verfügbar. Falls dir Geld abgebucht wurde, wende dich an den Support.';

  @override
  String get premiumNotAvailable =>
      'Premium ist auf diesem Handy gerade nicht verfügbar.';

  @override
  String get premiumPlayFailed =>
      'Der Kauf hat nicht geklappt. Versuche es noch einmal.';

  @override
  String get premiumNowOn =>
      'Premium ist aktiv. Viel Spaß mit unbegrenztem Datenvolumen.';

  @override
  String get premiumRestore => 'Käufe wiederherstellen';

  @override
  String get premiumRestoreDone =>
      'Dein Kauf ist auf diesem Handy wiederhergestellt.';

  @override
  String get premiumRestoreNone =>
      'Google Play hat keinen Kauf zum Wiederherstellen.';

  @override
  String get premiumRestoreFailed =>
      'Der Kauf konnte nicht wiederhergestellt werden. Versuche es später noch einmal.';

  @override
  String get premiumRestoreDevicesFull =>
      'Dieser Kauf ist schon auf so vielen Geräten aktiv, wie möglich ist. Schreib uns unter «Support», und wir helfen dir.';

  @override
  String premiumRenewsDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Wird alle $count Tage abgerechnet. Verlängert sich automatisch, bis du kündigst.',
      one:
          'Wird jeden Tag abgerechnet. Verlängert sich automatisch, bis du kündigst.',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Wird alle $count Wochen abgerechnet. Verlängert sich automatisch, bis du kündigst.',
      one:
          'Wird jede Woche abgerechnet. Verlängert sich automatisch, bis du kündigst.',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Wird alle $count Monate abgerechnet. Verlängert sich automatisch, bis du kündigst.',
      one:
          'Wird jeden Monat abgerechnet. Verlängert sich automatisch, bis du kündigst.',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Wird alle $count Jahre abgerechnet. Verlängert sich automatisch, bis du kündigst.',
      one:
          'Wird jedes Jahr abgerechnet. Verlängert sich automatisch, bis du kündigst.',
    );
    return '$_temp0';
  }

  @override
  String get premiumRenewsNoPeriod =>
      'Verlängert sich automatisch, bis du kündigst.';

  @override
  String get premiumOfferFree => 'Kostenlos';

  @override
  String premiumOfferFirstDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'für die ersten $count Tage',
      one: 'für den ersten Tag',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'für die ersten $count Wochen',
      one: 'für die erste Woche',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'für die ersten $count Monate',
      one: 'für den ersten Monat',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'für die ersten $count Jahre',
      one: 'für das erste Jahr',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferThen(String price) {
    return 'Danach $price.';
  }

  @override
  String premiumOfferSave(int percent) {
    return '$percent % sparen';
  }

  @override
  String premiumTermMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Monate',
      one: 'Monat',
    );
    return '$_temp0';
  }

  @override
  String premiumTermDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Tage',
      one: 'Tag',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferPercentOff(int percent) {
    return '$percent % Rabatt';
  }

  @override
  String premiumOfferEnds(String date) {
    return 'Angebot endet am $date';
  }

  @override
  String premiumCostsDays(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Premium kostet $price alle $count Tage.',
      one: 'Premium kostet $price pro Tag.',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsWeeks(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Premium kostet $price alle $count Wochen.',
      one: 'Premium kostet $price pro Woche.',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Premium kostet $price alle $count Monate.',
      one: 'Premium kostet $price pro Monat.',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsYears(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Premium kostet $price alle $count Jahre.',
      one: 'Premium kostet $price pro Jahr.',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Nur an den ersten $count Tagen',
      one: 'Nur am ersten Tag',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Nur in den ersten $count Wochen',
      one: 'Nur in der ersten Woche',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Nur in den ersten $count Monaten',
      one: 'Nur im ersten Monat',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Nur in den ersten $count Jahren',
      one: 'Nur im ersten Jahr',
    );
    return '$_temp0';
  }

  @override
  String premiumPerMonth(String price) {
    return '$price pro Monat';
  }

  @override
  String get premiumLowestPerMonth => 'Günstigster Monatspreis';

  @override
  String premiumLessThanMonthly(int percent) {
    return '$percent % günstiger als monatlich';
  }

  @override
  String premiumStepFirstDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Erste $count Tage',
      one: 'Erster Tag',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Erste $count Wochen',
      one: 'Erste Woche',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Erste $count Monate',
      one: 'Erster Monat',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Erste $count Jahre',
      one: 'Erstes Jahr',
    );
    return '$_temp0';
  }

  @override
  String premiumStepAfterMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Danach alle $count Monate',
      one: 'Danach jeden Monat',
    );
    return '$_temp0';
  }

  @override
  String premiumStepAfterYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Danach alle $count Jahre',
      one: 'Danach jedes Jahr',
    );
    return '$_temp0';
  }

  @override
  String get premiumStepUntilCancel => 'Bis du kündigst';

  @override
  String premiumBuyTerm(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count Monate für $price kaufen',
      one: '$count Monat für $price kaufen',
    );
    return '$_temp0';
  }

  @override
  String premiumBuyFor(String price) {
    return 'Für $price kaufen';
  }

  @override
  String get premiumBuyFreeTrial => 'Kostenlos testen';

  @override
  String premiumThenRenewsMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Danach $price alle $count Monate. Verlängert sich automatisch.',
      one: 'Danach $price pro Monat. Verlängert sich automatisch.',
    );
    return '$_temp0';
  }

  @override
  String premiumThenRenewsYears(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Danach $price alle $count Jahre. Verlängert sich automatisch.',
      one: 'Danach $price pro Jahr. Verlängert sich automatisch.',
    );
    return '$_temp0';
  }

  @override
  String premiumBarRenewsMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Verlängert sich alle $count Monate.',
      one: 'Verlängert sich jeden Monat.',
    );
    return '$_temp0';
  }

  @override
  String premiumBarRenewsYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Verlängert sich alle $count Jahre.',
      one: 'Verlängert sich jedes Jahr.',
    );
    return '$_temp0';
  }

  @override
  String get premiumCancelAnytime => 'Jederzeit in Google Play kündbar.';

  @override
  String get premiumLoadingPrices => 'Preise werden geladen';

  @override
  String get premiumPlayCancelNote =>
      'Du kannst jederzeit in Google Play kündigen. Premium bleibt bis zum Ende der bezahlten Zeit aktiv.';

  @override
  String get premiumManageSubscription => 'Abo verwalten oder kündigen';

  @override
  String get premiumCurrentPlan => 'Aktueller Tarif';

  @override
  String get premiumPlaySubscribed =>
      'Du hast bereits ein Google-Play-Abo. Verwalte oder kündige es in Google Play.';

  @override
  String get premiumChangeTitle => 'Tarif wechseln';

  @override
  String get premiumChangeNote =>
      'Google Play stellt dein Abo auf den gewählten Tarif um. Vor dem Bestätigen siehst du den Preis und ab wann er gilt.';

  @override
  String get premiumPlayChangeLater =>
      'Erledigt. Dein neuer Tarif beginnt, wenn sich dein aktueller verlängert.';

  @override
  String get premiumPlayChangeWaiting =>
      'Dein neuer Tarif beginnt, wenn sich dein aktueller verlängert.';

  @override
  String get premiumEnterCode => 'Code eingeben';

  @override
  String get premiumKeyChip => 'Premium-Schlüssel';

  @override
  String get premiumNeedsPlayVersion =>
      'Um über Google Play zu kaufen, brauchst du die Google-Play-Version von Fortiva.';

  @override
  String get premiumBuyOnWebsite => 'Auf der Website kaufen';

  @override
  String get premiumBuyOnWebsiteHint =>
      'Bezahl auf unserer Website, um einen Premium-Schlüssel zu bekommen, und gib ihn dann hier ein.';

  @override
  String get premiumOff => 'Premium ist gerade nicht im Verkauf.';

  @override
  String get premiumLoadFailed =>
      'Premium konnte nicht geladen werden. Prüfe deine Verbindung und versuche es erneut.';

  @override
  String get premiumRetry => 'Erneut versuchen';

  @override
  String get redeemTitle => 'Code eingeben';

  @override
  String get redeemSubtitle => 'Ein Premium-Schlüssel oder ein Geschenkcode';

  @override
  String get redeemHint => 'Code';

  @override
  String get redeemApply => 'Anwenden';

  @override
  String get redeemCancel => 'Abbrechen';

  @override
  String get redeemInvalid =>
      'Das sieht nicht wie ein Code aus. Prüfe ihn und versuche es erneut.';

  @override
  String get redeemUnknown =>
      'Diesen Code kennen wir nicht. Prüfe ihn und versuche es erneut.';

  @override
  String get redeemExpired => 'Dieser Code ist abgelaufen.';

  @override
  String get redeemRevoked => 'Dieser Code ist nicht mehr gültig.';

  @override
  String get redeemMovedTooOften =>
      'Dieser Schlüssel ist zuletzt zu oft zwischen Handys umgezogen. Versuche es später noch einmal.';

  @override
  String get redeemDevicesFull =>
      'Dieser Schlüssel ist schon auf allen Geräten, für die er gilt. Ist eines davon verloren oder ersetzt, schreib uns unter «Support», und wir geben seinen Platz frei.';

  @override
  String get redeemExhausted => 'Dieser Code ist aufgebraucht.';

  @override
  String get redeemAlreadyUsed => 'Dieses Handy hat diesen Code schon benutzt.';

  @override
  String get redeemUnmetered =>
      'Dieses Handy hat schon unbegrenztes Datenvolumen und braucht diesen Code nicht.';

  @override
  String get redeemRateLimited =>
      'Zu viele Versuche. Warte kurz und versuche es erneut.';

  @override
  String get redeemUnavailable =>
      'Das ist gerade nicht verfügbar. Versuche es später noch einmal.';

  @override
  String get redeemNetwork =>
      'Der Server ist nicht erreichbar. Prüfe deine Verbindung und versuche es erneut.';

  @override
  String get redeemFailed =>
      'Dieser Code hat nicht funktioniert. Prüfe ihn und versuche es erneut.';

  @override
  String get redeemMoved => 'Premium ist auf dieses Handy umgezogen.';

  @override
  String redeemPromo(String amount) {
    return 'Code angenommen. $amount zusätzliches Datenvolumen hinzugefügt.';
  }

  @override
  String get redeemPromoNoAmount =>
      'Code angenommen. Zusätzliches Datenvolumen hinzugefügt.';

  @override
  String get tvScanTitle => 'Auf dem Handy öffnen';

  @override
  String get tvScanBody => 'Richte die Kamera deines Handys auf diesen Code.';

  @override
  String get refresh => 'Aktualisieren';

  @override
  String get premiumNotNow => 'Nicht jetzt';

  @override
  String get premiumLimitSheetTitle =>
      'Das heutige Datenvolumen ist aufgebraucht';

  @override
  String get premiumLimitWait => 'Warten, bis es zurückgesetzt wird';

  @override
  String get premiumLimitInvite => 'Freunde einladen für mehr Datenvolumen';

  @override
  String premiumLimitInviteNext(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days verschiedenen Tagen',
      one: '$days Tag',
    );
    return 'Dein nächster Freund bringt dir $amount pro Tag, sobald er Fortiva an $_temp0 genutzt hat. Für heute kommt dadurch nichts dazu.';
  }

  @override
  String premiumLimitInviteNextNoDays(String amount) {
    return 'Dein nächster Freund bringt dir $amount pro Tag, sobald er Fortiva eine Weile genutzt hat. Für heute kommt dadurch nichts dazu.';
  }

  @override
  String get premiumLimitInviteNoAmount =>
      'Freunde, die du einlädst, erweitern dein tägliches Datenvolumen, sobald sie anfangen, Fortiva zu nutzen. Für heute kommt dadurch nichts dazu.';

  @override
  String get premiumLimitInvitesFull =>
      'Deine Einladungen bringen schon so viele Daten, wie sie können.';

  @override
  String get premiumLimitSeeInvites => 'Deine Einladungen ansehen';

  @override
  String get premiumLimitShareAgain => 'Mit einem weiteren Freund teilen';

  @override
  String get premiumLimitHaveKey => 'Ich habe einen Premium-Schlüssel';

  @override
  String get premiumNoDailyLimit => 'Premium hat kein Tageslimit.';

  @override
  String get premiumCalmTitle => 'Kein Tageslimit mehr?';

  @override
  String get premiumCalmBody =>
      'Mit Premium hast du unbegrenztes Datenvolumen. Dein kostenloser Tarif bleibt, wie er ist.';

  @override
  String get premiumNextStepTitle => 'Der nächste Schritt ist Premium';

  @override
  String get premiumNextStepBody =>
      'Du hast schon das meiste kostenlose Datenvolumen. Premium hat kein Tageslimit.';

  @override
  String get premiumLockedTag => 'Premium';

  @override
  String premiumLockedTitle(String place) {
    return '$place mit Premium freischalten';
  }

  @override
  String get premiumLockedBody =>
      'Dieser Standort ist für Premium. Deine kostenlosen Server bleiben gleich.';

  @override
  String get premiumHeadlineLimit => 'Kein Tageslimit';

  @override
  String premiumHeadlineLocked(String place) {
    return '$place mit Premium freischalten';
  }

  @override
  String get premiumFreeStays =>
      'Der kostenlose Tarif funktioniert auch ohne Premium weiter.';

  @override
  String premiumEndsOn(String date) {
    return 'Premium endet am $date';
  }

  @override
  String get premiumRenewBody =>
      'Verlängere, um unbegrenztes Datenvolumen zu behalten. Die Verlängerung wird an dein aktuelles Enddatum angehängt.';

  @override
  String premiumEndedOn(String date) {
    return 'Premium ist am $date abgelaufen. Dein kostenloser Tarif gilt wieder.';
  }

  @override
  String get premiumRenew => 'Verlängern';

  @override
  String get noticeChannelName => 'Nachrichten von Fortiva';

  @override
  String get noticeChannelDescription =>
      'Neuigkeiten und Nachrichten vom Fortiva-Team';

  @override
  String get noticesSettingTitle => 'Benachrichtigungen';

  @override
  String get noticesSettingOn =>
      'An. Nachrichten vom Fortiva-Team können dich auch erreichen, wenn die App geschlossen ist.';

  @override
  String get noticesSettingOff =>
      'Aus. Schalte sie ein, um Nachrichten vom Fortiva-Team auch bei geschlossener App zu bekommen.';

  @override
  String get noticesOffCard =>
      'Schalte Benachrichtigungen ein, um Nachrichten vom Fortiva-Team auch bei geschlossener App zu bekommen.';

  @override
  String get noticesTurnOn => 'Einschalten';

  @override
  String get backgroundCard =>
      'Dein Handy hält Nachrichten vom Fortiva-Team vielleicht zurück, solange die App geschlossen ist. Erlaube Fortiva, im Hintergrund zu laufen, damit sie dich erreichen.';

  @override
  String get backgroundHint =>
      'Wähle auf dem nächsten Bildschirm Fortiva (falls es fehlt, lass dir alle Apps anzeigen). Stelle dann die Akkunutzung auf Uneingeschränkt oder erlaube, dass es automatisch startet und im Hintergrund läuft.';

  @override
  String get backgroundAllow => 'Erlauben';

  @override
  String get backgroundNotNow => 'Nicht jetzt';

  @override
  String get backgroundSettingTitle => 'Nachrichten bei geschlossener App';

  @override
  String get backgroundSettingSubtitle =>
      'Erlaube Fortiva, im Hintergrund zu laufen, damit Nachrichten dich auch bei geschlossener App erreichen.';

  @override
  String get backgroundCardData =>
      'Der Datensparmodus deines Handys hält Nachrichten vom Fortiva-Team vielleicht zurück, solange die App geschlossen ist.';

  @override
  String get backgroundHintData =>
      'Schalte auf dem nächsten Bildschirm Uneingeschränkte Datennutzung ein.';

  @override
  String get apnGuideTitle => 'Stabilere Verbindung mit dieser SIM';

  @override
  String get apnGuideBody =>
      'Dein Handy nutzt auf dieser SIM kein IPv6. Wenn du es einschaltest, bleibt Fortiva besser verbunden.';

  @override
  String get apnGuideShowMe => 'Zeig mir, wie';

  @override
  String get apnGuideNotNow => 'Nicht jetzt';

  @override
  String get apnGuideSheetTitle => 'IPv6 für diese SIM einschalten';

  @override
  String apnGuideStepOpen(String button) {
    return 'Tippe auf \"$button\" (oder gehe zu Einstellungen > Verbindungen > Mobile Netzwerke > Zugangspunkte).';
  }

  @override
  String apnGuideStepAccessPoint(String apn) {
    return 'Tippe auf den verwendeten Zugangspunkt ($apn).';
  }

  @override
  String get apnGuideStepAccessPointAny =>
      'Tippe auf den verwendeten Zugangspunkt.';

  @override
  String get apnGuideStepProtocol =>
      'Tippe auf \"APN-Protokoll\" und wähle \"IPv4/IPv6\".';

  @override
  String get apnGuideStepSave =>
      'Speichere (bei Samsung: Drei-Punkte-Menü, dann \"Speichern\").';

  @override
  String get apnGuideStepRestart => 'Schalte mobile Daten aus und wieder ein.';

  @override
  String get apnGuideUndo =>
      'Wenn mobile Daten nicht mehr funktionieren, stelle das APN-Protokoll wieder auf IPv4.';

  @override
  String get apnGuideOpenSettings => 'APN-Einstellungen öffnen';

  @override
  String get homeStallSearching =>
      'Die Verbindung funktioniert nicht mehr. Ein anderer Weg wird gesucht.';

  @override
  String get homeStalled => 'Verbunden, aber es kommen keine Daten durch';

  @override
  String get peerShareTitle => 'Freunden beim Verbinden helfen';

  @override
  String get peerShareSubtitle =>
      'Gib weiter, was Fortiva auf dem Handy deines Freundes braucht';

  @override
  String get peerShareBody =>
      'Wenn sich Fortiva bei deinem Freund nicht verbinden kann, holt sich sein Handy das Nötige von deinem. Das geht auch ohne Internet.';

  @override
  String peerShareSteps(String action) {
    return 'Öffne auf seinem Handy in Fortiva die Einstellungen und tippe auf \"$action\". Zeig ihm dann diese Codes nacheinander oder schick ihm alles zusammen.';
  }

  @override
  String get peerShareLoading => 'Neueste Kopie wird geladen';

  @override
  String get peerShareNothing =>
      'Auf diesem Handy gibt es gerade nichts Aktuelles zum Weitergeben. Versuche es später noch einmal.';

  @override
  String peerShareCodeOf(int current, int total) {
    return 'Code $current von $total';
  }

  @override
  String get peerSharePrevious => 'Zurück';

  @override
  String get peerShareNext => 'Weiter';

  @override
  String get peerShareCopy => 'Kopieren';

  @override
  String get peerShareSend => 'Senden';

  @override
  String get peerShareCopied =>
      'Kopiert. Füge es in den Chat mit deinem Freund ein.';

  @override
  String get peerReceiveTitle => 'Hilfe von Freunden holen';

  @override
  String get peerReceiveSubtitle => 'Wenn sonst keine Verbindung klappt';

  @override
  String peerReceiveBody(String action) {
    return 'Bitte jemanden aus deinem Freundeskreis, bei dem sich Fortiva verbinden kann, die Einstellungen in Fortiva zu öffnen und auf \"$action\" zu tippen. Hol dir dann auf einem dieser Wege das Nötige von seinem Handy.';
  }

  @override
  String peerReceiveBodyIos(String action, String copy) {
    return 'Bitte jemanden aus deinem Freundeskreis, der Fortiva auf Android oder einem Computer hat, die Einstellungen in Fortiva zu öffnen und auf \"$action\" zu tippen. Bitte die Person dann, auf \"$copy\" zu tippen und dir den Text in einer Nachricht zu schicken, und füge ihn hier ein, sobald er ankommt.';
  }

  @override
  String get peerReceivePhotograph => 'Codes deines Freundes fotografieren';

  @override
  String get peerReceivePhotographNext => 'Nächsten Code fotografieren';

  @override
  String peerReceiveProgress(int have, int total) {
    return '$have von $total Codes erkannt';
  }

  @override
  String get peerReceiveFile => 'Datei von deinem Freund öffnen';

  @override
  String get peerReceivePaste => 'Einfügen, was dein Freund geschickt hat';

  @override
  String get peerReceiveNoCode =>
      'Auf diesem Foto ist kein Code zu finden. Halte das Handy näher heran, sodass der ganze Code zu sehen ist.';

  @override
  String get peerReceiveRefused =>
      'Damit kann Fortiva nichts anfangen. Bitte deinen Freund, es erneut zu senden.';

  @override
  String get peerReceiveNotNewer =>
      'Das hast du schon, oder sogar etwas Neueres. Versuche noch einmal, dich zu verbinden, oder frag jemand anderen aus deinem Freundeskreis.';

  @override
  String get peerReceiveTaken => 'Fertig. Tippe jetzt auf Verbinden.';

  @override
  String get peerReceiveUnavailable =>
      'Das geht auf diesem Handy nicht. Versuch es anders.';

  @override
  String get peerReceiveNothingToPaste =>
      'Noch nichts kopiert. Kopiere, was dein Freund geschickt hat, und tippe dann erneut hier.';

  @override
  String get peerOfferBody =>
      'Immer noch keine Verbindung? Freunde, bei denen Fortiva funktioniert, können dir von ihrem Handy aus helfen.';

  @override
  String get peerOfferBodyIos =>
      'Immer noch keine Verbindung? Freunde, die Fortiva auf Android oder einem Computer haben, können dir helfen.';

  @override
  String get peerReceiveAgain =>
      'Diesen Code hast du schon. Bitte deinen Freund, dir den nächsten zu zeigen.';

  @override
  String get peerReceivePasteNotOurs =>
      'Was du kopiert hast, stammt nicht aus Fortiva. Kopiere die ganze Nachricht deines Freundes und versuche es dann noch einmal.';

  @override
  String peerReceiveNoPhoto(String action) {
    return 'Die Kamera hat das Foto nicht zurückgegeben. Mach das Foto mit der Kamera-App und tippe dann auf \"$action\".';
  }

  @override
  String get peerReceiveFileHint =>
      'Dateien aus Messengern musst du eventuell zuerst unter Downloads speichern.';

  @override
  String get homeTryingBackup =>
      'Keine andere Verbindung hat geklappt. Wir versuchen jetzt ein Ersatznetzwerk.';

  @override
  String get homeConnectedBackup => 'Über ein Ersatznetzwerk verbunden';

  @override
  String get backupNetwork => 'ERSATZNETZWERK';

  @override
  String get backupNetworkTitle => 'Ersatznetzwerk';

  @override
  String get backupNetworkCaption =>
      'Wird genutzt, wenn sonst nichts verbindet. Es kann langsamer sein als unsere Server.';

  @override
  String get backupNetworkPlace => 'Standort wird automatisch gewählt';

  @override
  String get speedTestStart => 'Test starten';

  @override
  String get speedTestAgain => 'Erneut testen';

  @override
  String get speedTestRunning => 'Test läuft';

  @override
  String get speedTestIdle =>
      'Sieh nach, wie schnell deine Verbindung gerade ist.';

  @override
  String get speedTestPhasePing => 'Antwortzeit wird geprüft';

  @override
  String get speedTestPhaseDownload => 'Download-Geschwindigkeit wird gemessen';

  @override
  String get speedTestPhaseUpload => 'Upload-Geschwindigkeit wird gemessen';

  @override
  String get speedTestDone => 'Test abgeschlossen';

  @override
  String get speedTestFailed =>
      'Der Test wurde nicht abgeschlossen. Prüfe deine Internetverbindung und versuche es erneut.';

  @override
  String get speedTestUnit => 'Mbit/s';

  @override
  String get ipAddressLabel => 'IP-Adresse';

  @override
  String get ipCopied => 'Adresse kopiert';

  @override
  String get ipLocation => 'Standort';

  @override
  String get ipProvider => 'Internetanbieter';

  @override
  String get ipOrganization => 'Organisation';

  @override
  String get ipTimeZone => 'Zeitzone';

  @override
  String get ipCoordinates => 'Koordinaten';

  @override
  String get ipCheckFailed => 'Deine Adresse konnte nicht geprüft werden';

  @override
  String get historyAverage => 'Durchschnitt';

  @override
  String get historyRecentDays => 'Die letzten Tage';

  @override
  String yesterdayAt(String time) {
    return 'Gestern um $time';
  }

  @override
  String dateAt(String date, String time) {
    return '$date um $time';
  }

  @override
  String durationSeconds(int seconds) {
    return '$seconds Sek.';
  }

  @override
  String get stageOwn => 'Fortiva-Server';

  @override
  String get stageCommunity => 'Community-Server';

  @override
  String get stageCommunityIos => 'Fortiva-Server (geteilt)';

  @override
  String stageProgress(int n, int total) {
    return 'Schritt $n von $total';
  }

  @override
  String get stageTryingOwn => 'Fortiva-Server werden versucht';

  @override
  String get stageTryingCommunity => 'Community-Server werden versucht';

  @override
  String get stageTryingCommunityIos =>
      'Geteilte Fortiva-Server werden versucht';

  @override
  String get stageOwnFailedTryingCommunity =>
      'Die Fortiva-Server haben sich hier nicht verbunden. Jetzt werden Community-Server versucht.';

  @override
  String get stageOwnFailedTryingCommunityIos =>
      'Deine Server haben sich hier nicht verbunden. Jetzt werden geteilte Fortiva-Server versucht.';

  @override
  String stageLastWorked(String server) {
    return 'Zuletzt funktionierender Server: $server';
  }

  @override
  String stageTriedBlocked(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count Wege versucht, hier blockiert',
      one: '$count Weg versucht, hier blockiert',
    );
    return '$_temp0';
  }

  @override
  String stageTriedFailed(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count Wege versucht, keine Verbindung',
      one: '$count Weg versucht, keine Verbindung',
    );
    return '$_temp0';
  }

  @override
  String get stageNotConnected => 'Keine Verbindung';

  @override
  String get stageConnected => 'Hier verbunden';

  @override
  String get stageSkipped => 'Diesmal übersprungen';

  @override
  String stageMoreToCheck(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Noch $count Wege zu prüfen',
      one: 'Noch $count Weg zu prüfen',
    );
    return '$_temp0';
  }

  @override
  String stageNextTry(String stage, String time) {
    return 'Nächster Versuch in $time, beginnt mit $stage';
  }

  @override
  String get searchSlowHint =>
      'Das kann ein, zwei Minuten dauern. Tippe auf den Knopf, um die Suche zu beenden.';

  @override
  String get searchStopped => 'Suche beendet';

  @override
  String get homeConnectedCommunity => 'Über einen Community-Server verbunden';

  @override
  String get stageGettingServers => 'Deine Server werden abgerufen';

  @override
  String stageNextTryStarting(String stage) {
    return 'Nächster Versuch beginnt jetzt mit $stage';
  }

  @override
  String get vpnPermissionDenied =>
      'Android hat kein OK für die VPN-Verbindung bekommen. Versuche es erneut und wähle OK, wenn Android fragt.';

  @override
  String vpnPermissionBlockedBy(String app) {
    return '$app ist als \"Durchgehend aktives VPN\" eingestellt, deshalb lässt Android kein anderes VPN starten. Öffne die VPN-Einstellungen, schalte \"Durchgehend aktives VPN\" für $app aus und versuche es erneut.';
  }

  @override
  String get vpnPermissionBlocked =>
      'Android hat die Anfrage zur VPN-Berechtigung geschlossen. Wenn eine andere VPN-App als \"Durchgehend aktives VPN\" eingestellt ist, schalte das in den VPN-Einstellungen aus und versuche es erneut.';

  @override
  String get vpnPermissionUnavailable =>
      'Dieses Gerät hat die Anfrage zur VPN-Berechtigung nicht angezeigt. Wenn eine andere VPN-App als \"Durchgehend aktives VPN\" eingestellt ist, schalte das aus. Manche TV-Boxen erlauben gar keine VPN-Apps.';

  @override
  String get vpnPermissionGrantedNoLink =>
      'Android hat die VPN-Verbindung erlaubt. Versuche es erneut, um dich zu verbinden.';

  @override
  String get vpnPermissionTryAgain => 'Erneut versuchen';

  @override
  String get trayOpen => 'Fortiva VPN öffnen';

  @override
  String get trayQuit => 'Fortiva VPN beenden';

  @override
  String get trayStillRunning =>
      'Fortiva VPN läuft weiter. Über das Symbol können Sie es öffnen, die Verbindung trennen oder es beenden.';

  @override
  String get eventGiftTitle => 'Ein Geschenk für dich';

  @override
  String eventGiftBody(String amount, String date) {
    return 'Hol dir bis $date jeden Tag $amount zusätzliches Datenvolumen.';
  }

  @override
  String get eventGiftButton => 'Geschenk holen';

  @override
  String eventGiftAdded(String amount, String date) {
    return 'Geschenk hinzugefügt: $amount zusätzliches Datenvolumen pro Tag bis $date.';
  }

  @override
  String get eventGiftWaiting => 'Dein Geschenk wartet';

  @override
  String get eventGiftGetIt => 'Holen';

  @override
  String get eventGiftTryAgain =>
      'Das Geschenk wurde nicht hinzugefügt. Versuche es erneut.';

  @override
  String get eventGiftClose => 'Schließen';

  @override
  String eventGiftQuotaPart(String amount) {
    return 'Inklusive $amount Geschenk pro Tag';
  }

  @override
  String eventGiftDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days Tage',
      one: '$days Tag',
    );
    return '$_temp0';
  }

  @override
  String eventGiftPremiumBody(String days, String date) {
    return 'Hol dir $days Premium. Das Geschenk beginnt, wenn dein aktuelles Premium endet. Du kannst es bis $date holen.';
  }

  @override
  String eventGiftPremiumAdded(String days) {
    return 'Geschenk hinzugefügt: $days Premium.';
  }

  @override
  String eventGiftPremiumUntil(String date) {
    return 'Dein Premium läuft jetzt bis $date.';
  }

  @override
  String codeTermsTitle(String code) {
    return 'Code $code';
  }

  @override
  String codeGiftLine(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$amount mehr Daten pro Tag, für $days Tage',
      one: '$amount mehr Daten pro Tag, für 1 Tag',
    );
    return '$_temp0';
  }

  @override
  String codeGiftDaily(String amount) {
    return '$amount mehr Daten pro Tag';
  }

  @override
  String codeDiscountLine(int percent) {
    return '$percent % Rabatt auf Premium';
  }

  @override
  String codeDiscountMonths(int percent, int months) {
    String _temp0 = intl.Intl.pluralLogic(
      months,
      locale: localeName,
      other: '$percent % Rabatt auf Premium in den ersten $months Monaten',
      one: '$percent % Rabatt auf Premium im ersten Monat',
    );
    return '$_temp0';
  }

  @override
  String codeBuyBy(String date) {
    return 'Kaufe Premium bis $date, um den Rabatt zu erhalten.';
  }

  @override
  String get codeNewSubscribers => 'Nur wenn du noch nie Premium hattest.';

  @override
  String get codeNothingHere =>
      'Dieser Code bringt auf diesem Gerät nichts extra. Mit der Eingabe unterstützt du seinen Creator.';

  @override
  String codeUntil(String date) {
    return 'Du kannst diesen Code bis $date eingeben.';
  }

  @override
  String codeTermsChange(String date) {
    return 'Seine Bedingungen ändern sich am $date.';
  }

  @override
  String get codeEnded => 'Dieser Code ist abgelaufen.';

  @override
  String get codePaused =>
      'Dieser Code ist pausiert. Versuche es später erneut.';

  @override
  String get codeNotStarted => 'Dieser Code gilt noch nicht.';

  @override
  String get codeAlreadyUsed => 'Dieses Gerät nutzt diesen Code bereits.';

  @override
  String get codeOneOnly =>
      'Dieses Gerät nutzt bereits den Code eines anderen Creators.';

  @override
  String get codeNotEligible => 'Dieser Code gilt nur für neue Fortiva-Nutzer.';

  @override
  String get codeApplied => 'Code angewendet.';

  @override
  String codeAppliedGift(String amount, String date) {
    return 'Code angewendet. $amount mehr Daten pro Tag bis $date.';
  }

  @override
  String codeAppliedDiscount(int percent, String date) {
    return 'Code angewendet. $percent % Rabatt auf Premium bis $date.';
  }

  @override
  String get creatorCodeEnter => 'Code eines Creators eingeben';

  @override
  String get creatorCodeLine => 'Ein Code aus einem Video oder Beitrag';

  @override
  String yourCodeTitle(String code) {
    return 'Dein Code: $code';
  }

  @override
  String yourCodeGift(String amount, String date) {
    return '$amount mehr Daten pro Tag bis $date';
  }

  @override
  String yourCodeDiscount(int percent, String date) {
    return '$percent % Rabatt auf Premium bis $date';
  }

  @override
  String get yourCodeSupports => 'Du unterstützt den Creator dieses Codes.';

  @override
  String get codeOfferLine => 'Preis mit dem Code deines Creators.';

  @override
  String codeOfferNextMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Danach $price pro Monat für $count weitere Monate.',
      one: 'Danach $price für 1 weiteren Monat.',
    );
    return '$_temp0';
  }

  @override
  String get codeOfferNotHere =>
      'Der Preis mit dem Code deines Creators ist hier nicht verfügbar. Das ist der normale Preis.';

  @override
  String get codeOfferNotHereDiscount =>
      'Der Preis mit dem Code deines Creators ist hier nicht verfügbar.';
}
