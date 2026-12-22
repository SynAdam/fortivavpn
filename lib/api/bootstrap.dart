import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/ml_dsa65.dart';
import '../utils/state_platforms.dart';
import 'api_client.dart';
import 'api_routes.dart';
import 'built_in.dart';

/// The fallback file, opened: what a phone needs when it cannot reach the
/// backend at all.
///
/// Everything the app connects through comes from the backend, which it
/// reaches directly, through its own tunnel, or through a relay. On some
/// networks the direct route often fails and the relays carry only part of
/// the calls they are given. A phone cut off from all of them had nothing
/// to dial, and a new install had a Connect button with nothing behind it.
///
/// The backend publishes this file on public hosts that are not ours. It
/// names the API relays and shared links that phones in Iran got through
/// lately. One of those links brings a tunnel up, and the app's calls to
/// the backend then go through the tunnel.
///
/// The file is one line, `<body>.<signature>`, both base64url. The
/// signature is Ed25519 over [context] and the body, and is checked before
/// anything else: a host that serves something else is ignored. The body
/// is a version byte, a 12 byte nonce and AES-256-GCM over the
/// zlib-compressed JSON, with [context] as associated data.
///
/// Version 2 ([openSealedV2]) carries an ML-DSA-65 signature next to the
/// Ed25519 one, and both must pass. It is published beside version 1, at
/// index2.txt next to index.txt.
class BootstrapFile {
  const BootstrapFile({
    required this.issuedAt,
    required this.text,
    this.relays = const [],
    this.links = const [],
    this.mirrors = const [],
    this.version = 1,
  });

  /// When the backend built it.
  final DateTime issuedAt;

  /// The API relays, as /app/config hands them out.
  final List<ApiRelay> relays;

  /// Shared links, best first.
  final List<String> links;

  /// More places the file is published.
  final List<String> mirrors;

  /// The line as it was read, so it can be saved and opened again.
  final String text;

  /// 1, or 2 for a file with both signatures ([openSealedV2]).
  final int version;

  static const context = 'fortiva-bootstrap/1';
  static const contextV2 = 'fortiva-bootstrap/2';

  /// Open [text], or null when it is not a whole file signed with the key
  /// whose public half is [publicKey], or a whole version 2 file signed
  /// with a pair in [keysV2]. A line of three parts is read as version 2
  /// only, two parts as version 1 only.
  static Future<BootstrapFile?> open(
    String text, {
    required List<int> publicKey,
    required List<int> sealKey,
    Map<int, FallbackKeyPair> keysV2 = const {},
  }) async {
    if ('.'.allMatches(text).length == 2) {
      final json = await openSealedV2(
        text,
        context: contextV2,
        keys: keysV2,
        sealKey: sealKey,
      );
      return json == null ? null : _fromJson(json, text.trim(), version: 2);
    }
    final json = await openSealed(
      text,
      context: context,
      publicKey: publicKey,
      sealKey: sealKey,
    );
    return json == null ? null : _fromJson(json, text.trim());
  }

  static BootstrapFile? _fromJson(Map json, String text, {int version = 1}) {
    final seconds = json['issued_at'];
    if (seconds is! int) return null;
    return BootstrapFile(
      version: version,
      issuedAt: DateTime.fromMillisecondsSinceEpoch(
        seconds * 1000,
        isUtc: true,
      ),
      relays: ApiRelays.parse(json['relays']) ?? const [],
      links: [
        for (final l in json['links'] as List? ?? const [])
          if (l is String && l.isNotEmpty) l,
      ],
      mirrors: Bootstrap.httpsOnly(json['mirrors']),
      text: text,
    );
  }
}

