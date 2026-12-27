import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api_client.dart';
import 'device_facts.dart';
import 'device_identity.dart';
import '../data/models/device.dart';
import '../services/device_place.dart';
import '../services/install_referrer.dart';
import '../services/test_lab.dart';
import '../services/vpn_event_reporter.dart';

/// Service for device registration and management
class DeviceService {
  static final DeviceService _instance = DeviceService._internal();
  factory DeviceService() => _instance;
  DeviceService._internal()
    : _client = ApiClient(),
      _place = DevicePlace(),
      _testLab = TestLab(),
      _facts = DeviceFacts(),
      _installSource = InstallReferrer.pendingSource,
      _sourceSent = InstallReferrer.sourceSent,
      _readSharing = _sharing;

  /// A service whose network and platform reads are given, for tests.
  /// Without [installSource] it has no install source, so Play is never
  /// asked. Without [sharing] it reads the diagnostics switch from the
  /// preferences.
  @visibleForTesting
  DeviceService.forTest({
    required ApiClient client,
    DevicePlace? place,
    TestLab? testLab,
    DeviceFacts? facts,
    Future<Map<String, String>?> Function()? installSource,
    Future<void> Function()? sourceSent,
    Future<bool?> Function()? sharing,
  }) : _client = client,
       _place = place ?? DevicePlace(),
       _testLab = testLab ?? TestLab(),
       _facts = facts ?? DeviceFacts(),
       _installSource = installSource ?? (() async => null),
       _sourceSent = sourceSent ?? (() async {}),
       _readSharing = sharing ?? _sharing;

  final ApiClient _client;
  final DevicePlace _place;
  final TestLab _testLab;
  final DeviceFacts _facts;
  final Future<Map<String, String>?> Function() _installSource;
  final Future<void> Function() _sourceSent;
  final Future<bool?> Function() _readSharing;

  /// How long register waits for the install source. Only the first read
  /// binds the Play service; after that it is a preference read. A register
  /// that stops waiting sends without the source, and a later one sends it.
  static const sourceWait = Duration(seconds: 2);

  /// Set once the backend has answered a register from this install with a
  /// device. An account deletion clears it (AccountService), so the new id
  /// counts as unknown again. Read by [registerFirst].
  static const prefRegistered = 'fortiva_device_registered';

  /// How many registers this service has sent in this run.
  int _sends = 0;

  /// The last register sent: its number in [_sends], the id it was for and
  /// its answer. A register that would send the same body waits for it
  /// instead (see [registerDevice]).
  ({int number, String deviceId, Future<Device> answer})? _last;

  /// The last register sent that has no answer yet.
  Future<Device>? _inFlight;

  /// How many registers the backend has answered with a device in this run.
  /// A call that notes it before it leaves can tell, when it comes back 404,
  /// whether the backend has learned of the device since ([registerAfter404]).
  int get registersAnswered => _answers;
  int _answers = 0;

  /// Completes at the next such answer, whichever register it is for.
  Completer<void> _nextAnswer = Completer<void>();

  /// Resolve the persistent device ID.
  ///
  /// Delegates to [DeviceIdentity], which prefers a value that survives a
  /// reinstall over a freshly minted random one. See that class for why.
  Future<String> getDeviceId() => DeviceIdentity.instance.resolve();

  /// Get current platform string
  String get platform {
    if (Platform.isIOS) return 'ios';
    if (Platform.isAndroid) return 'android';
    if (Platform.isWindows) return 'windows';
    if (Platform.isMacOS) return 'macos';
    return 'unknown';
  }

  String? _cachedVersion;

  /// The running build's version, read from the platform package info.
  ///
  /// This was hardcoded to '1.0.2' while the app shipped as 1.0.23, which
  /// silently broke force-update: the backend compares what we report here
  /// against its configured minimum, so it was comparing against a version
  /// that had not existed for twenty releases.
  Future<String> getAppVersion() async {
    if (_cachedVersion != null) return _cachedVersion!;
    try {
      final info = await PackageInfo.fromPlatform();
      _cachedVersion = info.version;
    } catch (_) {
      // Never block registration on this; an unknown version is better
      // than no device record at all.
      _cachedVersion = '0.0.0';
    }
    return _cachedVersion!;
  }

