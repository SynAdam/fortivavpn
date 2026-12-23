import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/ipv6_reach.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/path_memory.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/utils/standby_doors.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// On a network where a Cloudflare door got no rate in the throughput
/// sample, the next connects there hold Cloudflare doors last in the
/// standby group (clients #590). In Russia the core moved sessions from
/// REALITY doors onto Cloudflare doors that answered its probes and then
/// carried almost nothing. In Iran they work, so it is the network's own
/// sample that decides.
class _Doors {
  _Doors(this.id, {required this.v4, required this.b})
    : name = 'server$id.example.com';

  final int id;
  final String v4, b, name;

  /// Every Cloudflare door is dialled at one address.
  static const cdnAddress = '203.0.113.50';

  static const _reality =
      'security=reality&sni=www.example.org&pbk=KEYKEYKEYKEY&fp=chrome#$_label';
  static const _label = 'Fortiva%20DE';

  Server _door(String door, String uri) => Server.fromDedicatedPath(
    uri: uri,
    door: door,
    doorLabel: door,
    serverId: id,
  );

  Server get direct =>
      _door('xhttp-reality', 'vless://u@$v4:8443?type=xhttp&$_reality');
  Server get second =>
      _door('xhttp-reality-b', 'vless://u@$b:8443?type=xhttp&$_reality');
  Server get grpc =>
      _door('grpc-reality', 'vless://u@$v4:9443?type=grpc&$_reality');
  Server get grpcSecond =>
      _door('grpc-reality-b', 'vless://u@$b:9443?type=grpc&$_reality');
  Server get cdnWs => _door(
    'ws-tls',
    'vless://u@$cdnAddress:443?type=ws&security=tls&sni=$name&host=$name'
        '&path=%2Fws#$_label',
  );
  Server get cdnUpgrade => _door(
    'httpupgrade-tls',
    'vless://u@$cdnAddress:443?type=httpupgrade&security=tls&sni=$name'
        '&host=$name&path=%2Fup#$_label',
  );

  /// In the backend's order where the Cloudflare door is the first door.
  List<Server> get all => [cdnWs, direct, second, grpc, grpcSecond, cdnUpgrade];
}

final seven = _Doors(7, v4: '192.0.2.10', b: '192.0.2.20');
final eight = _Doors(8, v4: '198.51.100.10', b: '198.51.100.20');
final fleet = [...seven.all, ...eight.all];

const network = 'mobile:Carrier';

List<String> keys(Iterable<Server> doors) => [for (final d in doors) d.pathKey];

/// The order the core got until now, and still gets on other networks.
final usual = keys([seven.second, seven.cdnWs, seven.grpc, eight.cdnWs]);

/// Cloudflare doors last.
final cdnLast = keys([
  seven.second,
  seven.grpc,
  seven.grpcSecond,
  eight.direct,
]);

class _QuietReporter extends VpnEventReporter {
  _QuietReporter() : super(send: (_, _, _) async {});

  @override
  Future<void> record(
    VpnEventType type, {
    String? serverHost,
    String? door,
    String? attemptId,
    Map<String, dynamic>? strategy,
    Duration? duration,
    String? error,
    Map<String, dynamic>? diag,
    int? bytesUp,
    int? bytesDown,
    DateTime? at,
  }) async {}
}

class _FakeDiagnostics extends ConnectDiagnostics {
  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async => const {};

  @override
  Future<Map<String, dynamic>> platformReport() async => const {};
}

/// A tunnel that always comes up on the door it was told to dial, with the
/// service's own door following, and the throughput sample as the
/// platform answers it.
class _CoreVpn extends VpnService {
  _CoreVpn() : super(events: _QuietReporter(), diagnostics: _FakeDiagnostics());

  VpnStatus _fakeStatus = VpnStatus.disconnected;

  @override
  VpnStatus get status => _fakeStatus;

  @override
  bool get isConnected => _fakeStatus == VpnStatus.connected;

  @override
  bool get isConnecting => _fakeStatus == VpnStatus.connecting;

  @override
  bool get isVerifying => false;

  final dialled = <String>[];
  final standbySent = <List<String>>[];

  /// The doors the core holds: the one dialled, then the standby doors.
  List<Server> doors = const [];
  int _coreIndex = 0;
  final _switches = <Map<String, Object?>>[];