/// The JSON object sealed in [text], or null when [text] is not a whole
/// file signed with the key whose public half is [publicKey] under
/// [context].
///
/// The format of every file the backend publishes for phones that cannot
/// reach it: one line, `<body>.<signature>`, both base64url. The signature
/// is Ed25519 over [context] and the body, and is checked before anything
/// else. The body is a version byte, a 12 byte nonce and AES-256-GCM over
/// the zlib-compressed JSON, with [context] as associated data. Each kind
/// of file has its own [context], so one can never be taken for another.
Future<Map<String, dynamic>?> openSealed(
  String text, {
  required String context,
  required List<int> publicKey,
  required List<int> sealKey,
}) async {
  const version = 1;
  const nonceBytes = 12;
  const tagBytes = 16;
  try {
    final parts = text.trim().split('.');
    if (parts.length != 2) return null;
    final body = base64Url.decode(base64Url.normalize(parts[0]));
    final signature = base64Url.decode(base64Url.normalize(parts[1]));
    final aad = utf8.encode(context);
    final signed = await SealSignatures.match(
      [...aad, ...body],
      ed25519: signature,
      ed25519Key: publicKey,
    );
    if (!signed) return null;
    if (body.length <= 1 + nonceBytes + tagBytes || body[0] != version) {
      return null;
    }
    final sealed = body.sublist(1 + nonceBytes);
    final plain = await AesGcm.with256bits().decrypt(
      SecretBox(
        sealed.sublist(0, sealed.length - tagBytes),
        nonce: body.sublist(1, 1 + nonceBytes),
        mac: Mac(sealed.sublist(sealed.length - tagBytes)),
      ),
      secretKey: SecretKey(sealKey),
      aad: aad,
    );
    final json = jsonDecode(utf8.decode(ZLibCodec().decode(plain)));
    return json is Map ? json.cast<String, dynamic>() : null;
  } catch (e) {
    debugPrint('openSealed: could not open a $context file ($e)');
    return null;
  }
}

/// The two public keys that check a version 2 file: Ed25519 and ML-DSA-65.
/// A key id in the file names the pair (BuiltIn.fallbackKeysV2).
class FallbackKeyPair {
  const FallbackKeyPair({required this.ed25519, required this.mlDsa65});

  final List<int> ed25519;
  final List<int> mlDsa65;

  /// The pair from base64, or null when either is not a key of its size,
  /// as the placeholder (BuiltIn.fallbackMlDsa65Placeholder) is not.
  static FallbackKeyPair? tryParse(String ed25519, String mlDsa65) {
    try {
      final ed = base64.decode(ed25519);
      final ml = base64.decode(mlDsa65);
      if (ed.length != 32 || ml.length != MlDsa65.publicKeyBytes) return null;
      return FallbackKeyPair(ed25519: ed, mlDsa65: ml);
    } on FormatException {
      return null;
    }
  }

  /// The pairs of [pairs] that are keys, by key id. Empty while the
  /// built-in ML-DSA-65 key is the placeholder.
  static Map<int, FallbackKeyPair> parseAll(
    Map<int, ({String ed25519, String mlDsa65})> pairs,
  ) => {
    for (final e in pairs.entries)
      if (e.key >= 1 && e.key <= 255)
        e.key: ?tryParse(e.value.ed25519, e.value.mlDsa65),
  };
}

/// The JSON object sealed in a version 2 line [text], or null when [text]
/// is not a whole version 2 file under [context] whose key id names a pair
/// in [keys] and whose two signatures both match that pair.
///
/// The format the backend writes (its bootstrap_file module, "Version 2"):
/// one line, `<body>.<ed25519>.<mldsa65>`, all base64url. The body is the
/// version byte 2, a key id byte, a 12 byte nonce and AES-256-GCM over the
/// zlib-compressed JSON with [context] as associated data, its 16 byte tag
/// at the end. `ed25519` (64 bytes) and `mldsa65` (3,309 bytes, pure
/// ML-DSA-65 with an empty context string) both sign [context] followed by
/// the body. The version and key id are read first, because the key id
/// says which pair to check with; both bytes are signed.
Future<Map<String, dynamic>?> openSealedV2(
  String text, {
  required String context,
  required Map<int, FallbackKeyPair> keys,
  required List<int> sealKey,
}) async {
  const version = 2;
  const nonceBytes = 12;
  const tagBytes = 16;
  try {
    final parts = text.trim().split('.');
    if (parts.length != 3) return null;
    final body = base64Url.decode(base64Url.normalize(parts[0]));
    final ed25519 = base64Url.decode(base64Url.normalize(parts[1]));
    final mlDsa65 = base64Url.decode(base64Url.normalize(parts[2]));
    if (ed25519.length != 64 || mlDsa65.length != MlDsa65.signatureBytes) {
      return null;
    }
    if (body.length <= 2 + nonceBytes + tagBytes || body[0] != version) {
      return null;
    }
    final pair = keys[body[1]];
    if (pair == null) return null;
    final aad = utf8.encode(context);
    final signed = await SealSignatures.match(
      [...aad, ...body],
      ed25519: ed25519,
      ed25519Key: pair.ed25519,
      mlDsa65: mlDsa65,
      mlDsa65Key: pair.mlDsa65,
    );
    if (!signed) return null;
    final sealed = body.sublist(2 + nonceBytes);
    final plain = await AesGcm.with256bits().decrypt(
      SecretBox(
        sealed.sublist(0, sealed.length - tagBytes),
        nonce: body.sublist(2, 2 + nonceBytes),
        mac: Mac(sealed.sublist(sealed.length - tagBytes)),
      ),
      secretKey: SecretKey(sealKey),
      aad: aad,
    );
    final json = jsonDecode(utf8.decode(ZLibCodec().decode(plain)));
    return json is Map ? json.cast<String, dynamic>() : null;
  } catch (e) {
    debugPrint('openSealedV2: could not open a $context file ($e)');
    return null;
  }
}