  /// Register device with backend
  ///
  /// POST /api/v1/devices/register
  /// Whether an account deletion runs ([AccountService.deleteAccount]).
  static bool get deleting => _deleting;
  static bool _deleting = false;

  /// Set and cleared by AccountService around a deletion. No device is
  /// registered meanwhile: an upload that comes back 404 once the backend
  /// removed the row would make it again under the id the deletion is
  /// about to forget, and nobody could name or delete that row afterwards.
  static void deletionRuns(bool runs) => _deleting = runs;

  /// Register this device.
  ///
  /// With [waitForSource] false it goes without the install source and does
  /// not ask for it, for a caller that a connect may be waiting on. The source
  /// goes with the register at launch.
  ///
  /// A register with nothing to add to one sent after it began (no source
  /// and no argument) waits for that one's answer instead of sending the
  /// same body again. On a new install the first server list call sends a
  /// register without the source ([registerFirst]) while the launch
  /// register still waits for it. When Play has no source, the launch
  /// register then takes that answer, and the phone sends one register
  /// instead of two. When the one it waited for fails, it goes itself.
  Future<Device> registerDevice({
    String? deviceModel,
    String? osVersion,
    String? pushToken,
    String? language,
    bool waitForSource = true,
  }) async {
    if (_deleting) throw _deletionRuns();
    final sendsBefore = _sends;
    // Started first so they run alongside the reads below. None throws. On a
    // first run the id is the slow one: Android makes the key of the secure
    // storage before that answers. The register then leaves as soon as the
    // id is known.
    final testLab = _testLab.read();
    final facts = _facts.read();
    Map<String, dynamic>? place;
    final placeRead = _place.read().then((found) => place = found);
    final installSource = waitForSource ? _readSource() : null;
    final deviceId = await getDeviceId();
    final choice = await _readSharing();
    // A switch that cannot be read sends nothing the switch covers.
    final sharing = choice ?? false;
    // The model and system version go only while the user shares
    // diagnostics, like the place below. Turning sharing off stops sending
    // them, and register then says sharing is off (share_diagnostics), so
    // the backend empties the model and system version it kept from
    // earlier registers.
    final phone = sharing ? await facts : (model: null, osVersion: null);
    // Where Play says the install came from, under the same choice. It is
    // sent until a register that carried it succeeds, then never again.
    final source = sharing ? await installSource : null;

    final body = {
      'device_id': deviceId,
      'platform': platform,
      'app_version': await getAppVersion(),
      'device_model': ?(deviceModel ?? phone.model),
      'os_version': ?(osVersion ?? phone.osVersion),
      // Only when the user turned sharing off. Not when the switch could
      // not be read, because the backend empties the two values on it.
      if (choice == false) 'share_diagnostics': false,
      'push_token': ?pushToken,
      'language': ?language,
      // Where the phone is, so the backend does not count a user behind
      // another VPN in that VPN's country. See DevicePlace. The first read
      // of it began before the switch was read above, and the id can take
      // seconds to come. So a place read before the user turned sharing off
      // is dropped here.
      if (sharing)
        'place': ?(place ?? await _firstPlace(placeRead, _place.read())),
      // Only Google's pre-launch test devices send this, so the backend can
      // leave them out of operator views and alerts. See TestLab.
      if (await testLab) 'test_lab': true,
      // utm_source, utm_medium and utm_campaign, each only when Play had
      // it. See InstallReferrer.pendingSource.
      ...?source,
    };

    final adds =
        source != null ||
        deviceModel != null ||
        osVersion != null ||
        pushToken != null ||
        language != null;
    final last = _last;
    if (!adds &&
        last != null &&
        last.number > sendsBefore &&
        last.deviceId == deviceId) {
      try {
        return await last.answer;
      } catch (_) {
        // That one failed, so this one is sent below after all.
      }
      if (_deleting) throw _deletionRuns();
    }
    return _send(body, deviceId, withSource: source != null);
  }

