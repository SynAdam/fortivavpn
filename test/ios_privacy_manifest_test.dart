import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/built_in.dart';

/// The iOS app's privacy manifest, ios/Runner/PrivacyInfo.xcprivacy, says
/// what the app collects. Xcode builds the archive's privacy report from
/// it, and the App Privacy answers in APP-STORE-REVIEW.md are typed into
/// App Store Connect by hand. Both must say what the code sends and what
/// the privacy policy on fortivavpn.com says: every report is linked to the
/// device, because the device id is the account, and nothing is used for
/// tracking. A reviewer who finds the label, the manifest and the app's
/// own text saying different things can reject the app (guideline 5.1.1).

/// Apple's name for each data type, as the manifest and the App Store
/// Connect form spell it.
const _labels = {
  'DeviceID': 'Identifiers, Device ID',
  'CoarseLocation': 'Location, Coarse Location',
  'ProductInteraction': 'Usage Data, Product Interaction',
  'OtherUsageData': 'Usage Data, Other Usage Data',
  'PerformanceData': 'Diagnostics, Performance Data',
  'OtherDiagnosticData': 'Diagnostics, Other Diagnostic Data',
  'CustomerSupport': 'User Content, Customer Support',
  'OtherDataTypes': 'Other Data, Other Data Types',
};

const _purposes = {
  'AppFunctionality': 'App Functionality',
  'Analytics': 'Analytics',
};

/// For each data type, code that sends it from an iPhone: a file and a
/// piece of text in it. While that code is there, the manifest must
/// declare the type.
const _sentBy = {
  'DeviceID': [('lib/api/device_service.dart', "'device_id': deviceId")],
  // The backend places the device in a country from the time zone.
  'CoarseLocation': [
    ('lib/services/device_place.dart', "'time_zone'"),
    ('ios/Runner/NetworkFacts.swift', '["time_zone": TimeZone.current'),
  ],
  // Whether a message or the invite card was seen, tapped or closed.
  'ProductInteraction': [
    ('lib/api/message_service.dart', 'messages/receipts'),
    ('lib/api/referral_service.dart', '/invite-events'),
  ],
  // When the VPN connected and for how long, and the data it carried.
  'OtherUsageData': [
    ('lib/services/vpn_event_reporter.dart', "'duration_seconds'"),
    ('lib/services/vpn_event_reporter.dart', "'bytes_in'"),
  ],
  // How much data the connection carries, and how the reports went.
  'PerformanceData': [
    ('lib/services/size_probe.dart', '/api/v1/probe/bytes'),
    ('lib/services/delivery_log.dart', 'delivery-log'),
  ],
  'OtherDiagnosticData': [
    ('lib/api/device_service.dart', "'device_model'"),
    ('lib/api/device_service.dart', "'os_version'"),
    ('lib/services/vpn_event_reporter.dart', '/events'),
  ],
  // The support chat stores what the user writes.
  'CustomerSupport': [('lib/api/support_service.dart', '/support')],
  // The invite code a person enters under "Have an invite code?".
  'OtherDataTypes': [('lib/api/referral_service.dart', '/referral/claim')],
};

/// The plist in [xml] as Dart values: a dict is a Map, an array a List,
/// true and false are bools and any other value is its text. Enough for a
/// privacy manifest, which holds nothing else.
Object? _plist(String xml) {
  final tags = RegExp(
    r'<(/?)([A-Za-z]+)[^>]*?(/?)>([^<]*)',
  ).allMatches(xml).toList();
  var at = 0;
  bool closes() => tags[at][1] == '/';

  Object? value() {
    final tag = tags[at++];
    final name = tag[2]!;
    if (tag[3] == '/') {
      return switch (name) {
        'true' => true,
        'false' => false,
        'array' => <Object?>[],
        'dict' => <String, Object?>{},
        _ => '',
      };
    }
    switch (name) {
      case 'plist':
        final out = value();
        at++;
        return out;
      case 'array':
        final out = <Object?>[];
        while (!closes()) {
          out.add(value());
        }
        at++;
        return out;
      case 'dict':
        final out = <String, Object?>{};
        while (!closes()) {
          final key = value()! as String;
          out[key] = value();
        }
        at++;
        return out;
      default:
        at++;
        return tag[4]!.trim();
    }
  }

  return value();
}

