import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'device_identity.dart';
import '../core/store_rules.dart';
import '../data/models/door_outbound.dart';
import '../data/models/gift_event.dart';
import '../data/models/probe_candidate.dart';
import '../data/models/server.dart';
import '../data/models/server_location.dart';
import '../data/models/variant_test.dart';

/// The slice of [ConfigService] that [ServerRepository] depends on.
///
/// Exists so the repository can be exercised against a fake without a
/// network stack. [ConfigService] itself is a singleton with a private
/// constructor, which cannot be subclassed from another library.
abstract interface class ServerConfigSource {
  Future<List<Server>> getOfficialConfigs();
  Future<List<String>> getCommunityConfigs();
}

/// The slice [CandidateProber] depends on, for the same reason.
abstract interface class CandidateSource {
  Future<List<ProbeCandidate>> getProbeCandidates();
}

/// Service for fetching VPN server configurations
class ConfigService implements ServerConfigSource, CandidateSource {
  static final ConfigService _instance = ConfigService._internal();
  factory ConfigService() => _instance;
  ConfigService._internal()
    : _client = ApiClient(),
      _deviceId = _knownDeviceId,
      _language = (() => _cleanLanguage(language));

  /// A service on [client] whose device id comes from [deviceId], for
  /// tests that have no network and no secure storage. [language] is the
  /// app's language, or null for none.
  @visibleForTesting
  ConfigService.forTest({
    required ApiClient client,
    required String? Function() deviceId,
    String? Function()? language,
  }) : _client = client,
       _deviceId = deviceId,
       _language = (() => _cleanLanguage(language));

  static String? _knownDeviceId() => DeviceIdentity.instance.known;

  /// The language the app shows, as a code such as "fa". Set at launch
  /// (main.dart). The call for this device's servers sends it, so the gift
  /// card's words come in it. Null leaves it out, and the backend then
  /// uses the language the device registered with.
  static String? Function()? language;

  /// The code [source] gives, or null for none. Never throws.
  static String? _cleanLanguage(String? Function()? source) {
    try {
      final code = source?.call()?.trim();
      return code == null || code.isEmpty ? null : code;
    } catch (e) {
      debugPrint('ConfigService: could not read the language ($e)');
      return null;
    }
  }

  final ApiClient _client;
  final String? Function() _deviceId;
  final String? Function() _language;

  /// The header that names this device on the two shared lists below. The
  /// backend reads it to order a phone's community list, and to add links
  /// to test, by what phones in its own country got through; without it
  /// the phone gets the list for its network, as before. The value is the
  /// device id this app registered and already sends in every
  /// /api/v1/devices/ path. AppConfigService sends it on the config too.
  static const deviceIdHeader = 'X-Device-Id';

  /// [deviceIdHeader] with this device's id, or null when the id is not
  /// known yet in this run or cannot be read, so the call still goes out
  /// without it. It never waits for the id: these lists feed the shared
  /// link fallback, which must start as soon as it did before. The app
  /// reads its id when it registers at launch, so the id is known by the
  /// time these lists are fetched. Never throws.
  Map<String, String>? _deviceHeaders() {
    try {
      final id = _deviceId()?.trim() ?? '';
      return id.isEmpty ? null : {deviceIdHeader: id};
    } catch (e) {
      debugPrint('ConfigService: could not read the device id ($e)');
      return null;
    }
  }

  /// Get all official configs from backend
  ///
  /// GET /api/v1/configs/official
  ///
  /// Returns a list of Server objects parsed from the API response
  @override
  Future<List<Server>> getOfficialConfigs() async {
    final response = await _client.get('/api/v1/configs/official');

    if (response is! List) {
      throw ApiException(
        statusCode: 0,
        message: 'Invalid response format: expected array',
      );
    }

    return response
        .map((json) => Server.fromApiJson(json as Map<String, dynamic>))
        .toList();
  }