  /// The first place that [early] or [now] brings, or null once both have
  /// brought none.
  ///
  /// [early] began with the register and gives up after a second
  /// (DevicePlace.timeout), which a phone busy with its first start can take
  /// to answer. [now] begins when the rest of the body is known, so such a
  /// phone still sends its place, and no register waits longer for it than
  /// that one read.
  static Future<Map<String, dynamic>?> _firstPlace(
    Future<Map<String, dynamic>?> early,
    Future<Map<String, dynamic>?> now,
  ) {
    final first = Completer<Map<String, dynamic>?>();
    var left = 2;
    for (final read in [early, now]) {
      // DevicePlace.read never throws.
      unawaited(
        read.then((place) {
          left--;
          if (first.isCompleted) return;
          if (place != null || left == 0) first.complete(place);
        }),
      );
    }
    return first.future;
  }

  /// Status 0, as for no answer: every caller keeps what it was sending
  /// and tries again later, by then under the new id.
  static ApiException _deletionRuns() =>
      ApiException(statusCode: 0, message: 'the account is being deleted');

  /// Send [body] as register, and keep it as [_last] and [_inFlight] until
  /// it has its answer.
  Future<Device> _send(
    Map<String, dynamic> body,
    String deviceId, {
    required bool withSource,
  }) {
    final answer = _post(body, deviceId, withSource: withSource);
    _last = (number: ++_sends, deviceId: deviceId, answer: answer);
    _inFlight = answer;
    void answered() {
      if (identical(_inFlight, answer)) _inFlight = null;
    }

    unawaited(
      answer.then((_) => answered(), onError: (Object _) => answered()),
    );
    return answer;
  }

  Future<Device> _post(
    Map<String, dynamic> body,
    String deviceId, {
    required bool withSource,
  }) async {
    final response = await _client.post('/api/v1/devices/register', body: body);
    final device = Device.fromJson(response as Map<String, dynamic>);
    await _noteRegistered(deviceId);
    // Only once the backend answered with a device: a register that failed
    // keeps the source for the next one.
    if (withSource) {
      try {
        await _sourceSent();
      } catch (e) {
        // The register worked. At worst the next one sends the source again.
        debugPrint('DeviceService: install source not cleared ($e)');
      }
    }
    return device;
  }

