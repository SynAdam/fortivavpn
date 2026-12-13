/// Which Google Play track this Android build is made for: [phone] or [tv].
///
/// Google Play serves Android TVs from a track of their own
/// (`tv:production`). Play takes a bundle on that track only when its
/// manifest requires the leanback feature, which phones do not have, so
/// TVs get a build of their own. It is made with
/// `--dart-define=FORTIVA_PLAY_TRACK=tv`. Every other build is a phone
/// build: the phone bundle, both APKs, and the builds for iOS, Windows and
/// macOS, which do not use the value.
///
/// android/app/build.gradle.kts reads the same define. For `tv` it makes
/// the manifest require leanback and adds 1 to the versionCode. It fails
/// the build on any value other than `phone` or `tv`, so the Dart code and
/// the manifest of an Android build always agree.
///
/// The track picks the update rules the build follows
/// (ForceUpdate.androidForThisBuild). In the TV build the update dialog
/// also offers only Google Play, with no Telegram button and no Downloader
/// line (UpdateDialog). The track is not FormFactor.isTv, which asks the
/// device: a TV can run the phone build, such as the APK, or a copy
/// Google Play installed before TVs had a track of their own. A phone
/// build on a TV follows the older of the two tracks. The `FORTIVA_TV`
/// define only forces the TV layout and is a different thing.
///
/// The value is compiled in, so the background engines read it too.
abstract final class PlayTrack {
  static const phone = 'phone';
  static const tv = 'tv';

  /// The track this build is made for.
  static const String current = String.fromEnvironment(
    'FORTIVA_PLAY_TRACK',
    defaultValue: phone,
  );
}
