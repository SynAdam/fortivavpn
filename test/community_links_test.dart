import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/core/desktop_core.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/data/repositories/server_repository.dart';
import 'package:fortiva_vpn/services/ping_service.dart';
import 'package:fortiva_vpn/utils/link_id.dart';
import 'package:fortiva_vpn/utils/shared_link.dart';
import 'package:fortiva_vpn/utils/vless_link.dart';
import 'package:fortiva_vpn/widgets/server_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The public list holds vless, vmess, trojan and ss links, and a few the
/// app cannot use. Until 2026-10-07 only vless links could be tested, a
/// vmess link had no host, every vmess link was one path, and a link with
/// allowInsecure was listed and dialled although the core refuses it.

String vmess(Map<String, dynamic> json, {bool url = false, String? label}) {
  final body = url
      ? base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '')
      : base64.encode(utf8.encode(jsonEncode(json)));
  return 'vmess://$body${label == null ? '' : '#$label'}';
}

final _vmessWs = vmess({
  'v': '2',
  'ps': '🇩🇪 Telegram @somechannel',
  'add': 'de.example.org',
  'port': '8080',
  'id': 'b831381d-6324-4d53-ad4f-8cda48b30811',
  'net': 'ws',
  'type': 'none',
  'host': 'cdn.example.org',
  'path': '/ws',
  'tls': 'tls',
  'sni': 'cdn.example.org',
});

class _Source implements ServerConfigSource {
  _Source(this.community);

  final List<String> community;

  @override
  Future<List<Server>> getOfficialConfigs() async => const [];

  @override
  Future<List<String>> getCommunityConfigs() async => community;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Shadowsocks 2022 on iOS', () {
    // The iOS core is built without the Shadowsocks 2022 methods, which
    // Xray-core builds on GPL code, and refuses such a link
    // (windows/core/internal/link/ss2022.go). Every other core has them.
    String b64(String text, {bool url = false}) => url
        ? base64Url.encode(utf8.encode(text)).replaceAll('=', '')
        : base64.encode(utf8.encode(text));
    const key = 'AAAAAAAAAAAAAAAAAAAAAA==';
    final plain =
        'ss://2022-blake3-aes-128-gcm:${Uri.encodeComponent(key)}'
        '@192.0.2.10:8388#a';
    final userinfo =
        'ss://${b64('2022-blake3-aes-256-gcm:$key', url: true)}'
        '@192.0.2.10:8388/?plugin=simple-obfs%3Bobfs%3Dhttp#a';
    final older =
        'ss://${b64('2022-blake3-chacha20-poly1305:$key@192.0.2.10:8388')}#a';
    final upper = 'ss://2022-BLAKE3-AES-128-GCM:pw@door.example.net:8388';
    final ssLinks2022 = [plain, userinfo, older, upper];
    final aead = [
      'ss://aes-256-gcm:pw@192.0.2.10:8388#a',
      'ss://${b64('chacha20-ietf-poly1305:pw', url: true)}@192.0.2.10:8388#a',
      'ss://${b64('aes-128-gcm:pw@192.0.2.10:8388')}#a',
    ];

    tearDown(() => SharedLink.iosOverride = null);

    test('a 2022 method is found in each form of an ss link', () {
      for (final link in ssLinks2022) {
        expect(SharedLink.ss2022(link), isTrue, reason: link);
      }
      for (final link in [
        ...aead,
        'trojan://2022-blake3-aes-128-gcm:pw@192.0.2.10:443#a',
        'vless://00000000-0000-4000-8000-000000000001@192.0.2.10:443#2022-a',
        'ss://%zz@192.0.2.10:8388',
        'ss://!!!',
        'ss://',
      ]) {
        expect(SharedLink.ss2022(link), isFalse, reason: link);
      }
    });

