import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/bootstrap.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/core/state/server_state.dart';
import 'package:fortiva_vpn/core/store_rules.dart';
import 'package:fortiva_vpn/data/models/probe_candidate.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/data/repositories/server_repository.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/home_screen.dart';
import 'package:fortiva_vpn/screens/my_servers_screen.dart';
import 'package:fortiva_vpn/services/candidate_prober.dart';
import 'package:fortiva_vpn/services/community_checks.dart';
import 'package:fortiva_vpn/services/ipv6_reach.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/path_memory.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/widgets/path_checklist.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// iOS uses Fortiva's own servers only (decided 2026-12-02). On iOS the
/// app shows no community list and no Shared servers row, keeps no
/// community link, and dials none: not after its own doors, not as a pick,
/// not from a fallback file, and not as a link to measure. It asks the
/// backend for neither the community list nor the links to measure, and
/// sends no checks of community links. Fortiva's own
/// shared servers (the official list) stay. One place says this:
/// StoreRules.usesCommunityLinks. Every other platform keeps what it had,
/// which these tests check on Android, the platform `flutter test` runs as.

final _both = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});

bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

/// Runs [body] with the platform set to iOS, for tests that are not
/// widget tests.
Future<void> _onIos(Future<void> Function() body) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  try {
    await body();
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

/// One of this device's own doors.
final _ours = Server.fromDedicatedPath(
  uri:
      'vless://u@198.51.100.204:8443?type=xhttp&security=reality'
      '&sni=www.example.com&pbk=key#Row13',
  door: 'xhttp-reality',
  doorLabel: 'xhttp-reality',
  serverId: 13,
);

/// One of Fortiva's own shared servers, as the official list sends it.
const _official = Server(
  id: '7',
  name: 'Fortiva Frankfurt',
  country: 'Germany',
  city: 'Frankfurt',
  connectionUri: 'vless://u@203.0.113.7:443?type=ws&security=tls#Frankfurt',
  flagEmoji: '',
);

const _linkA =
    'vless://u@a.example:443?type=tcp&security=reality#\u{1F1E9}\u{1F1EA} Alpha';
const _linkB =
    'vless://u@b.example:443?type=tcp&security=reality#\u{1F1EB}\u{1F1F7} Bravo';

/// Three community links, in the order the backend sent them.
final _community = [
  for (var i = 0; i < 3; i++)
    Server.fromConnectionUri(
      'vless://u@h$i.example:443?type=tcp&security=reality'
      '&sni=www.example.com&pbk=key#Link$i',
      index: i,
    ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the rule: no community links on iOS, as before elsewhere', (
    tester,
  ) async {
    expect(StoreRules.usesCommunityLinks, !_ios);
  }, variant: _both);

  group('the server lists', () {
    final now = DateTime.utc(2026, 12, 2, 8);

    ServerState state(_Source source, _File file) => ServerState(
      repository: ServerRepository.withConfigSource(source, clock: () => now),
      bootstrap: file,
      now: () => now,
    );

    test('on iOS the community list is not fetched, no saved copy is read, '
        'and no fallback file link is taken; our shared servers load', () {
      return _onIos(() async {
        SharedPreferences.setMockInitialValues({
          ServerRepository.savedCommunityKey: jsonEncode({
            'at': now.toIso8601String(),
            'links': [_linkA],
          }),
        });
        final source = _Source(links: [_linkA], official: [_official]);
        final file = _File()..given = _file(now, [_linkB]);
        final s = state(source, file);

        await s.loadServers();
        await pumpEventQueue();

        expect(source.communityCalls, 0);
        expect(s.communityServers, isEmpty);
        expect(s.officialServers, [_official]);
        expect(s.selectedServer, _official);

        // A newer file, a retry and the connect flow's own look.
        file.give(_file(now.add(const Duration(hours: 1)), [_linkB]));
        await s.retryCommunityServers();
        expect(await s.communityForFallback(refresh: true), isEmpty);
        expect(source.communityCalls, 0);
        expect(s.communityServers, isEmpty);
      });
    });

    test('on iOS a phone cut off from the backend takes nothing from the '
        'fallback file', () {
      return _onIos(() async {
        final source = _Source(cut: true);
        final file = _File();
        final s = state(source, file);
        await s.loadServers();
        await pumpEventQueue();

        file.give(_file(now, [_linkA, _linkB]));

        expect(s.communityServers, isEmpty);
        expect(s.selectedServer, isNull);
      });
    });

    test('on Android the community list loads as before', () async {
      final source = _Source(links: [_linkA], official: [_official]);
      final s = state(source, _File());

      await s.loadServers();
      await pumpEventQueue();

      expect(source.communityCalls, 1);
      expect([for (final c in s.communityServers) c.connectionUri], [_linkA]);
      expect(s.officialServers, [_official]);
    });
  });

  group('the connect flow', () {
    late List<String> probed;
    late Set<String> openHere;

    setUp(() {
      probed = [];
      openHere = {};
    });

    ConnectFlow flow(_FakeVpn vpn) => ConnectFlow(
      vpn: vpn,
      memory: PathMemory(),
      finder: PathFinder(
        probe: (p) async {
          probed.add(p.pathKey);
          return openHere.contains(p.pathKey) ? 120 : -1;
        },
        internet: () async => true,
      ),
      reporter: VpnEventReporter(
        send: (_, _, _) async {},
        sendProbes: (_, _, _) async {},
        deviceId: () async => 'DEV-1',
        appVersion: () async => '2.4.2',
        platform: 'ios',
        networkType: () async => 'wifi',
      ),
      ipv6: Ipv6Reach(route: () async => false),
      networkKey: () async => 'wifi',
      carrier: () async => null,
      attemptTimeout: const Duration(seconds: 2),
    );

    List<String> keys(Iterable<Server> servers) => [
      for (final s in servers) s.pathKey,
    ];

    test('on iOS no community link is checked or dialled after our doors; '
        'our shared server is', () {
      return _onIos(() async {
        // Open, and on Android it would carry the tunnel.
        openHere = {_community.first.pathKey};
        final vpn = _FakeVpn({_community.first.pathKey});
        final f = flow(vpn);

        expect(f.stageAvailable(RouteKind.community), isFalse);
        await f.connect(
          [_ours],
          preferred: _ours,
          shared: () async => [_official, ..._community],
        );
        await pumpEventQueue();

        expect(probed, [_ours.pathKey, _official.pathKey]);
        expect(vpn.dialled, isEmpty);
        expect(vpn.sources, isNot(contains(LinkSource.communityFallback)));
        expect(f.stage, ConnectStage.nothingOpen);
        // Our shared server was checked, so its stage shows.
        expect(f.stageAvailable(RouteKind.community), isTrue);
      });
    });

    test('on iOS our shared server still carries the tunnel when it is '
        'open', () {
      return _onIos(() async {
        openHere = {_official.pathKey};
        final vpn = _FakeVpn({_official.pathKey});
        final f = flow(vpn);

        await f.connect(
          [_ours],
          preferred: _ours,
          shared: () async => [..._community, _official],
        );
        await pumpEventQueue();

        expect(f.stage, ConnectStage.done);
        expect(f.chosen, _official);
        expect(vpn.dialled, [_official.pathKey]);
      });
    });

    test('on iOS a community link handed in as the pick is never dialled', () {
      return _onIos(() async {
        openHere = {for (final c in _community) c.pathKey};
        final vpn = _FakeVpn({for (final c in _community) c.pathKey});
        final f = flow(vpn);

        await f.connectShared(_community.first, shared: () async => _community);
        await pumpEventQueue();

        expect(probed, isEmpty);
        expect(vpn.dialled, isEmpty);
        expect(f.chosen, isNull);
      });
    });

    test('a community link handed to connect() as the pick is dropped on '
        'iOS, and our door carries the tunnel; on Android the pick goes '
        'first, as before', () async {
      for (final ios in [true, false]) {
        probed = [];
        openHere = {_ours.pathKey, _community.first.pathKey};
        final vpn = _FakeVpn({_ours.pathKey, _community.first.pathKey});
        final f = flow(vpn);
        Future<void> tap() async {
          await f.connect(
            [_ours],
            preferred: _ours,
            picked: _community.first,
            shared: () async => _community,
          );
          await pumpEventQueue();
        }

        ios ? await _onIos(tap) : await tap();

        expect(f.stage, ConnectStage.done, reason: 'iOS $ios');
        if (ios) {
          expect(probed, isNot(contains(_community.first.pathKey)));
          expect(vpn.dialled, [_ours.pathKey]);
          expect(f.chosen?.pathKey, _ours.pathKey);
        } else {
          expect(vpn.dialled.first, _community.first.pathKey);
          expect(f.chosen?.pathKey, _community.first.pathKey);
        }
      }
    });

    test(
      'on Android the community links come after our doors, as before',
      () async {
        openHere = {_community.first.pathKey};
        final vpn = _FakeVpn({_community.first.pathKey});
        final f = flow(vpn);

        expect(f.stageAvailable(RouteKind.community), isTrue);
        await f.connect(
          [_ours],
          preferred: _ours,
          shared: () async => [_official, ..._community],
        );
        await pumpEventQueue();

        expect(probed, [
          _ours.pathKey,
          ...keys([_official, _community.first]),
        ]);
        expect(f.stage, ConnectStage.done);
        expect(f.chosen, _community.first);
        expect(vpn.sources.single, LinkSource.communityFallback);
      },
    );
  });

  group('the screens', () {
    testWidgets('Your servers offers the Shared servers row only off iOS', (
      tester,
    ) async {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<DedicatedState>.value(
              value: _FakeDedicated(servers: [_ours]),
            ),
            ChangeNotifierProvider<ServerState>.value(value: _FakeServers()),
            ChangeNotifierProvider<VpnService>(create: (_) => VpnService()),
          ],
          child: const MaterialApp(
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            locale: Locale('en'),
            home: MyServersScreen(),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Shared servers'), _ios ? findsNothing : findsOneWidget);
      expect(
        find.text('Public locations, used as a fallback'),
        _ios ? findsNothing : findsOneWidget,
      );

      // VpnService checks its native side once, 2 s after it is made.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    }, variant: _both);

    testWidgets('the server card opens Your servers on iOS even before the '
        'device has servers; elsewhere the community list then', (
      tester,
    ) async {
      expect(HomeScreen.opensOwnServers(_FakeDedicated()), _ios);
      expect(
        HomeScreen.opensOwnServers(_FakeDedicated(servers: [_ours])),
        isTrue,
      );
      expect(HomeScreen.opensOwnServers(_FakeDedicated(blocked: true)), isTrue);
    }, variant: _both);

    testWidgets('while the tap gets its servers, the checklist lists no '
        'community stage on iOS, and no "Stage 1 of 1"', (tester) async {
      final f = ConnectFlow(
        vpn: VpnService(events: VpnEventReporter(send: (_, _, _) async {})),
        memory: PathMemory(),
        finder: PathFinder(probe: (_) async => -1, internet: () async => true),
        reporter: VpnEventReporter(
          send: (_, _, _) async {},
          sendProbes: (_, _, _) async {},
          deviceId: () async => 'DEV-1',
          appVersion: () async => '2.4.2',
          platform: 'android',
          networkType: () async => 'wifi',
        ),
        networkKey: () async => 'wifi',
        carrier: () async => null,
      );
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: S.localizationsDelegates,
          supportedLocales: S.supportedLocales,
          locale: const Locale('en'),
          home: Scaffold(body: PathChecklist(flow: f, gettingServers: true)),
        ),
      );

      expect(find.text('Fortiva servers'), findsOneWidget);
      expect(find.text('Getting your servers'), findsOneWidget);
      expect(
        find.text('Community servers'),
        _ios ? findsNothing : findsOneWidget,
      );
      // The second stage by the name it has on this platform.
      expect(
        find.text(
          PathChecklist.stageName(
            lookupS(const Locale('en')),
            RouteKind.community,
          ),
        ),
        _ios ? findsNothing : findsOneWidget,
      );
      expect(find.text('Stage 1 of 1'), findsNothing);
      expect(find.text('Stage 1 of 2'), _ios ? findsNothing : findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    }, variant: _both);
  });

  group('the links the backend asks phones to measure', () {
    CandidateProber prober(_Candidates source, List<Server> probed) =>
        CandidateProber(
          source: source,
          probe: (link) async {
            probed.add(link);
            return 210;
          },
          send: (_, _, _) async {},
          deviceId: () async => 'device-1',
          appVersion: () async => '2.4.2',
          platform: 'ios',
        );

    test('are not asked for or tested on iOS', () {
      return _onIos(() async {
        final source = _Candidates();
        final probed = <Server>[];

        await prober(source, probed).maybeRun(idle: true);

        expect(source.calls, 0);
        expect(probed, isEmpty);
      });
    });

    test('are asked for and tested on Android, as before', () async {
      final source = _Candidates();
      final probed = <Server>[];

      await prober(source, probed).maybeRun(idle: true);

      expect(source.calls, 1);
      expect(probed, hasLength(1));
    });
  });

  group('the backend\'s shared lists', () {
    late List<String> asked;

    ConfigService service() {
      asked = [];
      return ConfigService.forTest(
        client: ApiClient.forTest(
          direct: MockClient((request) async {
            asked.add(request.url.path);
            return http.Response(
              '[]',
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
        ),
        deviceId: () => 'device-1',
      );
    }

    test('are not asked for on iOS: neither the community list nor the '
        'links to measure', () {
      return _onIos(() async {
        final s = service();

        expect(await s.getCommunityConfigs(), isEmpty);
        expect(await s.getProbeCandidates(), isEmpty);
        expect(asked, isEmpty);
      });
    });

    test('are asked for on Android, as before', () async {
      final s = service();

      await s.getCommunityConfigs();
      await s.getProbeCandidates();

      expect(asked, [
        '/api/v1/configs/community',
        '/api/v1/configs/candidates',
      ]);
    });
  });

  group('checks of community links', () {
    late List<List<Map<String, dynamic>>> sent;

    CommunityChecks checks() {
      sent = [];
      return CommunityChecks(
        send: (_, rows, _) async => sent.add(rows),
        deviceId: () async => 'DEV-1',
        appVersion: () async => '2.4.2',
        platform: _ios ? 'ios' : 'android',
        networkType: () async => 'wifi',
        carrier: () async => null,
        throughTunnel: () => false,
      );
    }

    CommunityCheck check(CommunityCheckKind kind) => CommunityCheck(
      link: _community.first.connectionUri,
      kind: kind,
      ok: true,
      at: DateTime.utc(2026, 12, 2, 8),
      ms: 180,
    );

    test('are never sent from iOS', () {
      return _onIos(() async {
        final c = checks();

        await c.report([
          check(CommunityCheckKind.fallback),
          check(CommunityCheckKind.ping),
        ]);

        expect(sent, isEmpty);
      });
    });

    test('are sent from Android, as before', () async {
      final c = checks();

      await c.report([
        check(CommunityCheckKind.fallback),
        check(CommunityCheckKind.ping),
      ]);

      expect(sent.single, hasLength(2));
    });
  });
}

/// The backend as the phone sees it.
class _Source implements ServerConfigSource {
  _Source({this.links = const [], this.official = const [], this.cut = false});

  final List<String> links;
  final List<Server> official;
  final bool cut;
  int communityCalls = 0;

  @override
  Future<List<Server>> getOfficialConfigs() async {
    if (cut) throw ApiException(statusCode: 0, message: 'timeout');
    return official;
  }

  @override
  Future<List<String>> getCommunityConfigs() async {
    communityCalls++;
    if (cut) throw ApiException(statusCode: 0, message: 'timeout');
    return links;
  }
}

/// A fallback file that the test hands over when it likes.
class _File extends Bootstrap {
  BootstrapFile? given;

  @override
  BootstrapFile? get file => given;

  void give(BootstrapFile file) {
    given = file;
    notifyListeners();
  }
}

BootstrapFile _file(DateTime at, List<String> links) =>
    BootstrapFile(issuedAt: at, text: '', links: links);

/// A tunnel that comes up, verified, through the links in [works], and
/// fails through everything else.
class _FakeVpn extends VpnService {
  _FakeVpn(this.works)
    : super(events: VpnEventReporter(send: (_, _, _) async {}));

  final Set<String> works;
  final dialled = <String>[];
  final sources = <LinkSource?>[];
  VpnStatus _fakeStatus = VpnStatus.disconnected;

  @override
  VpnStatus get status => _fakeStatus;

  @override
  bool get isConnected => _fakeStatus == VpnStatus.connected;

  @override
  bool get isConnecting => _fakeStatus == VpnStatus.connecting;

  @override
  bool get isVerifying => false;

  @override
  Future<void> connect(
    Server server, {
    String? attemptId,
    List<Server> standby = const [],
    LinkSource? source,
  }) async {
    dialled.add(server.pathKey);
    sources.add(source);
    _fakeStatus = VpnStatus.connecting;
    notifyListeners();
    await Future.delayed(const Duration(milliseconds: 5));
    _fakeStatus = works.contains(server.pathKey)
        ? VpnStatus.connected
        : VpnStatus.error;
    notifyListeners();
  }

  @override
  Future<void> disconnect() async {
    _fakeStatus = VpnStatus.disconnected;
    notifyListeners();
  }

  @override
  void clearError() {
    if (_fakeStatus == VpnStatus.error) _fakeStatus = VpnStatus.disconnected;
    notifyListeners();
  }
}

class _FakeDedicated extends DedicatedState {
  _FakeDedicated({List<Server> servers = const [], bool blocked = false})
    : _fixed = servers,
      _blocked = blocked;

  final List<Server> _fixed;
  final bool _blocked;

  @override
  List<Server> get servers => _fixed;

  @override
  bool get hasServers => _fixed.isNotEmpty;

  @override
  bool get isBlocked => _blocked;

  @override
  bool get isLoading => false;

  @override
  QuotaStatus? get quota => null;

  @override
  Server? get selectedServer => _fixed.isEmpty ? null : _fixed.first;

  @override
  Future<void> refresh({bool? viaTunnel}) async {}

  @override
  int? pingFor(String serverId) => null;

  @override
  bool isPinging(String serverId) => false;

  @override
  Future<void> pingServer(Server server) async {}
}

class _FakeServers extends ServerState {
  @override
  bool get isLoading => false;

  @override
  Future<void> loadServers({bool forceRefresh = false}) async {}

  @override
  Future<void> pingServer(Server server) async {}
}

class _Candidates implements CandidateSource {
  int calls = 0;

  @override
  Future<List<ProbeCandidate>> getProbeCandidates() async {
    calls++;
    return [
      const ProbeCandidate(
        id: 1,
        uri:
            'vless://b831381d-6324-4d53-ad4f-8cda48b30811@panel.example.com:443'
            '?security=tls&type=ws&path=%2F699#Candidate',
        label: 'candidate-1',
      ),
    ];
  }
}
