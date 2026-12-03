import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/design_system.dart';

/// The iOS launch screen (ios/Runner/Base.lproj/LaunchScreen.storyboard) is
/// the app's own background and nothing else. iOS shows it from the tap on
/// the icon until Flutter draws its first frame, so a different colour shows
/// as a flash before the first screen.
void main() {
  final storyboard = File(
    'ios/Runner/Base.lproj/LaunchScreen.storyboard',
  ).readAsStringSync();

  test('the background is the colour every screen is drawn on', () {
    final color = RegExp(
      r'<color key="backgroundColor" red="([0-9.]+)" green="([0-9.]+)" '
      r'blue="([0-9.]+)" alpha="1" colorSpace="custom" '
      r'customColorSpace="sRGB"/>',
    ).allMatches(storyboard).toList();
    expect(color, hasLength(1), reason: 'one view with an sRGB background');
    int channel(int group) =>
        (double.parse(color.single[group]!) * 255).round();
    final launch = Color.fromARGB(255, channel(1), channel(2), channel(3));
    final page = AppDesign.darkThemeForLocale(null).scaffoldBackgroundColor;
    expect(launch.toARGB32(), page.toARGB32());
    expect(page, AppDesign.canvas);
  });

  test('the launch screen has no text', () {
    for (final element in ['<label', '<textView', '<textField', '<button']) {
      expect(storyboard, isNot(contains(element)), reason: element);
    }
  });
}