/// The signature checks of [openSealed] and [openSealedV2], on an isolate
/// of their own.
///
/// Ed25519 (the cryptography package's) and ML-DSA-65 ([MlDsa65]) are both
/// plain Dart that keeps the CPU busy. On Android the app's Dart runs on the
/// main thread, so checked there they held up the screen at every launch
/// ([Bootstrap.restore] opens the saved file and the copy built into the
/// app) and in every keeper and notice run. Only bytes go in and only the
/// answer comes back. Nothing is printed on that isolate, because
/// LogPrivacy.maskAppLines is not set there.
abstract final class SealSignatures {
  /// The name of the isolate the checks run on.
  static const isolateName = 'seal-signatures';

  /// The name of the isolate the last check ran on. Tests check that it is
  /// [isolateName], not their own.
  @visibleForTesting
  static String? lastRanOn;

  /// Whether [ed25519] is the Ed25519 signature of [signed] under
  /// [ed25519Key] and, when [mlDsa65] is given, it is the ML-DSA-65 one
  /// under [mlDsa65Key]. Ed25519 first: ML-DSA-65 is checked only when it
  /// passed. Throws what the checks throw.
  static Future<bool> match(
    List<int> signed, {
    required List<int> ed25519,
    required List<int> ed25519Key,
    List<int>? mlDsa65,
    List<int> mlDsa65Key = const [],
  }) async {
    final checked = await Isolate.run(() async {
      final edOk = await Ed25519().verify(
        signed,
        signature: Signature(
          ed25519,
          publicKey: SimplePublicKey(ed25519Key, type: KeyPairType.ed25519),
        ),
      );
      final ok =
          edOk &&
          (mlDsa65 == null || MlDsa65.verify(mlDsa65Key, signed, mlDsa65));
      return (ok: ok, on: Isolate.current.debugName);
    }, debugName: isolateName);
    lastRanOn = checked.on;
    return checked.ok;
  }
}

/// How a file from another phone was taken. See [Bootstrap.takeFromPeer].
enum PeerTake {
  /// Newer than the one this phone had: kept, saved and in use.
  taken,

  /// Signed by us, but this phone already has the same file or a newer one.
  notNewer,

  /// Not a whole file signed by us.
  refused,
}

/// Reads the fallback file ([BootstrapFile]) from every place it is
/// published, keeps the newest one that opens, and saves it for the next
/// launch.
///
/// Read when a call to the backend fails on the phone's own network
/// ([ApiClient.onDirectFailed]) and the file this phone has is not fresh,
/// not on every launch: a phone that reaches the backend has everything in
/// the file already, and fresher.
///
/// Version 2 ([openSealedV2]) is read first, from index2.txt beside each
/// index.txt and from the backend's `?v=2`, and version 1 only when no
/// version 2 is found. Once this phone has taken its first version 2 file
/// it takes no version 1 file again, from a host, the backend, another
/// phone or the copy built into the app ([v2Only]): a version 1 file has
/// only the Ed25519 signature, and a forger who could make one would get
/// past the second signature that way. Until the release carries real
/// version 2 keys ([BuiltIn.fallbackKeysV2]) it reads version 1 only, as
/// before.
class Bootstrap extends ChangeNotifier {
  Bootstrap({
    http.Client Function()? client,
    Future<SharedPreferences> Function()? prefs,
    DateTime Function()? now,
    List<String>? builtIn,
    List<int>? publicKey,
    List<int>? sealKey,
    Map<int, FallbackKeyPair>? keysV2,
    Duration grace = Bootstrap.grace,
    Future<String?> Function()? seed,
    Future<http.Client?> Function()? tunnel,
  }) : _seed = seed ?? _bundledSeed,
       _tunnel = tunnel ?? _tunnelClient,
       _grace = grace,
       _client = client ?? http.Client.new,
       _prefs = prefs ?? SharedPreferences.getInstance,
       _now = now ?? DateTime.now,
       _builtIn = builtIn ?? builtInMirrors,
       _publicKey = publicKey ?? base64.decode(_publicKeyB64),
       _sealKey = sealKey ?? base64.decode(_sealKeyB64),
       // The built-in pairs go with the built-in keys: a caller with keys
       // of its own (the tests) reads version 2 only with pairs it gives.
       _keysV2 =
           keysV2 ??
           (publicKey == null && sealKey == null
               ? FallbackKeyPair.parseAll(BuiltIn.fallbackKeysV2)
               : const {});

