import '../../api/api_routes.dart';
import '../../api/bootstrap.dart';
import '../../core/form_factor.dart';
import '../../core/play_track.dart';
import '../../utils/carrier_name.dart';
import 'checklist_settings.dart';
import 'connection_data.dart';
import 'psiphon_settings.dart';
import 'stall_watch_settings.dart';
import 'version_info.dart';

/// Announcement model for in-app messages
class Announcement {
  final String id;
  final String title;
  final String message;
  final String type; // e.g., 'info', 'warning', 'promo'
  final bool dismissible;

  const Announcement({
    required this.id,
    required this.title,
    required this.message,
    required this.type,
    required this.dismissible,
  });

  factory Announcement.fromJson(Map<String, dynamic> json) {
    return Announcement(
      id: json['id'] as String,
      title: json['title'] as String,
      message: json['message'] as String,
      type: json['type'] as String? ?? 'info',
      dismissible: json['dismissible'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'message': message,
      'type': type,
      'dismissible': dismissible,
    };
  }
}

/// Feature flags for controlling app behavior
class FeatureFlags {
  final bool showPremiumUpsell;
  final bool enableServerPing;

  /// Whether Settings shows the row that explains Android's own block of
  /// connections without a VPN (KillSwitchStatus). Off unless the config
  /// sends true. The app never turns that block on itself.
  final bool enableKillSwitch;
  final bool enableSplitTunneling;

  /// Whether to show the invite screen and offer to accept a code.
  ///
  /// Defaults to false, unlike the flags above, so a build that cannot
  /// reach the config endpoint hides the feature rather than showing an
  /// entry point into endpoints the backend may not have yet.
  final bool enableReferrals;

  /// The share of the daily allowance used, in percent (1 to 100), after
  /// which the home data line offers invites, before the allowance runs
  /// out. Null, which shows no link, when the backend sends none: it sends
  /// one only while [enableReferrals] is on and its INVITE_NUDGE_PERCENT is
  /// set. The app holds no number of its own.
  final int? inviteNudgePercent;

  /// Which invite rule the backend runs: "flat" (a fixed amount per
  /// friend) or "tree" (friends fill slots in pairs, and the bonus is
  /// live). Null when the config sent neither, which an older backend
  /// does: the rule is then not known until the referral answer says it.
  /// The home screen reads it to open the introduction to the invite tree
  /// once, without asking every phone for its referral answer at launch.
  final String? referralRules;

  /// How to split the TLS hello on TLS links, for example
  /// `tlshello,10-20,10-20`, or empty for not at all. See TlsFragment.
  final String tlsFragment;

  /// Whether the core holds other doors next to the one it dials, and moves
  /// to them when that one fails. See StandbyDoors.
  final bool standbyDoors;

  /// Whether the app may ask for a Google Play rating. Off by default, so
  /// the team can stop the asks for every phone without a release. See
  /// ReviewPrompt.
  final bool reviewPrompt;

  /// Whether the limit sheet opens: what a tap on Connect shows once the
  /// daily data is used up, and what the home screen shows by itself once
  /// per refill. The sheet says when the data refills and lists the free
  /// ways to more data, so it is not an offer, and every phone gets it.
  /// Its Premium row needs the backend's offer gate on top
  /// (BillingState.upsellOn). On unless the config sends
  /// `limit_sheet: false`, so a config without the key, an older backend
  /// and a phone that could not load the config all get it. See
  /// showLimitSheet.
  final bool limitSheet;

  /// Whether the app watches a live tunnel for one that carries nothing,
  /// and looks for another door when it finds one. On unless the config
  /// sends `stall_watch: false`, like [limitSheet], so the team can stop it
  /// for every phone without a release. See StallWatch.
  final bool stallWatch;

  /// Whether the app's own calls stay off our API host while the tunnel
  /// goes through a community server: through the tunnel they then go only
  /// to the relays (ApiClient.relaysOnCommunity). Off unless the config
  /// sends `api_via_relays_on_community: true`.
  final bool apiViaRelaysOnCommunity;

  /// Whether a tunnel through a community server keeps checking our own
  /// servers and moves back to one when it opens (StandbyDoors.ownBehind).
  /// Off unless the config sends `move_back_to_own: true`.
  final bool moveBackToOwn;

