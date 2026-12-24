import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/data/repositories/server_repository.dart';
import 'package:fortiva_vpn/services/ipv6_reach.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/path_memory.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/utils/standby_doors.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A shared link that is not encrypted is dropped on every path a shared
/// link takes: the official list, the connect flow's fallback and the
/// spares held next to a shared link. The device's own doors are read as
/// before, with or without TLS.
///
/// The public list, the saved list and the fallback file are checked in
/// community_links_test.dart.
const _id = 'b831381d-6324-4d53-ad4f-8cda48b30811';

/// An official link as the backend sends it (/api/v1/configs/official).
Server _official(int id, String uri, {bool premium = false}) =>
    Server.fromApiJson({
      'id': id,
      'uri': uri,
      'remark': 'Official $id',
      'country_code': '',
      'city': '',
      'type': premium ? 'premium' : 'free',
    });

final _plainOfficial = _official(1, 'vless://$_id@h1.example:443?type=tcp#a');
final _tlsOfficial = _official(
  2,
  'vless://$_id@h2.example:443?type=ws&security=tls&sni=h2.example#b',
);
final _plainPremium = _official(
  3,
  'trojan://pw@h3.example:443?security=none#c',
  premium: true,
);
final _realityPremium = _official(
  4,
  'vless://$_id@h4.example:443?type=tcp&security=reality&pbk=k#d',
  premium: true,
);

final _plainCommunity = Server.fromConnectionUri(
  'trojan://pw@h5.example:443?type=ws&security=none#e',
  index: 0,
);
final _goodCommunity = Server.fromConnectionUri(
  'vless://$_id@h6.example:443?type=tcp&security=reality&pbk=k#f',
  index: 1,
);

/// One of this device's own doors, with no TLS or REALITY.
final _ownPlain = Server.fromDedicatedPath(
  uri: 'vless://$_id@198.51.100.20:443?type=tcp#own',
  door: 'tcp',
  doorLabel: 'tcp',
  serverId: 7,
);

class _Source implements ServerConfigSource {
  _Source(this.official);

  final List<Server> official;

  @override
  Future<List<Server>> getOfficialConfigs() async => official;

  @override
  Future<List<String>> getCommunityConfigs() async => const [];
}

/// A tunnel that comes up through the links in [works] only.
class _FakeVpn extends VpnService {
  _FakeVpn(this.works)
    : super(events: VpnEventReporter(send: (_, _, _) async {}));

  final Set<String> works;
  final dialled = <String>[];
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> probed;
  late Set<String> openHere;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    probed = [];
    openHere = {};
  });

  ConnectFlow flow(_FakeVpn vpn) => ConnectFlow(
    vpn: vpn,
    memory: PathMemory(),
    finder: PathFinder(
      probe: (p) async {
        probed.add(p.pathKey);
        await Future<void>.value();
        return openHere.contains(p.pathKey) ? 120 : -1;
      },
      internet: () async => true,
    ),
    reporter: VpnEventReporter(
      send: (_, _, _) async {},
      sendProbes: (_, _, _) async {},
      deviceId: () async => 'DEV-1',
      appVersion: () async => '1.6.21',
      platform: 'android',
      networkType: () async => 'mobile',
    ),
    ipv6: Ipv6Reach(route: () async => false),
    networkKey: () async => 'mobile',
    carrier: () async => null,
    checklist: () => null,
    attemptTimeout: const Duration(seconds: 2),
  );

  group('the official list', () {
    test('leaves out a vless or trojan link that is not encrypted, and '
        'keeps the rest in their order', () async {
      final repo = ServerRepository.withConfigSource(
        _Source([_plainOfficial, _tlsOfficial, _plainPremium, _realityPremium]),
      );

      final official = await repo.getOfficialServers();

      expect(official.free, [_tlsOfficial]);
      expect(official.premium, [_realityPremium]);
    });
  });

  group('the connect flow\'s fallback', () {
    test('never checks or dials a shared link that is not encrypted', () async {
      openHere = {_plainOfficial.pathKey, _plainCommunity.pathKey};
      final vpn = _FakeVpn({
        _plainOfficial.pathKey,
        _plainCommunity.pathKey,
        _goodCommunity.pathKey,
      });
      final f = flow(vpn);

      await f.connect(
        [_ownPlain],
        preferred: _ownPlain,
        shared: () async => [_plainOfficial, _plainCommunity, _goodCommunity],
      );
      await pumpEventQueue();

      expect(f.stage, ConnectStage.nothingOpen);
      // The device's own door is checked, with no TLS, as before.
      expect(probed, [_ownPlain.pathKey, _goodCommunity.pathKey]);
      expect(vpn.dialled, isEmpty);
    });

    test('still checks and dials one of the device\'s own doors that has '
        'no TLS', () async {
      openHere = {_ownPlain.pathKey};
      final vpn = _FakeVpn({_ownPlain.pathKey});
      final f = flow(vpn);

      await f.connect(
        [_ownPlain],
        preferred: _ownPlain,
        shared: () async => [_plainCommunity, _goodCommunity],
      );
      await pumpEventQueue();

      expect(f.stage, ConnectStage.done);
      expect(f.chosen, _ownPlain);
      expect(vpn.dialled, [_ownPlain.pathKey]);
    });
  });

  group('the spares held next to a shared link', () {
    setUp(() => StandbyDoors.enabled = true);
    tearDown(() => StandbyDoors.enabled = false);

    test('are never a link that is not encrypted', () {
      final spares = StandbyDoors.shared(
        _goodCommunity,
        [_goodCommunity, _plainCommunity, _plainOfficial, _tlsOfficial],
        count: 3,
        android: true,
      );

      expect(spares, [_tlsOfficial]);
    });
  });
}
