import 'dart:async';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';

/// What Android says about the phone itself, as the platform reports it.
typedef AndroidBuild = ({
  String? manufacturer,
  String? model,
  String? release,
  int? sdk,
});

/// What iOS says about the device itself, as the platform reports it.
typedef IosBuild = ({String? machine, String? systemVersion});

/// The device's model and system version, for register's `device_model`
/// and `os_version`.
///
/// The backend has kept both columns since the first release, and no build
/// filled them: on 2026-10-09 they were empty on every device looked at.
/// Without them a failure that only one device model or system version
/// has, such as a vendor's own VPN or DNS handling, cannot be told apart
/// from other failures. They are sent with every register while the user
/// shares diagnostics, so the system version stays current after an
/// update. The backend keeps the last values it received when a register
/// leaves them out, and empties them when a register says sharing is off
/// (see DeviceService.registerDevice).
///
/// Android and iOS. Other platforms send neither, as before.
class DeviceFacts {
  DeviceFacts({
    Future<AndroidBuild> Function()? android,
    Future<IosBuild> Function()? ios,
    bool? isAndroid,
    bool? isIos,
  }) : _android = android ?? _readAndroid,
       _ios = ios ?? _readIos,
       _isAndroid = isAndroid ?? Platform.isAndroid,
       _isIos = isIos ?? Platform.isIOS;

  static const timeout = Duration(seconds: 1);

  final Future<AndroidBuild> Function() _android;
  final Future<IosBuild> Function() _ios;
  final bool _isAndroid;
  final bool _isIos;
  Future<({String? model, String? osVersion})>? _answer;

  static Future<AndroidBuild> _readAndroid() async {
    final info = await DeviceInfoPlugin().androidInfo;
    return (
      manufacturer: info.manufacturer,
      model: info.model,
      release: info.version.release,
      sdk: info.version.sdkInt,
    );
  }

  static Future<IosBuild> _readIos() async {
    final info = await DeviceInfoPlugin().iosInfo;
    return (machine: info.utsname.machine, systemVersion: info.systemVersion);
  }

  /// "samsung SM-A515F" and "Android 13 (API 33)" on Android, "iPhone15,2"
  /// and "iOS 18.1" on iOS, or null for what the platform did not say. Read
  /// once and remembered, so only the first register waits on the
  /// platform. Never throws.
  Future<({String? model, String? osVersion})> read() => _answer ??= _ask();

  Future<({String? model, String? osVersion})> _ask() async {
    if (!_isAndroid && !_isIos) return (model: null, osVersion: null);
    try {
      if (_isIos) {
        final device = await _ios().timeout(timeout);
        return (model: iosModelOf(device), osVersion: iosVersionOf(device));
      }
      final build = await _android().timeout(timeout);
      return (model: modelOf(build), osVersion: osVersionOf(build));
    } on TimeoutException {
      // No answer is not an answer. The next register asks again.
      _answer = null;
      return (model: null, osVersion: null);
    } catch (e) {
      debugPrint('DeviceFacts: could not read the phone ($e)');
      return (model: null, osVersion: null);
    }
  }

  /// The maker and the model, as the failure diagnosis already names a
  /// phone ("samsung SM-A515F"). At most 255 characters, the column's size.
  @visibleForTesting
  static String? modelOf(AndroidBuild build) {
    final name = [
      build.manufacturer?.trim() ?? '',
      build.model?.trim() ?? '',
    ].where((part) => part.isNotEmpty).join(' ');
    if (name.isEmpty) return null;
    return name.length > 255 ? name.substring(0, 255) : name;
  }

  /// "Android 13 (API 33)". At most 50 characters, the column's size: the
  /// backend stores the value as it comes, and a longer one would fail the
  /// whole register.
  @visibleForTesting
  static String? osVersionOf(AndroidBuild build) {
    final release = build.release?.trim() ?? '';
    final sdk = build.sdk;
    if (release.isEmpty && sdk == null) return null;
    final text = [
      if (release.isNotEmpty) 'Android $release',
      if (sdk != null) '(API $sdk)',
    ].join(' ');
    return text.length > 50 ? text.substring(0, 50) : text;
  }

  /// The identifier iOS gives the hardware, such as "iPhone15,2" or
  /// "iPad14,1", as it comes. On a simulator it is what the simulator
  /// reports. At most 255 characters, the column's size.
  @visibleForTesting
  static String? iosModelOf(IosBuild device) =>
      _atMost(device.machine?.trim() ?? '', 255);

  /// "iOS 18.1", on an iPad too. At most 50 characters, the column's size,
  /// for the same reason as on Android.
  @visibleForTesting
  static String? iosVersionOf(IosBuild device) {
    final version = device.systemVersion?.trim() ?? '';
    if (version.isEmpty) return null;
    return _atMost('iOS $version', 50);
  }

  static String? _atMost(String text, int length) {
    if (text.isEmpty) return null;
    return text.length > length ? text.substring(0, length) : text;
  }
}