  /// The one the app uses.
  static final instance = Bootstrap();

  /// Where the backend publishes the file: public hosts that are not ours.
  /// The addresses are in [BuiltIn.fallbackMirrors]. More come from
  /// /app/config and the file itself.
  static const builtInMirrors = BuiltIn.fallbackMirrors;

  /// The copy of the file built into the app (assets/fallback/index.txt),
  /// refreshed before each release by tool/fallback_seed.sh. A new install
  /// that can reach neither the backend nor any host still has relays and
  /// links to try. Any file read later is newer and replaces it.
  static const seedAsset = 'assets/fallback/index.txt';

  static Future<String?> _bundledSeed() async {
    try {
      return await rootBundle.loadString(seedAsset);
    } catch (_) {
      return null;
    }
  }

  /// A client through the running tunnel, or null when none is up.
  static Future<http.Client?> _tunnelClient() async {
    final socks = await ApiClient.tunnelSocks?.call();
    return socks == null ? null : tunnelClient(socks, timeout: readTimeout);
  }

  /// What a read of [url] asks for. GitHub's API sends JSON about the file
  /// unless asked for the file itself.
  static Map<String, String> headersFor(String url) =>
      Uri.tryParse(url)?.host == 'api.github.com'
      ? const {'Accept': 'application/vnd.github.raw+json'}
      : const {};

  /// Whether the keys compiled in are keys: 32 bytes each.
  @visibleForTesting
  static bool get keysCompiledIn =>
      base64.decode(_publicKeyB64).length == 32 &&
      base64.decode(_sealKeyB64).length == 32;

  /// Whether every built-in version 2 pair is a pair of keys. False while
  /// the ML-DSA-65 key is the placeholder
  /// ([BuiltIn.fallbackMlDsa65Placeholder]), and then the app reads version
  /// 1 only. test/fallback_release_test.dart, which tool/release.sh runs,
  /// fails while it is.
  @visibleForTesting
  static bool get v2KeysCompiledIn =>
      BuiltIn.fallbackKeysV2.isNotEmpty &&
      FallbackKeyPair.parseAll(BuiltIn.fallbackKeysV2).length ==
          BuiltIn.fallbackKeysV2.length;

  /// The public half of BOOTSTRAP_SIGNING_KEY. A file signed with any other
  /// key is ignored.
  static const _publicKeyB64 = BuiltIn.fallbackPublicKey;

  /// BOOTSTRAP_SEAL_KEY ([BuiltIn.fallbackSealKey]).
  static const _sealKeyB64 = BuiltIn.fallbackSealKey;

  /// The keys compiled in, for the other files the backend seals with them
  /// (NoticesFile).
  static List<int> get publicKey => base64.decode(_publicKeyB64);
  static List<int> get sealKey => base64.decode(_sealKeyB64);

  static const savedKey = 'bootstrap_file';
  static const extraMirrorsKey = 'bootstrap_mirrors';

  /// Set once this phone has taken a version 2 file ([v2Only]). Never
  /// cleared.
  static const v2OnlyKey = 'bootstrap_file_v2_only';

  /// How long one host gets to answer.
  static const readTimeout = Duration(seconds: 8);

  /// Once one host has given a file that opens, how long the others still
  /// have to give a newer one. A CDN can hold an older copy for hours.
  static const grace = Duration(seconds: 2);

  /// No new read for this long after one that found no file at all: every
  /// host failed, or the phone has no network.
  static const quietAfterNothing = Duration(minutes: 5);

  /// No new read while the file this phone has was built less than this
  /// long ago, or a read got a file that opened less than this long ago.
  /// The backend builds a file at least every hour, and a host can serve
  /// one up to an hour old, so a read that got an old file is not repeated
  /// at once: api.github.com allows 60 reads an hour per address, and many
  /// phones share one address behind a carrier's NAT.
  static const freshFor = Duration(minutes: 30);

  /// How far ahead of this phone's clock a file's build time may be and
  /// still count. Further ahead, the phone's clock is behind, and the build
  /// time says nothing about how old the file is.
  static const clockSlack = Duration(minutes: 5);

