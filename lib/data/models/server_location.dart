import 'server.dart';

/// A place this device may pick that is not in its server list yet: where
/// the server is, and nothing that leads to it. The link comes with the
/// list the app asks for once the user picks the place
/// (DedicatedState.pickLocation).
class ServerLocation {
  const ServerLocation({
    required this.serverId,
    required this.countryCode,
    required this.city,
    this.label = '',
  });

  /// The server's own id on the backend, as [Server.serverId].
  final int serverId;

  /// ISO 3166 alpha-2, upper case.
  final String countryCode;

  /// In English, as the backend sends it. Screens show it in the app's
  /// language (PlaceNames.cityIn).
  final String city;

  /// The name the server's link carries. Empty when the answer gave none.
  final String label;

  /// Whether [other] is in the same city, whatever server it names.
  bool isSamePlace(ServerLocation other) => _place == other._place;

  /// Whether [server] is in this city.
  bool isPlaceOf(Server server) =>
      server.countryCode == countryCode &&
      server.city.trim().toLowerCase() == city.toLowerCase();

  /// Whether this place comes after [other] in the backend's order: by
  /// country code, then by city.
  bool isAfter(ServerLocation other) {
    final byCountry = countryCode.compareTo(other.countryCode);
    return (byCountry != 0 ? byCountry : city.compareTo(other.city)) > 0;
  }

  String get _place => '$countryCode|${city.toLowerCase()}';

  /// As [fromJson] reads it.
  Map<String, Object> toJson() => {
    'server_id': serverId,
    'country_code': countryCode,
    'city': city,
    if (label.isNotEmpty) 'label': label,
  };

  static final _country = RegExp(r'^[A-Za-z]{2}$');

  /// Null unless the id, a two-letter country and the city are all there.
  static ServerLocation? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = Server.backendId(json['server_id']);
    final country = json['country_code'];
    final city = json['city'];
    final label = json['label'];
    if (id == null || country is! String || !_country.hasMatch(country)) {
      return null;
    }
    if (city is! String || city.trim().isEmpty) return null;
    return ServerLocation(
      serverId: id,
      countryCode: country.toUpperCase(),
      city: city.trim(),
      label: label is String ? label.trim() : '',
    );
  }

  /// The places in [json], in its order. An entry that is not well formed
  /// is left out, and so is a second one for a server or a place already
  /// named. Anything that is not a list is no places. Never throws: a fault
  /// here must not cost the phone the servers in the same answer.
  static List<ServerLocation> listFromJson(Object? json) {
    if (json is! List) return const [];
    final ids = <int>{};
    final places = <String>{};
    final out = <ServerLocation>[];
    for (final entry in json) {
      final place = fromJson(entry);
      if (place == null || ids.contains(place.serverId)) continue;
      if (!places.add(place._place)) continue;
      ids.add(place.serverId);
      out.add(place);
    }
    return out;
  }
}