  /// Get community configs (from Telegram channels and other sources)
  ///
  /// GET /api/v1/configs/community, with [deviceIdHeader].
  ///
  /// Returns a list of raw connection URI strings. Empty, with no request,
  /// where the app uses no community links ([StoreRules.usesCommunityLinks]).
  @override
  Future<List<String>> getCommunityConfigs() async {
    if (!StoreRules.usesCommunityLinks) return const [];
    final response = await _client.get(
      '/api/v1/configs/community',
      headers: _deviceHeaders(),
    );

    if (response is! List) {
      throw ApiException(
        statusCode: 0,
        message: 'Invalid response format: expected array',
      );
    }

    return response.cast<String>();
  }

  /// Get the links an operator wants measured from this network.
  ///
  /// GET /api/v1/configs/candidates, with [deviceIdHeader]. A phone the
  /// backend places outside Iran gets up to four more after the first
  /// eight, for its own country.
  ///
  /// Almost always empty. These are NOT servers: they are dialled once by
  /// the delay test so the backend can learn whether they work from inside
  /// Iran, and must never be offered to the user as something to connect
  /// through. Malformed rows are dropped rather than failing the batch, so
  /// one bad entry cannot stop the rest being measured.
  ///
  /// Empty, with no request, where the app uses no community links
  /// ([StoreRules.usesCommunityLinks]): a candidate can be one.
  @override
  Future<List<ProbeCandidate>> getProbeCandidates() async {
    if (!StoreRules.usesCommunityLinks) return const [];
    final response = await _client.get(
      '/api/v1/configs/candidates',
      headers: _deviceHeaders(),
    );

    if (response is! List) {
      throw ApiException(
        statusCode: 0,
        message: 'Invalid response format: expected array',
      );
    }

    return [
      for (final row in response)
        if (row is Map<String, dynamic>) ?ProbeCandidate.fromJson(row),
    ];
  }
}

/// Rolling-quota status for the device's dedicated access.
class QuotaStatus {
  final bool unlimited;
  final int limitBytes;
  final int usedBytes;
  final int remainingBytes;
  final bool blocked;
  final DateTime? resetsAt;

  /// How much of [limitBytes] was earned by inviting people. Reported by
  /// the backend so the allowance can be broken down without asking for a
  /// referral code first, which would mint one for every device.
  final int bonusBytes;

  /// How much of [limitBytes] an event's gift adds each day, while the gift
  /// the user took runs (EventGiftState). 0 when there is none, and from a
  /// backend that does not send it.
  final int eventGiftBytes;

  const QuotaStatus({
    required this.unlimited,
    required this.limitBytes,
    required this.usedBytes,
    required this.remainingBytes,
    required this.blocked,
    this.resetsAt,
    this.bonusBytes = 0,
    this.eventGiftBytes = 0,
  });

  factory QuotaStatus.fromJson(Map<String, dynamic> json) {
    final resets = json['resets_at'] as String?;
    return QuotaStatus(
      unlimited: json['unlimited'] as bool? ?? false,
      limitBytes: json['limit_bytes'] as int? ?? 0,
      usedBytes: json['used_bytes'] as int? ?? 0,
      remainingBytes: json['remaining_bytes'] as int? ?? 0,
      blocked: json['blocked'] as bool? ?? false,
      resetsAt: resets == null ? null : DateTime.tryParse(resets),
      bonusBytes: json['bonus_bytes'] as int? ?? 0,
      eventGiftBytes: _bytes(json['event_gift_bytes']),
    );
  }

  /// [value] as a count of bytes: 0 for anything that is not a positive
  /// number, so a malformed field costs only itself.
  static int _bytes(Object? value) =>
      value is num && value.isFinite && value > 0 ? value.toInt() : 0;

