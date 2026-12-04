import '../data/place_names.dart';
import 'countries.dart';

/// City names in the app's languages, from the table in cityNameTables.
///
/// A server's city arrives in English ("Helsinki"), and the app keeps it in
/// English: search, the saved lists and the session log hold that text.
/// Screens show the city in the app's language through here. A city the
/// table does not hold is shown as it arrived.
abstract final class PlaceNames {
  /// The brand at the front of the name of one of our shared servers
  /// ("Fortiva Helsinki 2").
  static const brand = 'Fortiva';

  /// [city] in [language] (a language code such as `fa`). In English when
  /// the app has no table for [language], and unchanged when the table
  /// does not hold [city]. The table is read without regard to case.
  static String cityIn(String city, String language) {
    final row = _rowOf(city);
    if (row == null) return city;
    return row[language] ?? row[CountryNames.fallbackLanguage] ?? city;
  }

  /// Whether the table holds [city], in any case.
  static bool isKnownCity(String city) => _rowOf(city) != null;

  /// The name of one of our servers in [language].
  ///
  /// A name that is a city ("Helsinki"), or the brand, a city and maybe a
  /// number ("Fortiva Helsinki 2"), gets the city in [language]. The brand
  /// stays as it is, and [digits], when given, writes the number in the
  /// language's own digits. Any other name is returned as it is.
  static String serverNameIn(
    String name,
    String language, {
    String Function(String number)? digits,
  }) {
    if (isKnownCity(name)) return cityIn(name, language);
    final match = _branded.firstMatch(name);
    if (match == null) return name;
    final city = match.group(1)!;
    if (!isKnownCity(city)) return name;
    final number = match.group(2);
    final suffix = number == null ? '' : ' ${digits?.call(number) ?? number}';
    return '$brand ${cityIn(city, language)}$suffix';
  }

  /// "Fortiva", a city, and an optional number after a space.
  static final RegExp _branded = RegExp('^$brand (.+?)(?: ([0-9]+))?\$');

  static Map<String, String>? _rowOf(String city) =>
      _byLowerCase[city.trim().toLowerCase()];

  static final Map<String, Map<String, String>> _byLowerCase = {
    for (final entry in cityNameTables.entries)
      entry.key.toLowerCase(): entry.value,
  };
}
