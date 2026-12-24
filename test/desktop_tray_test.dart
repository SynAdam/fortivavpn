import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/core/state/desktop_tray.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/services/desktop_window.dart';
import 'package:fortiva_vpn/services/search_notice.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The tray icon on Windows and the menu bar item on a Mac (clients #583).
///
/// Closing the window no longer ends the app: it runs on in the tray, the
/// icon shows the tunnel, and its menu shows the window, stops the tunnel
/// or quits. Quit takes the tunnel down first. A tunnel found dead while
/// the window is closed gets a notice, as Android's keeper posts one.
class _FakeVpn extends VpnService {
  _FakeVpn() : super(events: VpnEventReporter(send: (_, _, _) async {}));

  VpnStatus now = VpnStatus.disconnected;
  bool verifying = false;
  bool dead = false;
  bool checking = false;

  /// Whether a stop brings the tunnel down at all.
  bool stops = true;
  final stopsAsked = <TunnelStop>[];
  int flushes = 0;

  void set(VpnStatus status, {bool? dead, bool? checking}) {
    now = status;
    if (dead != null) this.dead = dead;
    if (checking != null) this.checking = checking;
    notifyListeners();
  }

  @override
  VpnStatus get status => now;

  @override
  bool get isConnected => now == VpnStatus.connected;

  @override
  bool get isConnecting => now == VpnStatus.connecting;

  @override
  bool get isVerifying => verifying;

  @override
  bool get stalled => dead && isConnected;

  @override
  bool get checkingTunnel => checking && isConnected;

  @override
  Future<void> stopFor(TunnelStop reason) async {
    stopsAsked.add(reason);
    if (!stops) return;
    set(VpnStatus.disconnecting);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    set(VpnStatus.disconnected, dead: false);
  }

  @override
  Future<void> flushReports() async {
    flushes++;
  }
}

class _FakeFlow extends ConnectFlow {
  _FakeFlow(VpnService vpn) : super(vpn: vpn);

  bool busy = false;
  int stops = 0;

  void setBusy(bool value) {
    busy = value;
    notifyListeners();
  }

  @override
  bool get isBusy => busy;