  /// How often the tunnel's process checks our own servers again while it
  /// is on a community server, from `move_back_every_s`. Null when the
  /// config sends none, or a value below [moveBackFloor]: the tunnel then
  /// leaves the checks to the core's own timing.
  final Duration? moveBackEvery;

  /// Whether a tunnel on a shared link that only stood in for this
  /// device's own servers moves to them once they arrive (StandInMove).
  /// On unless the config sends `move_off_stand_in: false`, like
  /// [stallWatch], so the team can stop the move for every phone without
  /// a release.
  final bool moveOffStandIn;

  /// The keys of the three switches above, which [AppConfig.fromJson] also
  /// reads at the top level of the config.
  static const communityKeys = [
    'api_via_relays_on_community',
    'move_back_to_own',
    'move_back_every_s',
  ];

  /// The shortest [moveBackEvery] the app takes. A guard against a value
  /// that would probe every few seconds, not a default: the interval
  /// itself only ever comes from the backend.
  static const moveBackFloor = Duration(seconds: 30);

  const FeatureFlags({
    this.showPremiumUpsell = true,
    this.enableServerPing = true,
    this.enableKillSwitch = false,
    this.enableSplitTunneling = false,
    this.enableReferrals = false,
    this.inviteNudgePercent,
    this.referralRules,
    this.tlsFragment = '',
    this.standbyDoors = false,
    this.reviewPrompt = false,
    this.limitSheet = true,
    this.stallWatch = true,
    this.apiViaRelaysOnCommunity = false,
    this.moveBackToOwn = false,
    this.moveBackEvery,
    this.moveOffStandIn = true,
  });

  factory FeatureFlags.fromJson(Map<String, dynamic> json) {
    return FeatureFlags(
      showPremiumUpsell: json['show_premium_upsell'] as bool? ?? true,
      enableServerPing: json['enable_server_ping'] as bool? ?? true,
      // Read without a cast, as review_prompt is below.
      enableKillSwitch: json['enable_kill_switch'] == true,
      enableSplitTunneling: json['enable_split_tunneling'] as bool? ?? false,
      enableReferrals: json['enable_referrals'] as bool? ?? false,
      tlsFragment: json['tls_fragment'] as String? ?? '',
      standbyDoors: json['standby_doors'] as bool? ?? false,
      // Read without a cast, unlike the keys above: a value of the wrong
      // type in a strict cast throws away the whole config, update rules
      // included, and this flag is not worth that. The same goes for the
      // one after it, which only an explicit false turns off.
      reviewPrompt: json['review_prompt'] == true,
      limitSheet: json['limit_sheet'] != false,
      stallWatch: json['stall_watch'] != false,
      inviteNudgePercent: _percent(json['invite_nudge_percent']),
      referralRules: _rules(json['referral_rules']),
      apiViaRelaysOnCommunity: json['api_via_relays_on_community'] == true,
      moveBackToOwn: json['move_back_to_own'] == true,
      moveBackEvery: _moveBackEvery(json['move_back_every_s']),
      moveOffStandIn: json['move_off_stand_in'] != false,
    );
  }

  /// [value] in seconds as a duration, when it is a whole number of at
  /// least [moveBackFloor]. Null otherwise. Read without a cast, as
  /// review_prompt is.
  static Duration? _moveBackEvery(Object? value) =>
      value is int && value >= moveBackFloor.inSeconds
      ? Duration(seconds: value)
      : null;

  /// [value] when it is a whole percent from 1 to 100, else null. Read
  /// without a cast, as review_prompt is: a value of the wrong type must
  /// not throw away the whole config.
  /// [value] when it is a rule the app knows, else null. Read without a
  /// cast, as review_prompt is.
  static String? _rules(Object? value) =>
      value == 'flat' || value == 'tree' ? value as String : null;

  static int? _percent(Object? value) =>
      value is int && value >= 1 && value <= 100 ? value : null;