  @override
  Future<void> connect(
    Server server, {
    String? attemptId,
    List<Server> standby = const [],
    LinkSource? source,
  }) async {
    dialled.add(server.pathKey);
    standbySent.add(keys(standby));
    _fakeStatus = VpnStatus.connecting;
    notifyListeners();
    await Future.delayed(const Duration(milliseconds: 5));
    doors = [server, ...standby];
    debugDoors = doors;
    debugAttemptId = attemptId;
    _coreIndex = 0;
    _switches.clear();
    _fakeStatus = VpnStatus.connected;
    notifyListeners();
  }

  /// The core moves to [to], and the app reads its door at once.
  void moveTo(Server to) {
    final index = doors.indexWhere((d) => d.pathKey == to.pathKey);
    expect(index, greaterThanOrEqualTo(0), reason: 'not in the group');
    _switches.add({
      'from': _coreIndex,
      'to': index,
      'reason': 'failover',
      'at': _switches.length + 1,
    });
    _coreIndex = index;
    followDoor(_group());
  }

  Map<String, Object?> _group() => {
    'door_index': _coreIndex,
    'door_status': jsonEncode({'state': 'ok', 'switches': _switches}),
  };

  Map<String, Object?> takeStats() => {
    'bytes_up': 0,
    'bytes_down': 0,
    ..._group(),
  };

  /// What the throughput sample answers.
  Map<String, Object?>? sample;

  /// What happens while the throughput sample downloads.
  void Function()? duringSample;

  Map<String, Object?>? takeSample() {
    duringSample?.call();
    return sample;
  }