    test('is not listed, tested or dialled on iOS', () {
      SharedLink.iosOverride = true;
      for (final link in ssLinks2022) {
        expect(SharedLink.usable(link), isFalse, reason: link);
        expect(PingService.canTest(link), isFalse, reason: link);
      }
      for (final link in aead) {
        expect(SharedLink.usable(link), isTrue, reason: link);
      }
    });

    test('is used everywhere else', () {
      SharedLink.iosOverride = false;
      for (final link in [...ssLinks2022, ...aead]) {
        expect(SharedLink.usable(link), isTrue, reason: link);
      }
    });
  });

  group('which links the app can use', () {
    test('vless, vmess, trojan and ss', () {
      expect(SharedLink.usable('vless://u@h:443?type=tcp#a'), isTrue);
      expect(SharedLink.usable(_vmessWs), isTrue);
      expect(SharedLink.usable('trojan://pw@h:443?security=tls#a'), isTrue);
      expect(
        SharedLink.usable('ss://YWVzLTEyOC1nY206cHc@1.2.3.4:8388'),
        isTrue,
      );
    });

    test('not hysteria2, hy2, wireguard or anything else', () {
      for (final link in [
        'hysteria2://pw@h:443?insecure=0#a',
        'hy2://pw@h:443#a',
        'wireguard://key@h:51820#a',
        'socks://dXNlcjpwdw@h:1080#a',
        'tuic://u:p@h:443#a',
        'garbage',
        '',
      ]) {
        expect(SharedLink.usable(link), isFalse, reason: link);
      }
    });

    test('the same four on iOS and on the desktop, whose core reads them '
        'all', () {
      // The desktop core read vless alone until it learnt vmess, trojan
      // and ss (windows/core/internal/link), and iOS runs the same core.
      // The desktop case runs as the macOS client, so it holds on Linux CI
      // and on a Mac alike.
      addTearDown(() {
        SharedLink.iosOverride = null;
        DesktopCore.macOSForTest = null;
      });
      for (final (ios, desktop) in [
        (false, false),
        (true, false),
        (false, true),
      ]) {
        SharedLink.iosOverride = ios;
        DesktopCore.macOSForTest = desktop;
        final reason = 'ios $ios, desktop $desktop';
        expect(DesktopCore.active, desktop, reason: reason);
        expect(SharedLink.usableSchemes, {
          'vless',
          'vmess',
          'trojan',
          'ss',
        }, reason: reason);
        for (final link in [
          'vless://u@h:443?type=tcp#a',
          _vmessWs,
          'trojan://pw@h:443#a',
          'ss://YWVzLTEyOC1nY206cHc@h:8388',
        ]) {
          expect(SharedLink.usable(link), isTrue, reason: '$reason: $link');
        }
      }
    });

    test('not with allowInsecure 1 or true, in any case', () {
      for (final link in [
        'vless://u@h:443?security=tls&allowInsecure=1#a',
        'vless://u@h:443?security=tls&allowInsecure=true#a',
        'trojan://pw@h:443?allowinsecure=TRUE#a',
        'vless://u@h:443?security=tls&ALLOWINSECURE=1',
        'vless://u@h:443?security=tls&amp;allowInsecure=1#a',
      ]) {
        expect(SharedLink.insecure(link), isTrue, reason: link);
        expect(SharedLink.usable(link), isFalse, reason: link);
      }
    });

    test('not with allowInsecure behind &amp; made & more than once', () {
      // The app makes &amp; into & once and the desktop core once more, so
      // a name a second pass makes allowInsecure is counted, as
      // SharedLink.plain counts security.
      for (final link in [
        'vless://u@h:443?security=tls&amp;amp;allowInsecure=1#a',
        'trojan://pw@h:443?sni=h.example&amp;amp;amp;allowinsecure=true#a',
      ]) {
        expect(SharedLink.insecure(link), isTrue, reason: link);
        expect(SharedLink.usable(link), isFalse, reason: link);
        expect(SharedLink.usableShared(link), isFalse, reason: link);
      }
    });

    test('allowInsecure 0, or in the label only, is fine', () {
      for (final link in [
        'vless://u@h:443?security=tls&allowInsecure=0#a',
        'vless://u@h:443?security=tls&allowInsecure=false#a',
        'vless://u@h:443?security=tls#allowInsecure=1',
        'vless://u@h:443?security=tls&notallowInsecure=1',
      ]) {
        expect(SharedLink.usable(link), isTrue, reason: link);
      }
    });
  });

  group('a vmess link', () {
    test('names its host and port from the JSON', () {
      expect(VlessLink.host(_vmessWs), 'de.example.org:8080');
      expect(VlessLink.hostname(_vmessWs), 'de.example.org');
      expect(VlessLink.port(_vmessWs), 8080);
    });

    test('never shows the id', () {
      expect(VlessLink.host(_vmessWs), isNot(contains('3f6fefec')));
    });

    test('reads in either base64 alphabet, padded or not', () {
      final json = {'add': '1.2.3.4', 'port': 443, 'id': 'x', 'net': 'tcp'};
      expect(VlessLink.host(vmess(json)), '1.2.3.4:443');
      expect(VlessLink.host(vmess(json, url: true)), '1.2.3.4:443');
      expect(VlessLink.host(vmess(json, label: 'Telegram @x')), '1.2.3.4:443');
    });

    test('an IPv6 address keeps its brackets', () {
      final link = vmess({'add': '2001:db8::1', 'port': '443', 'id': 'x'});
      expect(VlessLink.host(link), '[2001:db8::1]:443');
      expect(VlessLink.hostname(link), '2001:db8::1');
      expect(VlessLink.port(link), 443);
    });

    test('its settings are read like query parameters', () {
      expect(VlessLink.transport(_vmessWs), 'ws');
      expect(VlessLink.security(_vmessWs), 'tls');
      expect(VlessLink.sni(_vmessWs), 'cdn.example.org');
      final strategy = VlessLink.strategy(_vmessWs);
      expect(strategy['transport'], 'ws');
      expect(strategy['security'], 'tls');
      expect(strategy['port'], 8080);
      expect(strategy['path'], '/ws');
      expect(strategy.containsKey('id'), isFalse);
    });

    test('one that cannot be read has no host, and does not throw', () {
      expect(VlessLink.vmess('vmess://not base64 at all'), isNull);
      expect(VlessLink.host('vmess://bm90IGpzb24='), '');
      expect(VlessLink.host('vmess://'), '');
    });

    test('lists under the country it carries, without its host', () {
      final server = Server.fromConnectionUri(_vmessWs, index: 4);
      expect(server.isCommunity, isTrue);
      expect(server.country, 'Germany');
      expect(server.flagEmoji, '🇩🇪');
      expect(ServerCard.subtitleFor(server), 'TLS · 8080');
    });
  });

  group('the host of other links', () {
    test('an @ in the label is not the end of a credential', () {
      expect(
        VlessLink.host('vless://u@h.example:443?type=tcp#Telegram @chan'),
        'h.example:443',
      );
      expect(VlessLink.host('ss://YWVzOnB3#@chan'), '');
    });

    test('a path after the port is not part of it', () {
      expect(
        VlessLink.host('trojan://pw@h.example:443/?type=ws'),
        'h.example:443',
      );
      expect(VlessLink.port('trojan://pw@h.example:443/?type=ws'), 443);
    });

    test('a community trojan link keeps its host as the remark', () {
      final server = Server.fromConnectionUri('trojan://pw@t.example:443');
      expect(server.remark, 't.example');
      expect(server.name, 'Community 1');
    });
  });

  group('the path key of a community link', () {
    test('two links to one address are two paths', () {
      final a = Server.fromConnectionUri('vless://a@1.2.3.4:443?type=tcp#x');
      final b = Server.fromConnectionUri(
        'vless://b@1.2.3.4:443?type=tcp#x',
        index: 1,
      );
      expect(a.pathKey, isNot(b.pathKey));
    });

    test('every vmess link is its own path', () {
      final a = Server.fromConnectionUri(_vmessWs);
      final b = Server.fromConnectionUri(
        vmess({'add': 'other.example', 'port': '443', 'id': 'y'}),
        index: 1,
      );
      expect(a.pathKey, isNot(b.pathKey));
      expect(a.pathKey, isNot('|'));
    });

    test('is the lid, whatever the label or position', () {
      const link = 'vless://a@1.2.3.4:443?type=tcp';
      final a = Server.fromConnectionUri('$link#one');
      final b = Server.fromConnectionUri('$link#two', index: 7);
      expect(a.pathKey, b.pathKey);
      expect(a.pathKey, contains(LinkId.of(link)));
    });

    test('our own links keep their endpoint key', () {
      const own = Server(
        id: 'dedicated-1.2.3.4:443',
        name: 'x',
        country: '',
        city: '',
        connectionUri: 'vless://u@1.2.3.4:443?type=tcp#x',
        flagEmoji: '',
        isDedicated: true,
        door: 'tcp-reality',
      );
      expect(own.pathKey, '1.2.3.4:443|tcp-reality');
    });
  });

  group('the public list', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('leaves out what the app cannot use, and keeps the rest', () async {
      final repo = ServerRepository.withConfigSource(
        _Source([
          'vless://u@a.example:443?type=tcp&security=reality#A',
          'hy2://pw@b.example:443#B',
          'vless://u@c.example:443?security=tls&allowInsecure=1#C',
          _vmessWs,
          'wireguard://k@d.example:51820#D',
          'trojan://pw@e.example:443#E',
          'ss://YWVzLTEyOC1nY206cHc@f.example:8388#F',
        ]),
      );

      final servers = (await repo.getCommunityServers()).servers;

      expect(servers.map((s) => VlessLink.hostname(s.connectionUri)), [
        'a.example',
        'de.example.org',
        'e.example',
        'f.example',
      ]);
      // The position the backend gave, so a link keeps its id when an
      // unusable one before it comes and goes.
      expect(servers.map((s) => s.id), [
        'telegram-0',
        'telegram-3',
        'telegram-5',
        'telegram-6',
      ]);
    });

    test('a saved list is read the same way', () async {
      SharedPreferences.setMockInitialValues({
        ServerRepository.savedCommunityKey: jsonEncode({
          'at': DateTime.now().toUtc().toIso8601String(),
          'links': [
            'vless://u@c.example:443?security=tls&allowInsecure=true#C',
            'vless://u@b.example:443?type=tcp#B',
            'vless://u@a.example:443?type=tcp&security=tls#A',
          ],
        }),
      });
      final repo = ServerRepository.withConfigSource(_Source(const []));

      final saved = await repo.savedCommunityServers();

      expect(saved!.servers.single.remark, 'A');
    });

    test('leaves out a vless or trojan link that is not encrypted', () async {
      final links = [
        'vless://u@a.example:443?type=tcp#A',
        'vless://u@b.example:443?security=tls&type=ws#B',
        'trojan://pw@c.example:443?security=#C',
        'trojan://pw@d.example:443#D',
        'vless://u@e.example:443?security=none&%73ecurity=tls#E',
        'ss://YWVzLTEyOC1nY206cHc@f.example:8388#F',
      ];
      final repo = ServerRepository.withConfigSource(_Source(links));

      final servers = (await repo.getCommunityServers()).servers;

      expect(servers.map((s) => VlessLink.hostname(s.connectionUri)), [
        'b.example',
        'd.example',
        'f.example',
      ]);
      expect(servers.map((s) => s.id), [
        'telegram-1',
        'telegram-3',
        'telegram-5',
      ]);
      // The fallback file's links are read by the same function.
      expect(ServerRepository.parseLinks(links).map((s) => s.connectionUri), [
        links[1],
        links[3],
        links[5],
      ]);
    });
  });

  group('a shared link that is not encrypted', () {
    // vless and trojan do not encrypt by themselves: without TLS or
    // REALITY such a link carries the user's traffic in the clear. The
    // backend leaves these out of the public list. The app reads a link as
    // the backend does, after it makes every &amp; into &. The app does it
    // once before it hands the link to the core, and the desktop core once
    // more.
    const id = 'b831381d-6324-4d53-ad4f-8cda48b30811';

    void isPlain(List<String> links) {
      for (final link in links) {
        expect(SharedLink.plain(link), isTrue, reason: link);
        expect(SharedLink.usableShared(link), isFalse, reason: link);
        // Any other link the app checks or dials is read as before.
        expect(SharedLink.usable(link), isTrue, reason: link);
      }
    }

    test('a vless or trojan link with neither TLS nor REALITY', () {
      isPlain([
        'vless://$id@h.example:443?type=tcp#a',
        'vless://$id@h.example:443#a',
        'vless://$id@h.example:443?security=none&type=ws#a',
        'vless://$id@h.example:443?type=ws&security=#a',
        'trojan://pw@h.example:443?security=none&type=ws#a',
        'TROJAN://pw@h.example:443?security=none#a',
      ]);
    });

    test('a trojan link that names its security empty', () {
      // Android dials it as written, in the clear. A trojan link that does
      // not name its security at all is TLS.
      isPlain(['trojan://pw@h.example:443?security=#a']);
    });

    test('security named twice, or in a way the cores read apart', () {
      isPlain([
        // Android keeps the last one, and reads a name with no "=" as
        // empty.
        'vless://$id@h.example:443?security=tls&security#a',
        // The desktop core decodes the name and keeps the first one.
        'vless://$id@h.example:443?security=none&%73ecurity=tls#a',
        'trojan://pw@h.example:443?security=tls&security=none#a',
        // A check that read the last value, or compared the names as
        // written, would keep these.
        'vless://$id@h.example:443?security=none&security=tls#a',
        'vless://$id@h.example:443?%73ecurity=none&security=tls#a',
        'trojan://pw@h.example:443?security=none&security=tls#a',
        'trojan://pw@h.example:443?%73ecurity=none&security=tls#a',
        'vless://$id@h.example:443?Security=tls#a',
        'vless://$id@h.example:443?%73ecurity=tls#a',
        'vless://$id@h.example:443?security#a',
        // The core is given the link with &amp; made &.
        'vless://$id@h.example:443?security=tls&amp;security=none#a',
        'trojan://pw@h.example:443?type=ws&amp;security=none#a',
        // The desktop core makes &amp; into & once more, and keeps the
        // first value.
        'vless://$id@h.example:443?type=tcp&amp;amp;security=none'
            '&security=reality&pbk=k#a',
        'trojan://pw@h.example:443?type=tcp&amp;amp;security=none'
            '&security=tls#a',
      ]);
    });

    test('a vless link counts its security only as written', () {
      isPlain([
        'vless://$id@h.example:443?security=TLS#a',
        'vless://$id@h.example:443?security=%20tls#a',
        'vless://$id@h.example:443?security=tls%zz#a',
      ]);
    });

    test('an encrypted link of each kind is kept', () {
      for (final link in [
        'vless://$id@h.example:443?type=ws&security=tls&sni=h.example'
            '&path=%2Fws#a',
        'vless://$id@h.example:443?type=tcp&security=reality&pbk=key'
            '&sid=ab&flow=xtls-rprx-vision#a',
        'vless://$id@h.example:443/?security=reality&type=grpc#a',
        // Every reader decodes the value.
        'vless://$id@h.example:443?security=%74ls#a',
        'vless://$id@h.example:443?security=tls&amp;type=ws#a',
        // The label is not part of the query.
        'vless://$id@h.example:443?security=tls#security=none',
        'trojan://pw@h.example:443#a',
        'trojan://pw@h.example:443?type=ws&path=%2Fws#a',
        'trojan://pw@h.example:443?security=tls&sni=h.example#a',
        'trojan://pw@h.example:443?security=reality&pbk=key#a',
        // A trojan link's security in any case, as the backend reads it.
        'trojan://pw@h.example:443?security=TLS#a',
        // vmess and ss encrypt by themselves, with or without TLS.
        _vmessWs,
        vmess({
          'v': '2',
          'add': '192.0.2.10',
          'port': '80',
          'id': id,
          'net': 'ws',
          'path': '/ws',
          'tls': '',
        }),
        'vmess://$id@192.0.2.10:80?type=xhttp&security=none&path=%2Fx#a',
        'ss://YWVzLTEyOC1nY206cHc@192.0.2.10:8388#a',
      ]) {
        expect(SharedLink.plain(link), isFalse, reason: link);
        expect(SharedLink.usableShared(link), isTrue, reason: link);
      }
    });
  });

  group('the ping path', () {
    const tunnel = MethodChannel('fortiva/tunnel');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<MethodCall> calls;

    setUp(() {
      calls = [];
      messenger.setMockMethodCallHandler(tunnel, (call) async {
        calls.add(call);
        return call.method == 'realPing' ? 180 : {'ms': 180};
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(tunnel, null));

    Server link(String uri) => Server.fromConnectionUri(uri);

    test('tests vmess, trojan and ss links, not only vless', () async {
      for (final uri in [
        _vmessWs,
        'trojan://pw@t.example:443?security=tls#t',
        'ss://YWVzLTEyOC1nY206cHc@s.example:8388#s',
      ]) {
        expect(await PingService().pingServer(link(uri)), 180, reason: uri);
        expect(await PingService().checkDoor(link(uri)), 180, reason: uri);
      }
      expect(calls, hasLength(6));
    });

    test('never sends one the core would refuse', () async {
      for (final uri in [
        'hy2://pw@h.example:443#h',
        'vless://b831381d-6324-4d53-ad4f-8cda48b30811@h.example:443'
            '?security=tls&allowInsecure=1#x',
      ]) {
        expect(PingService.canTest(uri), isFalse, reason: uri);
        expect(await PingService().pingServer(link(uri)), -1);
        await expectLater(
          PingService().checkDoor(link(uri)),
          throwsA(isA<DoorCheckFailed>()),
        );
      }
      expect(calls, isEmpty);
    });

    test('checks a vless or trojan link with no TLS, which the backend may '
        'send this device alone', () async {
      for (final uri in [
        'vless://b831381d-6324-4d53-ad4f-8cda48b30811@203.0.113.7:8080'
            '?type=xhttp&security=none&mode=packet-up#v',
        'trojan://pw@203.0.113.7:8082?type=tcp&security=none#t',
      ]) {
        expect(PingService.canTest(uri), isTrue, reason: uri);
        expect(await PingService().pingServer(link(uri)), 180, reason: uri);
        expect(await PingService().checkDoor(link(uri)), 180, reason: uri);
      }
      expect(calls, hasLength(4));
    });

    test('the core waits as long as the caller says', () async {
      await PingService().pingServer(
        link(_vmessWs),
        coreTimeout: const Duration(seconds: 8),
      );
      await PingService().checkDoor(
        link(_vmessWs),
        coreTimeout: const Duration(seconds: 6),
      );
      expect(calls[0].arguments['timeoutMs'], 8000);
      expect(calls[1].arguments['timeoutMs'], 6000);
    });

    test('and its own default when the caller says nothing', () async {
      await PingService().pingServer(link(_vmessWs));
      expect((calls.single.arguments as Map).containsKey('timeoutMs'), isFalse);
    });
  });
}