  @override
  void stop() {
    stops++;
    busy = false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(WindowSearchNotice.channelName);
  late List<MethodCall> calls;
  late _FakeVpn vpn;
  late _FakeFlow flow;
  late LocaleState locale;
  late DesktopWindow window;
  late DesktopTray tray;

  List<Map<Object?, Object?>> trays() => [
    for (final c in calls)
      if (c.method == 'tray') c.arguments as Map<Object?, Object?>,
  ];
  Map<Object?, Object?> lastTray() => trays().last;
  List<Map<Object?, Object?>> notices() => [
    for (final c in calls)
      if (c.method == 'notify') c.arguments as Map<Object?, Object?>,
  ];
  int clears() => calls.where((c) => c.method == 'clearNotice').length;

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 5));

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return call.method == 'notify' ? true : null;
        });
    vpn = _FakeVpn();
    flow = _FakeFlow(vpn);
    locale = LocaleState(backendCountry: () async => null);
    window = DesktopWindow(channel);
    tray = DesktopTray(
      vpn: vpn,
      flow: flow,
      locale: locale,
      window: window,
      quitWait: const Duration(milliseconds: 300),
      flushWait: const Duration(milliseconds: 100),
      active: true,
    );
  });

  tearDown(() {
    tray.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('what the icon shows', () {
    test('nothing on a phone: no icon, so a close ends nothing', () async {
      final phone = DesktopTray(
        vpn: vpn,
        flow: flow,
        locale: locale,
        window: window,
        active: false,
      )..start();
      vpn.set(VpnStatus.connected);
      await settle();
      expect(calls, isEmpty);
      phone.dispose();
    });

    test(
      'the first state makes the icon: not connected, nothing to stop',
      () async {
        tray.start();
        await settle();
        expect(trays(), hasLength(1));
        expect(lastTray(), {
          'status': 'Not connected',
          'tooltip': 'Fortiva VPN\nNot connected',
          'on': false,
          'open': 'Open Fortiva VPN',
          'stop': null,
          'quit': 'Quit Fortiva VPN',
          'awake': false,
          'rtl': false,
        });
      },
    );

    test('a search says connecting, and its stop line stops it', () async {
      tray.start();
      flow.setBusy(true);
      await settle();
      expect(lastTray()['status'], 'Connecting');
      expect(lastTray()['stop'], 'Stop');
      expect(lastTray()['on'], false);
      expect(lastTray()['awake'], true);
    });

    test('a tunnel that carries is in colour, with Disconnect', () async {
      tray.start();
      vpn.set(VpnStatus.connected);
      await settle();
      expect(lastTray()['status'], 'Connected');
      expect(lastTray()['tooltip'], 'Fortiva VPN\nConnected');
      expect(lastTray()['on'], true);
      expect(lastTray()['stop'], 'Disconnect');
      expect(lastTray()['awake'], true);
    });

    test('a tunnel being verified is still connecting', () async {
      tray.start();
      vpn.verifying = true;
      vpn.set(VpnStatus.connected);
      await settle();
      expect(lastTray()['status'], 'Connecting');
      expect(lastTray()['on'], false);
      expect(lastTray()['stop'], 'Stop');
    });

    test('a dead tunnel is grey and says so', () async {
      tray.start();
      vpn.set(VpnStatus.connected, dead: true);
      await settle();
      expect(lastTray()['status'], 'Connected, but no data is getting through');
      expect(lastTray()['on'], false);
      expect(lastTray()['stop'], 'Disconnect');
    });

    test('a tunnel being checked says so', () async {
      tray.start();
      vpn.set(VpnStatus.connected, checking: true);
      await settle();
      expect(lastTray()['status'], 'Checking connection');
      expect(lastTray()['on'], true);
    });

    test('disconnecting has no stop line', () async {
      tray.start();
      vpn.set(VpnStatus.disconnecting);
      await settle();
      expect(lastTray()['status'], 'Disconnecting');
      expect(lastTray()['stop'], null);
    });

    test('the same state is sent once', () async {
      tray.start();
      vpn.set(VpnStatus.connected);
      vpn.set(VpnStatus.connected);
      flow.setBusy(false);
      await settle();
      expect(trays(), hasLength(2));
    });

    test('in the app\'s language, right to left for Persian', () async {
      tray.start();
      await locale.setLocale(const Locale('fa'));
      vpn.set(VpnStatus.connected);
      await settle();
      expect(lastTray()['status'], 'وصل شد');
      expect(lastTray()['open'], 'باز کردن Fortiva VPN');
      expect(lastTray()['quit'], 'خروج از Fortiva VPN');
      expect(lastTray()['stop'], 'قطع اتصال');
      expect(lastTray()['rtl'], true);
    });
  });

  group('the menu', () {
    test(
      'the stop line takes the tunnel down as the power button does',
      () async {
        tray.start();
        vpn.set(VpnStatus.connected);
        await window.answer(const MethodCall('trayStop'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(flow.stops, 1);
        expect(vpn.stopsAsked, [TunnelStop.user]);
        expect(vpn.status, VpnStatus.disconnected);
        expect(lastTray()['status'], 'Not connected');
      },
    );

    test('the stop line with nothing up does nothing', () async {
      tray.start();
      await window.answer(const MethodCall('trayStop'));
      await settle();
      expect(flow.stops, 0);
      expect(vpn.stopsAsked, isEmpty);
    });

    test('Quit takes the tunnel down and sends the reports first', () async {
      tray.start();
      vpn.set(VpnStatus.connected);
      final sw = Stopwatch()..start();
      await window.answer(const MethodCall('quitAsked'));
      expect(vpn.stopsAsked, [TunnelStop.user]);
      expect(vpn.status, VpnStatus.disconnected);
      expect(vpn.flushes, 1);
      expect(sw.elapsed, lessThan(const Duration(milliseconds: 250)));
    });

    test('Quit stops a search too', () async {
      tray.start();
      flow.setBusy(true);
      await window.answer(const MethodCall('quitAsked'));
      expect(flow.stops, 1);
      expect(vpn.flushes, 1);
    });

    test('Quit with nothing up only sends the reports', () async {
      tray.start();
      await window.answer(const MethodCall('quitAsked'));
      expect(vpn.stopsAsked, isEmpty);
      expect(flow.stops, 0);
      expect(vpn.flushes, 1);
    });

    test('Quit answers in time when the tunnel never comes down', () async {
      tray.start();
      vpn.stops = false;
      vpn.set(VpnStatus.connected);
      final sw = Stopwatch()..start();
      await window.answer(const MethodCall('quitAsked'));
      expect(vpn.stopsAsked, [TunnelStop.user]);
      expect(sw.elapsed, greaterThanOrEqualTo(tray.quitWait));
      expect(sw.elapsed, lessThan(tray.quitWait * 3));
      expect(vpn.flushes, 1);
    });

    test('an unknown call from the runner is not answered', () async {
      expect(
        () => window.answer(const MethodCall('somethingElse')),
        throwsA(isA<MissingPluginException>()),
      );
    });
  });

  group('notices while the window is closed', () {
    test('the first close says the app runs on, once', () async {
      tray.start();
      await window.answer(const MethodCall('windowHidden'));
      await settle();
      expect(window.hidden, true);
      expect(notices(), [
        {
          'title': 'Fortiva VPN',
          'body':
              'Fortiva VPN is still running. Use its icon to open it, '
              'disconnect or quit.',
        },
      ]);
      await window.answer(const MethodCall('windowShown'));
      await window.answer(const MethodCall('windowHidden'));
      await settle();
      expect(notices(), hasLength(1));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(DesktopTray.hintKey), true);
    });

    test(
      'a tunnel found dead while the window is closed gets one notice',
      () async {
        SharedPreferences.setMockInitialValues({DesktopTray.hintKey: true});
        tray.start();
        vpn.set(VpnStatus.connected);
        await window.answer(const MethodCall('windowHidden'));
        vpn.set(VpnStatus.connected, dead: true);
        vpn.set(VpnStatus.connected, dead: true);
        await settle();
        expect(notices(), [
          {
            'title': 'Fortiva VPN',
            'body': 'Connected, but no data is getting through',
          },
        ]);
        expect(clears(), 0);

        // The search for another door runs: the notice stays until it ends.
        flow.setBusy(true);
        vpn.set(VpnStatus.connecting, dead: false);
        await settle();
        expect(clears(), 0);
        vpn.set(VpnStatus.connected);
        flow.setBusy(false);
        await settle();
        expect(clears(), 1);

        // Dead again later: a new notice.
        vpn.set(VpnStatus.connected, dead: true);
        await settle();
        expect(notices(), hasLength(2));
      },
    );

    test('a tunnel found dead while the window shows gets none', () async {
      SharedPreferences.setMockInitialValues({DesktopTray.hintKey: true});
      tray.start();
      vpn.set(VpnStatus.connected, dead: true);
      await settle();
      // Closed while still dead: the home screen said it already.
      await window.answer(const MethodCall('windowHidden'));
      vpn.set(VpnStatus.connected, dead: true);
      await settle();
      expect(notices(), isEmpty);
    });

    test('the notice goes when the window shows', () async {
      SharedPreferences.setMockInitialValues({DesktopTray.hintKey: true});
      tray.start();
      vpn.set(VpnStatus.connected);
      await window.answer(const MethodCall('windowHidden'));
      vpn.set(VpnStatus.connected, dead: true);
      await settle();
      expect(notices(), hasLength(1));
      await window.answer(const MethodCall('noticeOpened'));
      await settle();
      expect(window.hidden, false);
      expect(clears(), 1);
    });

    test('a window shown again from the icon is no longer closed', () async {
      SharedPreferences.setMockInitialValues({DesktopTray.hintKey: true});
      tray.start();
      vpn.set(VpnStatus.connected);
      await window.answer(const MethodCall('windowHidden'));
      expect(window.hidden, true);
      await window.answer(const MethodCall('windowShown'));
      expect(window.hidden, false);
      // Dead while the window shows: the home screen says it, no notice.
      vpn.set(VpnStatus.connected, dead: true);
      await settle();
      expect(notices(), isEmpty);
    });

    test('the notice goes when the person stops the tunnel', () async {
      SharedPreferences.setMockInitialValues({DesktopTray.hintKey: true});
      tray.start();
      vpn.set(VpnStatus.connected);
      await window.answer(const MethodCall('windowHidden'));
      vpn.set(VpnStatus.connected, dead: true);
      await settle();
      await window.answer(const MethodCall('trayStop'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(clears(), 1);
    });
  });

  test('the update takes the icon away before the app ends', () async {
    await window.removeTray();
    expect(calls.map((c) => c.method), ['trayGone']);
  });

  test('a runner without the tray changes nothing', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    final bare = DesktopWindow(channel);
    await bare.setTray(tray.state);
    expect(await bare.notify(title: 't', body: 'b'), false);
    await bare.clearNotice();
    await bare.removeTray();
  });
}
