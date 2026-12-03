import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The lowest iOS the app runs on is declared in several files: the Xcode
/// project (the app, its tests and the tunnel extension), the Podfile, the
/// build of FortivaCore and its check. They must all say the same, or one
/// binary in the app would ask for a different iOS than the app does.
void main() {
  const lowest = '17.0';

  test('the Xcode project declares it in every build configuration', () {
    final project = File(
      'ios/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    final found = [
      for (final m in RegExp(
        r'IPHONEOS_DEPLOYMENT_TARGET = ([0-9.]+);',
      ).allMatches(project))
        m[1]!,
    ];
    // The project's Debug, Release and Profile, and the same three of the
    // extension. The app and its tests inherit the project's.
    expect(found, hasLength(6));
    expect(found.toSet(), {lowest});
  });

  test('the Podfile declares it and raises older pods to it', () {
    final podfile = File('ios/Podfile').readAsStringSync();
    expect(podfile, contains("platform :ios, '$lowest'"));
    expect(podfile, contains("Gem::Version.new('$lowest')"));
    expect(
      podfile,
      contains(
        "config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '$lowest'",
      ),
    );
    final versions = RegExp(r"'(\d+\.\d+)'").allMatches(podfile);
    expect({for (final m in versions) m[1]}, {lowest});
  });

  for (final script in [
    'ios/core/build.sh',
    'windows/core/check_ios_build.sh',
  ]) {
    test('$script builds FortivaCore for it', () {
      final text = File(script).readAsStringSync();
      expect(text, contains('readonly MIN_IOS="$lowest"\n'));
    });
  }
}
