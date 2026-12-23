import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/desktop_core.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/data/models/checklist_settings.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/services/ipv6_reach.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/path_memory.dart';
import 'package:fortiva_vpn/services/search_notice.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The search goes on after the app is closed (clients #267, item G).
///
/// The search and its waits run in Dart, so they ended with the app. Now
/// ConnectFlow tells the platform when a try ends with nothing and the
/// wait for the next one starts (SearchNotice.on), and when the search is
/// over (SearchNotice.off). Windows and macOS keep the app running while
/// it is on, and the window's close only puts it out of sight.
Server own(String host, String door, int row) => Server.fromDedicatedPath(
  uri:
      'vless://u@$host:8443?type=tcp&security=reality'
      '&sni=www.samsung.com&pbk=key#Row$row',
  door: door,
  doorLabel: door,
  serverId: row,
);

final first = own('203.0.113.10', 'tcp-reality', 3);
final second = own('203.0.113.11', 'tcp-reality', 4);
final paths = [first, second];

const open = DoorOutcome(ms: 120, tcpMs: 40, phase: 'ok');
const closed = DoorOutcome(
  ms: -1,
  error: 'tcp timeout; no answer in 3000 ms',
  phase: 'tcp',
);

/// Says what ConnectFlow told the platform, in order.
class _Notice extends SearchNotice {
  final said = <String>[];

  @override
  Future<void> on() async => said.add('on');

  @override
  Future<void> off() async => said.add('off');
}

/// A tunnel that comes up through the doors in [works] and fails through
/// the rest. With [refusing], every dial fails on the VPN permission.
class _FakeVpn extends VpnService {
  _FakeVpn() : super(events: VpnEventReporter(send: (_, _, _) async {}));

  final works = <String>{};
  bool refusing = false;

  /// Another app's VPN is up.
  bool other = false;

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
  bool get failedOnPermission => refusing;

  @override
  Future<bool> otherVpnUp() async => other;

  @override
  Future<int?> otherVpnCount() async => other ? 1 : 0;

  @override
  Future<void> connect(
    Server server, {
    String? attemptId,
    List<Server> standby = const [],
    LinkSource? source,
  }) async {
    _fakeStatus = VpnStatus.connecting;
    notifyListeners();
    await Future.delayed(const Duration(milliseconds: 2));
    _fakeStatus = !refusing && works.contains(server.pathKey)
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

/// Waits until [ok] holds, failing the test after [within].
Future<void> until(
  bool Function() ok, {
  Duration within = const Duration(seconds: 3),
}) async {
  final end = DateTime.now().add(within);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('still waiting after $within');
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Set<String> openHere;
  late bool abroad;
  late int tries;
  late _Notice notice;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    openHere = {};
    abroad = false;
    tries = 0;
    notice = _Notice();
  });

  RetrySettings waits(List<int> ms, {int? longestMs, bool background = true}) =>
      RetrySettings(
        after: [for (final m in ms) Duration(milliseconds: m)],
        longest: longestMs == null ? null : Duration(milliseconds: longestMs),
        background: background,
      );

  ConnectFlow flow(_FakeVpn vpn, RetrySettings retry) {
    final f = ConnectFlow(
      vpn: vpn,
      memory: PathMemory(),
      finder: PathFinder(
        read: (p) async {
          if (p.pathKey == first.pathKey) tries++;
          return openHere.contains(p.pathKey) ? open : closed;
        },
        internet: () async => abroad,
        // A site inside the country answers: the way abroad is cut.
        home: () async => true,
        budget: const Duration(milliseconds: 300),
      ),
      reporter: VpnEventReporter(
        send: (_, _, _) async {},
        sendProbes: (_, _, _) async {},
        deviceId: () async => 'DEV-1',
        appVersion: () async => '2.9.0',
        platform: 'android',
        networkType: () async => 'mobile',
      ),
      ipv6: Ipv6Reach(route: () async => null),
      networkKey: () async => 'mobile',
      carrier: () async => null,
      checklist: () => ChecklistSettings(retry: retry),
      random: () => 0.5,
      networkSettle: const Duration(milliseconds: 10),
      attemptTimeout: const Duration(seconds: 2),
      searchNotice: notice,
    );
    addTearDown(f.dispose);
    addTearDown(f.cancel);
    return f;
  }