  Map<String, dynamic> toJson() {
    return {
      'show_premium_upsell': showPremiumUpsell,
      'enable_server_ping': enableServerPing,
      'enable_kill_switch': enableKillSwitch,
      'enable_split_tunneling': enableSplitTunneling,
      'enable_referrals': enableReferrals,
      'invite_nudge_percent': inviteNudgePercent,
      'referral_rules': referralRules,
      'tls_fragment': tlsFragment,
      'standby_doors': standbyDoors,
      'review_prompt': reviewPrompt,
      'limit_sheet': limitSheet,
      'stall_watch': stallWatch,
      'api_via_relays_on_community': apiViaRelaysOnCommunity,
      'move_back_to_own': moveBackToOwn,
      if (moveBackEvery case final every?) 'move_back_every_s': every.inSeconds,
      'move_off_stand_in': moveOffStandIn,
    };
  }
}

/// What the size probe measures and how often, from the app config's
/// `size_probe` block. See SizeProbeRunner.
///
/// Every number comes from the backend. A block that is missing, says
/// `enabled: false`, or lacks a number the probe needs reads as null, and
/// null is off: the app has no sizes, interval or wait of its own to fall
/// back on.
class SizeProbeSettings {
  const SizeProbeSettings({
    required this.downSizes,
    required this.upSizes,
    required this.minInterval,
    required this.timeout,
  });

  /// The sizes to download, in bytes, in order.
  final List<int> downSizes;

  /// The sizes to upload, in bytes, in order.
  final List<int> upSizes;

  /// The shortest time between two runs on one network.
  final Duration minInterval;

  /// How long one transfer gets.
  final Duration timeout;

  /// Whether ApiClient may give each call a connection of its own on a
  /// network where the probe found the cut (SizeCut), from the block's
  /// `api_fresh_connections` ([AppConfig.apiFreshConnections]). Read
  /// whether or not the probe is on, so the backend can turn both off
  /// together. Only a JSON false turns it off, so a backend that does not
  /// send it leaves it on.
  static bool freshConnectionsIn(Object? json) =>
      !(json is Map && json['api_fresh_connections'] == false);

  /// The settings in [json], or null when the probe is off. Read without a
  /// cast, so a bad value turns the probe off and never throws away the
  /// rest of the config. A size that is not a whole number above zero is
  /// skipped.
  static SizeProbeSettings? fromJson(Object? json) {
    if (json is! Map || json['enabled'] != true) return null;
    final minutes = json['min_interval_minutes'];
    final ms = json['timeout_ms'];
    if (minutes is! int || minutes <= 0 || ms is! int || ms <= 0) return null;
    final down = _sizes(json['down_sizes']);
    final up = _sizes(json['up_sizes']);
    if (down.isEmpty && up.isEmpty) return null;
    return SizeProbeSettings(
      downSizes: down,
      upSizes: up,
      minInterval: Duration(minutes: minutes),
      timeout: Duration(milliseconds: ms),
    );
  }

  static List<int> _sizes(Object? value) => value is List
      ? List.unmodifiable([
          for (final v in value)
            if (v is int && v > 0) v,
        ])
      : const [];

  Map<String, dynamic> toJson() => {
    'enabled': true,
    'down_sizes': downSizes,
    'up_sizes': upSizes,
    'min_interval_minutes': minInterval.inMinutes,
    'timeout_ms': timeout.inMilliseconds,
  };
}

/// Which phones the APN guide on the home screen is for, from the app
/// config's `apn_guide` block. See ApnGuide.
///
/// The guide asks people to change a setting of their phone, so it shows
/// only where the backend says. A block that is missing (any backend from
/// before the guide), says `enabled: false`, or names no brand or no
/// carrier reads as null, and null is off. Read without a cast, so a bad
/// value turns the guide off and never throws away the rest of the config.
class ApnGuideSettings {
  const ApnGuideSettings._({required this.brands, required this.carriers});

  /// The makers the guide is for, lower-cased, as Android's
  /// Build.MANUFACTURER is compared with them: "samsung".
  final Set<String> brands;

  /// The operators the guide is for, each in the spelling the backend
  /// files it under (CarrierName.normalise), lower-cased.
  final Set<String> carriers;

  /// The settings in [json], or null when the guide is off.
  static ApnGuideSettings? fromJson(Object? json) {
    if (json is! Map || json['enabled'] != true) return null;
    final brands = _names(json['brands'], _brand);
    final carriers = _names(json['carriers'], _operator);
    if (brands.isEmpty || carriers.isEmpty) return null;
    return ApnGuideSettings._(brands: brands, carriers: carriers);
  }