  /// The biggest answer read as a file. The real one is a few KB.
  static const maxBytes = 256 * 1024;

  /// How old a file may be and still be handed to another phone (see
  /// [shareable]). Long, because a phone that has been cut off for days
  /// still has nothing newer to get, and the June 2025 shutdown lasted
  /// about two weeks. The other phone keeps it only when it is newer than
  /// its own, so an old one costs it nothing but the try.
  static const shareFor = Duration(days: 14);

  /// How old the file this phone holds may get, while the backend answers,
  /// before the app asks the backend for a newer one ([refreshFromBackend]).
  /// The backend builds one when asked, so this only sets how often a phone
  /// asks: about twice a day for a phone in daily use.
  static const refreshAfter = Duration(hours: 12);

  final Future<String?> Function() _seed;
  final Future<http.Client?> Function() _tunnel;
  final Duration _grace;
  final http.Client Function() _client;
  final Future<SharedPreferences> Function() _prefs;
  final DateTime Function() _now;
  final List<String> _builtIn;
  final List<int> _publicKey;
  final List<int> _sealKey;
  final Map<int, FallbackKeyPair> _keysV2;

  BootstrapFile? _file;
  bool _v2Only = false;
  List<String> _extra = const [];
  Future<void>? _restoring;
  Future<BootstrapFile?>? _reading;
  DateTime? _quietUntil;
  DateTime? _lastGot;
  bool _nothingFound = false;
  DateTime? _askedBackendAt;

  /// The newest file this phone has opened, in this run or an earlier one.
  BootstrapFile? get file => _file;

  /// Whether this app reads version 2 files: it has a pair of keys for
  /// them.
  bool get readsV2 => _keysV2.isNotEmpty;

  /// Whether this phone has taken a version 2 file, in this run or an
  /// earlier one. From then on it takes no version 1 file from anywhere,
  /// the copy built into the app included.
  bool get v2Only => _v2Only;

  /// Whether the last read found no file at all: every host failed, or the
  /// phone had no network. With the backend out of reach too (a read
  /// starts only when a call to it fails), another phone is the one place
  /// left to get a newer file from. False again once one is found, or
  /// taken from another phone.
  bool get nothingFound => _nothingFound;

  /// The file to hand to another phone, or null when this phone has none
  /// to give: the newest file it opened, checked like every other, and
  /// built less than [shareFor] ago.
  BootstrapFile? get shareable {
    final file = _file;
    if (file == null) return null;
    return _now().difference(file.issuedAt) < shareFor ? file : null;
  }

  /// Every place to read the file, built-in first, each once.
  List<String> get mirrors =>
      {..._builtIn, ..._extra, ...?_file?.mirrors}.toList();

  /// Where version 2 of the file is for [url], a place of version 1: the
  /// same path with index2.txt for index.txt (the backend's publish.sh puts
  /// it there). Null for a place whose path does not end in index.txt.
  static String? v2Url(String url) => url.endsWith('/index.txt')
      ? '${url.substring(0, url.length - 'index.txt'.length)}index2.txt'
      : null;

  /// Only the https URLs in [value], when it is a list, and only those the
  /// app may ask (StatePlatforms.mayAsk): never a mirror on a state
  /// platform.
  static List<String> httpsOnly(Object? value) => [
    for (final u in value is List ? value : const [])
      if (u is String && u.startsWith('https://') && StatePlatforms.mayAsk(u))
        u,
  ];

  /// Take up the file and the extra places saved by an earlier run. Once
  /// per run; later calls wait for the first.
  Future<void> restore() => _restoring ??= _restore();

  Future<void> _restore() async {
    try {
      final prefs = await _prefs();
      _v2Only = prefs.getBool(v2OnlyKey) ?? false;
      _extra = httpsOnly(jsonDecode(prefs.getString(extraMirrorsKey) ?? '[]'));
      final text = prefs.getString(savedKey);
      final saved = text == null ? null : await _open(text);
      if (saved != null) _take(saved);
    } catch (e) {
      debugPrint('Bootstrap: could not read the saved file ($e)');
    }
    // The copy built into the app, when nothing was read on this phone yet
    // or it is newer than what was: an update brings a newer one. A
    // version 1 copy only until this phone has taken a version 2 file.
    final seed = await _seed();
    if (seed == null) return;
    final built = await _open(seed);
    if (built != null && _better(built, _file)) _take(built, inBuild: true);
  }