  /// Keep that the backend knows this install ([prefRegistered]), and tell
  /// the calls that wait for it ([_nextAnswer]). Not for an answer that
  /// lands while an account deletion runs, or after one gave the install a
  /// new id: that answer is about the old id. Never throws.
  Future<void> _noteRegistered(String deviceId) async {
    try {
      if (_deleting || await getDeviceId() != deviceId) return;
      _answers++;
      final answer = _nextAnswer;
      _nextAnswer = Completer<void>();
      answer.complete();
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(prefRegistered) != true) {
        await prefs.setBool(prefRegistered, true);
      }
    } catch (e) {
      debugPrint('DeviceService: could not keep the register ($e)');
    }
  }

  /// Wait until the backend knows this device, before a call it answers
  /// with 404 for a device it has never seen. The first server list call
  /// of a new install waits on this (DedicatedState).
  ///
  /// Returns at once when a register from this install has had its answer,
  /// in this run or an earlier one. Otherwise it waits for the register in
  /// flight, or sends one. That register never waits for the install
  /// source: the launch register waits for it, up to [sourceWait], and that
  /// would hold the server list back further. When the backend answers
  /// another register first, the wait ends there. Never throws. A call that
  /// still gets its 404 goes on with [registerAfter404].
  ///
  /// The first server list call used to go out beside the launch register.
  /// On 2026-11-27, 2,384 of 3,743 new phones that connected got a 404 on
  /// it and had to register and ask again: about 1 s more at the median and
  /// 13 s at p90.
  Future<void> registerFirst() async {
    if (_deleting) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(prefRegistered) == true) return;
    } catch (_) {
      // Unknown, so it registers: at worst one register more.
    }
    final answered = _nextAnswer.future;
    final inFlight = _inFlight;
    if (inFlight != null) {
      // Sent already, so it waits for no source.
      await Future.any([
        answered,
        inFlight.then<void>((_) {}, onError: (Object _) {}),
      ]);
      return;
    }
    // Two calls at once send one register: the second waits for the
    // first's (see registerDevice).
    await Future.any([
      answered,
      registerDevice(waitForSource: false).then<void>(
        (_) {},
        onError: (Object e) {
          debugPrint('DeviceService: register before the servers failed ($e)');
        },
      ),
    ]);
  }

  /// Make the backend know this device after it answered a call with 404.
  /// [answeredBefore] is [registersAnswered] from before that call left.
  ///
  /// A register the call did not wait out often lands at about the same
  /// time as the 404. When the backend has answered one since the call
  /// left, this returns at once. Otherwise it sends another register, and
  /// returns at the first answer to any of them: the one on its way can be
  /// stuck on a route that loses answers, and the new one can be behind it.
  /// Throws what the new register throws, when that fails first.
  ///
  /// The connect button can be waiting on this, so the register does not
  /// wait for the install source.
  Future<void> registerAfter404(int answeredBefore) async {
    if (_deleting) throw _deletionRuns();
    if (_answers > answeredBefore) return;
    await Future.any<void>([
      _nextAnswer.future,
      registerDevice(waitForSource: false),
    ]);
  }

  /// The install source, or null when there is none or it did not come
  /// within [sourceWait]. Only the keys InstallReferrer keeps, so the
  /// source can never replace another field of the body. Never throws.
  Future<Map<String, String>?> _readSource() async {
    try {
      final source = await _installSource().timeout(sourceWait);
      final fields = {
        for (final name in InstallReferrer.sourceParams)
          if (source?[name] case final String value) name: value,
      };
      return fields.isEmpty ? null : fields;
    } catch (e) {
      // A timeout leaves the read running, and what it finds is kept for
      // the next register.
      debugPrint('DeviceService: no install source ($e)');
      return null;
    }
  }

  /// Whether the user shares diagnostics. Unset means yes, as everywhere.
  /// Null when the switch cannot be read.
  static Future<bool?> _sharing() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.get(VpnEventReporter.sharePrefKey) != false;
    } catch (_) {
      return null;
    }
  }

  /// Delete this device's account and every trace of it on the backend.
  ///
  /// DELETE /api/v1/devices/{device_id}
  ///
  /// Required by App Store Review Guideline 5.1.1(v): an account created
  /// in the app has to be deletable from inside the app.
  ///
  /// A 404 counts as success. It means the backend has no row for this
  /// install, which is the state the caller was asking for. Anything else
  /// throws, because reporting a deletion that did not happen is worse
  /// than showing an error.
  ///
  /// Server-side clean-up only. The caller is responsible for clearing
  /// local state afterwards, so a failure here never leaves the app
  /// pointing at a device row that is already gone.
  Future<void> deleteAccount() async {
    final deviceId = await getDeviceId();

    try {
      await _client.delete('/api/v1/devices/$deviceId');
    } on ApiException catch (e) {
      if (e.isNotFound) return;
      rethrow;
    }
  }

  /// Get device info from backend
  ///
  /// GET /api/v1/devices/{device_id}
  Future<Device?> getDevice() async {
    final deviceId = await getDeviceId();

    try {
      final response = await _client.get('/api/v1/devices/$deviceId');
      return Device.fromJson(response as Map<String, dynamic>);
    } on ApiException catch (e) {
      if (e.isNotFound) {
        return null;
      }
      rethrow;
    }
  }
}