  @override
  Future<void> disconnect() async {
    _fakeStatus = VpnStatus.disconnected;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('fortiva/tunnel');
  late _CoreVpn vpn;
  late ConnectFlow flow;
  late String networkNow;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StandbyDoors.enabled = true;
    StandbyDoors.androidOverride = true;
    networkNow = network;
    vpn = _CoreVpn();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          return switch (call.method) {
            'tunnelStats' => vpn.takeStats(),
            'throughputSample' => vpn.takeSample(),
            _ => null,
          };
        });
    flow = ConnectFlow(
      vpn: vpn,
      memory: PathMemory(),
      ipv6: Ipv6Reach(route: () async => false),
      finder: PathFinder(probe: (p) async => 150, internet: () async => true),
      reporter: VpnEventReporter(
        send: (_, _, _) async {},
        sendProbes: (_, _, _) async {},
        deviceId: () async => 'DEV-1',
        appVersion: () async => '2.9.0',
        platform: 'android',
        networkType: () async => 'mobile',
      ),
      networkKey: () async => networkNow,
      carrier: () async => 'Carrier',
      attemptTimeout: const Duration(seconds: 2),
    );
  });

  tearDown(() {
    flow.dispose();
    vpn.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    StandbyDoors.enabled = false;
    StandbyDoors.androidOverride = null;
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 20));

  Future<bool> marked([String on = network]) => PathMemory().cdnWeak(on);

  /// A tap that dials [seven]'s REALITY door, the one the network
  /// remembers, with no checks, so no door counts as closed.
  Future<void> connect([List<Server>? paths]) async {
    await PathMemory().remember(networkNow, seven.direct.pathKey);
    await flow.connect(paths ?? fleet, preferred: seven.direct);
    expect(flow.stage, ConnectStage.done);
    expect(vpn.dialled.last, seven.direct.pathKey);
    await settle();
  }

  /// The tunnel goes down and the user taps connect again.
  Future<void> connectAgain() async {
    await vpn.disconnect();
    flow.reset();
    await settle();
    await connect();
  }

  test('a failed sample on a Cloudflare door puts Cloudflare doors last on '
      'the next connect', () async {
    await connect();
    expect(vpn.standbySent.last, usual);

    vpn.moveTo(seven.cdnWs);
    // A download cut off after its first kilobytes ends in a timeout, and
    // the platform answers with nothing.
    vpn.sample = null;
    await vpn.sampleThroughput();
    await settle();
    expect(await marked(), isTrue);

    await connectAgain();
    expect(vpn.standbySent.last, cdnLast);
  });

  test('only on that network', () async {
    await connect();
    vpn.moveTo(seven.cdnWs);
    vpn.sample = null;
    await vpn.sampleThroughput();
    await settle();

    networkNow = 'wifi';
    await connectAgain();
    expect(await marked('wifi'), isFalse);
    expect(vpn.standbySent.last, usual);
  });

  test('a sample that got a rate on a Cloudflare door ends it', () async {
    await PathMemory().markCdnWeak(network);
    await connect();
    expect(vpn.standbySent.last, cdnLast);

    // Held last, a Cloudflare door is still in the group when slots allow.
    await vpn.disconnect();
    flow.reset();
    await settle();
    await connect([seven.direct, seven.cdnWs]);
    expect(vpn.standbySent.last, [seven.cdnWs.pathKey]);
    vpn.moveTo(seven.cdnWs);
    vpn.sample = {'bytes': 1000000, 'ms': 2000};
    await vpn.sampleThroughput();
    await settle();
    expect(await marked(), isFalse);

    await connectAgain();
    expect(vpn.standbySent.last, usual);
  });

  test('a dial of a Cloudflare door keeps the usual order', () async {
    // The network remembers a Cloudflare door and dials it with no checks.
    // Where only Cloudflare doors carry, a sample with no rate must not
    // leave that tunnel with no spare of the kind that carries.
    Future<List<String>> spares() async {
      await PathMemory().remember(networkNow, seven.cdnWs.pathKey);
      await flow.connect(fleet, preferred: seven.cdnWs);
      expect(flow.stage, ConnectStage.done);
      expect(vpn.dialled.last, seven.cdnWs.pathKey);
      await settle();
      final sent = vpn.standbySent.last;
      await vpn.disconnect();
      flow.reset();
      await settle();
      return sent;
    }

    final unmarked = await spares();
    expect(unmarked, contains(eight.cdnWs.pathKey));
    await PathMemory().markCdnWeak(network);
    expect(await spares(), unmarked);
  });

  test('a failed sample on a REALITY door is no mark', () async {
    await connect();
    vpn.sample = null;
    await vpn.sampleThroughput();
    await settle();

    expect(await marked(), isFalse);
  });

  test('nor is a sample the page refused', () async {
    await connect();
    vpn.moveTo(seven.cdnWs);
    // The page answering with another status says nothing about the door.
    vpn.sample = {'bytes': 0, 'ms': 300, 'status': 503};
    await vpn.sampleThroughput();
    await settle();

    expect(await marked(), isFalse);
  });

  test(
    'nor a sample that did not run, while the user ran a speed test',
    () async {
      await connect();
      vpn.moveTo(seven.cdnWs);
      vpn.sample = null;
      vpn.speedTestRunning = () => true;
      await vpn.sampleThroughput();
      await settle();

      expect(await marked(), isFalse);
    },
  );

  test('nor one with no network', () async {
    await connect();
    vpn.moveTo(seven.cdnWs);
    vpn.sample = null;
    networkNow = 'none';
    await vpn.sampleThroughput();
    await settle();

    expect(await marked('none'), isFalse);
    expect(await marked(), isFalse);
  });

  test('nor one whose tunnel went down during the download', () async {
    await connect();
    vpn.moveTo(seven.cdnWs);
    vpn.sample = null;
    vpn.duringSample = () => unawaited(vpn.disconnect());
    await vpn.sampleThroughput();
    await settle();

    expect(await marked(), isFalse);
  });

  group('what the service tells', () {
    late List<(String, bool)> told;

    setUp(() {
      told = [];
      vpn.onDoorSampled = (door, {required carried}) =>
          told.add((door.pathKey, carried));
    });

    Future<void> upOn(Server door) async {
      await vpn.connect(door);
      vpn.sample = null;
      await vpn.sampleThroughput();
    }

    test('a door of ours, and whether it carried', () async {
      await upOn(seven.cdnWs);
      expect(told, [(seven.cdnWs.pathKey, false)]);
    });

    test('nothing for a shared link', () async {
      await upOn(
        const Server(
          id: 'shared-1',
          name: 'friend',
          country: '',
          city: '',
          connectionUri: 'vless://u@192.0.2.40:443?type=ws&security=tls#x',
          flagEmoji: '🌍',
        ),
      );
      expect(told, isEmpty);
    });

    test('nothing for a community link', () async {
      await upOn(
        const Server(
          id: '${Server.communityIdPrefix}3',
          name: 'Community 4',
          country: '',
          city: '',
          connectionUri: 'vless://u@192.0.2.41:443?type=ws&security=tls#y',
          flagEmoji: '🌍',
        ),
      );
      expect(told, isEmpty);
    });

    test('nothing on a platform with no sampler', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'throughputSample') {
              throw MissingPluginException();
            }
            return call.method == 'tunnelStats' ? vpn.takeStats() : null;
          });
      await upOn(seven.cdnWs);
      expect(told, isEmpty);
    });
  });
}