  /// [text] opened with this app's keys, or null when it does not open or
  /// is a version 1 file and this phone takes version 2 only ([v2Only]).
  Future<BootstrapFile?> _open(String text) async {
    // Not a version 2 line ([BootstrapFile.open]), and this phone takes
    // version 2 only: no need to check its signatures. The copy built into
    // the app is such a line, because tool/fallback_seed.sh copies
    // version 1.
    if (_v2Only && '.'.allMatches(text).length != 2) return null;
    final file = await BootstrapFile.open(
      text,
      publicKey: _publicKey,
      sealKey: _sealKey,
      keysV2: _keysV2,
    );
    if (file == null || (file.version == 1 && _v2Only)) return null;
    return file;
  }

  /// Whether [found] should replace [known]: a version 2 file replaces a
  /// version 1 file whenever it was built, because from then on this phone
  /// takes version 2 only; otherwise the newer one.
  bool _better(BootstrapFile found, BootstrapFile? known) {
    if (found.version == 1 && _v2Only) return false;
    if (known == null) return true;
    if (found.version != known.version) return found.version > known.version;
    return found.issuedAt.isAfter(known.issuedAt);
  }

  /// Keep the extra places /app/config names (BOOTSTRAP_MIRRORS), so a new
  /// place needs no release. An empty list clears them.
  Future<void> adoptMirrors(List<String> urls) async {
    _extra = List.unmodifiable(httpsOnly(urls));
    try {
      final prefs = await _prefs();
      await prefs.setString(extraMirrorsKey, jsonEncode(_extra));
    } catch (e) {
      debugPrint('Bootstrap: could not save the places ($e)');
    }
  }

  /// [read], unless one is under way, the last read found nothing less
  /// than [quietAfterNothing] ago, or what this phone has is fresh (see
  /// [freshFor]). For callers that cannot wait: never throws, never
  /// awaited.
  void readSoon() {
    if (_reading != null) return;
    final now = _now();
    final quiet = _quietUntil;
    if (quiet != null && now.isBefore(quiet)) return;
    if (_fresh(now)) return;
    unawaited(read());
  }

  bool _fresh(DateTime now) {
    final issued = _file?.issuedAt;
    final built =
        issued != null &&
        !issued.isAfter(now.add(clockSlack)) &&
        now.difference(issued) < freshFor;
    final got = _lastGot;
    return built || (got != null && now.difference(got) < freshFor);
  }

  /// [read], unless what this phone has is fresh (see [freshFor]). For a
  /// phone about to hand its file to another: one whose calls to the
  /// backend work never reads the hosts by itself, and may hold only the
  /// copy built into the app. Returns the newest file now known.
  ///
  /// A connected phone reads through its tunnel. Android leaves this app out
  /// of its own tunnel, so a plain read goes out on the phone's network,
  /// which may be the one cutting the hosts off, and the tunnel is often the
  /// one way abroad. Those reads say nothing about the phone's network, so
  /// they are not reported, and one that finds nothing leaves [nothingFound]
  /// and [readSoon] as they were. Without a tunnel, a read that found nothing
  /// less than [quietAfterNothing] ago is not repeated.
  Future<BootstrapFile?> readForSharing() async {
    await restore();
    final now = _now();
    if (_fresh(now)) return _file;
    http.Client? through;
    try {
      through = await _tunnel();
    } catch (e) {
      debugPrint('Bootstrap: no client through the tunnel ($e)');
    }
    if (through != null) return _readWith(tunnel: through);
    final quiet = _quietUntil;
    if (quiet != null && now.isBefore(quiet)) return _file;
    return read();
  }

  /// Take a file another phone passed on: scanned from its screen, sent as
  /// a file or pasted. It goes through [BootstrapFile.open] like a file
  /// read from a host, so a phone can pass on only what the backend signed,
  /// and it is kept only when it is newer than the one this phone has.
  Future<PeerTake> takeFromPeer(String text) async {
    await restore();
    if (text.length > maxBytes) return PeerTake.refused;
    final opened = await _open(text);
    if (opened == null) return PeerTake.refused;
    if (!await _adopt(opened)) return PeerTake.notNewer;
    if (_nothingFound) {
      _nothingFound = false;
      notifyListeners();
    }
    return PeerTake.taken;
  }

