import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/form_factor.dart';
import 'package:fortiva_vpn/core/play_track.dart';
import 'package:fortiva_vpn/data/models/app_config.dart';

/// Each Android build follows the update rules of the Google Play track it
/// was made for: the TV build reads `force_update.android_tv`, the phone
/// build reads `force_update.android_phone`, and both read
/// `force_update.android` when the backend does not send their block. A
/// phone build on a TV reads `force_update.android`, the older of the two
/// tracks, because Google Play may update it from either one.
Map<String, dynamic> block(String minimum, {String latest = '3.0.0'}) => {
  'latest_version': latest,
  'minimum_version': minimum,
  'update_required': false,
  'update_url': 'https://example.com/update',
};

Map<String, dynamic> forceUpdate({
  Object? phone,
  Object? tv,
  String android = '1.0.0',
}) => {
  'ios': block('1.0.0'),
  'android': block(android),
  'android_phone': ?phone,
  'android_tv': ?tv,
};

/// Whether this test run was built with the define, as in
/// `flutter test --dart-define=FORTIVA_PLAY_TRACK=tv test/play_track_test.dart`.
const defined = bool.hasEnvironment('FORTIVA_PLAY_TRACK');

void main() {
  test('a build made without the define is a phone build', skip: defined, () {
    expect(PlayTrack.current, PlayTrack.phone);
  });

  group('the Android rules a build follows', () {
    final both = ForceUpdate.fromJson(
      forceUpdate(
        phone: block('2.0.0'),
        tv: block('1.5.0', latest: '2.4.0'),
      ),
    );

    test('the TV build reads the TV track', () {
      expect(
        both.androidFor(PlayTrack.tv, onTv: false).minimumVersion,
        '1.5.0',
      );
      expect(both.androidFor(PlayTrack.tv, onTv: false).latestVersion, '2.4.0');
    });

    test('the phone build reads the phone track', () {
      expect(
        both.androidFor(PlayTrack.phone, onTv: false).minimumVersion,
        '2.0.0',
      );
      expect(
        both.androidFor(PlayTrack.phone, onTv: false).latestVersion,
        '3.0.0',
      );
    });

    test('this build reads the block of its own track', () {
      final own = PlayTrack.current == PlayTrack.tv ? '1.5.0' : '2.0.0';
      expect(both.androidForThisBuild.minimumVersion, own);
    });

    test('both read android when the backend sends neither block', () {
      final old = ForceUpdate.fromJson(forceUpdate(android: '1.2.0'));
      expect(old.androidPhone, isNull);
      expect(old.androidTv, isNull);
      expect(old.androidFor(PlayTrack.tv, onTv: false), same(old.android));
      expect(old.androidFor(PlayTrack.phone, onTv: false), same(old.android));
      expect(old.androidForThisBuild.minimumVersion, '1.2.0');
    });

    test('each falls back on its own when only one block is missing', () {
      final phoneOnly = ForceUpdate.fromJson(
        forceUpdate(phone: block('2.0.0'), android: '1.2.0'),
      );
      expect(
        phoneOnly.androidFor(PlayTrack.phone, onTv: false).minimumVersion,
        '2.0.0',
      );
      expect(
        phoneOnly.androidFor(PlayTrack.tv, onTv: false).minimumVersion,
        '1.2.0',
      );

      final tvOnly = ForceUpdate.fromJson(
        forceUpdate(tv: block('1.5.0'), android: '1.2.0'),
      );
      expect(
        tvOnly.androidFor(PlayTrack.tv, onTv: false).minimumVersion,
        '1.5.0',
      );
      expect(
        tvOnly.androidFor(PlayTrack.phone, onTv: false).minimumVersion,
        '1.2.0',
      );
    });

    test('a block that cannot be read counts as missing', () {
      for (final bad in <Object>[
        'not a block',
        42,
        <String, dynamic>{'minimum_version': '9.9.9'},
        {...block('9.9.9'), 'latest_version': 3},
      ]) {
        final rules = ForceUpdate.fromJson(
          forceUpdate(phone: bad, tv: bad, android: '1.2.0'),
        );
        expect(
          rules.androidFor(PlayTrack.tv, onTv: false).minimumVersion,
          '1.2.0',
        );
        expect(
          rules.androidFor(PlayTrack.phone, onTv: false).minimumVersion,
          '1.2.0',
        );
      }
    });

    test('a bad block does not cost the rest of the config', () {
      final config = AppConfig.fromJson({
        'privacy_policy_url': 'https://example.com/privacy',
        'terms_of_service_url': 'https://example.com/terms',
        'eula_url': 'https://example.com/eula',
        'support_email': 'support@example.com',
        'force_update': forceUpdate(tv: {'minimum_version': '9.9.9'}),
        'feature_flags': {'tls_fragment': ''},
      });
      expect(
        config.forceUpdate.androidFor(PlayTrack.tv, onTv: false).minimumVersion,
        '1.0.0',
      );
    });

    test('any other track value reads the phone track', () {
      expect(both.androidFor('', onTv: false).minimumVersion, '2.0.0');
      expect(both.androidFor('TV', onTv: false).minimumVersion, '2.0.0');
    });

    test('a phone build on a TV reads android, the older of the two', () {
      expect(both.androidFor(PlayTrack.phone, onTv: true), same(both.android));
      expect(both.androidFor('', onTv: true), same(both.android));
      final old = ForceUpdate.fromJson(forceUpdate(android: '1.2.0'));
      expect(old.androidFor(PlayTrack.phone, onTv: true), same(old.android));
    });

    test('the TV build reads the TV track on any device', () {
      expect(both.androidFor(PlayTrack.tv, onTv: true).minimumVersion, '1.5.0');
      final tvOnly = ForceUpdate.fromJson(forceUpdate(phone: block('2.0.0')));
      expect(tvOnly.androidFor(PlayTrack.tv, onTv: true), same(tvOnly.android));
    });

    // A TV that got the phone build from Google Play before the switch is
    // updated from the TV track after it. When the TV release is late and
    // phones have moved on, it must not be told to install a version its
    // track lacks.
    test('a phone build on a TV is not held by the phone track', () {
      final phonesAhead = ForceUpdate.fromJson(
        forceUpdate(
          phone: block('2.7.0', latest: '2.7.0'),
          tv: block('2.6.0', latest: '2.6.0'),
          android: '2.6.0',
        ),
      );
      final rules = phonesAhead.androidFor(PlayTrack.phone, onTv: true);
      expect(rules.minimumVersion, '2.6.0');
      expect(
        phonesAhead.androidFor(PlayTrack.phone, onTv: false).minimumVersion,
        '2.7.0',
      );
    });

    test('this build on a TV', () {
      FormFactor.isTvForTest = true;
      addTearDown(() => FormFactor.isTvForTest = false);
      final own = PlayTrack.current == PlayTrack.tv ? '1.5.0' : '1.0.0';
      expect(both.androidForThisBuild.minimumVersion, own);
    });
  });

  test('the blocks survive being saved and read back', () {
    final rules = ForceUpdate.fromJson(
      forceUpdate(phone: block('2.0.0'), tv: block('1.5.0')),
    );
    final back = ForceUpdate.fromJson(
      jsonDecode(jsonEncode(rules.toJson())) as Map<String, dynamic>,
    );
    expect(
      back.androidFor(PlayTrack.phone, onTv: false).minimumVersion,
      '2.0.0',
    );
    expect(back.androidFor(PlayTrack.tv, onTv: false).minimumVersion, '1.5.0');
    expect(back.android.minimumVersion, '1.0.0');

    // Rules from a backend without the blocks are saved without them.
    final old = ForceUpdate.fromJson(forceUpdate()).toJson();
    expect(old.keys, isNot(contains('android_phone')));
    expect(old.keys, isNot(contains('android_tv')));
  });

  // The Android build reads the same define. The Gradle side cannot run in
  // a Dart test, so this pins the names the two sides share.
  group('the Android build', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();

    test('reads the define the Dart code reads', () {
      expect(gradle, contains('"FORTIVA_PLAY_TRACK"'));
      expect(gradle, contains('"dart-defines"'));
      expect(
        File('lib/core/play_track.dart').readAsStringSync(),
        contains("'FORTIVA_PLAY_TRACK'"),
      );
    });

    test('sets the leanback line from the track', () {
      final leanback = RegExp(
        r'<uses-feature\s+android:name="android\.software\.leanback"\s+'
        r'android:required="([^"]*)"',
      ).firstMatch(manifest);
      expect(leanback, isNotNull);
      expect(leanback![1], r'${leanbackRequired}');
      expect(gradle, contains('manifestPlaceholders["leanbackRequired"]'));
    });
  });
}
