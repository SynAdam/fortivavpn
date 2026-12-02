import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/tunnel_core.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/utils/standby_doors.dart';
import 'package:fortiva_vpn/utils/tls_fragment.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The Dart gates that open for iOS once its extension runs the shared Go
/// core: the TLS hello split, standby doors and shared spares, and our own
/// doors behind a community link. Each is checked through its real platform check
/// (TunnelCore.sameAsAndroid), with no test switch of its own set, on iOS
/// and on a platform whose tunnel has none of these. The block adult
/// switch and setBlockAdult are in block_adult_test.dart, and Shadowsocks
/// 2022 on iOS in community_links_test.dart.

const _id = '00000000-0000-4000-8000-00000000c0de';
const _spec = 'tlshello,10-20,1-2';

Server _door(
  String host,
  String door,
  int serverId, {
  String? security,
}) => Server(
  id: 'dedicated-$host:443-$door',
  name: host,
  country: '',
  city: host,
  connectionUri:
      'vless://$_id@$host:443?type=tcp'
      '${security == null ? '' : '&security=$security&sni=s$serverId.example.net'}'
      '#$door',
  flagEmoji: '',
  isDedicated: true,
  door: door,
  doorLabel: door,
  serverId: serverId,
);

Server _community(String host) => Server(
  id: '${Server.communityIdPrefix}$host',
  name: 'Community',
  country: '',
  city: '',
  connectionUri: 'vless://$_id@$host:443?type=tcp&security=reality#c',
  flagEmoji: '',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final a1 = _door('192.0.2.10', 'tcp-reality', 7, security: 'reality');
  final a2 = _door('192.0.2.11', 'ws-tls', 7, security: 'tls');
  final b1 = _door('198.51.100.20', 'tcp-reality', 8, security: 'reality');
  final b2 = _door('198.51.100.21', 'ws-tls', 8, security: 'tls');
  final link = _community('203.0.113.50');
  final spare = _community('203.0.113.51');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StandbyDoors.enabled = true;
    StandbyDoors.moveBack = true;
    StandbyDoors.moveBackEvery = const Duration(seconds: 120);
    StandbyDoors.androidOverride = null;
    TlsFragment.spec = _spec;
  });

  tearDown(() {
    TunnelCore.platformForTest = null;
    StandbyDoors.enabled = false;
    StandbyDoors.moveBack = false;
    StandbyDoors.moveBackEvery = null;
    TlsFragment.spec = TlsFragment.builtIn;
  });

  group('which platforms have a core like Android', () {
    for (final (platform, full) in [
      (TargetPlatform.android, true),
      (TargetPlatform.iOS, true),
      (TargetPlatform.windows, true),
      (TargetPlatform.macOS, true),
      (TargetPlatform.linux, false),
      (TargetPlatform.fuchsia, false),
    ]) {
      test('$platform: $full', () {
        TunnelCore.platformForTest = platform;
        expect(TunnelCore.sameAsAndroid, full);
      });
    }

    test('the test machine itself is none of them', () {
      // flutter test runs on Linux in CI and on a Mac by hand, and the Mac
      // counts as no desktop client under test (DesktopCore).
      expect(TunnelCore.sameAsAndroid, isFalse);
    });
  });

  // Each gate, open on iOS and on a platform the check names, closed on
  // one it does not.
  for (final (platform, open) in [
    (TargetPlatform.iOS, true),
    (TargetPlatform.android, true),
    (TargetPlatform.windows, true),
    (TargetPlatform.linux, false),
  ]) {
    group('on $platform', () {
      setUp(() => TunnelCore.platformForTest = platform);

      test('a TLS link is ${open ? '' : 'not '}split', () {
        final tls = a2.connectionUri;
        final sent = TlsFragment.apply(tls);
        if (open) {
          expect(sent, contains('fragment=$_spec'));
          expect(sent, endsWith('#ws-tls'));
        } else {
          expect(sent, tls);
        }
        // REALITY is never split, anywhere.
        expect(TlsFragment.apply(a1.connectionUri), a1.connectionUri);
      });

      test('standby doors are ${open ? '' : 'not '}held', () {
        final picked = StandbyDoors.pick(a1, [a1, a2, b1, b2]);
        if (open) {
          expect(picked.map((d) => d.pathKey), [
            a2.pathKey,
            b1.pathKey,
            b2.pathKey,
          ]);
        } else {
          expect(picked, isEmpty);
        }
      });

      test('shared spares are ${open ? '' : 'not '}held', () {
        final spares = StandbyDoors.shared(link, [link, spare], count: 2);
        expect(spares.map((s) => s.pathKey), [if (open) spare.pathKey]);
      });

      test('our doors are ${open ? '' : 'not '}held behind a community '
          'link', () {
        final held = StandbyDoors.ownBehind(link, [a1, a2, b1], slots: 2);
        expect(held.map((s) => s.pathKey), [
          if (open) ...[a1.pathKey, a2.pathKey],
        ]);
      });
    });
  }

  group('the connect the platform is asked for', () {
    const channel = MethodChannel('com.vpn.fortivavpn/tunnel');
    const statusChannel = EventChannel('com.vpn.fortivavpn/tunnel/status');
    late List<MethodCall> calls;

    setUp(() {
      calls = [];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'getStatus' ? 'disconnected' : null;
      });
      messenger.setMockStreamHandler(
        statusChannel,
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
    });

    tearDown(() {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockStreamHandler(statusChannel, null);
    });

    VpnService service() {
      final vpn = VpnService(
        events: VpnEventReporter(send: (_, _, _) async {}, queues: const []),
      );
      addTearDown(vpn.dispose);
      return vpn;
    }

    Map<Object?, Object?> sent() =>
        calls.lastWhere((c) => c.method == 'connect').arguments as Map;

    test('on iOS it names our doors behind a community link, and sends '
        'TLS doors split', () async {
      TunnelCore.platformForTest = TargetPlatform.iOS;
      await service().connect(link, standby: [spare, a1, a2]);
      final args = sent();
      expect(args['own_doors'], [2, 3]);
      expect(args['move_back_every_s'], 120);
      final alternates = args['alternates'] as List;
      expect(alternates, hasLength(3));
      expect(alternates[2], contains('fragment=$_spec'));
      expect(alternates[1], isNot(contains('fragment=')));
    });

    test('on iOS a TLS door dialled alone goes split', () async {
      TunnelCore.platformForTest = TargetPlatform.iOS;
      await service().connect(a2);
      expect(sent()['link'], contains('fragment=$_spec'));
    });

    test('where the core has none of this, neither is sent', () async {
      TunnelCore.platformForTest = TargetPlatform.linux;
      await service().connect(link, standby: [spare, a1, a2]);
      final args = sent();
      expect(args.containsKey('own_doors'), isFalse);
      expect(args.containsKey('move_back_every_s'), isFalse);
      expect(
        args['alternates'] as List,
        everyElement(isNot(contains('fragment='))),
      );
    });
  });
}
