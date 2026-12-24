import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Which links from the public list, or from the backend's candidates, the
/// app can dial and test.
///
/// The core reads vless, vmess, trojan and ss. A hysteria2 (hy2) link
/// cannot carry traffic, because the build does not ship the program that
/// runs it, and wireguard and the rest are not read for a delay test. A
/// TLS link that sets allowInsecure makes the core refuse the whole
/// config, so the tunnel never starts and the user is told to try another
/// location. On iOS a Shadowsocks 2022 link is refused too ([ss2022]).
/// None of these is listed, tested or dialled.
///
/// A shared link must also be encrypted: a vless or trojan link with
/// neither TLS nor REALITY is not listed or dialled either ([plain],
/// [usableShared]).
class SharedLink {
  const SharedLink._();

  /// Every scheme the cores dial and test.
  static const _allSchemes = {'vless', 'vmess', 'trojan', 'ss'};

  /// The schemes the core can dial and the delay test can read: the same
  /// on every platform. Android's core reads all four, and so does the
  /// desktop core (windows/core/internal/link), which the Windows and macOS
  /// apps and the iOS extension run.
  static Set<String> get usableSchemes => _allSchemes;

  /// Stands in for the platform check of [ss2022] in tests, which run on a
  /// desktop.
  @visibleForTesting
  static bool? iosOverride;

  /// Whether this platform's core leaves Shadowsocks 2022 out. The iOS
  /// build of the core holds no GPL code, and Xray-core builds those
  /// methods on sing, which is GPL-3.0 (windows/core/internal/link/ss2022.go,
  /// ios/README.md).
  static bool get _noSs2022 => iosOverride ?? Platform.isIOS;

  /// The scheme of [uri], lower-cased, or empty when it has none.
  static String scheme(String uri) {
    final colon = uri.indexOf('://');
    if (colon <= 0) return '';
    return uri.substring(0, colon).trim().toLowerCase();
  }

  /// Whether [uri] can be dialled and tested: a usable scheme, no
  /// allowInsecure, and on iOS no Shadowsocks 2022 method.
  static bool usable(String uri) =>
      usableSchemes.contains(scheme(uri)) &&
      !insecure(uri) &&
      !(_noSs2022 && ss2022(uri));

  /// Whether [uri] can be listed and dialled as a shared link: a link of
  /// the public list, of the list saved on the phone, of the fallback file
  /// or of the official list. [usable], and not [plain].
  ///
  /// Only shared links are read this way. A link the backend sends for
  /// this device alone, such as one of its own doors, is read with
  /// [usable].
  static bool usableShared(String uri) => usable(uri) && !plain(uri);

  /// The security layers that encrypt a vless or trojan link.
  static const _encrypting = {'tls', 'reality'};

  /// The white space the backend strips from a trojan link's security
  /// (Python's str.strip), and what Dart's trim strips as well.
  static final _space = RegExp(r'^[\s\x1c-\x1f\x85]+|[\s\x1c-\x1f\x85]+$');

  /// Whether [uri] is a vless or trojan link whose security is neither tls
  /// nor reality. Such a link carries the user's traffic unencrypted
  /// between the phone and its server, because vless and trojan do not
  /// encrypt by themselves. vmess and ss links do, and are never plain.
  ///
  /// The backend leaves these links out of the public list, and this reads
  /// a link as it does, so a link it lists is not refused here:
  ///
  /// - A trojan link that does not name security is TLS. One that names it
  ///   empty (`security=`) is not, because Android dials it as written.
  /// - security named more than once, spelled another way (another case,
  ///   or with percent escapes) or with no "=" is plain. Android keeps the
  ///   last value of the name as written, and reads a name with no "=" as
  ///   empty. The desktop core keeps the first value of the decoded name.
  ///   So one of them dials `?security=tls&security` and
  ///   `?security=none&%73ecurity=tls` without encryption.
  /// - A vless link's security counts only as written, as Android compares
  ///   it. A trojan link's counts in any case and without white space
  ///   around it.
  ///
  /// The one difference: the query is read after every HTML-encoded
  /// `&amp;` is made `&`, again and again until none is left. The app
  /// does it once before it hands the link to the core, and the desktop
  /// core does it once more. So `?security=tls&amp;security=none` and
  /// `?type=tcp&amp;amp;security=none&security=reality` are plain.
  static bool plain(String uri) {
    final kind = scheme(uri);
    if (kind != 'vless' && kind != 'trojan') return false;
    var rest = uri.substring(uri.indexOf('://') + 3);
    final hash = rest.indexOf('#');
    if (hash != -1) rest = rest.substring(0, hash);
    final at = rest.indexOf('@');
    final server = at == -1 ? rest : rest.substring(at + 1);
    final q = server.indexOf('?');
    var query = q == -1 ? '' : server.substring(q + 1);
    // Each pass is 4 characters shorter, so this ends.
    for (var before = ''; before != query;) {
      before = query;
      query = query.replaceAll('&amp;', '&');
    }
    final named = [
      for (final pair in query.split('&'))
        if (_folded(pair.split('=').first) == 'security') pair,
    ];
    if (named.isEmpty) return kind == 'vless';
    const written = 'security=';
    if (named.length > 1 || !named.single.startsWith(written)) return true;
    final String value;
    try {
      value = Uri.decodeComponent(named.single.substring(written.length));
    } catch (_) {
      return true;
    }
    return !_encrypting.contains(
      kind == 'vless' ? value : value.replaceAll(_space, '').toLowerCase(),
    );
  }

