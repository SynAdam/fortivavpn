/// The pictures a gift card can show. The backend names one per event, and
/// the app draws it itself (EventPicture), with nothing downloaded. A name
/// this build does not know is drawn as [gift], so a picture added later
/// never leaves the card without one.
enum GiftPicture {
  gift,
  tree,
  snow,
  fireworks,
  flowers,
  lantern;

  /// The picture the backend's [name] names, or [gift] for any other value.
  static GiftPicture fromName(Object? name) {
    if (name is! String) return gift;
    for (final p in values) {
      if (p.name == name) return p;
    }
    return gift;
  }
}

/// The card's words for one event, in [language], as the team wrote them.
///
/// Any of the four may be empty: the app then uses its own words for that
/// part, in the app's language. [body] and [added] may hold `{amount}` and
/// `{date}`, which the app fills from the backend's numbers.
class GiftEventText {
  const GiftEventText({
    required this.language,
    this.title = '',
    this.body = '',
    this.button = '',
    this.added = '',
  });

  /// The language code the words are in, such as "fa". Their layout
  /// follows it: Persian, Arabic and Urdu are right to left.
  final String language;
  final String title;
  final String body;
  final String button;
  final String added;

  /// Null for anything that is not a text with a language. A part that is
  /// not a string is read as empty.
  static GiftEventText? fromJson(Object? json) {
    if (json is! Map) return null;
    final language = json['language'];
    if (language is! String || language.trim().isEmpty) return null;
    String part(String key) {
      final value = json[key];
      return value is String ? value.trim() : '';
    }

    return GiftEventText(
      language: language.trim().toLowerCase(),
      title: part('title'),
      body: part('body'),
      button: part('button'),
      added: part('added'),
    );
  }
}

/// An event's gift, as the backend offers it to this device: extra data for
/// every day until [endsAt], added only once the user taps the card's
/// button (EventGiftState.claim). Every number here is the backend's.
class GiftEvent {
  const GiftEvent({
    required this.id,
    required this.endsAt,
    required this.bytesPerDay,
    this.picture = GiftPicture.gift,
    this.claimed = false,
    this.text,
  });

  /// The backend's id of the event. The claim names it.
  final int id;

  /// When the event and its gift end, in UTC.
  final DateTime endsAt;

  /// The extra data the gift adds to each day.
  final int bytesPerDay;
  final GiftPicture picture;

  /// Whether this device has already taken the gift. The card then shows
  /// the "gift added" line in its place until [endsAt].
  final bool claimed;

  /// The team's words, in the language the call for the servers named.
  /// Null when the event has none in it, and the app uses its own words.
  /// The card shows them only while that is still the app's language
  /// (GiftWords).
  final GiftEventText? text;

  /// Null for a missing key and for anything that cannot be a gift: no
  /// positive id, no end time, or no positive amount. Never throws, so a
  /// malformed key never costs the rest of the answer.
  static GiftEvent? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final bytes = json['bytes_per_day'];
    final ends = json['ends_at'];
    if (id is! int || id <= 0) return null;
    if (bytes is! num || !bytes.isFinite || bytes <= 0) return null;
    if (ends is! String) return null;
    final endsAt = DateTime.tryParse(ends);
    if (endsAt == null) return null;
    return GiftEvent(
      id: id,
      endsAt: endsAt.toUtc(),
      bytesPerDay: bytes.toInt(),
      picture: GiftPicture.fromName(json['picture']),
      claimed: json['claimed'] == true,
      text: GiftEventText.fromJson(json['text']),
    );
  }

  /// This event as this device has taken it.
  GiftEvent get asClaimed => claimed
      ? this
      : GiftEvent(
          id: id,
          endsAt: endsAt,
          bytesPerDay: bytesPerDay,
          picture: picture,
          claimed: true,
          text: text,
        );
}