  /// Ask the backend for the file ([fetch], GET /api/v1/app/fallback-file),
  /// when the one this phone holds was built more than [refreshAfter] ago,
  /// and keep it when it is newer. Called once the backend has answered
  /// (AppConfigState). Never throws.
  ///
  /// Version 2 first ([fetchV2], `?v=2`), and version 1 only when that
  /// gives none and this phone still takes version 1 ([v2Only]). The
  /// backend answers 404 to `?v=2` until it has its version 2 key.
  ///
  /// The hosts are read only when the backend cannot be reached, so a phone
  /// that always reached it held nothing newer than the copy built into its
  /// release, and a cut found it with that: relays and links as old as the
  /// release. With this, it holds a file built that day, and one fresh
  /// enough to hand to a friend ([shareable]).
  Future<bool> refreshFromBackend(
    Future<String?> Function() fetch, {
    Future<String?> Function()? fetchV2,
  }) async {
    try {
      await restore();
      final now = _now();
      final asked = _askedBackendAt;
      if (asked != null && now.difference(asked) < refreshAfter) return false;
      final issued = _file?.issuedAt;
      // A fresh version 1 file does not wait: the backend may have version
      // 2 by now.
      final mayUpgrade = readsV2 && fetchV2 != null && _file?.version == 1;
      if (issued != null &&
          !mayUpgrade &&
          !issued.isAfter(now.add(clockSlack)) &&
          now.difference(issued) < refreshAfter) {
        return false;
      }
      _askedBackendAt = now;
      BootstrapFile? opened;
      if (readsV2 && fetchV2 != null) {
        try {
          opened = await _openFetched(await fetchV2());
        } catch (e) {
          debugPrint('Bootstrap: no version 2 file from the backend ($e)');
        }
      }
      if (opened == null && !_v2Only) {
        opened = await _openFetched(await fetch());
      }
      if (opened == null || !await _adopt(opened)) return false;
      if (_nothingFound) {
        _nothingFound = false;
        notifyListeners();
      }
      return true;
    } catch (e) {
      debugPrint('Bootstrap: could not get the file from the backend ($e)');
      return false;
    }
  }

  Future<BootstrapFile?> _openFetched(String? text) async =>
      text == null || text.length > maxBytes ? null : _open(text);

  /// Read the file from every place at once. Returns the newest file now
  /// known, which is the saved one when no place gave a newer one.
  Future<BootstrapFile?> read() => _readWith();

  /// [read], through [tunnel] when one is given. [tunnel] is closed when
  /// the read ends, or at once when a read is already under way: that one
  /// is waited for rather than a second started.
  Future<BootstrapFile?> _readWith({http.Client? tunnel}) {
    final reading = _reading;
    if (reading != null) {
      tunnel?.close();
      return reading;
    }
    return _reading = _read(tunnel).whenComplete(() {
      _reading = null;
    });
  }

  /// Without [tunnel], the read goes out on the phone's own network, and
  /// only such a read is reported and says whether the hosts are cut off
  /// here ([nothingFound], [quietAfterNothing]). A file read through the
  /// tunnel is kept all the same.
  ///
  /// Version 2 is read first. Version 1 is read only when that found none
  /// and this phone still takes version 1, and only from the hosts that
  /// answered for version 2 or have no version 2 address: a host that did
  /// not answer a moment ago would only make this read wait longer.
  Future<BootstrapFile?> _read(http.Client? tunnel) async {
    final ownNetwork = tunnel == null;
    await restore();
    final urls = mirrors;
    if (urls.isEmpty) {
      tunnel?.close();
      return _file;
    }
    // A file taken from another phone while this read runs.
    final atStart = _file;
    final client = tunnel ?? _client();
    BootstrapFile? found;
    final answered = <String>{};
    if (readsV2) {
      final v2 = [for (final u in urls) ?v2Url(u)];
      found = await _readAll(
        client,
        v2,
        observe: ownNetwork,
        endpoint: endpointV2,
        answered: answered,
      );
    }
    if (found == null && !_v2Only) {
      final v1 = [
        for (final u in urls)
          if (!readsV2 || v2Url(u) == null || answered.contains(v2Url(u))) u,
      ];
      found = await _readAll(
        client,
        v1,
        observe: ownNetwork,
        endpoint: endpoint,
        answered: answered,
      );
    }
    // Reads still under way are dropped. They are not failures of their
    // hosts, so they are not reported as any.
    client.close();
    final before = _nothingFound;
    if (ownNetwork) {
      if (found != null) {
        _nothingFound = false;
      } else if (identical(_file, atStart)) {
        // Not when another phone's file arrived meanwhile: there is one now.
        _nothingFound = true;
      }
    }
    if (found != null) {
      // Through the tunnel too: this phone now has what the hosts have,
      // and their limits count every read (see [freshFor]).
      _lastGot = _now();
      await _adopt(found);
    } else if (ownNetwork) {
      _quietUntil = _now().add(quietAfterNothing);
    }
    if (_nothingFound != before) notifyListeners();
    return _file;
  }

