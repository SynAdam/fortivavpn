import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'config_service.dart';
import 'device_identity.dart';
import '../data/models/app_config.dart';
import '../data/models/version_info.dart';

/// Service for fetching app configuration and version info
class AppConfigService {
  static final AppConfigService _instance = AppConfigService._internal();
  factory AppConfigService() => _instance;
  AppConfigService._internal()
    : _client = ApiClient(),
      _deviceId = DeviceIdentity.instance.existing,
      _idWait = idReadWait;

  /// A service on [client] whose device id comes from [deviceId], for
  /// tests that have no network and no secure storage.
  @visibleForTesting
  AppConfigService.forTest({
    required ApiClient client,
    required Future<String?> Function() deviceId,
    Duration idWait = idReadWait,
  }) : _client = client,
       _deviceId = deviceId,
       _idWait = idWait;

  final ApiClient _client;
  final Future<String?> Function() _deviceId;
  final Duration _idWait;

  /// The longest the config waits for the device id to be read. Secure
  /// storage answers in a few milliseconds; one that does not answer must
  /// not hold up the config, which then goes without the id.
  static const idReadWait = Duration(seconds: 2);

  /// [ConfigService.deviceIdHeader] with this device's id, or null when
  /// this install has none yet or it cannot be read, so the call still
  /// goes out without it. Never makes an id: a phone the app has not
  /// registered is not known to the backend anyway. Never throws.
  Future<Map<String, String>?> _deviceHeaders() async {
    try {
      final id = (await _deviceId().timeout(_idWait))?.trim() ?? '';
      return id.isEmpty ? null : {ConfigService.deviceIdHeader: id};
    } catch (e) {
      debugPrint('AppConfigService: could not read the device id ($e)');
      return null;
    }
  }

  /// Get app configuration including URLs, feature flags, and announcements
  ///
  /// GET /api/v1/app/config, with [ConfigService.deviceIdHeader]. The
  /// backend reads it to place the phone by its own country rather than
  /// by the network it calls from, for the order of the API relays and the
  /// sites inside the country it sends back. Without it the phone gets the
  /// config for its network, as before.
  Future<AppConfig> getAppConfig() async {
    final response = await _client.get(
      '/api/v1/app/config',
      headers: await _deviceHeaders(),
    );
    return AppConfig.fromJson(response as Map<String, dynamic>);
  }

  /// The fallback file as the backend builds it now, or null when it has
  /// none (Bootstrap.refreshFromBackend).
  ///
  /// GET /api/v1/app/fallback-file
  Future<String?> getFallbackFile() async {
    final response = await _client.get('/api/v1/app/fallback-file');
    final file = response is Map ? response['file'] : null;
    return file is String ? file : null;
  }

  /// Version 2 of the fallback file, with an ML-DSA-65 signature as well
  /// as the Ed25519 one. Throws [ApiException] with status 404 while the
  /// backend has no version 2 key.
  ///
  /// GET /api/v1/app/fallback-file?v=2
  Future<String?> getFallbackFileV2() async {
    final response = await _client.get('/api/v1/app/fallback-file?v=2');
    final file = response is Map ? response['file'] : null;
    return file is String ? file : null;
  }

  /// The backup network's server list, as the bytes the backend serves.
  /// Throws [ApiException] with status 404 when it serves none.
  ///
  /// GET /api/v1/app/psiphon/server-entries
  Future<Uint8List> getPsiphonServerEntries() =>
      _client.getBytes('/api/v1/app/psiphon/server-entries');

  /// Get version information for iOS and Android apps
  ///
  /// GET /api/v1/app/version
  Future<VersionInfo> getAppVersion() async {
    final response = await _client.get('/api/v1/app/version');
    return VersionInfo.fromJson(response as Map<String, dynamic>);
  }
}
