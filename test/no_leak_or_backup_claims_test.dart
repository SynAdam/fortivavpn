import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Two texts used to claim more than the app does, in every language:
///
/// - The subtitle under Endpoint Analysis in Settings said the app protects
///   against leaks or monitors them. The screen shows an IP address and its
///   location. It runs no leak test and watches nothing on its own.
/// - The delete-account dialog said copies are kept "in backups and
///   anonymous server logs". The privacy policy (sections 4 and 6.3) says
///   there are no database backups and the server logs hold network
///   addresses.
///
/// Each list below holds the words the old text used in that language, so
/// a later translation cannot bring the claims back.

/// Each language's words for leak, protection and monitoring, as the old
/// privacyDashboardSubtitle used them.
const _leakWords = {
  'ar': ['تسرب', 'حماية'],
  'bn': ['লিক', 'সুরক্ষা'],
  'de': ['leak', 'schutz'],
  'en': ['leak', 'monitor'],
  'es': ['fuga', 'monitoreo'],
  'fa': ['نشت', 'محافظت'],
  'fr': ['fuite', 'protection'],
  'hi': ['लीक', 'सुरक्षा'],
  'id': ['kebocoran', 'pemantauan'],
  'ja': ['リーク', '保護'],
  'ko': ['유출', '방지'],
  'pt': ['vazamento', 'proteção'],
  'ru': ['утеч', 'защит'],
  'tr': ['sızıntı', 'koruma'],
  'uk': ['виток', 'контрол'],
  'ur': ['لیک', 'تحفظ'],
  'uz': ['sizish', 'nazorat'],
  'vi': ['rò rỉ', 'giám sát'],
  'zh': ['泄漏', '监测'],
};

/// Each language's words for backup and anonymous, as the old
/// deleteAccountConfirmRetention and deleteAccountConfirmRetentionNoDays
/// used them.
const _backupWords = {
  'ar': ['احتياط', 'مجهول'],
  'bn': ['ব্যাকআপ', 'বেনাম'],
  'de': ['backup', 'anonym'],
  'en': ['backup', 'anonymous'],
  'es': ['respaldo', 'anónim'],
  'fa': ['پشتیبان', 'ناشناس'],
  'fr': ['sauvegarde', 'anonyme'],
  'hi': ['बैकअप', 'गुमनाम'],
  'id': ['cadangan', 'anonim'],
  'ja': ['バックアップ', '匿名'],
  'ko': ['백업', '익명'],
  'pt': ['backup', 'anônim'],
  'ru': ['резервн', 'аноним'],
  'tr': ['yedek', 'anonim'],
  'uk': ['резервн', 'анонім'],
  'ur': ['بیک اپ', 'گمنام'],
  'uz': ['zaxira', 'anonim'],
  'vi': ['sao lưu', 'ẩn danh'],
  'zh': ['备份', '匿名'],
};

void main() {
  final files =
      Directory('lib/l10n')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.arb'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  test('every language of the app is checked', () {
    expect(files, hasLength(19));
    for (final file in files) {
      final code = RegExp(r'app_(\w+)\.arb$').firstMatch(file.path)![1];
      expect(_leakWords.keys, contains(code), reason: file.path);
      expect(_backupWords.keys, contains(code), reason: file.path);
    }
  });

  for (final file in files) {
    final code = RegExp(r'app_(\w+)\.arb$').firstMatch(file.path)![1]!;
    final arb = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;

    test('[$code] the Endpoint Analysis subtitle claims no leak '
        'protection or monitoring', () {
      final text = (arb['privacyDashboardSubtitle'] as String).toLowerCase();
      for (final word in _leakWords[code]!) {
        expect(text, isNot(contains(word)), reason: word);
      }
    });

    test('[$code] the delete-account dialog names no backups and no '
        'anonymous logs', () {
      for (final key in [
        'deleteAccountConfirmRetention',
        'deleteAccountConfirmRetentionNoDays',
      ]) {
        final text = (arb[key] as String).toLowerCase();
        for (final word in _backupWords[code]!) {
          expect(text, isNot(contains(word)), reason: '$key: $word');
        }
      }
    });
  }
}