  /// This allowance with the backend's keys, as [QuotaStatus.fromJson]
  /// reads them, for an answer kept on the phone (DedicatedState._save and
  /// DedicatedState.adoptQuota).
  Map<String, dynamic> toJson() => {
    'unlimited': unlimited,
    'limit_bytes': limitBytes,
    'used_bytes': usedBytes,
    'remaining_bytes': remainingBytes,
    'blocked': blocked,
    if (resetsAt != null) 'resets_at': resetsAt!.toIso8601String(),
    'bonus_bytes': bonusBytes,
    'event_gift_bytes': eventGiftBytes,
  };

  double get usedFraction =>
      (unlimited || limitBytes == 0) ? 0 : (usedBytes / limitBytes).clamp(0, 1);

  /// Whether any of this allowance came from invites.
  bool get hasReferralBonus => !unlimited && bonusBytes > 0;

  /// Whether an event's gift adds to this allowance now.
  bool get hasEventGift => !unlimited && eventGiftBytes > 0;

  /// This allowance without the line that names an event's gift in it, for
  /// a gift whose event has ended (DedicatedState.quota). The numbers stay
  /// the backend's until its next answer.
  QuotaStatus get withoutEventGiftPart => eventGiftBytes == 0
      ? this
      : QuotaStatus(
          unlimited: unlimited,
          limitBytes: limitBytes,
          usedBytes: usedBytes,
          remainingBytes: remainingBytes,
          blocked: blocked,
          resetsAt: resetsAt,
          bonusBytes: bonusBytes,
        );
}

/// One way into one server: a door, with the link that goes through it.
///
/// The backend returns every door of every reachable server, in the order
/// to try them for the network the request came from. `preferred` marks
/// the one a phone with no memory of its own should dial first.
class DedicatedPath {
  final int serverId;
  final int inboundId;
  final String door;
  final String label;
  final String uri;
  final bool preferred;

  /// Milliseconds the core's door group adds to this door's score: the
  /// backend's measure of how often the door fails in the middle of a
  /// session, which the core's probes cannot see. A door can answer probes
  /// fast and still be left far more often than the others, and without
  /// this the core kept choosing it. 0 for none, and for every door from a
  /// backend older than the field.
  final int penaltyMs;

  /// Whether the backend marks this door's server busy: while it spreads
  /// phones over the servers, that server's panel holds far more than an
  /// even share of the phones online. A tap whose remembered door is on a
  /// busy server then starts where the backend's order starts, when that
  /// is another server (ConnectFlow, [Server.busy]). Only a `true` counts,
  /// so a door from a backend older than the field, or a malformed value,
  /// is not busy. A door marked [drain] is busy too.
  final bool busy;

  /// Whether the backend marks this door's server to be emptied: it is
  /// close to the traffic it may carry this month. A tap whose remembered
  /// door is on such a server starts where the backend's order starts on
  /// every tap, not once a day as for [busy] (ConnectFlow, [Server.drain]).
  /// Only a `true` counts, as for [busy].
  final bool drain;

  /// Whether the backend marks this door's server a spare: Your servers
  /// does not list it (DedicatedState.shownServers), and the app dials it
  /// like any other door. The same on every door of a server. Only a `true`
  /// counts, as for [busy].
  final bool spare;

  /// The backend's own outbound for this door, when it sent one
  /// ([DoorOutbound]). Null for every door from a backend that sends none,
  /// and the door is then dialled from [uri] alone.
  final DoorOutbound? outbound;

  const DedicatedPath({
    required this.serverId,
    required this.inboundId,
    required this.door,
    required this.label,
    required this.uri,
    this.preferred = false,
    this.penaltyMs = 0,
    bool busy = false,
    this.drain = false,
    this.spare = false,
    this.outbound,
  }) : busy = busy || drain;

  /// This door, marked neither [busy] nor [drain].
  DedicatedPath get notBusy => !busy
      ? this
      : DedicatedPath(
          serverId: serverId,
          inboundId: inboundId,
          door: door,
          label: label,
          uri: uri,
          preferred: preferred,
          penaltyMs: penaltyMs,
          spare: spare,
          outbound: outbound,
        );

