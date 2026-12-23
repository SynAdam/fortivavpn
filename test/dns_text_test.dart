import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The DNS screen runs on phones, tablets, TVs and computers, so its text
/// says "device" and never "phone", in every language of the app.

/// Each language's word for the device, as its other texts use it (the
/// AI notice and the account deletion question).
const _device = {
  'ar': 'جهاز',
  'bn': 'ডিভাইস',
  'de': 'Gerät',
  'en': 'device',
  'es': 'dispositivo',
  'fa': 'دستگاه',
  'fr': 'appareil',
  'hi': 'डिवाइस',
  'id': 'perangkat',
  'ja': '端末',
  'ko': '기기',
  'pt': 'aparelho',
  'ru': 'устройство',
  'tr': 'cihaz',
  'uk': 'пристрій',
  'ur': 'ڈیوائس',
  'uz': 'qurilma',
  'vi': 'thiết bị',
  'zh': '设备',
};

/// Each language's words for a phone, and for the phone book the older
/// text compared DNS to.
const _phone = {
  'ar': ['هاتف', 'الهاتف'],
  'bn': ['ফোন'],
  'de': ['Telefon', 'Handy'],
  'en': ['phone'],
  'es': ['teléfono', 'móvil', 'celular'],
  'fa': ['گوشی', 'تلفن'],
  'fr': ['téléphone', 'annuaire'],
  'hi': ['फ़ोन', 'फोन'],
  'id': ['ponsel', 'telepon'],
  'ja': ['電話', 'スマートフォン', 'スマホ'],
  'ko': ['휴대폰', '전화'],
  'pt': ['telefone', 'telefônica', 'celular'],
  'ru': ['телефон'],
  'tr': ['telefon'],
  'uk': ['телефон'],
  'ur': ['فون'],
  'uz': ['telefon'],
  'vi': ['điện thoại'],
  'zh': ['手机', '电话'],
};

/// Every text the DNS screen shows.
const _dnsScreen = [
  'dnsConfiguration',
  'whatIsDns',
  'dnsExplanation',
  'primaryDns',
  'primaryDnsHint',
  'secondaryDns',
  'secondaryDnsHint',
  'saveConfiguration',
  'configuration',
  'dnsSaved',
  'invalidPrimaryDns',
  'invalidSecondaryDns',
];

void main() {
  final files = Directory(
    'lib/l10n',
  ).listSync().whereType<File>().where((f) => f.path.endsWith('.arb')).toList();

  test('every language of the app is checked', () {
    expect(files, hasLength(_device.length));
    for (final file in files) {
      final code = RegExp(r'app_(\w+)\.arb$').firstMatch(file.path)![1];
      expect(_device.keys, contains(code), reason: file.path);
    }
  });

  test('the DNS card says device in English', () {
    final en =
        jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync())
            as Map<String, dynamic>;
    expect(
      en['dnsExplanation'],
      'DNS turns website names into addresses your device can reach. Using '
      'a different DNS can make sites load faster and can help reach sites '
      'your provider blocks.',
    );
  });

  for (final code in _device.keys) {
    test('[$code] the DNS card names the device, and no text on the DNS '
        'screen names a phone', () {
      final arb =
          jsonDecode(File('lib/l10n/app_$code.arb').readAsStringSync())
              as Map<String, dynamic>;
      final card = arb['dnsExplanation'] as String;
      expect(card, contains(_device[code]));
      // Two sentences, as in English, with no list or symbols.
      expect(card, isNot(contains('\n')));
      expect(card, isNot(contains('•')));
      for (final key in _dnsScreen) {
        final text = (arb[key] as String).toLowerCase();
        for (final word in _phone[code]!) {
          expect(
            text,
            isNot(contains(word.toLowerCase())),
            reason: '$key: $text',
          );
        }
      }
    });
  }
}