  /// Whether the guide is for phones [manufacturer] makes.
  bool coversBrand(String? manufacturer) {
    final brand = _brand(manufacturer);
    return brand != null && brands.contains(brand);
  }

  /// Whether the guide is for the operator [carrier] names, in any of the
  /// spellings CarrierName knows.
  bool coversCarrier(String? carrier) {
    final operator = _operator(carrier);
    return operator != null && carriers.contains(operator);
  }

  static String? _brand(String? name) {
    final brand = name?.trim().toLowerCase() ?? '';
    return brand.isEmpty ? null : brand;
  }

  static String? _operator(String? name) =>
      CarrierName.normalise(name)?.toLowerCase();

  /// The names in [value] that [clean] keeps, or none when it is not a
  /// list. A name that is not text is skipped.
  static Set<String> _names(Object? value, String? Function(String) clean) =>
      value is List
      ? Set.unmodifiable({
          for (final v in value)
            if (v is String) ?clean(v),
        })
      : const <String>{};

  Map<String, dynamic> toJson() => {
    'enabled': true,
    'brands': brands.toList(),
    'carriers': carriers.toList(),
  };
}

/// Force update configuration
class ForceUpdate {
  final PlatformVersion ios;

  /// `android`, the rules an Android build follows when the backend sends
  /// no block for its own Google Play track, and the rules of a phone
  /// build on a TV ([androidFor]). Every build made before TVs had a track
  /// of their own reads only this block, and cannot say whether it runs on
  /// a TV, so the backend sends here the older of the two tracks' versions.
  final PlatformVersion android;

  /// `android_phone`: the rules of Google Play's phone track, or null when
  /// the backend sent none or sent one that cannot be read.
  final PlatformVersion? androidPhone;

  /// `android_tv`: the rules of Google Play's TV track, or null when the
  /// backend sent none or sent one that cannot be read.
  final PlatformVersion? androidTv;

  /// Absent from a backend that does not know Windows yet, and then a
  /// Windows build is offered no update.
  final PlatformVersion? windows;

  /// The same for macOS.
  final PlatformVersion? macos;

  const ForceUpdate({
    required this.ios,
    required this.android,
    this.androidPhone,
    this.androidTv,
    this.windows,
    this.macos,
  });

  /// The Android rules for a build made for [track] (PlayTrack) that runs
  /// on a TV when [onTv] is true (FormFactor.isTv).
  ///
  /// The TV build reads the TV track's block. A phone build reads the
  /// phone track's block on a phone, and [android] on a TV. Each reads
  /// [android] when its block is missing. Any track value other than `tv`
  /// counts as the phone track.
  ///
  /// A phone build on a TV cannot tell which track Google Play updates it
  /// from. A TV that got it from Google Play before TVs had a track of
  /// their own gets its updates from the TV track after the switch, and
  /// that track can be some days behind the phone track. A box that counts
  /// as a TV here but lacks leanback still gets its updates from the phone
  /// track. [android] holds the older of the two tracks' versions, so it
  /// never asks such a copy for a version its track does not have. A TV
  /// that installed the APK follows it too, so it can be asked to update
  /// some days after phones are.
  PlatformVersion androidFor(String track, {required bool onTv}) {
    if (track == PlayTrack.tv) return androidTv ?? android;
    if (onTv) return android;
    return androidPhone ?? android;
  }

  /// The Android rules this build follows: [androidFor] the track it was
  /// made for (PlayTrack.current), on the device it runs on.
  PlatformVersion get androidForThisBuild =>
      androidFor(PlayTrack.current, onTv: FormFactor.isTv);

  factory ForceUpdate.fromJson(Map<String, dynamic> json) {
    final windows = json['windows'];
    final macos = json['macos'];
    return ForceUpdate(
      ios: PlatformVersion.fromJson(json['ios'] as Map<String, dynamic>),
      android: PlatformVersion.fromJson(
        json['android'] as Map<String, dynamic>,
      ),
      androidPhone: _trackRules(json['android_phone']),
      androidTv: _trackRules(json['android_tv']),
      windows: windows is Map<String, dynamic>
          ? PlatformVersion.fromJson(windows)
          : null,
      macos: macos is Map<String, dynamic>
          ? PlatformVersion.fromJson(macos)
          : null,
    );
  }

