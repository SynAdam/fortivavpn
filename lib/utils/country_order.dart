/// How a list of country names is put in order and searched, in the
/// app's languages, without a collation library.
///
/// Plain code-unit order puts "Émirats arabes unis" after "Zambie", and
/// sends Persian's own letters (پ چ ژ گ, and its ک and ی) behind every
/// other letter. [key] folds the Latin letters with marks onto their base
/// letter and puts the Persian alphabet in its own order; [matches] folds
/// a search the same way, and also takes the Arabic forms of ی and ک,
/// which an Arabic keyboard types.
abstract final class CountryOrder {
  /// The text [name] is sorted by in [language].
  static String key(String name, String language) {
    final folded = fold(name);
    if (language != 'fa') return folded;
    final out = StringBuffer();
    for (final rune in folded.runes) {
      final at = _persianAlphabet.indexOf(String.fromCharCode(rune));
      // Inside the Arabic block, in the Persian alphabet's order, so a
      // Persian name still sorts after a Latin one.
      out.writeCharCode(at < 0 ? rune : 0x0621 + at);
    }
    return out.toString();
  }

  /// Whether [name] holds [query], with case, marks and the Arabic forms
  /// of the Persian letters folded. An empty query matches every name.
  static bool matches(String name, String query) {
    final q = fold(query.trim());
    return q.isEmpty || fold(name).contains(q);
  }

  /// [text] in lower case, with marks taken off Latin letters, the Arabic
  /// forms of ی and ک made Persian, and the zero-width non-joiner dropped.
  static String fold(String text) {
    final out = StringBuffer();
    for (final rune in text.toLowerCase().runes) {
      if (rune == 0x200C) continue;
      final char = String.fromCharCode(rune);
      out.write(_folds[char] ?? char);
    }
    return out.toString();
  }

  /// The Persian alphabet, with the forms that sort as one letter kept
  /// together.
  static const _persianAlphabet = 'آاأإءئبپتثجچحخدذرزژسشصضطظعغفقکگلمنوؤهةی';

  static const _folds = <String, String>{
    'ي': 'ی',
    'ى': 'ی',
    'ك': 'ک',
    'à': 'a',
    'á': 'a',
    'â': 'a',
    'ã': 'a',
    'ä': 'a',
    'å': 'a',
    'ā': 'a',
    'ă': 'a',
    'ą': 'a',
    'ạ': 'a',
    'ả': 'a',
    'ấ': 'a',
    'ầ': 'a',
    'ẩ': 'a',
    'ẫ': 'a',
    'ậ': 'a',
    'ắ': 'a',
    'ằ': 'a',
    'ẳ': 'a',
    'ẵ': 'a',
    'ặ': 'a',
    'æ': 'ae',
    'ç': 'c',
    'ć': 'c',
    'č': 'c',
    'ď': 'd',
    'đ': 'd',
    'è': 'e',
    'é': 'e',
    'ê': 'e',
    'ë': 'e',
    'ē': 'e',
    'ė': 'e',
    'ę': 'e',
    'ě': 'e',
    'ẹ': 'e',
    'ẻ': 'e',
    'ẽ': 'e',
    'ế': 'e',
    'ề': 'e',
    'ể': 'e',
    'ễ': 'e',
    'ệ': 'e',
    'ğ': 'g',
    'ì': 'i',
    'í': 'i',
    'î': 'i',
    'ï': 'i',
    'ī': 'i',
    'ı': 'i',
    'ỉ': 'i',
    'ị': 'i',
    'ĩ': 'i',
    'ł': 'l',
    'ñ': 'n',
    'ń': 'n',
    'ň': 'n',
    'ò': 'o',
    'ó': 'o',
    'ô': 'o',
    'õ': 'o',
    'ö': 'o',
    'ø': 'o',
    'ō': 'o',
    'ő': 'o',
    'ơ': 'o',
    'ọ': 'o',
    'ỏ': 'o',
    'ố': 'o',
    'ồ': 'o',
    'ổ': 'o',
    'ỗ': 'o',
    'ộ': 'o',
    'ớ': 'o',
    'ờ': 'o',
    'ở': 'o',
    'ỡ': 'o',
    'ợ': 'o',
    'œ': 'oe',
    'ř': 'r',
    'ś': 's',
    'š': 's',
    'ş': 's',
    'ș': 's',
    'ß': 'ss',
    'ť': 't',
    'ț': 't',
    'ţ': 't',
    'ù': 'u',
    'ú': 'u',
    'û': 'u',
    'ü': 'u',
    'ū': 'u',
    'ů': 'u',
    'ű': 'u',
    'ư': 'u',
    'ụ': 'u',
    'ủ': 'u',
    'ứ': 'u',
    'ừ': 'u',
    'ử': 'u',
    'ữ': 'u',
    'ự': 'u',
    'ũ': 'u',
    'ý': 'y',
    'ÿ': 'y',
    'ỳ': 'y',
    'ỵ': 'y',
    'ỷ': 'y',
    'ỹ': 'y',
    'ź': 'z',
    'ż': 'z',
    'ž': 'z',
  };
}