  /// [name], a query name, as any reader could take it: its percent
  /// escapes decoded until none is left, lower-cased.
  static String _folded(String name) {
    for (var i = 0; i < 8; i++) {
      final String decoded;
      try {
        decoded = Uri.decodeComponent(name);
      } catch (_) {
        break;
      }
      if (decoded == name) break;
      name = decoded;
    }
    return name.toLowerCase();
  }

  /// Whether [uri] is an ss link whose method is a Shadowsocks 2022 one
  /// (`2022-blake3-...`). Read as the core reads an ss link, in either form:
  ///
  /// - SIP002: `ss://userinfo@host:port[/][?query][#name]`, where the user
  ///   info is `method:password`, percent-encoded, or that text in base64.
  /// - The older form: `ss://base64(method:password@host:port)[#name]`.
  ///
  /// False for any other link and for one that cannot be read; the core
  /// refuses that one by itself.
  static bool ss2022(String uri) {
    if (scheme(uri) != 'ss') return false;
    var rest = uri.substring(uri.indexOf('://') + 3);
    final hash = rest.indexOf('#');
    if (hash != -1) rest = rest.substring(0, hash);
    final query = rest.indexOf('?');
    final main = query == -1 ? rest : rest.substring(0, query);
    String? userinfo;
    final at = main.lastIndexOf('@');
    if (at != -1) {
      try {
        userinfo = Uri.decodeComponent(main.substring(0, at));
      } catch (_) {
        return false;
      }
      // Base64 has no ":", and method:password always has one.
      if (!userinfo.contains(':')) userinfo = _base64Text(userinfo);
    } else {
      final text = _base64Text(main);
      final end = text?.lastIndexOf('@') ?? -1;
      userinfo = end == -1 ? null : text!.substring(0, end);
    }
    final colon = userinfo?.indexOf(':') ?? -1;
    if (colon <= 0) return false;
    return userinfo!
        .substring(0, colon)
        .trim()
        .toLowerCase()
        .startsWith('2022-');
  }

  /// [text] decoded from base64 in either alphabet, with or without
  /// padding, or null when it is not base64.
  static String? _base64Text(String text) {
    try {
      final plain = text
          .replaceAll(RegExp(r'\s'), '')
          .replaceAll('-', '+')
          .replaceAll('_', '/')
          .replaceAll('=', '');
      final padded = plain.padRight((plain.length + 3) ~/ 4 * 4, '=');
      return utf8.decode(base64.decode(padded), allowMalformed: true);
    } catch (_) {
      return null;
    }
  }

  /// Whether the query of [uri] sets allowInsecure to 1 or true. The name
  /// and the value are read in any case, and an HTML-encoded `&amp;`
  /// separates parameters as `&` does, because the core is given the link
  /// with those cleaned up. As in [plain], `&amp;` is made `&` again and
  /// again until none is left, so both checks read a query the same way
  /// and agree with the backend, which refuses such links. Neither core
  /// passes a link's allowInsecure on: both dial it with the certificate
  /// checked.
  static bool insecure(String uri) {
    final q = uri.indexOf('?');
    if (q == -1) return false;
    final hash = uri.indexOf('#', q);
    var query = uri.substring(q + 1, hash == -1 ? uri.length : hash);
    // Each pass is 4 characters shorter, so this ends.
    for (var before = ''; before != query;) {
      before = query;
      query = query.replaceAll('&amp;', '&');
    }
    for (final pair in query.split('&')) {
      final eq = pair.indexOf('=');
      if (eq == -1) continue;
      if (pair.substring(0, eq).trim().toLowerCase() != 'allowinsecure') {
        continue;
      }
      final value = pair.substring(eq + 1).trim().toLowerCase();
      if (value == '1' || value == 'true') return true;
    }
    return false;
  }
}