  group('ConnectFlow', () {
    test('a try that ends with nothing says the search goes on as its wait '
        'starts', () async {
      final f = flow(_FakeVpn(), waits([5000]));

      await f.connect(paths);

      expect(f.stage, ConnectStage.waiting);
      expect(notice.said, ['on']);
    });

    test('one on covers every wait of the search', () async {
      final f = flow(_FakeVpn(), waits([5, 5, 5], longestMs: 20));

      await f.connect(paths);
      await until(() => tries >= 4);
      await until(() => f.stage == ConnectStage.waiting);

      expect(notice.said, ['on']);
    });

    test('a verified tunnel ends it', () async {
      final vpn = _FakeVpn();
      final f = flow(vpn, waits([5], longestMs: 20));

      await f.connect(paths);
      expect(notice.said, ['on']);

      // What was said by the time the screen shows the tunnel up.
      List<String>? atDone;
      f.addListener(() {
        if (f.stage == ConnectStage.done) atDone ??= [...notice.said];
      });
      // The way through opens while the search waits.
      openHere = {second.pathKey};
      vpn.works.add(second.pathKey);
      await until(() => f.stage == ConnectStage.done);

      expect(atDone, ['on', 'off']);
      expect(notice.said, ['on', 'off']);
    });

    test('a tap that connects at once says nothing', () async {
      openHere = {first.pathKey};
      final vpn = _FakeVpn()..works.add(first.pathKey);
      final f = flow(vpn, waits([5]));

      await f.connect(paths);

      expect(f.stage, ConnectStage.done);
      expect(notice.said, isEmpty);
    });

    test('a stop ends it', () async {
      final f = flow(_FakeVpn(), waits([5000]));

      await f.connect(paths);
      f.stop();

      expect(f.stage, ConnectStage.cancelled);
      expect(notice.said, ['on', 'off']);
    });

    test('the end of the waits ends it', () async {
      final f = flow(_FakeVpn(), waits([5, 5]));

      await f.connect(paths);
      await until(() => f.stage == ConnectStage.cutOff);

      expect(tries, 3);
      expect(notice.said, ['on', 'off']);
    });

    test('another VPN app that comes up ends it', () async {
      final vpn = _FakeVpn();
      final f = flow(vpn, waits([20]));

      await f.connect(paths);
      expect(notice.said, ['on']);
      // The person turns another VPN app on while the search waits.
      vpn.other = true;
      await until(() => f.stage == ConnectStage.cancelled);

      expect(notice.said, ['on', 'off']);
    });

    test('a spent allowance ends it', () async {
      // The phone reaches abroad, and every door is closed.
      abroad = true;
      var asks = 0;
      final f = flow(_FakeVpn(), waits([5], longestMs: 20));

      // Not spent on the tap; spent on the next try.
      await f.connect(paths, allowanceSpent: () async => asks++ > 0);
      expect(f.stage, ConnectStage.waiting);
      expect(notice.said, ['on']);
      List<String>? atIdle;
      f.addListener(() {
        if (f.stage == ConnectStage.idle) atIdle ??= [...notice.said];
      });
      await until(() => f.stage == ConnectStage.idle);

      expect(atIdle, ['on', 'off']);
      expect(notice.said, ['on', 'off']);
    });

    test('a refused VPN permission ends it', () async {
      final vpn = _FakeVpn();
      final f = flow(vpn, waits([5], longestMs: 20));

      await f.connect(paths);
      expect(notice.said, ['on']);
      // A door opens, and its dial asks for the permission, which the
      // person refuses.
      openHere = {first.pathKey};
      vpn.refusing = true;
      await until(() => f.stage == ConnectStage.failed);
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(f.stage, ConnectStage.failed);
      expect(notice.said, ['on', 'off']);
    });

    test('with the backend\'s switch off it never says on, and the search '
        'still tries again', () async {
      final f = flow(_FakeVpn(), waits([5, 5, 5], background: false));

      await f.connect(paths);
      await until(() => f.stage == ConnectStage.cutOff);

      expect(tries, 4);
      expect(notice.said, isEmpty);
    });
  });

  group('RetrySettings.background', () {
    Map<String, Object?> block([Object? background]) => {
      'retry_seconds': [5, 10],
      'retry_in_background': ?background,
    };

    test('is on when the backend does not say', () {
      expect(ChecklistSettings.fromJson(block())!.retry!.background, isTrue);
      expect(RetrySettings.standard.background, isTrue);
      expect(ChecklistSettings.builtIn.retry!.background, isTrue);
    });

    test('only false turns it off', () {
      expect(
        ChecklistSettings.fromJson(block(false))!.retry!.background,
        isFalse,
      );
      expect(
        ChecklistSettings.fromJson(block(true))!.retry!.background,
        isTrue,
      );
      expect(
        ChecklistSettings.fromJson(block('no'))!.retry!.background,
        isTrue,
      );
    });

    test('the saved config keeps it', () {
      for (final value in [true, false]) {
        final saved = ChecklistSettings.fromJson(block(value))!.toJson();
        expect(saved['retry_in_background'], value);
        expect(
          ChecklistSettings.fromJson(saved)!.retry!.background,
          value,
          reason: 'read back from what was saved',
        );
      }
    });
  });

  group('the platforms', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const tunnel = MethodChannel('fortiva/tunnel');
    const window = MethodChannel(WindowSearchNotice.channelName);

    tearDown(() {
      messenger.setMockMethodCallHandler(tunnel, null);
      messenger.setMockMethodCallHandler(window, null);
      DesktopCore.macOSForTest = null;
    });

    test('Android says it on the tunnel channel', () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(tunnel, (call) async {
        calls.add(call.method);
        return null;
      });

      await const AndroidSearchNotice().on();
      await const AndroidSearchNotice().off();

      expect(calls, ['searchOn', 'searchOff']);
    });

    test('Windows and macOS say it on the runner\'s channel', () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(window, (call) async {
        calls.add(call.method);
        return null;
      });

      await const WindowSearchNotice().on();
      await const WindowSearchNotice().off();

      expect(calls, ['searchOn', 'searchOff']);
    });

    test('a side that does not answer, or fails, throws nothing', () async {
      await expectLater(const AndroidSearchNotice().on(), completes);
      await expectLater(const WindowSearchNotice().off(), completes);

      messenger.setMockMethodCallHandler(window, (call) async {
        throw PlatformException(code: 'FAILED');
      });
      await expectLater(const WindowSearchNotice().on(), completes);
    });

    test('the macOS client gets the window\'s, and a test the silent '
        'one', () {
      DesktopCore.macOSForTest = true;
      expect(SearchNotice.platform(), isA<WindowSearchNotice>());

      DesktopCore.macOSForTest = false;
      expect(SearchNotice.platform(), isA<NoSearchNotice>());
    }, skip: Platform.isWindows);
  });
}
