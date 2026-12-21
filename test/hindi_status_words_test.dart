import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Hindi borrows "connect" as कनेक्ट. Alone it reads as the action, like the
/// Connect button (कनेक्ट करें), so a line that says Fortiva is connected, or
/// is not, needs the word that finishes it: कनेक्ट है, कनेक्ट नहीं है,
/// कनेक्ट हुआ. The home screen once said only कनेक्ट under the timer.
void main() {
  Map<String, dynamic> read(String lang) =>
      jsonDecode(File('lib/l10n/app_$lang.arb').readAsStringSync())
          as Map<String, dynamic>;
  final en = read('en');
  final hi = read('hi');

  // Every text whose English starts with the state: the home line and its
  // other forms, and the line for a stage of the search.
  final stateKeys = [
    for (final e in en.entries)
      if (!e.key.startsWith('@') &&
          e.value is String &&
          RegExp(
            r'^(Connected|Not connected|Disconnected)\b',
          ).hasMatch(e.value as String))
        e.key,
  ];

  test('the status words are among them', () {
    expect(
      stateKeys,
      containsAll([
        'statusConnected',
        'statusDisconnected',
        'homeConnectedCommunity',
        'homeConnectedBackup',
        'stageConnected',
      ]),
    );
  });

  // कनेक्ट is also the end of डिस्कनेक्ट, so this covers both.
  final finished = RegExp(r'^ (है|हैं|हुआ|हुए|हो|नहीं)(?=$|[\s,.।])');

  for (final key in stateKeys) {
    test('[hi] $key says a state, not the action', () {
      final value = hi[key] as String;
      final stems = 'कनेक्ट'.allMatches(value).toList();
      expect(stems, isNotEmpty, reason: '$key: $value');
      for (final m in stems) {
        expect(
          finished.hasMatch(value.substring(m.end)),
          isTrue,
          reason: '$key: "$value" has कनेक्ट with nothing to finish it',
        );
      }
    });
  }
}
