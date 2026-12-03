import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/core/state/stall_recovery.dart';
import 'package:fortiva_vpn/data/models/checklist_settings.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/door_sweep.dart';
import 'package:fortiva_vpn/services/path_memory.dart';
import 'package:fortiva_vpn/services/stall_watch.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The search after a dead tunnel on iOS (design PR 13): its question of
/// whether the phone reaches abroad goes to the tunnel core while the
/// app's door checks go around the tunnel, so a dead door is forgotten as
/// on Android rather than kept as the first to dial. ConnectFlow here has
/// its own control fetch (ConnectDiagnostics on the tunnel channel), not a
/// stand-in.
///
/// With the Flutter binding of this test every request the app makes
/// itself answers 400, as a fetch through a dead tunnel fails.
Server door(String host, String door) => Server(
  id: 'dedicated-$host:443',
  name: host,
  country: '',
  city: host,
  connectionUri: 'vless://u@$host:443?type=tcp#$host',
  flagEmoji: '🌍',
  isDedicated: true,
  door: door,
  doorLabel: door,
  serverId: 7,
);

final hel = door('hel', 'xhttp-reality');

/// A tunnel the stall watch found dead, whose teardown the test records.
class _Vpn extends VpnService {
  _Vpn() : super(events: VpnEventReporter(send: (_, _, _) async {}));

  bool dead = true;
  bool connected = true;
  int drops = 0;

  @override
  bool get isConnected => connected;

  @override
  bool get isVerifying => false;

  @override
  bool get stalled => dead && connected;

  @override
  Server? get activeDoor => hel;

  @override
  String? get activeDoorKey => hel.pathKey;

  @override
  Future<void> dropStalled() async {
    drops++;
    connected = false;
    notifyListeners();
  }

  @override
  Future<void> checkStall() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const tunnel = MethodChannel('fortiva/tunnel');
  const statusChannel = EventChannel('fortiva/tunnel/status');
  late List<MethodCall> calls;
  // What the native side answers to reach: null is no answer.
  late Object? reachAnswer;

  late _Vpn vpn;
  late PathMemory memory;
  late ConnectFlow flow;
  late int redials;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ChecklistSettings.current = null;
    StallWatch.platformForTest = TargetPlatform.iOS;
    DoorSweep.platformForTest = TargetPlatform.iOS;
    DoorSweep.iosChecksAroundTunnel = true;
    calls = [];
    reachAnswer = {
      'ok': true,
      'ms': 40,
      'url': ConnectDiagnostics.controlUrls.first,
    };
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tunnel, (call) async {
      calls.add(call);
      if (call.method == 'reach') return reachAnswer;
      return call.method == 'getStatus' ? 'disconnected' : null;
    });
    messenger.setMockStreamHandler(
      statusChannel,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );

    vpn = _Vpn();
    memory = PathMemory();
    await memory.remember('wifi:home', hel.pathKey);
    flow = ConnectFlow(
      vpn: vpn,
      memory: memory,
      networkKey: () async => 'wifi:home',
    );
    redials = 0;
  });

  tearDown(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tunnel, null);
    messenger.setMockStreamHandler(statusChannel, null);
    StallWatch.platformForTest = null;
    DoorSweep.platformForTest = null;
    DoorSweep.iosChecksAroundTunnel = false;
    ChecklistSettings.current = null;
  });

  StallRecovery recovery({void Function()? onRedial}) => StallRecovery(
    vpn: vpn,
    flow: flow,
    watchApp: false,
    redial: () async {
      redials++;
      onRedial?.call();
    },
  );

  List<MethodCall> reaches() =>
      calls.where((c) => c.method == 'reach').toList();

  test('the core reaches abroad around the dead tunnel, so the dead door is '
      'forgotten and the search runs', () async {
    await recovery(onRedial: () => vpn.dead = false).recover();

    expect(reaches(), hasLength(1));
    expect(reaches().single.arguments, {
      'urls': ConnectDiagnostics.controlUrls,
      'timeoutMs': ConnectDiagnostics.controlTimeout.inMilliseconds,
      'answer': 'ok',
    });
    expect(redials, 1);
    expect(await memory.recall('wifi:home'), isNull);
    expect(await memory.failedToday('wifi:home'), contains(hel.pathKey));
    expect(vpn.drops, 0);
  });

  test('the core reaching nothing is a phone without internet: the door is '
      'kept, and the search still runs', () async {
    reachAnswer = {'ok': false, 'ms': 4000};
    await recovery().recover();

    expect(reaches(), hasLength(1));
    expect(redials, 1);
    expect(await memory.recall('wifi:home'), hel.pathKey);
    expect(await memory.failedToday('wifi:home'), isEmpty);
    expect(vpn.drops, 1);
  });

  test('with no answer from the core, the app asks through the tunnel as '
      'before, which reads as no internet', () async {
    reachAnswer = null;
    await recovery().recover();

    expect(reaches(), hasLength(1));
    expect(await memory.recall('wifi:home'), hel.pathKey);
    expect(await memory.failedToday('wifi:home'), isEmpty);
  });

  test(
    'while the checks do not go around the tunnel the core is not asked',
    () async {
      DoorSweep.iosChecksAroundTunnel = false;
      await recovery().recover();

      expect(reaches(), isEmpty);
      expect(redials, 1);
      expect(await memory.recall('wifi:home'), hel.pathKey);
    },
  );

  test('the search\'s own control fetch goes to the core too', () async {
    expect(await flow.reachesAbroad(), isTrue);
    expect(reaches(), hasLength(1));
    reachAnswer = {'ok': false, 'ms': 4000};
    expect(await flow.reachesAbroad(), isFalse);
  });
}