  factory DedicatedPath.fromJson(Map<String, dynamic> json) => DedicatedPath(
    serverId: (json['server_id'] as num?)?.toInt() ?? 0,
    inboundId: (json['inbound_id'] as num?)?.toInt() ?? 0,
    door: json['door'] as String? ?? '',
    label: json['label'] as String? ?? '',
    uri: json['uri'] as String? ?? '',
    preferred: json['preferred'] as bool? ?? false,
    penaltyMs: penaltyOf(json['penalty_ms']),
    busy: json['busy'] == true,
    drain: json['drain'] == true,
    spare: json['spare'] == true,
    outbound: DoorOutbound.fromPath(json),
  );

  /// The core holds a penalty as a 32-bit number.
  static const maxPenaltyMs = 0x7fffffff;

  /// [value] as a penalty: 0 for anything that is not a positive number,
  /// so a malformed field costs that door its penalty, not the whole list.
  static int penaltyOf(Object? value) {
    if (value is! num || !value.isFinite || value <= 0) return 0;
    return value >= maxPenaltyMs ? maxPenaltyMs : value.toInt();
  }

  bool get isUsable => uri.isNotEmpty && door.isNotEmpty;
}

/// What a test point is told: how often to check every door, and which
/// ClientHello splits to try on the TLS doors. Only a phone the team keeps
/// inside Iran as a test point is sent one.
class TestPointConfig {
  const TestPointConfig({required this.interval, required this.specs});

  final Duration interval;
  final List<String> specs;

  /// Null when the backend sent none, or one that cannot be used.
  static TestPointConfig? fromJson(Object? json) {
    if (json is! Map) return null;
    final seconds = json['interval_seconds'];
    if (seconds is! int || seconds < 60) return null;
    final specs = (json['specs'] as List? ?? const [])
        .whereType<String>()
        .where((s) => s.isNotEmpty)
        .toList();
    return TestPointConfig(
      interval: Duration(seconds: seconds),
      specs: specs,
    );
  }
}

/// A carrier's paired door test, as one phone runs it.
///
/// The backend compares a new ClientHello setting with the current one by
/// having every phone on the carrier check one of its TLS doors twice after
/// it connects: as the phone has it, and as [testUri], one after the other
/// in random order. Nobody's connection changes. See DoorPairRunner.
class DoorPairCheck {
  const DoorPairCheck({
    required this.experimentId,
    required this.serverId,
    required this.door,
    required this.testUri,
    required this.interval,
    required this.gap,
    required this.timeout,
  });

  final int experimentId;

  /// Which of the phone's doors to check: [door] on server [serverId].
  final int serverId;
  final String door;

  /// That door's link with the test's setting written in.
  final String testUri;

  /// At most one round per network this often.
  final Duration interval;

  /// How long between the two checks of a round.
  final Duration gap;

  /// How long each check gets.
  final Duration timeout;

  /// Null when the backend sent none, or one that cannot be used.
  static DoorPairCheck? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['experiment_id'];
    final serverId = json['server_id'];
    final door = json['door'];
    final testUri = json['test_uri'];
    final interval = json['interval_seconds'];
    final gap = json['gap_ms'];
    final timeout = json['timeout_ms'];
    if (id is! int ||
        serverId is! int ||
        door is! String ||
        door.isEmpty ||
        testUri is! String ||
        testUri.isEmpty ||
        interval is! int ||
        interval < 60 ||
        gap is! int ||
        gap < 0 ||
        timeout is! int ||
        timeout <= 0) {
      return null;
    }
    return DoorPairCheck(
      experimentId: id,
      serverId: serverId,
      door: door,
      testUri: testUri,
      interval: Duration(seconds: interval),
      gap: Duration(milliseconds: gap),
      timeout: Duration(milliseconds: timeout),
    );
  }
}

/// What an answer without the server the user picked says about that pick.
enum PickAnswer {
  /// Not now. The pick stays, and a later answer can bring the server.
  later,

  /// The server is gone, or this device may not have it. The app forgets
  /// the pick.
  no;

