/// The DNS resolvers the tunnel's core accepts.
///
/// The shared Go core refuses a whole start when one resolver is not an
/// address it reads (`dnsServers` in windows/core/internal/config/config.go):
/// an IPv4 address as Go's netip.ParseAddr reads one, which is four decimal
/// parts of 0 to 255, each without a leading zero. iOS, Windows and macOS run
/// that core. So the DNS screen refuses any other text, and a connect drops
/// one that an older build saved, before it reaches the core. Without that,
/// every start would fail with a config error until the person changed DNS.
///
/// ios/Shared/TunnelPayload.swift (`isCoreResolver`) applies the same rule to
/// a start iOS makes from the saved payload without the app. Android reads
/// the setting on its own and never gets this list.
library;

abstract final class CoreResolvers {
  /// One part: 0, or 1 to 3 digits without a leading zero.
  static final _part = RegExp(r'^(?:0|[1-9][0-9]{0,2})$');

  /// Whether the core takes [text] as a resolver. [text] is read as it is,
  /// so trim it first.
  static bool accepts(String text) {
    final parts = text.split('.');
    if (parts.length != 4) return false;
    for (final part in parts) {
      if (!_part.hasMatch(part) || int.parse(part) > 255) return false;
    }
    return true;
  }

  /// The resolvers of the DNS screen's setting, which it keeps as "ip,ip",
  /// or of a list: each trimmed, without the empty ones and the ones the
  /// core refuses, in their order.
  static List<String> usable(Object? setting) {
    final Iterable<Object?> raw = switch (setting) {
      final String text => text.split(','),
      final List<Object?> list => list,
      _ => const [],
    };
    return [
      for (final item in raw)
        if (item is String && accepts(item.trim())) item.trim(),
    ];
  }
}