  /// Read [urls] all at once and return the best file they gave
  /// ([_better]). Once one has given a file that opens, the others have
  /// [_grace] to give a better one. Each url whose host answered at all is
  /// added to [answered].
  Future<BootstrapFile?> _readAll(
    http.Client client,
    List<String> urls, {
    required bool observe,
    required String endpoint,
    required Set<String> answered,
  }) async {
    if (urls.isEmpty) return null;
    final done = Completer<void>();
    var left = urls.length;
    var over = false;
    Timer? graceTimer;
    BootstrapFile? best;
    for (final url in urls) {
      unawaited(
        _readOne(client, url, () => over, observe: observe, endpoint: endpoint)
            .then((read) {
              if (read.answered) answered.add(url);
              final opened = read.file;
              if (opened == null) return;
              if (best == null || _better(opened, best)) best = opened;
              graceTimer ??= Timer(_grace, () {
                if (!done.isCompleted) done.complete();
              });
            })
            .whenComplete(() {
              if (--left == 0 && !done.isCompleted) done.complete();
            }),
      );
    }
    await done.future;
    over = true;
    graceTimer?.cancel();
    return best;
  }

  Future<({BootstrapFile? file, bool answered})> _readOne(
    http.Client client,
    String url,
    bool Function() over, {
    required bool observe,
    required String endpoint,
  }) async {
    final watch = Stopwatch()..start();
    int? status;
    var answered = false;
    Object? error;
    BootstrapFile? opened;
    try {
      final response = await client
          .get(Uri.parse(url), headers: headersFor(url))
          .timeout(readTimeout);
      status = response.statusCode;
      answered = true;
      if (status == 200 && response.bodyBytes.length <= maxBytes) {
        opened = await _open(
          utf8.decode(response.bodyBytes, allowMalformed: true),
        );
      }
      if (status == 200 && opened == null) {
        // An answer that is not our file: a block page, or a host that
        // has something else at this path. Not a working host.
        status = null;
        error = const FormatException('not the file');
      }
    } catch (e) {
      error = e;
    }
    if (observe && !over()) {
      _observe(url, watch.elapsed, status, error, endpoint: endpoint);
    }
    return (file: opened, answered: answered);
  }

  /// Tell the delivery log how a read went, as a call on the route
  /// "mirror:" and the host, so the backend learns which hosts work where.
  static void _observe(
    String url,
    Duration elapsed,
    int? status,
    Object? error, {
    required String endpoint,
  }) {
    final listener = ApiClient.onRouteAttempt;
    if (listener == null) return;
    try {
      listener(
        RouteAttempt(
          method: 'GET',
          endpoint: endpoint,
          route: 'mirror:${Uri.tryParse(url)?.host ?? ''}',
          bytes: 0,
          elapsed: elapsed,
          status: status,
          error: status == null ? error : null,
        ),
      );
    } catch (e) {
      debugPrint('Bootstrap: route listener failed ($e)');
    }
  }

  /// The endpoint a read is logged under, and a read of version 2. The
  /// backend keeps both as they are (phone_telemetry.endpoint_template).
  static const endpoint = '/bootstrap';
  static const endpointV2 = '/bootstrap/v2';

  /// Keep [found] and save it, when it is better than the file this phone
  /// has ([_better]). Returns whether it was.
  Future<bool> _adopt(BootstrapFile found) async {
    if (!_better(found, _file)) return false;
    _take(found);
    try {
      final prefs = await _prefs();
      await prefs.setString(savedKey, found.text);
    } catch (e) {
      debugPrint('Bootstrap: could not save the file ($e)');
    }
    return true;
  }

  void _take(BootstrapFile file, {bool inBuild = false}) {
    _file = file;
    if (file.version == 2 && !_v2Only) {
      _v2Only = true;
      unawaited(_keepV2Only());
    }
    ApiRelays.addFound(file.relays, issuedAt: file.issuedAt, inBuild: inBuild);
    notifyListeners();
  }

  Future<void> _keepV2Only() async {
    try {
      final prefs = await _prefs();
      await prefs.setBool(v2OnlyKey, true);
    } catch (e) {
      debugPrint('Bootstrap: could not save that version 2 was taken ($e)');
    }
  }
}