  /// Null for anything else. The app then reads a missing server as
  /// [later], the same as an answer with no word on it.
  static PickAnswer? fromJson(Object? json) => switch (json) {
    'later' => later,
    'no' => no,
    _ => null,
  };
}

/// The device's own configs plus where it stands against its quota.
class DedicatedConfigs {
  /// One URI per reachable server, already ordered by the backend. The app
  /// should fail over through them locally rather than re-requesting: a
  /// server being down is exactly when the network is least dependable.
  final List<String> configs;

  /// Every door on every reachable server, in the order to try them. Empty
  /// from a backend that predates doors; the app then walks [configs].
  final List<DedicatedPath> paths;
  final QuotaStatus quota;

  /// Set only on a test point. See [TestPointConfig].
  final TestPointConfig? testPoint;

  /// Set while the phone's carrier has a paired door test. See
  /// [DoorPairCheck].
  final DoorPairCheck? doorPair;

  /// Whether this device may use the backup network (PsiphonSettings), or
  /// null from a backend older than the field.
  final bool? psiphon;

  /// Variants of this device's doors to check in the background. See
  /// [VariantTest]. Empty unless the backend's variant tests are on for
  /// this build.
  final List<VariantTest> variantTests;

  /// How the variant tests are run, or null when the answer says nothing
  /// usable, which runs none. See [VariantTestParams].
  final VariantTestParams? variantTestParams;

  /// Other places this device may pick. None of them is in [paths]. Empty
  /// when the answer names none, and from a backend older than the field.
  final List<ServerLocation> locations;

  /// What the answer says about the picked server this call named. Null when
  /// it says nothing.
  final PickAnswer? pick;

  /// An event's gift for this device ([GiftEvent]). Null while there is
  /// none, and from a backend that sends none.
  final GiftEvent? giftEvent;

  /// The backend's answer as it came, so the phone can keep it for a launch
  /// that cannot reach the backend. Null when built in code.
  final Map<String, dynamic>? raw;

  const DedicatedConfigs({
    required this.configs,
    required this.quota,
    this.paths = const [],
    this.testPoint,
    this.doorPair,
    this.psiphon,
    this.variantTests = const [],
    this.variantTestParams,
    this.locations = const [],
    this.pick,
    this.giftEvent,
    this.raw,
  });

  /// Whether the answer uses any of the fields a build that sends `offers`
  /// is given: [DedicatedPath.spare], [locations] or [pick].
  bool get hasOffer =>
      pick != null || locations.isNotEmpty || paths.any((p) => p.spare);

