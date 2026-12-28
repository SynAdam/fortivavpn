// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class SEs extends S {
  SEs([String locale = 'es']) : super(locale);

  @override
  String get appTitle => 'Fortiva VPN';

  @override
  String get statusDisconnected => 'No conectado';

  @override
  String get statusConnecting => 'Conectando';

  @override
  String get statusConnected => 'Conectado';

  @override
  String get statusDisconnecting => 'Finalizando...';

  @override
  String get statusError => 'Falló';

  @override
  String get statusVerifying => 'Verificando...';

  @override
  String get disconnect => 'Finalizar';

  @override
  String get connectBtn => 'Conectar';

  @override
  String get disconnectBtn => 'Desconectar';

  @override
  String get pleaseWait => 'ESPERA UN MOMENTO';

  @override
  String get locationLabel => 'Ubicación';

  @override
  String get selectServer => 'Elige una ubicación';

  @override
  String get serverLocation => 'Ubicación';

  @override
  String placeCityCountry(String city, String country) {
    return '$city, $country';
  }

  @override
  String get searchServers => 'Buscar servidores';

  @override
  String get locationsTitle => 'Ubicaciones';

  @override
  String get sortLatency => 'Ordenar: Latencia';

  @override
  String get sortAZ => 'Ordenar: A-Z';

  @override
  String get sortedByLatency => 'Ordenado por latencia';

  @override
  String get sortedAZ => 'Ordenado de A a Z';

  @override
  String get pingAll => 'Probar todos';

  @override
  String get pinging => 'Haciendo ping...';

  @override
  String get ping => 'Ping';

  @override
  String get stop => 'Detener';

  @override
  String get fastestServer => 'Más rápido';

  @override
  String get timeout => 'sin respuesta';

  @override
  String get tabCommunity => 'Comunidad';

  @override
  String get tabFree => 'Gratis';

  @override
  String get tabPremium => 'Premium';

  @override
  String get noCommunityServers => 'Aún no hay servidores de la comunidad';

  @override
  String get communityLoadFailed => 'No se pudo cargar esta lista';

  @override
  String get communityRetry => 'Intentar de nuevo';

  @override
  String get officialTabExplainer =>
      'Operados por Fortiva y mantenidos en línea por nosotros. Los comparten todos los que usan la app. Empieza aquí.';

  @override
  String get communityTabExplainer =>
      'Servidores públicos que comparten otras personas. Pueden estar perfectamente bien, pero Fortiva no los gestiona. La velocidad y la disponibilidad varían.';

  @override
  String get noFreeServers => 'Aún no hay servidores gratis';

  @override
  String get noPremiumServers => 'Aún no hay servidores Premium';

  @override
  String noResultsFor(String query) {
    return 'Sin resultados para «$query»';
  }

  @override
  String get proBadge => 'PREMIUM';

  @override
  String get freeBadge => 'GRATIS';

  @override
  String get settings => 'Configuración';

  @override
  String get connection => 'Red';

  @override
  String get dnsConfiguration => 'DNS';

  @override
  String get customDns => 'Usar tus propios servidores DNS';

  @override
  String get blockAdultTitle => 'Bloquear contenido para adultos';

  @override
  String get blockAdultSubtitle =>
      'Los sitios para adultos conocidos no se abren mientras Fortiva está conectada. Al cambiar esta opción, Fortiva se reconecta.';

  @override
  String get directCountryTitle => 'Sitios de un país sin VPN';

  @override
  String get directCountrySubtitle =>
      'Los sitios y las direcciones del país que elijas se abren directamente, no a través de Fortiva. Cargan más rápido, funcionan los sitios que rechazan visitas desde el extranjero y no gastan tus datos diarios. Tu proveedor de internet puede ver estas visitas. Todo lo demás sigue en Fortiva.';

  @override
  String get directCountryOff => 'Desactivado';

  @override
  String get directCountryOffDetail => 'Todo pasa por Fortiva';

  @override
  String get directCountryPickTitle => 'Elige un país';

  @override
  String get directCountrySearch => 'Buscar país';

  @override
  String get directCountryDeviceRegion => 'Región de este dispositivo';

  @override
  String get directCountryNoMatch => 'Ningún país coincide';

  @override
  String get about => 'Acerca de';

  @override
  String get privacyPolicy => 'Política de privacidad';

  @override
  String get contactUs => 'Contáctanos';

  @override
  String get rateOnGooglePlay => 'Califica Fortiva en Google Play';

  @override
  String get website => 'Sitio web';

  @override
  String get copyright => '© 2026 Fortiva';

  @override
  String get version => 'Versión';

  @override
  String get language => 'Idioma';

  @override
  String get languageSubtitle => 'Idioma de la interfaz';

  @override
  String get whatIsDns => '¿Qué es el DNS?';

  @override
  String get dnsExplanation =>
      'El DNS convierte los nombres de los sitios web en direcciones a las que tu dispositivo puede llegar. Usar otro DNS puede hacer que los sitios carguen más rápido y ayudarte a entrar a sitios que tu proveedor bloquea.';

  @override
  String get configuration => 'Configuración';

  @override
  String get primaryDns => 'DNS primario';

  @override
  String get primaryDnsHint => 'Predeterminado: 1.1.1.1';

  @override
  String get secondaryDns => 'DNS secundario (opcional)';

  @override
  String get secondaryDnsHint => 'Predeterminado: 8.8.8.8';

  @override
  String get saveConfiguration => 'Guardar';

  @override
  String get dnsSaved => 'Configuración de DNS guardada';

  @override
  String get invalidPrimaryDns => 'Esa dirección de DNS primario no es válida';

  @override
  String get invalidSecondaryDns =>
      'Esa dirección de DNS secundario no es válida';

  @override
  String get statistics => 'Historial';

  @override
  String get overview => 'RESUMEN';

  @override
  String get connectionsLabel => 'Sesiones';

  @override
  String get totalTime => 'Tiempo conectado';

  @override
  String get dataUsage => 'Datos usados';

  @override
  String get uploaded => 'Subidos';

  @override
  String get downloaded => 'Descargados';

  @override
  String get total => 'En total';

  @override
  String lastUpdated(String date) {
    return 'Última actualización: $date';
  }

  @override
  String today(String time) {
    return 'Hoy a las $time';
  }

  @override
  String get yesterday => 'Ayer';

  @override
  String daysAgo(int count) {
    return 'Hace $count días';
  }

  @override
  String get noDataYet => 'Sin datos de sesiones';

  @override
  String get connectToStart => 'Conéctate para empezar el registro';

  @override
  String get errorConnectionFailed => 'No se pudo conectar';

  @override
  String get errorServerNotWorking =>
      'Esta ubicación no funciona. Prueba otra.';

  @override
  String get errorServerNotForwarding =>
      'Esta ubicación no está pasando tráfico. Prueba otra.';

  @override
  String get errorUnexpected => 'Error inesperado';

  @override
  String get errorDisconnectionFailed => 'No se pudo desconectar';

  @override
  String get errorFailedToRegister => 'No se pudo registrar el dispositivo';

  @override
  String get ipInformation => 'Ver mi IP';

  @override
  String get connectionAnalytics => 'Historial';

  @override
  String get recentSessions => 'Conexiones recientes';

  @override
  String get speedTest => 'Prueba de velocidad';

  @override
  String get startTest => 'EJECUTAR DIAGNÓSTICO';

  @override
  String get download => 'Descarga';

  @override
  String get upload => 'Subida';

  @override
  String get testingViaVpn => 'Probando a través del túnel';

  @override
  String get testingDirect => 'Probando la conexión directa';

  @override
  String get splitTunneling => 'Configuración de rutas';

  @override
  String get splitTunnelingDescription =>
      'Elige qué categorías de apps evitan el túnel. Las apps excluidas usan tu conexión de red directa.';

  @override
  String get enableSplitTunneling => 'Activar división de rutas';

  @override
  String get splitTunnelActive => 'Las apps seleccionadas evitan el túnel';

  @override
  String get splitTunnelInactive => 'Todo el tráfico pasa por el túnel';

  @override
  String get bypassVpnFor => 'Evitar el túnel para';

  @override
  String get tools => 'Diagnóstico';

  @override
  String get settingsGeneral => 'Generales';

  @override
  String get shareDiagnosticsTitle => 'Compartir diagnósticos de conexión';

  @override
  String get shareDiagnosticsBody =>
      'Envía informes de conexión, tu operador y tu país, el modelo del teléfono, la versión de Android, dónde encontraste la app según Google Play, si viste o tocaste nuestros mensajes, nuestras ofertas de Premium y nuestra tarjeta de invitación, cuándo la app pidió una valoración a Google Play, si Google Play vende Premium en tu teléfono y qué pasó cuando intentaste comprarlo. Mientras esté activado, la app también prueba servidores en segundo plano, incluidos servidores públicos que comparten otras personas. Si lo desactivas, se detienen estas pruebas. Nunca vemos las páginas que abres ni lo que envías.';

  @override
  String get shareDiagnosticsBodyIos =>
      'Envía informes de conexión, tu país, el modelo del dispositivo, la versión del sistema y si viste o tocaste nuestros mensajes y nuestra tarjeta de invitación. Mientras esté activado, la app también prueba servidores en segundo plano. Si lo desactivas, se detienen estas pruebas. Nunca vemos las páginas que abres ni lo que envías.';

  @override
  String get shareDiagnosticsBodyDesktop =>
      'Envía informes de conexión, tu país y si viste o hiciste clic en nuestros mensajes, nuestras ofertas de Premium y nuestra tarjeta de invitación. Mientras esté activado, la app también prueba servidores en segundo plano, incluidos servidores públicos que comparten otras personas. Si lo desactivas, se detienen estas pruebas. Nunca vemos las páginas que abres ni lo que envías.';

  @override
  String get firstRunDataTitle => 'Tu privacidad';

  @override
  String get firstRunDataIntro => 'Para que el servicio funcione, recopilamos:';

  @override
  String get firstRunDataDevice =>
      'Un identificador de este dispositivo, y la versión de la app';

  @override
  String get firstRunDataPlace => 'Tu idioma y tu país';

  @override
  String get firstRunDataUsage => 'Cuántos datos usas, para tus datos diarios';

  @override
  String get firstRunDataTyped =>
      'Lo que escribes a soporte, y los códigos que introduces';

  @override
  String get firstRunDataPurchases =>
      'Las compras de Premium que haces en la app';

  @override
  String get firstRunDataDiagnosticsOn =>
      'Activado de forma predeterminada. Puedes desactivarlo cuando quieras en Configuración.';

  @override
  String get firstRunDataContinue => 'Continuar';

  @override
  String firstRunDataTerms(String terms) {
    return 'Al continuar, aceptas los $terms';
  }

  @override
  String get firstRunDataTermsLink => 'Términos de servicio';

  @override
  String get security => 'Cumplimiento';

  @override
  String get privacyDashboard => 'Análisis del punto de conexión';

  @override
  String get privacyDashboardSubtitle => 'Tu dirección IP y su ubicación';

  @override
  String get connectionAnalyticsSubtitle => 'Historial de sesiones y reportes';

  @override
  String get speedTestSubtitle => 'Medición de rendimiento';

  @override
  String get splitTunnelingSubtitle => 'Configurar políticas de rutas';

  @override
  String get splashTagline => 'Acceso privado, estés donde estés';

  @override
  String get openSourceLicence => 'Licencia de código abierto';

  @override
  String get sourceOfferTitle => 'Licencia de código abierto';

  @override
  String get sourceOfferBody =>
      'Fortiva VPN es software libre bajo la GNU General Public License v3. Se basa en Xray-core y otros proyectos de código abierto.\n\nTienes derecho al código fuente completo de la versión que tienes instalada. Para solicitarlo, escribe a admin@fortivavpn.com indicando la versión de tu app. Esta oferta es válida durante tres años a partir de la fecha en que recibiste esta versión.';

  @override
  String get close => 'Cerrar';

  @override
  String get account => 'Cuenta';

  @override
  String get deleteAccount => 'Eliminar cuenta';

  @override
  String get deleteAccountSubtitle =>
      'Eliminar este dispositivo y tus datos de forma permanente';

  @override
  String get deleteAccountConfirmTitle => '¿Eliminar tu cuenta?';

  @override
  String get deleteAccountConfirmBody =>
      'Esto elimina el registro de tu dispositivo, las credenciales creadas para este dispositivo en nuestros servidores y tus mensajes del chat de soporte. Tu historial de conexiones en este teléfono también se borra.\n\nEsto no se puede deshacer. Puedes empezar de nuevo en cualquier momento volviendo a abrir la app.';

  @override
  String deleteAccountConfirmRetention(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days días',
      one: '$days día',
    );
    return 'El registro de tu cuenta se elimina de inmediato. Las copias en los registros de nuestros servidores se borran en un plazo de $_temp0.';
  }

  @override
  String get deleteAccountConfirmRetentionNoDays =>
      'El registro de tu cuenta se elimina de inmediato. Las copias en los registros de nuestros servidores se borran más adelante, según los plazos de nuestra política de privacidad.';

  @override
  String get deleteAccountCancel => 'Conservar mi cuenta';

  @override
  String get deleteAccountConfirm => 'Eliminar';

  @override
  String get deleteAccountInProgress => 'Eliminando tu cuenta';

  @override
  String get deleteAccountDone => 'Tu cuenta fue eliminada.';

  @override
  String get deleteAccountFailed =>
      'No se pudo eliminar tu cuenta. Revisa tu conexión e intenta de nuevo.';

  @override
  String get homeTapToConnect => 'Toca para conectar';

  @override
  String get homeChecking => 'Revisando la conexión';

  @override
  String get homePreparing => 'Preparando tu acceso';

  @override
  String get homeDisconnecting => 'Desconectando';

  @override
  String get homeFindingPath => 'Buscando una ruta';

  @override
  String get diagCheckingInternet => 'Revisando tu internet';

  @override
  String get diagInternationalCut =>
      'El internet internacional está cortado en esta red';

  @override
  String diagPathRow(String city, int n) {
    return '$city, ruta $n';
  }

  @override
  String get diagOpen => 'abierta';

  @override
  String get diagBlocked => 'bloqueada';

  @override
  String get diagSkipped => 'omitida hoy';

  @override
  String diagConnectingThrough(String city) {
    return 'Conectando a través de $city';
  }

  @override
  String get diagVerifying => 'Verificando el tráfico';

  @override
  String get diagNoInternet => 'Tu teléfono no tiene internet en este momento.';

  @override
  String get diagCutOff =>
      'Tu red no llega al internet internacional en este momento. Toca para intentar de nuevo.';

  @override
  String get diagNothingOpen =>
      'Todas las rutas están bloqueadas en este momento. Toca para intentar de nuevo.';

  @override
  String get homeTryingAgain =>
      'Todas las rutas están bloqueadas en este momento. Lo intentaremos de nuevo en breve.';

  @override
  String get homeCutOffTryingAgain =>
      'Tu red no llega al internet internacional en este momento. Lo intentaremos de nuevo en breve.';

  @override
  String get homeOfflineTryingAgain =>
      'Tu teléfono no tiene internet en este momento. Lo intentaremos de nuevo en breve.';

  @override
  String get diagPathFailed =>
      'La ruta estaba abierta, pero el túnel no se estableció. Toca para intentar de nuevo.';

  @override
  String get openVpnSettings => 'Abrir configuración de VPN';

  @override
  String get killSwitchTitle => 'Bloquear internet sin VPN';

  @override
  String get killSwitchSubtitle =>
      'Android puede bloquear todo internet en este teléfono mientras Fortiva no esté conectada.';

  @override
  String get killSwitchSteps =>
      'En la configuración de VPN de Android, toca el engranaje junto a Fortiva VPN. Activa «VPN siempre activada» y después «Bloquear conexiones sin VPN».';

  @override
  String get killSwitchUndo =>
      'Mientras esté activado, las demás apps no tienen internet hasta que Fortiva se conecte. Para deshacerlo, desactiva allí «Bloquear conexiones sin VPN».';

  @override
  String get yourServer => 'TU SERVIDOR';

  @override
  String get yourServerCaption =>
      'Operado por Fortiva, con credenciales solo para este dispositivo.';

  @override
  String get ourServer => 'NUESTRO SERVIDOR';

  @override
  String get ourServerCaption =>
      'Operado por Fortiva y compartido con todos. Se usa hasta que tu acceso esté listo.';

  @override
  String get communityServer => 'SERVIDOR DE LA COMUNIDAD';

  @override
  String get communityServerCaption =>
      'Un servidor público que comparten otras personas. Fortiva no lo gestiona.';

  @override
  String communityServerNumber(String n) {
    return 'Servidor de la comunidad $n';
  }

  @override
  String get myServersTitle => 'Tus servidores';

  @override
  String get myServersExplainer =>
      'Cada dispositivo con Fortiva recibe sus propias credenciales en nuestros servidores de cada ubicación. Pertenecen solo a esta instalación. No se necesita cuenta.';

  @override
  String get myServersInUse => 'En uso';

  @override
  String get myServersEmpty => 'Aún no hay servidores asignados';

  @override
  String get myServersRetry => 'Intentar de nuevo';

  @override
  String get myServersPlaceUnavailable =>
      'Esta ubicación no está disponible en este momento. Intenta de nuevo más tarde.';

  @override
  String get myServersBlockedTitle => 'Ya usaste los datos de hoy';

  @override
  String get myServersBlockedWait =>
      'Tus datos diarios se reinician automáticamente. Vuelve pronto.';

  @override
  String myServersMoved(String place) {
    return 'Ahora usando $place';
  }

  @override
  String get copyLink => 'Copiar enlace';

  @override
  String get linkCopied => 'Enlace copiado';

  @override
  String quotaUsedToday(String used, String limit) {
    return '$used de $limit usados hoy';
  }

  @override
  String get quotaUsedUp => 'Datos diarios agotados';

  @override
  String get quotaUnlimited => 'Datos ilimitados';

  @override
  String get quotaDaily => 'Datos diarios';

  @override
  String get quotaLimitReached => 'Límite diario alcanzado';

  @override
  String quotaLeftOf(String left, String limit) {
    return 'Quedan $left de $limit';
  }

  @override
  String get quotaResetsShortly => 'Se reinicia en breve';

  @override
  String quotaResetsInHours(int hours) {
    return 'Se reinicia en $hours h';
  }

  @override
  String quotaResetsInMinutes(int minutes) {
    return 'Se reinicia en $minutes min';
  }

  @override
  String get myServersSubtitle =>
      'Las credenciales de este dispositivo en nuestros servidores';

  @override
  String get sharedServersTitle => 'Servidores compartidos';

  @override
  String get sharedServersSubtitle =>
      'Ubicaciones públicas, usadas como respaldo';

  @override
  String get tabOfficial => 'Nuestros servidores';

  @override
  String get noOfficialServers =>
      'No hay servidores de Fortiva en este momento';

  @override
  String get inviteTitle => 'Invitar amigos';

  @override
  String get inviteSubtitle => 'Gana datos diarios extra';

  @override
  String get inviteYourCode => 'Tu código de invitación';

  @override
  String get inviteShareAction => 'Compartir invitación';

  @override
  String get inviteCopyAction => 'Copiar código';

  @override
  String get inviteCodeCopied => 'Código copiado';

  @override
  String inviteShareMessage(String code, String url) {
    return 'Una VPN gratis que me funciona bien: Fortiva. Sin registro.\nInstálala desde este enlace:\n$url\nMi código de invitación: $code';
  }

  @override
  String get inviteHowItWorks => 'Cómo funciona';

  @override
  String inviteHowItWorksBody(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days días distintos',
      one: '$days día',
    );
    return 'Comparte tu código. Cuando alguien instala la app, lo ingresa y usa la VPN durante $_temp0, se suman $amount a tus datos diarios. Se quedan en tu cuenta.';
  }

  @override
  String inviteHowItWorksBodyNoAmount(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days días distintos',
      one: '$days día',
    );
    return 'Comparte tu código. Cuando alguien instala la app, lo ingresa y usa la VPN durante $_temp0, recibes más datos cada día. Se quedan en tu cuenta.';
  }

  @override
  String inviteHowItWorksBodyNoDays(String amount) {
    return 'Comparte tu código. Cuando alguien instala la app, lo ingresa y usa la VPN por un tiempo, se suman $amount a tus datos diarios. Se quedan en tu cuenta.';
  }

  @override
  String get inviteHowItWorksBodyNoAmountNoDays =>
      'Comparte tu código. Cuando alguien instala la app, lo ingresa y usa la VPN por un tiempo, recibes más datos cada día. Se quedan en tu cuenta.';

  @override
  String inviteHowItWorksCap(String max) {
    return 'Puedes ganar hasta $max al día con invitaciones.';
  }

  @override
  String get inviteStatInvited => 'Invitados';

  @override
  String get inviteStatEarning => 'Confirmados';

  @override
  String get inviteStatBonus => 'Bono de datos';

  @override
  String inviteBonusPerDay(String amount) {
    return '+$amount al día';
  }

  @override
  String get inviteNoBonusYet => 'Aún sin bono';

  @override
  String invitePendingNote(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count invitaciones aún no están confirmadas',
      one: '1 invitación aún no está confirmada',
      zero: '',
    );
    return '$_temp0';
  }

  @override
  String inviteJoinedWith(String code) {
    return 'Te uniste con el código $code';
  }

  @override
  String get inviteLoadFailed => 'No se pudo cargar tu código de invitación';

  @override
  String get inviteRetry => 'Intentar de nuevo';

  @override
  String get inviteHaveCodeTitle => '¿Tienes un código de invitación?';

  @override
  String inviteHaveCodeSubtitle(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: 'Ingrésalo en tus primeras $hours horas',
      one: 'Ingrésalo en tu primera hora',
    );
    return '$_temp0';
  }

  @override
  String get inviteHaveCodeSubtitleNoHours =>
      'Ingrésalo poco después de instalar';

  @override
  String get inviteEnterCodeHint => 'Código de invitación';

  @override
  String get inviteApplyAction => 'Aplicar';

  @override
  String get inviteNotNowAction => 'Ahora no';

  @override
  String inviteClaimAccepted(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days días distintos',
      one: '$days día',
    );
    return 'Invitación aceptada. Cuenta cuando hayas usado la VPN durante $_temp0, a partir de hoy.';
  }

  @override
  String get inviteClaimAcceptedNoDays =>
      'Invitación aceptada. Cuenta cuando hayas usado la VPN durante un tiempo, a partir de hoy.';

  @override
  String get inviteClaimAlready =>
      'Este dispositivo ya usó un código de invitación';

  @override
  String get inviteClaimRejected =>
      'Ese código no funcionó. Revísalo e intenta de nuevo';

  @override
  String get inviteClaimNetwork =>
      'No se pudo contactar al servidor. Intenta de nuevo';

  @override
  String get inviteCardTitle =>
      '¿Fortiva te funciona bien? Compártelo con tus amigos';

  @override
  String get inviteCardBody =>
      'Envíale a tu amigo el enlace de instalación para que también se conecte gratis.';

  @override
  String inviteCardReward(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'Cuando tu amigo empiece a usar Fortiva, recibirás $days días de Premium.',
      one:
          'Cuando tu amigo empiece a usar Fortiva, recibirás $days día de Premium.',
    );
    return '$_temp0';
  }

  @override
  String get inviteCardRewardNoAmount =>
      'Cuando tu amigo empiece a usar Fortiva, recibirás Premium de regalo.';

  @override
  String get inviteSendTelegram => 'Telegram';

  @override
  String get inviteSendWhatsApp => 'WhatsApp';

  @override
  String get inviteCopyLink => 'Copiar enlace';

  @override
  String get inviteOtherApps => 'Otras apps';

  @override
  String get inviteLinkCopied => 'Mensaje de invitación copiado';

  @override
  String get invitePasteBody =>
      'Copia el código del mensaje de tu amigo y pégalo aquí.';

  @override
  String get invitePasteAction => 'Pegar';

  @override
  String get inviteErrorTooLate =>
      'Ya pasó el tiempo para ingresar un código de invitación en este teléfono.';

  @override
  String get inviteErrorUnknown =>
      'No encontramos este código. Cópialo otra vez del mensaje de tu amigo.';

  @override
  String get inviteErrorOwnCode =>
      'Este es tu propio código. Ingresa el código de tu amigo.';

  @override
  String get inviteErrorMutual => 'Tú y tu amigo no pueden invitarse entre sí.';

  @override
  String inviteHowItWorksPremium(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'Cada amigo que empiece a usar Fortiva también te da $days días de Premium.',
      one:
          'Cada amigo que empiece a usar Fortiva también te da $days día de Premium.',
    );
    return '$_temp0';
  }

  @override
  String inviteHowItWorksPremiumCap(int max) {
    String _temp0 = intl.Intl.pluralLogic(
      max,
      locale: localeName,
      other: 'Puedes ganar hasta $max días de Premium con invitaciones.',
      one: 'Puedes ganar hasta $max día de Premium con invitaciones.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeLive =>
      'Tu bono dura mientras tus amigos sigan usando Fortiva. Si un amigo lo deja, tu bono puede bajar.';

  @override
  String inviteTreeNext(String amount) {
    return 'Tu siguiente amigo suma $amount al día cuando quede confirmado y esté activo.';
  }

  @override
  String inviteTreeKept(String amount) {
    return 'Tu bono no baja de $amount al día, el bono que tenías por invitaciones anteriores. Esta cantidad solo puede bajar si se elimina una de tus invitaciones.';
  }

  @override
  String get inviteTreeSlotsTitle => 'Tus lugares';

  @override
  String get inviteTreeSlotActive => 'Activo';

  @override
  String get inviteTreeSlotNotActive => 'Inactivo por ahora';

  @override
  String get inviteTreeSlotEmpty => 'Lugar libre';

  @override
  String inviteTreePaysNow(String amount) {
    return '+$amount al día ahora';
  }

  @override
  String inviteTreePairFull(String amount) {
    return '+$amount al día cuando ambos estén activos';
  }

  @override
  String get inviteTreeNothingYet => 'Nada todavía';

  @override
  String get inviteTreeFriendsTitle => 'A través de tus lugares';

  @override
  String get inviteTreeRowFriends => 'En tus lugares';

  @override
  String inviteTreeRowSteps(int steps) {
    String _temp0 = intl.Intl.pluralLogic(
      steps,
      locale: localeName,
      other: 'A $steps pasos de ti',
      one: 'A $steps paso de ti',
    );
    return '$_temp0';
  }

  @override
  String inviteTreeRowPeople(int people, int active) {
    String _temp0 = intl.Intl.pluralLogic(
      people,
      locale: localeName,
      other: '$people personas',
      one: '$people persona',
    );
    return '$_temp0, $active activos';
  }

  @override
  String inviteTreeHowSlots(int slots) {
    String _temp0 = intl.Intl.pluralLogic(
      slots,
      locale: localeName,
      other:
          'Comparte tu código. Los primeros $slots amigos que queden confirmados llenan tus lugares por parejas.',
      one:
          'Comparte tu código. El primer amigo que quede confirmado llena tu lugar.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeHowSlotsNoNumber =>
      'Comparte tu código. Los primeros amigos que queden confirmados llenan tus lugares por parejas.';

  @override
  String get inviteTreeHowPair =>
      'Una pareja da más cuando ambos están activos.';

  @override
  String get inviteTreeHowFriendsSlots =>
      'Cuando tus lugares están llenos, tus siguientes amigos que queden confirmados ocupan los siguientes lugares libres, más lejos de ti. También suman datos para ti, menos cuanto más lejos estén.';

  @override
  String get inviteTreeHowOthers =>
      'Tu primera pareja también puede tener personas que no invitaste. Suman datos para ti de la misma forma.';

  @override
  String inviteTreeHowActive(int days, int window) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days días',
      one: '$days día',
    );
    String _temp1 = intl.Intl.pluralLogic(
      window,
      locale: localeName,
      other: '$window días',
      one: '$window día',
    );
    return 'Un amigo está activo mientras haya usado la VPN al menos $_temp0 en los últimos $_temp1.';
  }

  @override
  String get inviteTreeHowActiveNoNumber =>
      'Un amigo está activo mientras siga usando la VPN.';

  @override
  String inviteTreeHowCap(String max) {
    return 'Las invitaciones pueden sumar hasta $max al día.';
  }

  @override
  String get inviteTreeHowCapNoAmount =>
      'Lo que suman las invitaciones tiene un límite diario.';

  @override
  String get inviteTreeIntroTitle => 'Cómo suman datos tus amigos';

  @override
  String get inviteTreeIntroOpen => 'Ver paso a paso';

  @override
  String inviteTreeIntroStep(int current, int total) {
    return 'Paso $current de $total';
  }

  @override
  String get inviteTreeIntroSkip => 'Omitir';

  @override
  String get inviteTreeIntroNext => 'Siguiente';

  @override
  String get inviteTreeIntroBack => 'Atrás';

  @override
  String get inviteTreeIntroDone => 'Listo';

  @override
  String get inviteTreeIntroYou => 'Tú';

  @override
  String get inviteTreeIntroSlotsTitle =>
      'Tus amigos llenan tus lugares por parejas';

  @override
  String get inviteTreeIntroSlotsArt =>
      'Tú, tu código de invitación y tus lugares por parejas. Cada lugar muestra si está libre, o si la persona que lo ocupa está activa o inactiva por ahora.';

  @override
  String get inviteTreeIntroPairTitle =>
      'Una pareja suma lo máximo cuando ambos están activos';

  @override
  String inviteTreeIntroPairBoth(String full, String one) {
    return 'Cuando ambos amigos de tu primera pareja están activos, suma $full al día. Cuando solo uno de ellos está activo, suma $one al día.';
  }

  @override
  String inviteTreeIntroPairBothOnly(String full) {
    return 'Cuando ambos amigos de tu primera pareja están activos, suma $full al día. Cuando solo uno de ellos está activo, no suma nada.';
  }

  @override
  String inviteTreeIntroPairNoOne(String full) {
    return 'Cuando ambos amigos de tu primera pareja están activos, suma $full al día. Cuando solo uno de ellos está activo, suma menos.';
  }

  @override
  String get inviteTreeIntroPairOthersLess => 'Tus otras parejas suman menos.';

  @override
  String inviteTreeIntroAdds(String amount) {
    return '+$amount al día';
  }

  @override
  String get inviteTreeIntroYourFriend => 'Tu amigo';

  @override
  String get inviteTreeIntroTotalTitle => 'Tus datos de amigos';

  @override
  String get inviteTreeIntroTotalNow => 'De amigos, ahora';

  @override
  String get inviteTreeIntroTotalMost => 'Lo máximo que suman las invitaciones';

  @override
  String get inviteTreeIntroTotalKept =>
      'Conservado de invitaciones anteriores';

  @override
  String inviteTreeIntroTotalReach(String max) {
    return 'Los datos gratis más los datos de amigos pueden llegar a $max al día.';
  }

  @override
  String inviteTreeIntroPerDay(String amount) {
    return '$amount al día';
  }

  @override
  String inviteTreeSheetNext(String amount) {
    return 'Tu siguiente amigo suma $amount al día cuando quede confirmado y esté activo. No se suma a los datos de hoy.';
  }

  @override
  String get inviteTreeHero => 'Tus amigos suman a tus datos diarios';

  @override
  String inviteTreePremiumEach(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'Cada amigo que quede confirmado con tu código también suma $days días de Premium para ti.',
      one:
          'Cada amigo que quede confirmado con tu código también suma $days día de Premium para ti.',
    );
    return '$_temp0';
  }

  @override
  String inviteTreePremiumCap(int max) {
    String _temp0 = intl.Intl.pluralLogic(
      max,
      locale: localeName,
      other: 'Las invitaciones pueden sumar hasta $max días de Premium.',
      one: 'Las invitaciones pueden sumar hasta $max día de Premium.',
    );
    return '$_temp0';
  }

  @override
  String inviteTreeIntroSlotsBody(int slots) {
    String _temp0 = intl.Intl.pluralLogic(
      slots,
      locale: localeName,
      other:
          'Los amigos que se unan con tu código pueden sumar a tus datos diarios. Tienes $slots lugares para ellos. Cada lugar es para un amigo, y los lugares van por parejas. Primero se llena tu primera pareja. Aunque tus lugares estén llenos, pueden unirse más amigos.',
      one:
          'Los amigos que se unan con tu código pueden sumar a tus datos diarios. Tienes $slots lugar para ellos. Cada lugar es para un amigo, y los lugares van por parejas. Primero se llena tu primera pareja. Aunque tus lugares estén llenos, pueden unirse más amigos.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroSlotsBodyNoNumber =>
      'Los amigos que se unan con tu código pueden sumar a tus datos diarios. Tienes lugares para ellos. Cada lugar es para un amigo, y los lugares van por parejas. Primero se llena tu primera pareja. Aunque tus lugares estén llenos, pueden unirse más amigos.';

  @override
  String get inviteTreeIntroJoinTitle => 'Cómo un amigo ocupa un lugar';

  @override
  String inviteTreeIntroJoinCode(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other:
          'Tu amigo debe introducir tu código en su pantalla de invitaciones en las $hours horas siguientes a instalar Fortiva.',
      one:
          'Tu amigo debe introducir tu código en su pantalla de invitaciones en la $hours hora siguiente a instalar Fortiva.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroJoinCodeNoNumber =>
      'Tu amigo debe introducir tu código en su pantalla de invitaciones poco después de instalar Fortiva.';

  @override
  String inviteTreeIntroJoinQualify(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other:
          'Después, debe usar la VPN durante $days días distintos. Entonces queda confirmado y ocupa el siguiente lugar libre.',
      one:
          'Después, debe usar la VPN durante $days día. Entonces queda confirmado y ocupa el siguiente lugar libre.',
    );
    return '$_temp0';
  }

  @override
  String get inviteTreeIntroJoinQualifyNoNumber =>
      'Después, debe usar la VPN durante un tiempo. Entonces queda confirmado y ocupa el siguiente lugar libre.';

  @override
  String get inviteTreeIntroJoinPlay =>
      'Si instala Fortiva desde Google Play con tu enlace, el código se introduce automáticamente.';

  @override
  String get inviteTreeIntroJoinWaiting =>
      'Hasta que quede confirmado, tu pantalla de invitaciones lo cuenta en «Invitados», pero todavía no en «Confirmados».';

  @override
  String get inviteTreeIntroJoinStepCode => 'Introduce tu código';

  @override
  String get inviteTreeIntroJoinStepUse => 'Usa la VPN';

  @override
  String get inviteTreeIntroJoinStepSlot => 'Ocupa un lugar';

  @override
  String get inviteTreeIntroJoinArt =>
      'Un amigo introduce tu código, usa la VPN en días distintos y después ocupa el siguiente lugar libre.';

  @override
  String get inviteTreeIntroPairsBody =>
      'Cada pareja puede sumar datos para ti. Suma lo máximo cuando ambas personas están activas.';

  @override
  String get inviteTreeIntroPairsCaption =>
      'Lo que cada pareja suma a tus datos al día';

  @override
  String get inviteTreeIntroBothActive => 'Ambos activos';

  @override
  String get inviteTreeIntroOneActive => 'Uno activo';

  @override
  String inviteTreeIntroPlus(String amount) {
    return '+$amount';
  }

  @override
  String get inviteTreeIntroNothing => 'Nada';

  @override
  String get inviteTreeIntroPairNow =>
      'Las cantidades resaltadas son lo que tus parejas suman ahora.';

  @override
  String get inviteTreeIntroPairsArt =>
      'Tus parejas y lo que suma cada una al día cuando ambas personas están activas y cuando lo está una.';

  @override
  String get inviteTreeIntroActiveTitle =>
      'Un amigo suma datos mientras está activo';

  @override
  String get inviteTreeIntroActiveStops =>
      'Si un amigo deja de usar Fortiva, su pareja suma menos y tu bono puede bajar. Conserva su lugar. Cuando vuelve a usar Fortiva, su pareja vuelve a sumar más.';

  @override
  String get inviteTreeIntroActiveFar =>
      'Las personas más lejanas que suman datos para ti también cuentan solo mientras están activas.';

  @override
  String get inviteTreeIntroActiveArt =>
      'Una pareja en la que un amigo dejó de usar Fortiva. Ahora la pareja suma menos.';

  @override
  String get inviteTreeIntroFullTitle => 'Cuando tus lugares están llenos';

  @override
  String get inviteTreeIntroFullBody =>
      'Cuando todos tus lugares están ocupados, tu siguiente amigo va a la primera pareja de alguien que está en tus lugares, por orden desde tu primer lugar. Esa pareja suma datos para esa persona, y menos para ti.';

  @override
  String get inviteTreeIntroFullLess =>
      'Cuanto más lejos está un lugar, menos suma para ti. Los lugares muy lejanos no suman nada.';

  @override
  String get inviteTreeIntroNextFriend => 'Tu siguiente amigo';

  @override
  String get inviteTreeIntroLaterFriend => 'Un amigo más adelante';

  @override
  String get inviteTreeIntroFullArt =>
      'Un amigo más adelante ocupa un lugar libre en la primera pareja de alguien que está en tus lugares. Esa pareja suma datos para esa persona, y menos para ti.';

  @override
  String get inviteTreeIntroOthersTitle =>
      'Tu primera pareja puede tener personas que no invitaste';

  @override
  String get inviteTreeIntroOthersWhy =>
      'Te uniste con el código de un amigo. Cuando sus lugares están llenos, sus siguientes amigos pueden ocupar un lugar libre en tu primera pareja. Los amigos de otras personas también. Quien lo ocupe suma datos para ti de la misma forma que tus propios amigos.';

  @override
  String get inviteTreeIntroOthersYours =>
      'Tus propios amigos llenan tus otros lugares libres y, después, lugares libres más lejanos.';

  @override
  String get inviteTreeIntroNotInvited => 'No invitado por ti';

  @override
  String get inviteTreeIntroOthersArt =>
      'Un ejemplo de tu primera pareja, con un amigo que invitaste y una persona que no invitaste. Ambos suman datos para ti mientras están activos.';

  @override
  String get inviteTreeIntroShareTitle =>
      'Invita a amigos que vayan a usar Fortiva';

  @override
  String get inviteTreeIntroShareBody =>
      'Un amigo suma datos para ti solo mientras está activo. Envía tu invitación a amigos que necesiten una VPN.';

  @override
  String get inviteTreeQaTitle => 'Preguntas y respuestas';

  @override
  String get inviteTreeQaCountQ =>
      'Mi amigo introdujo mi código. ¿Cuándo ocupa un lugar?';

  @override
  String get inviteTreeQaCountDay =>
      'Un día cuenta solo si ese día usa algunos datos a través de la VPN. Abrir la aplicación no basta. No hay plazo para esos días.';

  @override
  String get inviteTreeQaCountOther =>
      'Un teléfono que ya introdujo un código no puede introducir otro. Tú y un amigo no pueden introducir el código del otro.';

  @override
  String get inviteTreeQaDownQ => '¿Por qué bajó mi bono?';

  @override
  String get inviteTreeQaDownA =>
      'Alguien que suma datos para ti no está activo ahora. Puede ser un amigo en tus lugares o alguien más lejos. Cuando vuelva a usar Fortiva, volverá a sumar datos.';

  @override
  String get inviteTreeQaDownLater =>
      'Un amigo que deja de usar Fortiva sigue contando como activo durante un tiempo. Por eso tu bono puede bajar un tiempo después de que lo deje.';

  @override
  String get inviteTreeQaDownRemoved =>
      'Tu bono también puede bajar cuando se elimina una invitación, por ejemplo cuando ese amigo borra su cuenta de Fortiva.';

  @override
  String get inviteTreeQaFullQ => '¿Qué pasa cuando mis lugares están llenos?';

  @override
  String get inviteTreeQaFullFurther =>
      'Cuando esas primeras parejas también están llenas, tu siguiente amigo va más lejos, a la primera pareja de alguien que está en esas parejas. Esa pareja suma datos para esa persona, y cantidades menores para ti y para cada persona que hay entre ustedes.';

  @override
  String get inviteTreeQaFriendsQ =>
      '¿Los amigos de mis amigos suman datos para mí?';

  @override
  String get inviteTreeQaFriendsA =>
      'Algunos sí. La primera pareja de cada persona que está en tus lugares suma datos para esa persona, y una cantidad menor para ti. Sus otras parejas suman datos solo para ellos. Más lejos, solo las primeras parejas suman datos para ti, y cuanto más lejos están, menos suman, hasta que no suman nada.';

  @override
  String get inviteTreeQaOthersQ =>
      '¿Quiénes son las personas de mis lugares a las que no invité?';

  @override
  String get inviteTreeQaOthersA =>
      'Son amigos de alguien cuyos lugares están llenos, por ejemplo la persona que te invitó. Ocuparon un lugar libre en tu primera pareja, y no puedes elegirlos ni quitarlos. Suman datos para ti de la misma forma que tus propios amigos.';

  @override
  String get inviteTreeQaSumQ =>
      '¿Por qué mi bono es distinto de las cantidades de la pantalla de invitaciones?';

  @override
  String get inviteTreeQaSumA =>
      'Cada fila de «A través de tus lugares» muestra lo que suman ahora las personas de esa fila. Tu bono es su total, hasta el límite.';

  @override
  String get inviteTreeQaSlotQ =>
      '¿Puedo liberar un lugar o elegir quién lo ocupa?';

  @override
  String get inviteTreeQaSlotA =>
      'No. Un amigo conserva su lugar aunque deje de usar Fortiva. Su lugar solo vuelve a quedar libre cuando se elimina su invitación, por ejemplo cuando borra su cuenta de Fortiva. Los lugares libres se llenan por orden, y nadie puede elegir quién los ocupa.';

  @override
  String get inviteTreeQaPrivacyQ => '¿Pueden ver mis amigos si uso Fortiva?';

  @override
  String get inviteTreeQaPrivacyA =>
      'Si te uniste con el código de un amigo, la persona en cuyos lugares estás puede ver si estás activo o inactivo por ahora. Los demás solo ven cuántas personas están activas, no quiénes. La pantalla de invitaciones nunca muestra el nombre, el teléfono ni el consumo de nadie.';

  @override
  String get inviteTreeQaLimitQ => '¿Hay un límite?';

  @override
  String get inviteTreeQaLimitMore =>
      'Cuando tus invitaciones suman esa cantidad, más amigos no suman más datos.';

  @override
  String get inviteTreeQaKeptQ => '¿Qué pasa con el bono que ya tengo?';

  @override
  String get inviteTreeQaKeptMore =>
      'Cuando el bono de tus invitaciones anteriores es mayor que lo que suman tus amigos ahora, recibes ese bono en su lugar. Los dos no se suman.';

  @override
  String get inviteTreeQaKeptRemoved =>
      'Una invitación se elimina cuando ese amigo borra su cuenta de Fortiva, o cuando Fortiva la cancela por uso indebido.';

  @override
  String get inviteTreeQaChangedQ => '¿Qué ha cambiado en las invitaciones?';

  @override
  String get inviteTreeQaChangedA =>
      'Antes, cada amigo confirmado sumaba una cantidad fija de datos. Ahora los amigos suman datos mientras están activos, a través de tus lugares y parejas, y tu bono puede bajar.';

  @override
  String get inviteTreeQaPremiumQ => '¿Las invitaciones suman días de Premium?';

  @override
  String get inviteTreeQaPremiumOwn =>
      'No importa qué lugar ocupe tu amigo. Las personas que no invitaste no suman días de Premium.';

  @override
  String get inviteTreeQaGetsQ => '¿Mi amigo recibe algo?';

  @override
  String get inviteTreeQaGetsA =>
      'No por introducir tu código. Como todos, tiene su propio código y sus lugares, y los amigos que se unan con su código suman datos para él. Cuando quede confirmado, su primera pareja también puede tener personas que no invitó, y esas personas también suman datos para él.';

  @override
  String get inviteTreeQaGetsSee =>
      'Si está en tus lugares, puedes ver si está activo o inactivo por ahora. Nunca ves su nombre ni su consumo.';

  @override
  String get inviteTreeKeptFloor =>
      'Ahora tu bono es la cantidad que conservas de tus invitaciones anteriores. Sube cuando tus amigos, juntos, suman más que esa cantidad.';

  @override
  String inviteTreeIntroTotalUpTo(String most, String total) {
    return 'Tus amigos pueden sumar hasta $most al día. Tus datos gratis y los datos de tus amigos, juntos, pueden llegar a $total al día.';
  }

  @override
  String get inviteTreeIntroPairsOrder =>
      'Tu primera pareja es la que más suma. Cada pareja siguiente suma menos.';

  @override
  String get inviteTreeIntroInvitedYou => 'Te invitó';

  @override
  String get inviteTreeIntroGuide => 'Guía paso a paso';

  @override
  String get inviteTreeQaCostQ => '¿Mi amigo pierde datos por mi culpa?';

  @override
  String get inviteTreeQaCostA =>
      'No. Lo que un amigo suma para ti no sale de sus propios datos. Sus datos diarios no cambian por ti.';

  @override
  String get inviteTreeQaStartQ =>
      '¿Cuándo empiezan a sumarse los datos de un amigo?';

  @override
  String get inviteTreeQaStartA =>
      'En cuanto tu amigo ocupa un lugar y está activo. Tu bono se actualiza a lo largo del día, así que sube poco después, el mismo día. Hasta que tu amigo quede confirmado, no suma nada.';

  @override
  String get inviteTreeQaPhoneQ =>
      '¿Qué pasa si mi amigo reinstala Fortiva o cambia de teléfono?';

  @override
  String get inviteTreeQaPhoneA =>
      'Tras reinstalar en el mismo teléfono, Fortiva suele reconocer el teléfono y nada cambia. Un teléfono nuevo es nuevo para Fortiva. El lugar sigue siendo del teléfono anterior, y cuenta como inactivo en cuanto ese teléfono deja de usarse.';

  @override
  String get premiumSourceInvite => 'Gracias a tus invitaciones';

  @override
  String quotaBonusIncluded(String amount) {
    return 'incluye $amount de bono por invitaciones';
  }

  @override
  String get updateTitle => 'Actualización disponible';

  @override
  String get updateRequiredTitle => 'Actualización necesaria';

  @override
  String updateBody(String version) {
    return 'Ya salió Fortiva $version. Actualiza para tener las correcciones más recientes.';
  }

  @override
  String get updateRequiredBody =>
      'Esta versión ya no es compatible. Actualiza para seguir usando Fortiva.';

  @override
  String updateTvDownloader(String address) {
    return 'En este televisor, abre la app Downloader y escribe $address para instalar la versión más reciente.';
  }

  @override
  String get updateNow => 'Actualizar';

  @override
  String get updateLater => 'Después';

  @override
  String get updateDownloading => 'Descargando la actualización...';

  @override
  String get updateInstalling =>
      'Instalando la actualización. Fortiva se abrirá de nuevo en un momento.';

  @override
  String get updateFromPlay => 'Google Play';

  @override
  String get updateFromTelegram => 'Canal de Telegram';

  @override
  String get updateConnect => 'Conectar';

  @override
  String get updateConnectHint =>
      'Si Google Play o Telegram no se abre, toca Conectar primero.';

  @override
  String get updateConnected =>
      'Estás conectado. Descarga la actualización ahora.';

  @override
  String get updateReconnect => '¿No funciona? Reconectar';

  @override
  String get updateDisconnect => 'Desconectar';

  @override
  String get updateDisconnectHint =>
      'Toca Desconectar para descargar la actualización con tu internet normal.';

  @override
  String get updateNotCarrying =>
      'Estás conectado, pero el tráfico no está pasando. Prueba Reconectar, o toca Desconectar para usar tu internet normal.';

  @override
  String get diagVerdictNoInternet =>
      'Tu teléfono no tiene conexión a internet. Fortiva no puede conectarse hasta que vuelva.';

  @override
  String get diagVerdictCutOff =>
      'Tu red no llega al internet internacional en este momento. Inténtalo de nuevo en unos minutos.';

  @override
  String get diagVerdictNeedsPermission =>
      'Fortiva no tiene permiso para ejecutar una VPN, u otra app de VPN está configurada como siempre activa.';

  @override
  String get diagVerdictNeedsPermissionIos =>
      'Fortiva no tiene permiso para ejecutar una VPN. Inténtalo de nuevo y permítelo cuando se te pregunte.';

  @override
  String get diagVerdictServerUnreachable =>
      'No se puede llegar a este servidor desde tu red. Está bloqueado aquí o está caído.';

  @override
  String get diagVerdictBlockedTls =>
      'La conexión con este servidor se corta mientras se está estableciendo. Así se ve el filtrado.';

  @override
  String get diagVerdictThrottled =>
      'El servidor respondió a todas las pruebas y aun así el túnel no transportó nada. La conexión está siendo frenada.';

  @override
  String get diagVerdictNoWayThrough =>
      'Ahora mismo no hay forma de conectarse a través de esta red. Inténtalo más tarde o conéctate desde otra red, como los datos móviles o el wifi.';

  @override
  String get diagVerdictNoInterface =>
      'Este dispositivo no permitió que Fortiva iniciara una conexión VPN. Reinicia el dispositivo y vuelve a intentarlo. Si eso no ayuda, es posible que este dispositivo no permita apps de VPN.';

  @override
  String get diagCheckInternet => 'Revisa tu internet';

  @override
  String diagTryServer(String server) {
    return 'Nueva búsqueda con $server';
  }

  @override
  String get diagTryAnotherServer => 'Probar otro servidor';

  @override
  String get diagDetails => 'Detalles';

  @override
  String get diagDetailsHide => 'Ocultar detalles';

  @override
  String privateDnsWarning(String host) {
    return 'El DNS privado está activado ($host), por eso algunos sitios pueden no abrir. Desactiva el DNS privado en la configuración de tu teléfono.';
  }

  @override
  String get openNetworkSettings => 'Abrir configuración de red';

  @override
  String testPointStatus(String time, int open, int total) {
    return 'Punto de prueba · última revisión $time · $open de $total puertas abiertas';
  }

  @override
  String get messagesTooltip => 'Mensajes';

  @override
  String get inboxTitle => 'Mensajes';

  @override
  String get inboxEmpty => 'No hay mensajes por ahora.';

  @override
  String get messageClose => 'Cerrar';

  @override
  String get supportTitle => 'Soporte';

  @override
  String get supportTooltip => 'Chatear con soporte';

  @override
  String get supportAskAction => 'Preguntar a soporte';

  @override
  String get supportContactSubtitle => 'Chatea con nosotros en la app';

  @override
  String get supportAutomaticNotice =>
      'Las respuestas se escriben automáticamente y pueden estar equivocadas.';

  @override
  String get supportStaffNotice =>
      'Las respuestas automáticas están desactivadas por ahora. Tus mensajes van a nuestro equipo.';

  @override
  String get supportAiNoticeTitle => 'Aquí responde una IA';

  @override
  String get supportAiNoticeBody =>
      'Las respuestas las escribe un servicio de IA que trabaja en nuestro nombre. Recibe tu pregunta, este chat e información sobre tu dispositivo y tu conexión.';

  @override
  String get supportAiNoticeTeam =>
      'Toca «Ahora no» para enviar tus mensajes solo a nuestro equipo.';

  @override
  String get supportAiNoticeNotNow => 'Ahora no';

  @override
  String get supportAiNoticeAgree => 'Acepto';

  @override
  String get supportAiTeamOnlyLine =>
      'Solo nuestro equipo lee tus mensajes. Toca aquí para preguntarle a la IA.';

  @override
  String get supportAiAgreedLine =>
      'La IA responde a tus mensajes. Toca aquí para enviarlos solo a nuestro equipo.';

  @override
  String get supportAiToTeamLine =>
      'Toca aquí para enviar tus mensajes solo a nuestro equipo.';

  @override
  String get supportInputHint => 'Escribe tu pregunta';

  @override
  String get supportInputHintTeam => 'Escribe a nuestro equipo';

  @override
  String get supportSend => 'Enviar';

  @override
  String supportQuotaLeft(int remaining, int limit) {
    return 'Te quedan $remaining de $limit preguntas hoy';
  }

  @override
  String supportWaitIn(String time) {
    return 'Puedes volver a preguntar en $time.';
  }

  @override
  String supportDurationHours(int hours, int minutes) {
    return '$hours h y $minutes min';
  }

  @override
  String supportDurationMinutes(int minutes) {
    return '$minutes min';
  }

  @override
  String get supportNewConversation => 'Nueva conversación';

  @override
  String get supportSending => 'Enviando';

  @override
  String get supportNotSent => 'No se envió. Toca para intentar de nuevo.';

  @override
  String get supportRateUp => 'Útil';

  @override
  String get supportRateDown => 'No fue útil';

  @override
  String get supportRatedDown =>
      'Gracias. Nuestro equipo revisará esta respuesta.';

  @override
  String get supportCopied => 'Copiado';

  @override
  String get supportTeamLabel => 'Equipo de Fortiva';

  @override
  String get supportUnavailable =>
      'El chat no está disponible en este momento.';

  @override
  String get supportOpenTelegram => 'Escríbenos por Telegram';

  @override
  String get supportGenericError => 'Algo salió mal. Intenta de nuevo.';

  @override
  String supportCodeTooLong(int max) {
    return 'Tu mensaje es demasiado largo. Usa menos de $max caracteres.';
  }

  @override
  String get supportCodeEmpty => 'Tu mensaje está vacío.';

  @override
  String get supportCodeWaitReply =>
      'Espera la respuesta a tu última pregunta.';

  @override
  String get supportCodeSlowDown =>
      'Estás enviando mensajes demasiado rápido. Espera un poco.';

  @override
  String get supportCodeQuotaDay => 'Ya usaste todas las preguntas de hoy.';

  @override
  String get supportCodePaused =>
      'Las respuestas automáticas están en pausa por ahora.';

  @override
  String get supportCodeBusy =>
      'Nuestro asistente está ocupado en este momento. Intenta de nuevo en unos minutos.';

  @override
  String get supportCodeGreeting =>
      '¡Hola! ¿En qué puedo ayudarte con Fortiva?';

  @override
  String get supportCodeGibberish =>
      'Perdón, no entendí eso. Escribe tu pregunta de nuevo.';

  @override
  String get supportCodeRedacted =>
      'Quitamos los datos personales y los enlaces de tu mensaje.';

  @override
  String get supportCodeRedactedEmpty =>
      'Tu mensaje solo tenía datos personales o enlaces, así que no se envió. Describe el problema con palabras.';

  @override
  String get supportCodeOffTopic =>
      'Solo puedo ayudar con preguntas sobre cómo usar Fortiva.';

  @override
  String get supportCodeAbuse =>
      'Mantengamos el respeto. Estoy aquí para ayudarte con Fortiva.';

  @override
  String get supportCodeAiUnavailable =>
      'El asistente no pudo responder esta vez. Intenta de nuevo en un rato.';

  @override
  String get supportCodeToStaff =>
      'Enviado a nuestro equipo. Su respuesta aparecerá aquí.';

  @override
  String get supportCodeTicketOpened =>
      'Pasamos tu pregunta a nuestro equipo. Su respuesta aparecerá aquí.';

  @override
  String get supportCodeNotSent =>
      'No se pudo enviar este mensaje. Escríbelo de nuevo si aún necesitas ayuda.';

  @override
  String get supportAssistantSubtitle => 'Asistente de IA';

  @override
  String get supportThinkingReading => 'Leyendo tu pregunta';

  @override
  String get supportThinkingSearching => 'Buscando la respuesta';

  @override
  String get supportThinkingWriting => 'Escribiendo la respuesta';

  @override
  String get supportThinkingStill =>
      'Sigo trabajando en esto, gracias por esperar';

  @override
  String get supportSuggestConnect => 'No puedo conectarme';

  @override
  String get supportSuggestData => '¿Cuántos datos tengo hoy?';

  @override
  String get supportSuggestSlow => 'Mi conexión está lenta';

  @override
  String get supportSuggestBusy => '¿Está saturado ahora mismo?';

  @override
  String get supportSuggestPremium => '¿Cómo consigo Premium?';

  @override
  String get supportWithTeam =>
      'Esta conversación ahora está con nuestro equipo.';

  @override
  String get supportTryAgainSoon => 'Intenta de nuevo en unos minutos.';

  @override
  String supportDurationWholeHours(int hours) {
    return '$hours h';
  }

  @override
  String get supportUnreadReply => 'Nueva respuesta';

  @override
  String get premiumTitle => 'Premium';

  @override
  String get premiumTileSubtitle => 'Datos ilimitados, sin límite diario';

  @override
  String get premiumTileActive => 'Premium está activo';

  @override
  String get premiumGetUnlimited => 'Obtener ilimitado';

  @override
  String get premiumHeadline => 'Obtén datos ilimitados';

  @override
  String get premiumPitch =>
      'Premium quita el límite diario, así que puedes usar todos los datos que quieras hasta que termine.';

  @override
  String get premiumActiveTitle => 'Premium está activo';

  @override
  String premiumActiveUntil(String date) {
    return 'Datos ilimitados hasta el $date';
  }

  @override
  String get premiumActiveNoDate => 'Datos ilimitados';

  @override
  String get premiumRenews =>
      'Se renueva automáticamente a través de Google Play';

  @override
  String get premiumPlayOtherDevices =>
      'También funciona en tus otros dispositivos a través de Google Play. Solo abre Fortiva en ellos.';

  @override
  String get premiumSourceKey => 'Activado con una clave';

  @override
  String get premiumSourceGooglePlay => 'Pagado a través de Google Play';

  @override
  String get premiumSourceManual => 'Un regalo del equipo de Fortiva';

  @override
  String get premiumSourceEvent => 'Un regalo de un evento';

  @override
  String get premiumYourKey => 'Tu clave';

  @override
  String get premiumKeyHint =>
      'Guarda bien esta clave. Ingrésala en otro teléfono para pasar Premium allí.';

  @override
  String premiumKeyHintDevices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count dispositivos',
      one: '$count dispositivo',
    );
    return 'Guarda bien esta clave. Funciona en $_temp0 a la vez: ingrésala en cada uno de ellos.';
  }

  @override
  String premiumKeyMoves(int count, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'hasta $count veces',
      one: 'una vez',
    );
    String _temp1 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days días',
      one: '$days día',
    );
    return 'Una clave puede pasar a otro teléfono $_temp0 en $_temp1.';
  }

  @override
  String get premiumKeyMovesNoNumber =>
      'Una clave solo puede pasar a otro teléfono un número limitado de veces.';

  @override
  String get premiumCopy => 'Copiar';

  @override
  String get premiumCopied => 'Copiado';

  @override
  String get premiumChoosePlan => 'Elige un plan';

  @override
  String premiumPlanDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days días de datos ilimitados',
      one: '$days día de datos ilimitados',
    );
    return '$_temp0';
  }

  @override
  String get premiumPlanNoDays => 'Datos ilimitados';

  @override
  String get premiumBuy => 'Comprar';

  @override
  String get premiumPlayUnavailable =>
      'Google Play no está disponible en este momento. Intenta de nuevo más tarde.';

  @override
  String get premiumPlayPending =>
      'Tu pago está pendiente en Google Play. Premium empieza en cuanto se apruebe.';

  @override
  String get premiumPlayConfirming => 'Confirmando tu compra...';

  @override
  String get premiumPlayRetrying =>
      'Tu pago se realizó, pero aún no pudimos confirmarlo. Seguiremos intentando, así que no necesitas pagar de nuevo.';

  @override
  String get premiumPlayRefused =>
      'No pudimos confirmar esta compra. Si se te cobró, contacta a soporte.';

  @override
  String get premiumPlayNotAvailable =>
      'Premium no está disponible en este teléfono en este momento. Si se te cobró, contacta a soporte.';

  @override
  String get premiumNotAvailable =>
      'Premium no está disponible en este teléfono en este momento.';

  @override
  String get premiumPlayFailed => 'La compra no se completó. Intenta de nuevo.';

  @override
  String get premiumNowOn =>
      'Premium está activo. Disfruta los datos ilimitados.';

  @override
  String get premiumRestore => 'Restaurar compras';

  @override
  String get premiumRestoreDone => 'Tu compra se restauró en este teléfono.';

  @override
  String get premiumRestoreNone =>
      'Google Play no tiene compras que restaurar.';

  @override
  String get premiumRestoreFailed =>
      'No se pudo restaurar tu compra. Intenta de nuevo más tarde.';

  @override
  String get premiumRestoreDevicesFull =>
      'Esta compra ya está en el máximo de dispositivos posible. Escríbenos en «Soporte» y te ayudaremos.';

  @override
  String premiumRenewsDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Se cobra cada $count días. Se renueva automáticamente hasta que canceles.',
      one: 'Se cobra cada día. Se renueva automáticamente hasta que canceles.',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Se cobra cada $count semanas. Se renueva automáticamente hasta que canceles.',
      one:
          'Se cobra cada semana. Se renueva automáticamente hasta que canceles.',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Se cobra cada $count meses. Se renueva automáticamente hasta que canceles.',
      one: 'Se cobra cada mes. Se renueva automáticamente hasta que canceles.',
    );
    return '$_temp0';
  }

  @override
  String premiumRenewsYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Se cobra cada $count años. Se renueva automáticamente hasta que canceles.',
      one: 'Se cobra cada año. Se renueva automáticamente hasta que canceles.',
    );
    return '$_temp0';
  }

  @override
  String get premiumRenewsNoPeriod =>
      'Se renueva automáticamente hasta que canceles.';

  @override
  String get premiumOfferFree => 'Gratis';

  @override
  String premiumOfferFirstDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'los primeros $count días',
      one: 'el primer día',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'las primeras $count semanas',
      one: 'la primera semana',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'los primeros $count meses',
      one: 'el primer mes',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferFirstYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'los primeros $count años',
      one: 'el primer año',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferThen(String price) {
    return 'Después, $price.';
  }

  @override
  String premiumOfferSave(int percent) {
    return 'Ahorra un $percent %';
  }

  @override
  String premiumTermMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'meses',
      one: 'mes',
    );
    return '$_temp0';
  }

  @override
  String premiumTermDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'días',
      one: 'día',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferPercentOff(int percent) {
    return '$percent % menos';
  }

  @override
  String premiumOfferEnds(String date) {
    return 'La oferta termina el $date';
  }

  @override
  String premiumCostsDays(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Premium cuesta $price cada $count días.',
      one: 'Premium cuesta $price al día.',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsWeeks(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Premium cuesta $price cada $count semanas.',
      one: 'Premium cuesta $price a la semana.',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Premium cuesta $price cada $count meses.',
      one: 'Premium cuesta $price al mes.',
    );
    return '$_temp0';
  }

  @override
  String premiumCostsYears(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Premium cuesta $price cada $count años.',
      one: 'Premium cuesta $price al año.',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Solo los primeros $count días',
      one: 'Solo el primer día',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Solo las primeras $count semanas',
      one: 'Solo la primera semana',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Solo los primeros $count meses',
      one: 'Solo el primer mes',
    );
    return '$_temp0';
  }

  @override
  String premiumOfferOnlyYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Solo los primeros $count años',
      one: 'Solo el primer año',
    );
    return '$_temp0';
  }

  @override
  String premiumPerMonth(String price) {
    return '$price al mes';
  }

  @override
  String get premiumLowestPerMonth => 'Precio mensual más bajo';

  @override
  String premiumLessThanMonthly(int percent) {
    return '$percent % menos que pagar cada mes';
  }

  @override
  String premiumStepFirstDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Primeros $count días',
      one: 'Primer día',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstWeeks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Primeras $count semanas',
      one: 'Primera semana',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Primeros $count meses',
      one: 'Primer mes',
    );
    return '$_temp0';
  }

  @override
  String premiumStepFirstYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Primeros $count años',
      one: 'Primer año',
    );
    return '$_temp0';
  }

  @override
  String premiumStepAfterMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Después, cada $count meses',
      one: 'Después, cada mes',
    );
    return '$_temp0';
  }

  @override
  String premiumStepAfterYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Después, cada $count años',
      one: 'Después, cada año',
    );
    return '$_temp0';
  }

  @override
  String get premiumStepUntilCancel => 'Hasta que canceles';

  @override
  String premiumBuyTerm(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Comprar $count meses por $price',
      one: 'Comprar $count mes por $price',
    );
    return '$_temp0';
  }

  @override
  String premiumBuyFor(String price) {
    return 'Comprar por $price';
  }

  @override
  String get premiumBuyFreeTrial => 'Empezar prueba gratis';

  @override
  String premiumThenRenewsMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Después, $price cada $count meses. Se renueva automáticamente.',
      one: 'Después, $price al mes. Se renueva automáticamente.',
    );
    return '$_temp0';
  }

  @override
  String premiumThenRenewsYears(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Después, $price cada $count años. Se renueva automáticamente.',
      one: 'Después, $price al año. Se renueva automáticamente.',
    );
    return '$_temp0';
  }

  @override
  String premiumBarRenewsMonths(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Se renueva cada $count meses.',
      one: 'Se renueva cada mes.',
    );
    return '$_temp0';
  }

  @override
  String premiumBarRenewsYears(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Se renueva cada $count años.',
      one: 'Se renueva cada año.',
    );
    return '$_temp0';
  }

  @override
  String get premiumCancelAnytime => 'Cancela cuando quieras en Google Play.';

  @override
  String get premiumLoadingPrices => 'Cargando precios';

  @override
  String get premiumPlayCancelNote =>
      'Puedes cancelar cuando quieras en Google Play. Premium sigue activo hasta el final del periodo que pagaste.';

  @override
  String get premiumManageSubscription =>
      'Administrar o cancelar la suscripción';

  @override
  String get premiumCurrentPlan => 'Plan actual';

  @override
  String get premiumPlaySubscribed =>
      'Ya tienes una suscripción de Google Play. Adminístrala o cancélala en Google Play.';

  @override
  String get premiumChangeTitle => 'Cambia tu plan';

  @override
  String get premiumChangeNote =>
      'Google Play cambia tu suscripción al plan que elijas. Antes de confirmar, te muestra el precio y cuándo empieza.';

  @override
  String get premiumPlayChangeLater =>
      'Listo. Tu nuevo plan empieza cuando se renueve el actual.';

  @override
  String get premiumPlayChangeWaiting =>
      'Tu nuevo plan empieza cuando se renueve el actual.';

  @override
  String get premiumEnterCode => 'Ingresar código';

  @override
  String get premiumKeyChip => 'Clave Premium';

  @override
  String get premiumNeedsPlayVersion =>
      'Para comprar a través de Google Play, necesitas la versión de Fortiva de Google Play.';

  @override
  String get premiumBuyOnWebsite => 'Comprar en el sitio web';

  @override
  String get premiumBuyOnWebsiteHint =>
      'Paga en nuestro sitio web para obtener una clave Premium y luego ingrésala aquí.';

  @override
  String get premiumOff => 'Premium no está a la venta en este momento.';

  @override
  String get premiumLoadFailed =>
      'No se pudo cargar Premium. Revisa tu conexión e intenta de nuevo.';

  @override
  String get premiumRetry => 'Intentar de nuevo';

  @override
  String get redeemTitle => 'Ingresar un código';

  @override
  String get redeemSubtitle => 'Una clave Premium o un código de regalo';

  @override
  String get redeemHint => 'Código';

  @override
  String get redeemApply => 'Aplicar';

  @override
  String get redeemCancel => 'Cancelar';

  @override
  String get redeemInvalid =>
      'Eso no parece un código. Revísalo e intenta de nuevo.';

  @override
  String get redeemUnknown =>
      'No reconocemos este código. Revísalo e intenta de nuevo.';

  @override
  String get redeemExpired => 'Este código expiró.';

  @override
  String get redeemRevoked => 'Este código ya no es válido.';

  @override
  String get redeemMovedTooOften =>
      'Esta clave ha cambiado de teléfono demasiadas veces últimamente. Intenta de nuevo más tarde.';

  @override
  String get redeemDevicesFull =>
      'Esta clave ya está en todos los dispositivos en los que funciona. Si perdiste o cambiaste uno de ellos, escríbenos en «Soporte» y liberaremos su lugar.';

  @override
  String get redeemExhausted => 'Este código ya se agotó.';

  @override
  String get redeemAlreadyUsed => 'Este teléfono ya usó este código.';

  @override
  String get redeemUnmetered =>
      'Este teléfono ya tiene datos ilimitados, así que no necesita este código.';

  @override
  String get redeemRateLimited =>
      'Demasiados intentos. Espera un poco e intenta de nuevo.';

  @override
  String get redeemUnavailable =>
      'Esto no está disponible en este momento. Intenta de nuevo más tarde.';

  @override
  String get redeemNetwork =>
      'No se pudo contactar al servidor. Revisa tu conexión e intenta de nuevo.';

  @override
  String get redeemFailed =>
      'Ese código no funcionó. Revísalo e intenta de nuevo.';

  @override
  String get redeemMoved => 'Premium pasó a este teléfono.';

  @override
  String redeemPromo(String amount) {
    return 'Código aceptado. Se agregaron $amount de datos extra.';
  }

  @override
  String get redeemPromoNoAmount =>
      'Código aceptado. Se agregaron datos extra.';

  @override
  String get tvScanTitle => 'Abrir en tu teléfono';

  @override
  String get tvScanBody => 'Apunta la cámara de tu teléfono a este código.';

  @override
  String get refresh => 'Actualizar';

  @override
  String get premiumNotNow => 'Ahora no';

  @override
  String get premiumLimitSheetTitle => 'Los datos de hoy se agotaron';

  @override
  String get premiumLimitWait => 'Esperar el reinicio';

  @override
  String get premiumLimitInvite => 'Invita amigos para tener más datos';

  @override
  String premiumLimitInviteNext(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days días distintos',
      one: '$days día',
    );
    return 'Tu próximo amigo suma $amount al día cuando haya usado Fortiva en $_temp0. Esto no se suma a los datos de hoy.';
  }

  @override
  String premiumLimitInviteNextNoDays(String amount) {
    return 'Tu próximo amigo suma $amount al día cuando haya usado Fortiva un tiempo. Esto no se suma a los datos de hoy.';
  }

  @override
  String get premiumLimitInviteNoAmount =>
      'Los amigos que invites suman a tus datos diarios cuando empiecen a usar Fortiva. Esto no se suma a los datos de hoy.';

  @override
  String get premiumLimitInvitesFull =>
      'Tus invitaciones ya suman todos los datos que pueden.';

  @override
  String get premiumLimitSeeInvites => 'Ver tus invitaciones';

  @override
  String get premiumLimitShareAgain => 'Compartir con otro amigo';

  @override
  String get premiumLimitHaveKey => 'Tengo una clave Premium';

  @override
  String get premiumNoDailyLimit => 'Premium no tiene límite diario.';

  @override
  String get premiumCalmTitle => '¿Te gustaría no tener límite diario?';

  @override
  String get premiumCalmBody =>
      'Premium te da datos ilimitados. Tu plan gratis se queda como está.';

  @override
  String get premiumNextStepTitle => 'El siguiente paso es Premium';

  @override
  String get premiumNextStepBody =>
      'Ya tienes el máximo de datos gratis. Premium no tiene límite diario.';

  @override
  String get premiumLockedTag => 'Premium';

  @override
  String premiumLockedTitle(String place) {
    return 'Desbloquea $place con Premium';
  }

  @override
  String get premiumLockedBody =>
      'Esta ubicación es para Premium. Tus servidores gratis siguen igual.';

  @override
  String get premiumHeadlineLimit => 'Sin límite diario';

  @override
  String premiumHeadlineLocked(String place) {
    return 'Desbloquea $place con Premium';
  }

  @override
  String get premiumFreeStays =>
      'El plan gratis sigue funcionando sin Premium.';

  @override
  String premiumEndsOn(String date) {
    return 'Premium termina el $date';
  }

  @override
  String get premiumRenewBody =>
      'Renueva para conservar los datos ilimitados. Renovar suma tiempo a tu fecha de término actual.';

  @override
  String premiumEndedOn(String date) {
    return 'Premium terminó el $date. Tu plan gratis está de vuelta.';
  }

  @override
  String get premiumRenew => 'Renovar';

  @override
  String get noticeChannelName => 'Mensajes de Fortiva';

  @override
  String get noticeChannelDescription =>
      'Novedades y mensajes del equipo de Fortiva';

  @override
  String get noticesSettingTitle => 'Notificaciones';

  @override
  String get noticesSettingOn =>
      'Activadas. Los mensajes del equipo de Fortiva pueden llegarte aunque la app esté cerrada.';

  @override
  String get noticesSettingOff =>
      'Desactivadas. Actívalas para recibir los mensajes del equipo de Fortiva aunque la app esté cerrada.';

  @override
  String get noticesOffCard =>
      'Activa las notificaciones para recibir los mensajes del equipo de Fortiva aunque la app esté cerrada.';

  @override
  String get noticesTurnOn => 'Activar';

  @override
  String get backgroundCard =>
      'Es posible que tu teléfono retenga los mensajes del equipo de Fortiva mientras la app está cerrada. Permite que Fortiva funcione en segundo plano para que te lleguen.';

  @override
  String get backgroundHint =>
      'En la siguiente pantalla, elige Fortiva (si no aparece, muestra todas las apps). Luego pon el uso de batería en Sin restricciones, o permite que se inicie y funcione en segundo plano.';

  @override
  String get backgroundAllow => 'Permitir';

  @override
  String get backgroundNotNow => 'Ahora no';

  @override
  String get backgroundSettingTitle => 'Mensajes con la app cerrada';

  @override
  String get backgroundSettingSubtitle =>
      'Permite que Fortiva funcione en segundo plano para que los mensajes te lleguen aunque la app esté cerrada.';

  @override
  String get backgroundCardData =>
      'Es posible que el Ahorro de datos de tu teléfono detenga los mensajes del equipo de Fortiva mientras la app está cerrada.';

  @override
  String get backgroundHintData =>
      'En la siguiente pantalla, activa Datos sin restricciones.';

  @override
  String get apnGuideTitle => 'Una conexión más estable con esta SIM';

  @override
  String get apnGuideBody =>
      'Tu teléfono no usa IPv6 en esta SIM. Activarlo ayuda a que Fortiva siga conectado.';

  @override
  String get apnGuideShowMe => 'Muéstrame cómo';

  @override
  String get apnGuideNotNow => 'Ahora no';

  @override
  String get apnGuideSheetTitle => 'Activa IPv6 para esta SIM';

  @override
  String apnGuideStepOpen(String button) {
    return 'Toca «$button» (o ve a Ajustes > Conexiones > Redes móviles > Nombres de punto de acceso).';
  }

  @override
  String apnGuideStepAccessPoint(String apn) {
    return 'Toca el punto de acceso en uso ($apn).';
  }

  @override
  String get apnGuideStepAccessPointAny => 'Toca el punto de acceso en uso.';

  @override
  String get apnGuideStepProtocol =>
      'Toca «Protocolo APN» y elige «IPv4/IPv6».';

  @override
  String get apnGuideStepSave =>
      'Guarda (en Samsung: el menú de tres puntos y luego «Guardar»).';

  @override
  String get apnGuideStepRestart =>
      'Desactiva los datos móviles y vuelve a activarlos.';

  @override
  String get apnGuideUndo =>
      'Si los datos móviles dejan de funcionar, vuelve a poner el protocolo APN en IPv4.';

  @override
  String get apnGuideOpenSettings => 'Abrir ajustes de APN';

  @override
  String get homeStallSearching =>
      'La conexión dejó de funcionar. Buscando otra ruta.';

  @override
  String get homeStalled => 'Conectado, pero no pasan datos';

  @override
  String get peerShareTitle => 'Ayudar a tus amigos a conectarse';

  @override
  String get peerShareSubtitle =>
      'Pasa al teléfono de tu amigo lo que Fortiva necesita';

  @override
  String get peerShareBody =>
      'Si a tu amigo no se le conecta Fortiva, su teléfono puede obtener lo que necesita del tuyo. Funciona sin internet.';

  @override
  String peerShareSteps(String action) {
    return 'En su teléfono, abre Configuración en Fortiva y toca «$action». Luego muéstrale estos códigos uno por uno, o envíaselo todo.';
  }

  @override
  String get peerShareLoading => 'Obteniendo la copia más reciente';

  @override
  String get peerShareNothing =>
      'Este teléfono no tiene nada reciente que pasar. Intenta de nuevo más tarde.';

  @override
  String peerShareCodeOf(int current, int total) {
    return 'Código $current de $total';
  }

  @override
  String get peerSharePrevious => 'Atrás';

  @override
  String get peerShareNext => 'Siguiente';

  @override
  String get peerShareCopy => 'Copiar';

  @override
  String get peerShareSend => 'Enviar';

  @override
  String get peerShareCopied => 'Copiado. Pégalo en el chat con tu amigo.';

  @override
  String get peerReceiveTitle => 'Pedir ayuda a tus amigos';

  @override
  String get peerReceiveSubtitle => 'Si no puedes conectarte de otra forma';

  @override
  String peerReceiveBody(String action) {
    return 'Pídele a algún amigo al que le funcione Fortiva que abra Configuración en Fortiva y toque «$action». Luego recibe lo que necesitas desde su teléfono de cualquiera de estas formas.';
  }

  @override
  String peerReceiveBodyIos(String action, String copy) {
    return 'Pídele a algún amigo que tenga Fortiva en Android o en una computadora que abra Configuración en Fortiva y toque «$action». Luego pídele que toque «$copy» y te envíe el texto en un mensaje, y pégalo aquí cuando te llegue.';
  }

  @override
  String get peerReceivePhotograph => 'Fotografiar los códigos de tu amigo';

  @override
  String get peerReceivePhotographNext => 'Fotografiar el siguiente código';

  @override
  String peerReceiveProgress(int have, int total) {
    return '$have de $total códigos leídos';
  }

  @override
  String get peerReceiveFile => 'Abrir el archivo que te envió tu amigo';

  @override
  String get peerReceivePaste => 'Pegar lo que te envió tu amigo';

  @override
  String get peerReceiveNoCode =>
      'No se encontró ningún código en esa foto. Acerca más el teléfono, con todo el código a la vista.';

  @override
  String get peerReceiveRefused =>
      'Fortiva no puede usar eso. Pide a tu amigo que lo envíe de nuevo.';

  @override
  String get peerReceiveNotNewer =>
      'Ya tienes esto, o algo más reciente. Intenta conectarte de nuevo o pídele ayuda a otro amigo.';

  @override
  String get peerReceiveTaken => 'Listo. Toca el botón para conectarte.';

  @override
  String get peerReceiveUnavailable =>
      'Este teléfono no puede hacer eso. Prueba de otra forma.';

  @override
  String get peerReceiveNothingToPaste =>
      'Aún no has copiado nada. Copia lo que te envió tu amigo y vuelve a tocar aquí.';

  @override
  String get peerOfferBody =>
      '¿Sigues sin poder conectarte? Si Fortiva le funciona a algún amigo, puede ayudarte desde su teléfono.';

  @override
  String get peerOfferBodyIos =>
      '¿Sigues sin poder conectarte? Si algún amigo tiene Fortiva en Android o en una computadora, puede ayudarte.';

  @override
  String get peerReceiveAgain =>
      'Ya tienes este código. Pídele a tu amigo que te muestre el siguiente.';

  @override
  String get peerReceivePasteNotOurs =>
      'Lo que copiaste no es de Fortiva. Copia el mensaje completo de tu amigo y vuelve a intentarlo.';

  @override
  String peerReceiveNoPhoto(String action) {
    return 'La cámara no devolvió la foto. Toma la foto con la app de cámara y luego toca «$action».';
  }

  @override
  String get peerReceiveFileHint =>
      'Los archivos de apps de mensajería a veces deben guardarse primero en Descargas.';

  @override
  String get homeTryingBackup =>
      'Ninguna otra opción se conectó. Ahora probamos una red de respaldo.';

  @override
  String get homeConnectedBackup => 'Conectado a través de una red de respaldo';

  @override
  String get backupNetwork => 'RED DE RESPALDO';

  @override
  String get backupNetworkTitle => 'Red de respaldo';

  @override
  String get backupNetworkCaption =>
      'Se usa cuando nada más se conecta. Puede ser más lenta que nuestros servidores.';

  @override
  String get backupNetworkPlace => 'Ubicación elegida automáticamente';

  @override
  String get speedTestStart => 'Iniciar prueba';

  @override
  String get speedTestAgain => 'Probar de nuevo';

  @override
  String get speedTestRunning => 'Probando';

  @override
  String get speedTestIdle => 'Mira qué tan rápida es tu conexión ahora mismo.';

  @override
  String get speedTestPhasePing => 'Comprobando el tiempo de respuesta';

  @override
  String get speedTestPhaseDownload => 'Midiendo la velocidad de descarga';

  @override
  String get speedTestPhaseUpload => 'Midiendo la velocidad de subida';

  @override
  String get speedTestDone => 'Prueba terminada';

  @override
  String get speedTestFailed =>
      'La prueba no pudo terminar. Revisa tu conexión a internet e inténtalo de nuevo.';

  @override
  String get speedTestUnit => 'Mbps';

  @override
  String get ipAddressLabel => 'Dirección IP';

  @override
  String get ipCopied => 'Dirección copiada';

  @override
  String get ipLocation => 'Ubicación';

  @override
  String get ipProvider => 'Proveedor de internet';

  @override
  String get ipOrganization => 'Organización';

  @override
  String get ipTimeZone => 'Zona horaria';

  @override
  String get ipCoordinates => 'Coordenadas';

  @override
  String get ipCheckFailed => 'No se pudo comprobar tu dirección';

  @override
  String get historyAverage => 'Promedio';

  @override
  String get historyRecentDays => 'Últimos días';

  @override
  String yesterdayAt(String time) {
    return 'Ayer a las $time';
  }

  @override
  String dateAt(String date, String time) {
    return '$date a las $time';
  }

  @override
  String durationSeconds(int seconds) {
    return '$seconds s';
  }

  @override
  String get stageOwn => 'Servidores de Fortiva';

  @override
  String get stageCommunity => 'Servidores de la comunidad';

  @override
  String get stageCommunityIos => 'Servidores compartidos de Fortiva';

  @override
  String stageProgress(int n, int total) {
    return 'Etapa $n de $total';
  }

  @override
  String get stageTryingOwn => 'Probando los servidores de Fortiva';

  @override
  String get stageTryingCommunity => 'Probando servidores de la comunidad';

  @override
  String get stageTryingCommunityIos =>
      'Probando los servidores compartidos de Fortiva';

  @override
  String get stageOwnFailedTryingCommunity =>
      'Los servidores de Fortiva no se conectaron aquí. Ahora probamos servidores de la comunidad.';

  @override
  String get stageOwnFailedTryingCommunityIos =>
      'Tus servidores no se conectaron aquí. Ahora probamos los servidores compartidos de Fortiva.';

  @override
  String stageLastWorked(String server) {
    return 'Último servidor que funcionó: $server';
  }

  @override
  String stageTriedBlocked(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count rutas probadas, bloqueadas aquí',
      one: '$count ruta probada, bloqueada aquí',
    );
    return '$_temp0';
  }

  @override
  String stageTriedFailed(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count rutas probadas, ninguna se conectó',
      one: '$count ruta probada, no se conectó',
    );
    return '$_temp0';
  }

  @override
  String get stageNotConnected => 'No se conectó';

  @override
  String get stageConnected => 'Conectado aquí';

  @override
  String get stageSkipped => 'Omitida esta vez';

  @override
  String stageMoreToCheck(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Faltan $count rutas por probar',
      one: 'Falta $count ruta por probar',
    );
    return '$_temp0';
  }

  @override
  String stageNextTry(String stage, String time) {
    return 'Próximo intento en $time, empezando por $stage';
  }

  @override
  String get searchSlowHint =>
      'Esto puede tardar un minuto o dos. Toca el botón para detener la búsqueda.';

  @override
  String get searchStopped => 'Búsqueda detenida';

  @override
  String get homeConnectedCommunity =>
      'Conectado a través de un servidor de la comunidad';

  @override
  String get stageGettingServers => 'Obteniendo tus servidores';

  @override
  String stageNextTryStarting(String stage) {
    return 'El próximo intento empieza ahora por $stage';
  }

  @override
  String get vpnPermissionDenied =>
      'Android no recibió la aprobación para la conexión VPN. Inténtalo de nuevo y elige «Aceptar» cuando Android pregunte.';

  @override
  String vpnPermissionBlockedBy(String app) {
    return '$app está configurada como «VPN siempre activada», así que Android no deja iniciar otra VPN. Abre la configuración de VPN, desactiva «VPN siempre activada» para $app y vuelve a intentarlo.';
  }

  @override
  String get vpnPermissionBlocked =>
      'Android cerró la solicitud de permiso de VPN. Si otra app de VPN está configurada como «VPN siempre activada», desactívalo en la configuración de VPN y vuelve a intentarlo.';

  @override
  String get vpnPermissionUnavailable =>
      'Este dispositivo no mostró la solicitud de permiso de VPN. Si otra app de VPN está configurada como «VPN siempre activada», desactívalo. Algunos TV box no permiten ninguna app de VPN.';

  @override
  String get vpnPermissionGrantedNoLink =>
      'Android permitió la conexión VPN. Vuelve a intentarlo para conectarte.';

  @override
  String get vpnPermissionTryAgain => 'Intentar de nuevo';

  @override
  String get trayOpen => 'Abrir Fortiva VPN';

  @override
  String get trayQuit => 'Salir de Fortiva VPN';

  @override
  String get trayStillRunning =>
      'Fortiva VPN sigue en marcha. Usa su icono para abrirlo, desconectarte o salir.';

  @override
  String get eventGiftTitle => 'Un regalo para ti';

  @override
  String eventGiftBody(String amount, String date) {
    return 'Recibe $amount de datos extra cada día hasta el $date.';
  }

  @override
  String get eventGiftButton => 'Recibe tu regalo';

  @override
  String eventGiftAdded(String amount, String date) {
    return 'Regalo añadido: $amount de datos extra al día hasta el $date.';
  }

  @override
  String get eventGiftWaiting => 'Tu regalo te espera';

  @override
  String get eventGiftGetIt => 'Recibirlo';

  @override
  String get eventGiftTryAgain => 'No se añadió el regalo. Inténtalo de nuevo.';

  @override
  String get eventGiftClose => 'Cerrar';

  @override
  String eventGiftQuotaPart(String amount) {
    return 'Incluye un regalo diario de $amount';
  }

  @override
  String eventGiftDays(int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$days días',
      one: '$days día',
    );
    return '$_temp0';
  }

  @override
  String eventGiftPremiumBody(String days, String date) {
    return 'Recibe $days de Premium para cuando termine tu Premium actual. Puedes aceptar el regalo hasta el $date.';
  }

  @override
  String eventGiftPremiumAdded(String days) {
    return 'Regalo añadido: $days de Premium.';
  }

  @override
  String eventGiftPremiumUntil(String date) {
    return 'Tu Premium ahora dura hasta el $date.';
  }

  @override
  String codeTermsTitle(String code) {
    return 'Código $code';
  }

  @override
  String codeGiftLine(String amount, int days) {
    String _temp0 = intl.Intl.pluralLogic(
      days,
      locale: localeName,
      other: '$amount más de datos al día, durante $days días',
      one: '$amount más de datos al día, durante 1 día',
    );
    return '$_temp0';
  }

  @override
  String codeGiftDaily(String amount) {
    return '$amount más de datos al día';
  }

  @override
  String codeDiscountLine(int percent) {
    return '$percent % de descuento en Premium';
  }

  @override
  String codeDiscountMonths(int percent, int months) {
    String _temp0 = intl.Intl.pluralLogic(
      months,
      locale: localeName,
      other: '$percent % de descuento en Premium los primeros $months meses',
      one: '$percent % de descuento en Premium el primer mes',
    );
    return '$_temp0';
  }

  @override
  String codeBuyBy(String date) {
    return 'Compra Premium antes del $date para obtener el descuento.';
  }

  @override
  String get codeNewSubscribers => 'Solo si nunca tuviste Premium.';

  @override
  String get codeNothingHere =>
      'Este código no añade nada en este dispositivo. Ingresarlo apoya a su creador.';

  @override
  String codeUntil(String date) {
    return 'Puedes ingresar este código hasta el $date.';
  }

  @override
  String codeTermsChange(String date) {
    return 'Sus condiciones cambian el $date.';
  }

  @override
  String get codeEnded => 'Este código terminó.';

  @override
  String get codePaused => 'Este código está en pausa. Inténtalo más tarde.';

  @override
  String get codeNotStarted => 'Este código aún no empezó.';

  @override
  String get codeAlreadyUsed => 'Este dispositivo ya usa este código.';

  @override
  String get codeOneOnly =>
      'Este dispositivo ya usa el código de otro creador.';

  @override
  String get codeNotEligible =>
      'Este código es solo para personas nuevas en Fortiva.';

  @override
  String get codeApplied => 'Código aplicado.';

  @override
  String codeAppliedGift(String amount, String date) {
    return 'Código aplicado. $amount más de datos al día hasta el $date.';
  }

  @override
  String codeAppliedDiscount(int percent, String date) {
    return 'Código aplicado. $percent % de descuento en Premium hasta el $date.';
  }

  @override
  String get creatorCodeEnter => 'Ingresar el código de un creador';

  @override
  String get creatorCodeLine => 'Un código de un video o una publicación';

  @override
  String yourCodeTitle(String code) {
    return 'Tu código: $code';
  }

  @override
  String yourCodeGift(String amount, String date) {
    return '$amount más de datos al día hasta el $date';
  }

  @override
  String yourCodeDiscount(int percent, String date) {
    return '$percent % de descuento en Premium hasta el $date';
  }

  @override
  String get yourCodeSupports => 'Apoyas al creador de este código.';

  @override
  String get codeOfferLine => 'Precio con el código de tu creador.';

  @override
  String codeOfferNextMonths(int count, String price) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Luego $price al mes por $count meses más.',
      one: 'Luego $price por 1 mes más.',
    );
    return '$_temp0';
  }

  @override
  String get codeOfferNotHere =>
      'El precio con el código de tu creador no está disponible aquí. Este es el precio habitual.';

  @override
  String get codeOfferNotHereDiscount =>
      'El precio con el código de tu creador no está disponible aquí.';
}
