import 'package:flutter/widgets.dart';

import '../data/models/server.dart';
import '../l10n/generated/app_localizations.dart';
import '../utils/countries.dart';
import '../utils/number_localizer.dart';
import '../utils/places.dart';

/// What a tile, a toast, a checklist row or the home card calls a server.
///
/// One of ours, or this device's own, goes by its name, with its city in
/// the app's language (PlaceNames.serverNameIn). A community link
/// goes by its country when the link says one, and otherwise by its number
/// in the list, both in the phone's language. Never by the label of whoever
/// posted it, and never by its host: neither says anything a user can act
/// on, and both say more than a screen should. The backup network goes by
/// what it is, in the phone's language.
String serverTitle(BuildContext context, Server server) {
  if (server.isPsiphon) return S.of(context)!.backupNetworkTitle;
  if (!server.isCommunity) return _ourName(context, server.name);
  final country = serverCountry(context, server);
  if (country.isNotEmpty) return country;
  return _numbered(context, server.communityNumber);
}

/// The country [server] is in, in the app's language (Server.countryIn).
/// Empty when it names none.
String serverCountry(BuildContext context, Server server) =>
    server.countryIn(appLanguage(context));

/// The city [server] is in, in the app's language (PlaceNames.cityIn).
/// Empty when it names none.
String serverCity(BuildContext context, Server server) =>
    PlaceNames.cityIn(server.city, appLanguage(context));

/// Where a place is, as the home card and Check my IP write it: the city,
/// then the country, joined by the comma of the app's language
/// (placeCityCountry). [city] and [englishCountry] are as they arrived, in
/// English; the city is shown in [language] (PlaceNames.cityIn). [country]
/// is already in [language]. A city that only repeats its country
/// ("Singapore") is said once. Empty when neither is known.
String placeLine(
  S l10n,
  String language, {
  required String city,
  required String country,
  required String englishCountry,
}) {
  final cityName = PlaceNames.cityIn(city, language).trim();
  final countryName = country.trim();
  final repeats =
      cityName == countryName || city.trim() == englishCountry.trim();
  if (cityName.isNotEmpty && countryName.isNotEmpty && !repeats) {
    return l10n.placeCityCountry(cityName, countryName);
  }
  return countryName.isNotEmpty ? countryName : cityName;
}

/// The language the app is shown in, as a language code such as `fa`.
String appLanguage(BuildContext context) =>
    Localizations.localeOf(context).languageCode;

/// [serverTitle] for a name that was saved earlier, such as a session in
/// the activity list: a stored "Community 3" or backup network is shown in
/// the phone's language, and so is a community link's country, which is
/// stored in English. So is the city in the name of one of ours. Any other
/// name is shown as it is.
String storedServerTitle(BuildContext context, String name) {
  if (name == Server.psiphonName) return S.of(context)!.backupNetworkTitle;
  final number = Server.communityNumberOf(name);
  if (number != null) return _numbered(context, number);
  final code = CountryNames.codeOfEnglishName(name);
  if (code == null || !CountryNames.isServerCountry(code)) {
    return _ourName(context, name);
  }
  return CountryNames.nameOf(code, appLanguage(context)) ?? name;
}

/// The name of one of our servers, or of this device's own, with its city
/// and its number in the app's language.
String _ourName(BuildContext context, String name) => PlaceNames.serverNameIn(
  name,
  appLanguage(context),
  digits: (number) => NumberLocalizer.localize(number, context),
);

String _numbered(BuildContext context, int number) {
  final digits = NumberLocalizer.localize('$number', context);
  return S.of(context)!.communityServerNumber(digits);
}