  factory DedicatedConfigs.fromJson(Map<String, dynamic> json) {
    return DedicatedConfigs(
      raw: json,
      configs: (json['configs'] as List? ?? const [])
          .map((e) => e as String)
          .toList(),
      paths: (json['paths'] as List? ?? const [])
          .whereType<Map>()
          .map((m) => DedicatedPath.fromJson(m.cast<String, dynamic>()))
          .where((p) => p.isUsable)
          .toList(),
      quota: QuotaStatus.fromJson(
        (json['quota'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      testPoint: TestPointConfig.fromJson(json['test_point']),
      doorPair: DoorPairCheck.fromJson(json['door_pair']),
      psiphon: json['psiphon'] is bool ? json['psiphon'] as bool : null,
      variantTests: VariantTest.listFromJson(json['variant_tests']),
      variantTestParams: VariantTestParams.fromJson(
        json['variant_test_params'],
      ),
      locations: ServerLocation.listFromJson(json['locations']),
      pick: PickAnswer.fromJson(json['pick']),
      giftEvent: GiftEvent.fromJson(json['gift_event']),
    );
  }

  /// This answer with the servers [ids] as [before], an earlier answer,
  /// held them, after its own. This answer when [before] had none of them.
  /// [raw] gets them too, so an answer kept on the phone has them as well.
  /// None of them is busy or to be emptied: which server was busy is a
  /// reading of the moment [before] came.
  DedicatedConfigs withServersOf(DedicatedConfigs before, Set<int> ids) {
    final kept = [
      for (final p in before.paths)
        if (ids.contains(p.serverId)) p,
    ];
    if (kept.isEmpty) return this;
    final uris = {for (final p in kept) p.uri};
    final links = [
      for (final c in before.configs)
        if (uris.contains(c)) c,
    ];
    List<dynamic> listIn(Map<String, dynamic>? raw, String key) =>
        raw?[key] is List ? raw![key] as List : const [];
    return _with(
      configs: [...configs, ...links],
      paths: [...paths, for (final p in kept) p.notBusy],
      changed: {
        'configs': [...listIn(raw, 'configs'), ...links],
        'paths': [
          ...listIn(raw, 'paths'),
          for (final p in listIn(before.raw, 'paths'))
            if (p is Map && ids.contains(p['server_id']))
              {...p}
                ..remove('busy')
                ..remove('drain'),
        ],
      },
    );
  }

  /// This answer with [place] among its [locations], where the backend's
  /// order has it. [raw] gets it too.
  DedicatedConfigs withPlace(ServerLocation place) {
    final after = locations.indexWhere((l) => l.isAfter(place));
    final places = [...locations]
      ..insert(after < 0 ? locations.length : after, place);
    return _with(
      locations: places,
      changed: {
        'locations': [for (final l in places) l.toJson()],
      },
    );
  }

  /// This answer with other lists, and [changed] in its [raw].
  DedicatedConfigs _with({
    List<String>? configs,
    List<DedicatedPath>? paths,
    List<ServerLocation>? locations,
    required Map<String, dynamic> changed,
  }) => DedicatedConfigs(
    configs: configs ?? this.configs,
    quota: quota,
    paths: paths ?? this.paths,
    testPoint: testPoint,
    doorPair: doorPair,
    psiphon: psiphon,
    variantTests: variantTests,
    variantTestParams: variantTestParams,
    locations: locations ?? this.locations,
    pick: pick,
    giftEvent: giftEvent,
    raw: raw == null ? null : {...?raw, ...changed},
  );
}

extension DedicatedConfigApi on ConfigService {
  /// Fetch this device's dedicated configs, provisioning them on first call.
  ///
  /// POST /api/v1/configs/dedicated
  ///
  /// Safe to call on every launch: the backend is idempotent. When the
  /// device is over quota the server returns no configs at all, so there is
  /// nothing usable for the app to fall back onto by accident.
  ///
  /// [viaTunnel] says whether this request leaves through the tunnel. The
  /// backend orders the doors for the network the request came from, and
  /// can only tell which that is when the request went around the tunnel.
  /// Null when the app does not know, which the backend treats as through.
  ///
  /// [pickedServerId] is the server the user picked by hand
  /// (DedicatedState.pickedServerId), or null without a pick.
  Future<DedicatedConfigs> getDedicatedConfigs(
    String deviceId, {
    bool? viaTunnel,
    int? pickedServerId,
  }) async {
    final response = await _client.post(
      '/api/v1/configs/dedicated',
      // door_pairs: this build runs paired door checks (DoorPairRunner).
      // offers: it reads a path's spare mark, locations and pick, and dials
      // the servers Your servers does not list.
      // event_gifts: it shows an event's gift card on Home, in the
      // language lang names (GiftEvent). event_gifts_premium: also the card
      // that gives Premium days to a device with Premium.
      body: {
        'device_id': deviceId,
        'via_tunnel': ?viaTunnel,
        'door_pairs': true,
        'offers': true,
        'picked_server_id': ?Server.backendId(pickedServerId),
        'event_gifts': true,
        'event_gifts_premium': true,
        'lang': ?_language(),
      },
    );

    if (response is! Map) {
      throw ApiException(
        statusCode: 0,
        message: 'Invalid response format: expected object',
      );
    }

    return DedicatedConfigs.fromJson(response.cast<String, dynamic>());
  }
}