Map<String, Object?> _manifest(String path) =>
    _plist(File(path).readAsStringSync())! as Map<String, Object?>;

const _prefix = 'NSPrivacyCollectedDataType';

/// The collected data types of the manifest at [path]: each type's short
/// name with its entry.
Map<String, Map<String, Object?>> _collected(String path) => {
  for (final entry in (_manifest(path)['${_prefix}s']! as List).cast<Map>())
    (entry[_prefix]! as String).substring(_prefix.length): entry
        .cast<String, Object?>(),
};

Set<String> _purposesOf(Map<String, Object?> entry) => {
  for (final p in (entry['${_prefix}Purposes']! as List).cast<String>())
    p.substring('${_prefix}Purpose'.length),
};

void main() {
  const app = 'ios/Runner/PrivacyInfo.xcprivacy';

  test('the app declares every type its code sends, each linked to the '
      'device and none for tracking', () {
    final manifest = _manifest(app);
    expect(manifest['NSPrivacyTracking'], isFalse);
    expect(manifest['NSPrivacyTrackingDomains'], isEmpty);

    final collected = _collected(app);
    for (final MapEntry(key: type, value: places) in _sentBy.entries) {
      for (final (file, text) in places) {
        expect(
          File(file).readAsStringSync(),
          contains(text),
          reason:
              '$file no longer has "$text". Find what sends $type now and '
              'name it here, or take $type out of $app, APP-STORE-REVIEW.md '
              'and the privacy policy if nothing does.',
        );
      }
      expect(collected.keys, contains(type), reason: 'declare $type');
    }
    expect(collected.keys.toSet(), _sentBy.keys.toSet());

    for (final MapEntry(key: type, value: entry) in collected.entries) {
      expect(entry['${_prefix}Linked'], isTrue, reason: type);
      expect(entry['${_prefix}Tracking'], isFalse, reason: type);
      expect(_purposesOf(entry), isNotEmpty, reason: type);
      expect(_purposes.keys, containsAll(_purposesOf(entry)), reason: type);
    }
  });

  // The public copy of the repo leaves APP-STORE-REVIEW.md out.
  test(
    'APP-STORE-REVIEW.md answers App Privacy as the manifest does',
    skip: BuiltIn.isPublicCopy
        ? 'the public copy has no APP-STORE-REVIEW.md'
        : false,
    () {
      final doc = File('APP-STORE-REVIEW.md').readAsStringSync();
      final start = doc.indexOf('## App Privacy');
      expect(start, isNot(-1));
      final end = doc.indexOf('\n## ', start + 1);
      final section = doc.substring(start, end == -1 ? doc.length : end);

      // Each row of the table: the data type, what, the purposes, tracking.
      final rows = <String, (Set<String>, String)>{};
      for (final line in section.split('\n')) {
        final cells = line.split('|').map((c) => c.trim()).toList();
        if (cells.length != 6 ||
            cells[1] == 'Data type' ||
            cells[1].startsWith('---')) {
          continue;
        }
        // A row must name the data type as Apple does.
        expect(_labels.values, contains(cells[1]));
        final purposes = cells[3].split(',').map((p) => p.trim()).toSet();
        expect(rows.containsKey(cells[1]), isFalse, reason: cells[1]);
        rows[cells[1]] = (purposes, cells[4]);
      }

      final collected = _collected(app);
      expect(
        rows.keys.toSet(),
        {for (final type in collected.keys) _labels[type]!},
        reason: 'one row for each type $app declares, and no other',
      );
      for (final MapEntry(key: type, value: entry) in collected.entries) {
        final (purposes, tracking) = rows[_labels[type]]!;
        expect(purposes, {
          for (final p in _purposesOf(entry)) _purposes[p]!,
        }, reason: type);
        expect(tracking, 'No', reason: type);
      }
    },
  );
}
