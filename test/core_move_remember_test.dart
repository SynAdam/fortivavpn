import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/path_memory.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/utils/standby_doors.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A door the core's standby group moved the tunnel to becomes the door to
/// try first on the network only once it carried data (clients #590). In
/// Russia many such doors passed the core's probes and the app's check and
/// then carried almost nothing, and the next tap dialled them first with
/// no check.
Server door(String address, String door, {required int serverId}) => Server(
  id: 'dedicated-$address:443',
  name: 'Server $serverId',
  country: '',
  city: '',
  connectionUri: 'vless://u@$address:443?type=tcp#$serverId',
  flagEmoji: '🌍',
  isDedicated: true,
  door: door,
  doorLabel: door,
  serverId: serverId,
);

final reality = door('192.0.2.10', 'xhttp-reality', serverId: 7);
final cdn = door('192.0.2.10', 'ws-tls', serverId: 7);
final other = door('198.51.100.20', 'xhttp-reality', serverId: 8);

const network = 'mobile:Carrier';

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

/// A tunnel with the service's own door following and counting: the core's
/// moves and its counters come in as the platform hands them over
/// (VpnService.followDoor, the heartbeat's read and the throughput sample).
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

  /// The doors the core holds: the one dialled, then the standby doors.
  List<Server> doors = const [];

  /// Where the core moves while connecting, before the tunnel is verified,
  /// and why.
  Server? moveWhileConnecting;
  String? reasonWhileConnecting;

  @override
  Future<void> connect(
    Server server, {
    String? attemptId,
    List<Server> standby = const [],
    LinkSource? source,
  }) async {
    _fakeStatus = VpnStatus.connecting;
    notifyListeners();
    await Future.delayed(const Duration(milliseconds: 5));
    doors = [server, ...standby];
    debugDoors = doors;
    debugAttemptId = attemptId;
    _coreIndex = 0;
    _switches.clear();
    _tally.clear();
    final early = moveWhileConnecting;
    if (early != null) moveTo(early, reason: reasonWhileConnecting);
    _fakeStatus = VpnStatus.connected;
    notifyListeners();
  }

  /// The door the core is on, which the app learns at its next read.
  int _coreIndex = 0;

  /// The core's moves so far, as its door group lists them.
  final _switches = <Map<String, Object?>>[];

  /// The core moves to [to]. The app hears of it at its next read.
  void coreMoves(Server to, {String? reason}) {
    final index = doors.indexWhere((d) => d.pathKey == to.pathKey);
    expect(index, greaterThanOrEqualTo(0), reason: 'not in the group');
    _switches.add({
      'from': _coreIndex,
      'to': index,
      'reason': ?reason,
      'at': _switches.length + 1,
    });
    _coreIndex = index;
  }

  /// The core moves to [to], and the app reads its door at once.
  void moveTo(Server to, {String? reason}) {
    coreMoves(to, reason: reason);
    followDoor(_group());
  }

  Map<String, Object?> _group() => {
    'door_index': _coreIndex,
    'door_status': jsonEncode({
      'state': 'ok',
      'switches': _switches,
      if (sendsTotal) 'in_use_down': _tally[_coreIndex] ?? 0,
    }),
  };

  /// Bytes down the platform hands over on its next read, once.
  int owedDown = 0;

  /// What the tunnel's process counts for each door since the core
  /// started, whoever read the counters (DoorTally on Android).
  final _tally = <int, int>{};

  /// Whether the platform's reads carry that count (`in_use_down`).
  bool sendsTotal = true;

  /// Whether an activity shows the app. Without one the platform answers
  /// the app's reads with nothing (AppEngine.shown on Android).
  bool shown = true;

  /// The tunnel carries [bytes] down through the door the core is on.
  void owe(int bytes) {
    owedDown += bytes;
    _tally[_coreIndex] = (_tally[_coreIndex] ?? 0) + bytes;
  }

  /// The tunnel carries [bytes] down and the keeper reads the counters,
  /// which resets them: the app never gets those bytes from a read.
  void keeperTakes(int bytes) {
    owe(bytes);
    owedDown = 0;
  }

  /// What the throughput sample answers.
  Map<String, Object?>? sample;

  /// What happens while the throughput sample downloads.
  void Function()? duringSample;

  Map<String, Object?>? takeSample() {
    duringSample?.call();
    return sample;
  }

  Map<String, Object?> takeStats() {
    final down = owedDown;
    owedDown = 0;
    return {'bytes_up': 0, 'bytes_down': down, ..._group()};
  }

  /// The tunnel carries [bytes] down, and a heartbeat reads them.
  Future<void> carry(int bytes) async {
    owe(bytes);
    await sendHeartbeat();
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

  ConnectFlow newFlow(VpnService vpn) => ConnectFlow(
    vpn: vpn,
    memory: PathMemory(),
    finder: PathFinder(
      probe: (p) async => p.pathKey == reality.pathKey ? 150 : -1,
      internet: () async => true,
    ),
    reporter: VpnEventReporter(
      send: (_, _, _) async {},
      sendProbes: (_, _, _) async {},
      deviceId: () async => 'DEV-1',
      appVersion: () async => '2.9.0',
      platform: 'android',
      networkType: () async => 'mobile',
    ),
    networkKey: () async => network,
    carrier: () async => 'Carrier',
    attemptTimeout: const Duration(seconds: 2),
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StandbyDoors.enabled = true;
    StandbyDoors.androidOverride = true;
    vpn = _CoreVpn();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          return switch (call.method) {
            'tunnelStats' => vpn.shown ? vpn.takeStats() : null,
            'throughputSample' => vpn.takeSample(),
            _ => null,
          };
        });
    flow = newFlow(vpn);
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

  Future<String?> remembered() => PathMemory().recall(network);

  Future<Map<String, dynamic>> entry() async {
    final prefs = await SharedPreferences.getInstance();
    final all = jsonDecode(prefs.getString(PathMemory.storageKey) ?? '{}');
    return Map<String, dynamic>.from((all[network] as Map?) ?? const {});
  }

  /// The doors that ever carried traffic on the network, which the daily
  /// skip never hides alone (PathMemory.skippable).
  Future<Set<String>> carried() async => {
    ...((await entry())['carried'] as Map? ?? const {}).keys.cast(),
  };

  Future<Set<String>> failed() async => {
    ...((await entry())['fails'] as Map? ?? const {}).keys.cast(),
  };

  /// The door waiting to carry data as kept on the phone, for an app
  /// reopened over the tunnel.
  Future<Map<String, dynamic>?> kept() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(ConnectFlow.heldDoorKey);
    return raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
  }

  Future<void> connect() async {
    await flow.connect([reality, cdn, other], preferred: reality);
    expect(flow.stage, ConnectStage.done);
    await settle();
  }

  const enough = VpnService.doorCarriesBytes;

  group('a move while connecting', () {
    setUp(() {
      vpn.moveWhileConnecting = cdn;
      vpn.reasonWhileConnecting = 'failover';
    });

    test('does not make the new door the remembered one', () async {
      await connect();

      expect(vpn.activeDoor?.pathKey, cdn.pathKey);
      expect(flow.chosen?.pathKey, cdn.pathKey);
      expect(await remembered(), isNull);
      expect(await carried(), isNot(contains(cdn.pathKey)));
    });

    test('remembers it once it carried about 1 MB down', () async {
      await connect();

      await vpn.carry(enough ~/ 2);
      await settle();
      expect(await remembered(), isNull);

      await vpn.carry(enough ~/ 2);
      await settle();
      expect(await remembered(), cdn.pathKey);
      expect(await carried(), contains(cdn.pathKey));
    });

    test('remembers it once the throughput sample got a rate', () async {
      await connect();
      vpn.sample = {'bytes': 256000, 'ms': 2000};

      await vpn.sampleThroughput();
      await settle();

      expect(await remembered(), cdn.pathKey);
    });

    test('a sample that failed with no bytes never does', () async {
      await connect();
      // A download cut off after its first kilobytes ends in a timeout,
      // and the platform answers with nothing.
      vpn.sample = null;

      await vpn.sampleThroughput();
      await vpn.carry(64 * 1024);
      await settle();

      expect(await remembered(), isNull);
      expect(await carried(), isNot(contains(cdn.pathKey)));
    });

    test('a sample the page refused is no rate either', () async {
      await connect();
      vpn.sample = {'bytes': 0, 'ms': 300, 'status': 503};

      await vpn.sampleThroughput();
      await settle();

      expect(await remembered(), isNull);
    });

    test(
      'the dialled door counts a failure when the core left it for one',
      () async {
        await connect();

        expect(await failed(), contains(reality.pathKey));
      },
    );

    test('and none when the core left it for a faster door', () async {
      vpn.reasonWhileConnecting = 'faster';
      await connect();

      expect(await failed(), isNot(contains(reality.pathKey)));
      expect(await remembered(), isNull);
    });

    test('a stop drops the door before it carried data', () async {
      await connect();

      // The flow stops first; bytes the tunnel still counts until the
      // service takes it down do not make it remembered.
      flow.stop();
      await vpn.carry(2 * enough);
      await settle();

      expect(vpn.doorTraffic.down, 2 * enough);
      expect(await remembered(), isNull);
      expect(await kept(), isNull);
    });

    test('so does a tunnel that went down by itself', () async {
      await connect();

      await vpn.disconnect();
      // Up again on that door without a tap, as from the quick settings
      // tile: not the session the core moved.
      vpn.moveWhileConnecting = null;
      await vpn.connect(cdn);
      await vpn.carry(2 * enough);
      await settle();

      expect(vpn.doorTraffic.door, cdn.pathKey);
      expect(await remembered(), isNull);
      expect(await kept(), isNull);
    });

    test('is kept on the phone until it carried data', () async {
      await connect();

      final held = await kept();
      expect(held?['door'], cdn.pathKey);
      expect(held?['network'], network);
      expect(held?['attempt'], vpn.attemptId);
      expect(held?['attempt'], isNotNull);

      await vpn.carry(enough);
      await settle();
      expect(await remembered(), cdn.pathKey);
      expect(await kept(), isNull);
    });

    test(
      'counts what the keeper read while no screen showed the app',
      () async {
        await connect();

        // Swiped out of recents: the app's own reads get nothing, and the
        // keeper reads the counters every few minutes, which resets them.
        vpn.shown = false;
        for (var i = 0; i < 50; i++) {
          vpn.keeperTakes(20 * 1000 * 1000);
          await vpn.sendHeartbeat();
        }
        await settle();
        expect(await remembered(), isNull);

        // Opened again: the app's next read takes 100 KB itself.
        vpn.shown = true;
        await vpn.carry(100 * 1000);
        await settle();

        expect(vpn.doorTraffic.down, 50 * 20 * 1000 * 1000 + 100 * 1000);
        expect(await remembered(), cdn.pathKey);
        expect(await carried(), contains(cdn.pathKey));
      },
    );

    test('without the tunnel\'s own count, the app\'s reads count', () async {
      vpn.sendsTotal = false;
      await connect();

      vpn.keeperTakes(2 * enough);
      await vpn.carry(enough ~/ 2);
      await settle();
      expect(vpn.doorTraffic.down, enough ~/ 2);
      expect(await remembered(), isNull);

      await vpn.carry(enough ~/ 2);
      await settle();
      expect(await remembered(), cdn.pathKey);
    });
  });

  test('a door the app dialled and verified is remembered at once', () async {
    await connect();

    expect(vpn.activeDoor?.pathKey, reality.pathKey);
    expect(await remembered(), reality.pathKey);
    expect(await carried(), contains(reality.pathKey));
  });

  group('a move after the tunnel is up', () {
    test('waits for the new door to carry data', () async {
      await connect();

      vpn.moveTo(other, reason: 'failover');
      await settle();
      expect(flow.chosen?.pathKey, other.pathKey);
      expect(await remembered(), isNull);
      expect(await failed(), contains(reality.pathKey));

      await vpn.carry(enough);
      await settle();
      expect(await remembered(), other.pathKey);
      expect(await carried(), contains(other.pathKey));
    });

    test(
      'a door left for a faster one stays remembered and unfailed',
      () async {
        await connect();

        vpn.moveTo(cdn, reason: 'faster');
        await settle();

        expect(await failed(), isNot(contains(reality.pathKey)));
        expect(await remembered(), reality.pathKey);
      },
    );

    test('a second move before about 1 MB remembers neither door', () async {
      await connect();

      vpn.moveTo(cdn, reason: 'failover');
      await settle();
      await vpn.carry(enough * 3 ~/ 4);
      vpn.moveTo(other, reason: 'failover');
      await settle();
      await vpn.carry(enough * 3 ~/ 4);
      await settle();

      expect(await remembered(), isNull);
      expect(await carried(), isNot(contains(cdn.pathKey)));
      expect(await carried(), isNot(contains(other.pathKey)));
      expect(await failed(), containsAll([reality.pathKey, cdn.pathKey]));
    });

    test(
      'the bytes of the read that found the move go to neither door',
      () async {
        await connect();
        vpn.moveTo(cdn, reason: 'failover');
        await settle();

        // One read: these went through the door the core then left.
        vpn.coreMoves(other, reason: 'failover');
        await vpn.carry(enough);
        await settle();

        expect(vpn.doorTraffic.door, other.pathKey);
        expect(vpn.doorTraffic.down, 0);
        expect(await remembered(), isNull);
        expect(await carried(), isNot(contains(cdn.pathKey)));
      },
    );

    test('a sample through a door the core left meanwhile is no rate for '
        'the next one', () async {
      await connect();
      vpn.moveTo(cdn, reason: 'failover');
      await settle();
      vpn.sample = {'bytes': 1000000, 'ms': 2000};
      // A read during the download finds the core on another door.
      vpn.duringSample = () => vpn.moveTo(other, reason: 'failover');

      await vpn.sampleThroughput();
      await settle();

      expect(vpn.doorTraffic.sampled, isFalse);
      expect(await remembered(), isNull);
    });
  });

  group('an app reopened over the tunnel', () {
    final timers = <Timer>[];
    final made = <ChangeNotifier>[];

    /// A service as the app makes it, with its timers kept to cancel.
    VpnService newService() {
      final service = runZoned(
        () => VpnService(
          events: _QuietReporter(),
          diagnostics: _FakeDiagnostics(),
        ),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            final t = parent.createTimer(zone, duration, callback);
            timers.add(t);
            return t;
          },
        ),
      );
      made.add(service);
      return service;
    }

    tearDown(() {
      for (final m in made.reversed) {
        m.dispose();
      }
      made.clear();
      for (final t in timers) {
        t.cancel();
      }
      timers.clear();
    });

    /// The core moves to [cdn] while connecting. The app's own service
    /// follows it, reads [before] bytes down through it and keeps the
    /// attempt, then the app's process ends. [attempt] is the attempt that
    /// service keeps, the flow's own by default.
    Future<void> movedThenClosed({required int before, String? attempt}) async {
      vpn.moveWhileConnecting = cdn;
      vpn.reasonWhileConnecting = 'failover';
      await connect();
      expect((await kept())?['door'], cdn.pathKey);

      final first = newService();
      await first.connect(
        vpn.doors.first,
        standby: vpn.doors.skip(1).toList(),
        attemptId: attempt ?? vpn.attemptId,
      );
      first.applyNativeStatus('connected');
      first.debugVerifying = false;
      await first.sendHeartbeat();
      expect(first.activeDoorKey, cdn.pathKey);
      vpn.owe(before);
      await first.sendHeartbeat();
      expect(first.doorTraffic.down, before);
      await pumpEventQueue();
    }

    test('remembers the door once it carried data, before the app was '
        'closed and after', () async {
      await movedThenClosed(before: 600 * 1000);
      // The keeper reads while the app is gone.
      vpn.keeperTakes(500 * 1000);
      expect(await remembered(), isNull);

      final reopened = newService();
      made.add(newFlow(reopened));
      vpn.owe(10 * 1000);
      reopened.applyNativeStatus('connected');
      await pumpEventQueue();

      expect(reopened.doorTraffic.door, cdn.pathKey);
      expect(reopened.doorTraffic.down, 1110 * 1000);
      expect(await remembered(), cdn.pathKey);
      expect(await carried(), contains(cdn.pathKey));
      expect(await kept(), isNull);
    });

    test('waits while the door carried less', () async {
      await movedThenClosed(before: 300 * 1000);

      final reopened = newService();
      made.add(newFlow(reopened));
      vpn.owe(10 * 1000);
      reopened.applyNativeStatus('connected');
      await pumpEventQueue();
      expect(reopened.doorTraffic.down, 310 * 1000);
      expect(await remembered(), isNull);
      expect(await kept(), isNotNull);

      vpn.owe(enough);
      await reopened.sendHeartbeat();
      await pumpEventQueue();
      expect(await remembered(), cdn.pathKey);
    });

    test('a door kept for another tunnel is not taken, and goes', () async {
      await movedThenClosed(before: 600 * 1000, attempt: 'b' * 32);

      final reopened = newService();
      made.add(newFlow(reopened));
      vpn.owe(enough);
      reopened.applyNativeStatus('connected');
      await pumpEventQueue();

      expect(reopened.doorTraffic.door, cdn.pathKey);
      expect(reopened.doorCarried, isTrue);
      expect(await remembered(), isNull);
      expect(await kept(), isNull);
    });
  });
}