  /// One track's block, or null when it is missing or cannot be read.
  /// Never throws, because a throw here loses the whole config. The build
  /// then follows [android], whose minimum is never newer than either
  /// track's, so a bad block cannot lock anyone out.
  static PlatformVersion? _trackRules(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    try {
      return PlatformVersion.fromJson(value);
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> toJson() {
    return {
      'ios': ios.toJson(),
      'android': android.toJson(),
      if (androidPhone case final phone?) 'android_phone': phone.toJson(),
      if (androidTv case final tv?) 'android_tv': tv.toJson(),
      if (windows case final windows?) 'windows': windows.toJson(),
      if (macos case final macos?) 'macos': macos.toJson(),
    };
  }
}

/// App configuration from backend
class AppConfig {
  final String privacyPolicyUrl;
  final String termsOfServiceUrl;
  final String eulaUrl;
  final String supportEmail;
  final String? supportUrl;
  final String? faqUrl;
  final ForceUpdate forceUpdate;
  final bool maintenanceMode;
  final String? maintenanceMessage;
  final List<Announcement> announcements;
  final FeatureFlags featureFlags;

  /// How the connect checklist runs, or null when the backend sent no
  /// `checklist` block. See [ChecklistSettings].
  final ChecklistSettings? checklist;

  /// The relays to try when a call to the backend cannot get through, or
  /// null when the backend did not say. See [ApiRelay].
  final List<ApiRelay>? apiRelays;

  /// More places the fallback file is published (Bootstrap), or null when
  /// the backend did not say.
  final List<String>? bootstrapMirrors;

  /// How many days copies of a deleted account stay in our server logs.
  /// The delete-account confirmation names it. Null when the backend did
  /// not say, and then the confirmation names no number, so the promise is
  /// set by the backend alone.
  final int? deletedDataRetentionDays;

  /// What the size probe measures, or null when it is off. See
  /// [SizeProbeSettings].
  final SizeProbeSettings? sizeProbe;

  /// Whether ApiClient may give each call a connection of its own where
  /// the size probe found the cut, from the `size_probe` block's
  /// `api_fresh_connections`, also when the probe is off. On unless the
  /// backend sends false. See [SizeProbeSettings.freshConnectionsIn].
  final bool apiFreshConnections;

  /// Whether the app records what each connect tap did and sends it to
  /// POST /devices/{id}/connect-traces (ConnectTraces), from the
  /// `connect_trace` block's `enabled`. A missing block is off.
  final bool connectTrace;

  /// Which phones the APN guide is for, or null when it is off. See
  /// [ApnGuideSettings].
  final ApnGuideSettings? apnGuide;

  /// What the backend asks the phone to measure about its connections. All
  /// off when the block is missing. See [ConnectionData].
  final ConnectionData connectionData;

  /// The backup network, or null when it is off. See [PsiphonSettings].
  final PsiphonSettings? psiphon;

  /// How the stall watch decides. The built-in numbers when the block is
  /// missing. See [StallWatchSettings].
  final StallWatchSettings stallWatch;

  const AppConfig({
    required this.privacyPolicyUrl,
    required this.termsOfServiceUrl,
    required this.eulaUrl,
    required this.supportEmail,
    this.supportUrl,
    this.faqUrl,
    required this.forceUpdate,
    this.maintenanceMode = false,
    this.maintenanceMessage,
    this.announcements = const [],
    this.featureFlags = const FeatureFlags(),
    this.checklist,
    this.apiRelays,
    this.bootstrapMirrors,
    this.deletedDataRetentionDays,
    this.sizeProbe,
    this.apiFreshConnections = true,
    this.connectTrace = false,
    this.apnGuide,
    this.connectionData = ConnectionData.off,
    this.psiphon,
    this.stallWatch = StallWatchSettings.builtIn,
  });

  factory AppConfig.fromJson(Map<String, dynamic> json) {
    return AppConfig(
      privacyPolicyUrl: json['privacy_policy_url'] as String,
      termsOfServiceUrl: json['terms_of_service_url'] as String,
      eulaUrl: json['eula_url'] as String,
      supportEmail: json['support_email'] as String,
      supportUrl: json['support_url'] as String?,
      faqUrl: json['faq_url'] as String?,
      forceUpdate: ForceUpdate.fromJson(
        json['force_update'] as Map<String, dynamic>,
      ),
      maintenanceMode: json['maintenance_mode'] as bool? ?? false,
      maintenanceMessage: json['maintenance_message'] as String?,
      announcements:
          (json['announcements'] as List<dynamic>?)
              ?.map((e) => Announcement.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      featureFlags: _flags(json),
      checklist: ChecklistSettings.fromJson(json['checklist']),
      apiRelays: ApiRelays.parse(json['api_relays']),
      bootstrapMirrors: json['bootstrap_mirrors'] is List
          ? Bootstrap.httpsOnly(json['bootstrap_mirrors'])
          : null,
      deletedDataRetentionDays: _positiveInt(
        json['deleted_data_retention_days'],
      ),
      sizeProbe: SizeProbeSettings.fromJson(json['size_probe']),
      apiFreshConnections: SizeProbeSettings.freshConnectionsIn(
        json['size_probe'],
      ),
      connectTrace: connectTraceOn(json['connect_trace']),
      apnGuide: ApnGuideSettings.fromJson(json['apn_guide']),
      connectionData: ConnectionData.fromJson(json['connection_data']),
      psiphon: PsiphonSettings.fromJson(json['psiphon']),
      stallWatch: StallWatchSettings.fromJson(json['stall_watch']),
    );
  }

  /// The `feature_flags` block of [json]. The switches for community links
  /// ([FeatureFlags.communityKeys]) are read there, and at the top level of
  /// the config when the block does not have them, so either place the
  /// backend puts them in works.
  static FeatureFlags _flags(Map<String, dynamic> json) {
    final block = json['feature_flags'] as Map<String, dynamic>?;
    final top = {
      for (final key in FeatureFlags.communityKeys)
        if (json.containsKey(key) && !(block?.containsKey(key) ?? false))
          key: json[key],
    };
    if (block == null && top.isEmpty) return const FeatureFlags();
    return FeatureFlags.fromJson({...?block, ...top});
  }

  /// Whether the `connect_trace` block [json] turns the trace on. Read
  /// without a cast, like the other optional blocks: anything but a block
  /// that says `enabled: true` is off, and never throws away the rest of
  /// the config.
  static bool connectTraceOn(Object? json) =>
      json is Map && json['enabled'] == true;

  /// Read without a cast, like feature_flags.review_prompt: a value of the
  /// wrong type must not throw away the whole config. Anything that is not
  /// a whole number above zero reads as null.
  static int? _positiveInt(Object? value) =>
      value is int && value > 0 ? value : null;

  Map<String, dynamic> toJson() {
    return {
      'privacy_policy_url': privacyPolicyUrl,
      'terms_of_service_url': termsOfServiceUrl,
      'eula_url': eulaUrl,
      'support_email': supportEmail,
      'support_url': supportUrl,
      'faq_url': faqUrl,
      'force_update': forceUpdate.toJson(),
      'maintenance_mode': maintenanceMode,
      'maintenance_message': maintenanceMessage,
      'announcements': announcements.map((a) => a.toJson()).toList(),
      'feature_flags': featureFlags.toJson(),
      if (checklist case final checklist?) 'checklist': checklist.toJson(),
      if (apiRelays != null)
        'api_relays': [for (final r in apiRelays!) r.toJson()],
      if (bootstrapMirrors != null) 'bootstrap_mirrors': bootstrapMirrors,
      if (deletedDataRetentionDays != null)
        'deleted_data_retention_days': deletedDataRetentionDays,
      if (sizeProbe case final sizeProbe?)
        'size_probe': {
          ...sizeProbe.toJson(),
          'api_fresh_connections': apiFreshConnections,
        }
      else if (!apiFreshConnections)
        'size_probe': {'enabled': false, 'api_fresh_connections': false},
      if (connectTrace) 'connect_trace': {'enabled': true},
      if (apnGuide case final apnGuide?) 'apn_guide': apnGuide.toJson(),
      if (psiphon case final psiphon?) 'psiphon': psiphon.toJson(),
      'stall_watch': stallWatch.toJson(),
    };
  }
}
