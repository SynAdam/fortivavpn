import 'dart:io';

/// The Android app's package name, as `applicationId` in
/// android/app/build.gradle.kts sets it. Only Android paths read it: the
/// Google Play links, and the app's own name in its Android log lines.
///
/// Empty on iOS. A release build for iOS compiles Platform.isIOS as a
/// constant, so the compiler leaves the name out of the iOS app.
final String androidPackage = Platform.isIOS ? '' : 'com.vpn.fortivavpn';
