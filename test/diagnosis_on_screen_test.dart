import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/core/state/server_state.dart';
import 'package:fortiva_vpn/data/models/connection_info.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/home_screen.dart';
import 'package:fortiva_vpn/services/connect_trace.dart';
import 'package:fortiva_vpn/services/failure_verdict.dart';
import 'package:fortiva_vpn/services/permission_failure.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/widgets/readable_width.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The app runs a one second diagnosis on every failure and knew things
/// like "TCP to this server timed out while the internet works" while
/// telling the user "Server not working, try another". These tests pin
/// the sentence and the offer onto the screen.
const _first = Server(
  id: 'dedicated-0',
  name: 'Fortiva DE',
  country: 'Germany',
  city: 'Falkenstein',
  connectionUri: 'vless://u@198.51.100.201:443?security=reality#DE',
  flagEmoji: '\u{1F1E9}\u{1F1EA}',
  isDedicated: true,
);

const _second = Server(
  id: 'dedicated-1',
  name: 'Fortiva FI',
  country: 'Finland',
  city: 'Helsinki',
  connectionUri: 'vless://u@198.51.100.202:443?security=reality#FI',
  flagEmoji: '\u{1F1EB}\u{1F1EE}',
  isDedicated: true,
);

QuotaStatus _quota() => QuotaStatus(
  unlimited: false,
  limitBytes: 100 << 20,
  usedBytes: 10 << 20,
  remainingBytes: 90 << 20,
  blocked: false,
  resetsAt: DateTime.now().add(const Duration(hours: 3)),
);

class _FakeDedicated extends DedicatedState {
  _FakeDedicated({this.own = const [_first, _second], this.shown});

  final List<Server> own;

  /// The ones Your servers lists. Null is all of [own].
  final List<Server>? shown;
  Server? _selected = _first;

  @override
  QuotaStatus? get quota => _quota();

  @override
  bool get isBlocked => false;

  @override
  Server? get selectedServer => _selected;

  @override
  bool get hasServers => true;

  @override
  List<Server> get servers => List.unmodifiable(own);

  @override
  List<Server> get shownServers => List.unmodifiable(shown ?? own);

  @override
  List<Server> get paths => List.unmodifiable(own);

  bool _byUser = false;

  @override
  bool get selectedByUser => _byUser;

  @override
  void select(Server server, {bool byUser = true}) {
    _selected = server;
    _byUser = byUser;
    notifyListeners();
  }

  @override
  Future<void> refresh({bool? viaTunnel}) async {}

  @override
  int? pingFor(String serverId) => null;

  @override
  Future<void> pingServer(Server server) async {}
}

const _shared = Server(
  id: 'official-1',
  name: 'DE Falkenstein',
  country: 'Germany',
  city: 'Falkenstein',
  // A link the door check can read: a pick is checked before it is
  // dialled.
  connectionUri:
      'vless://00000000-0000-4000-8000-000000000001@203.0.113.201:443'
      '?security=reality#SHARED',
  flagEmoji: '\u{1F1E9}\u{1F1EA}',
);

class _Servers extends ServerState {
  _Servers({this.shared = const []});

  final List<Server> shared;

  @override
  List<Server> get officialServers => List.unmodifiable(shared);

  @override
  Future<void> loadServers({bool forceRefresh = false}) async {}

  @override
  int? getPingResult(String serverId) => 42;

  @override
  Future<void> pingServer(Server server) async {}
}

/// A tunnel that has already failed, with the diagnosis the failure left.
class _FailedVpn extends VpnService {
  _FailedVpn({
    required this.diag,
    required this.reason,
    this.needsSettings = false,
    this.permission,
  });

  final Map<String, dynamic>? diag;
  final String reason;
  final bool needsSettings;

  /// The VPN permission stop the platform named, as the service keeps it.
  final PermissionFailure? permission;
  final connects = <Server>[];
  int settingsOpened = 0;

  @override
  VpnStatus get status => VpnStatus.error;

  @override
  bool get isConnected => false;

  @override
  bool get isConnecting => false;

  @override
  bool get isVerifying => false;

  @override
  ConnectionInfo? get currentConnection => null;

  @override
  String? get errorMessage => reason;

  @override
  bool get errorNeedsVpnSettings => needsSettings;

  @override
  PermissionFailure? get permissionFailure => permission;

  @override
  Map<String, dynamic>? get lastDiagnosis => diag;

  @override
  FailureVerdict? get failureVerdict => verdictFor(diag: diag, error: reason);

  @override
  Future<void> connect(
    Server server, {
    String? attemptId,
    List<Server> standby = const [],
    LinkSource? source,
  }) async {
    connects.add(server);
  }

  @override
  Future<void> disconnect() async {}

  @override
  void clearError() {}

  @override
  Future<bool> openVpnSettings() async {
    settingsOpened++;
    return true;
  }
}

void main() {
  const tunnel = MethodChannel('fortiva/tunnel');
  const statusChannel = EventChannel('fortiva/tunnel/status');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // As after a config with the trace off: these tests read no trace,
    // and the reads a trace starts leave timers behind.
    ConnectTraces.enabled = false;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tunnel, (call) async {
      // A picked shared link is checked before it is dialled, and here it
      // is open.
      if (call.method == 'realPingDetail') return {'ms': 120};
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
    messenger.setMockMethodCallHandler(tunnel, null);
    messenger.setMockStreamHandler(statusChannel, null);
    ConnectTraces.enabled = null;
  });

  Future<_FakeDedicated> pumpHome(
    WidgetTester tester,
    _FailedVpn vpn, {
    ServerState? servers,
    List<Server> own = const [_first, _second],
    List<Server>? shown,
    Locale locale = const Locale('en'),
  }) async {
    final dedicated = _FakeDedicated(own: own, shown: shown);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<DedicatedState>.value(value: dedicated),
          ChangeNotifierProvider<ServerState>.value(
            value: servers ?? _Servers(),
          ),
          ChangeNotifierProvider<VpnService>.value(value: vpn),
          ChangeNotifierProvider<ConnectFlow>(
            create: (_) => ConnectFlow(vpn: vpn),
          ),
          ChangeNotifierProvider<LocaleState>(create: (_) => LocaleState()),
        ],
        child: MaterialApp(
          localizationsDelegates: S.localizationsDelegates,
          supportedLocales: S.supportedLocales,
          locale: locale,
          home: const HomeScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    return dedicated;
  }

  testWidgets('a cut handshake is named, not called "try another"', (
    tester,
  ) async {
    final vpn = _FailedVpn(
      diag: const {'control': 'ok', 'dns': 'ok', 'tcp': 'ok', 'tls': 'reset'},
      reason: 'Server not working, try another',
    );
    await pumpHome(tester, vpn);

    expect(
      find.textContaining('being cut while it is being set up'),
      findsOneWidget,
    );
    expect(find.text('Server not working, try another'), findsNothing);
  });

  testWidgets('an unreachable server offers the next one by name', (
    tester,
  ) async {
    final vpn = _FailedVpn(
      diag: const {
        'control': 'ok',
        'dns': 'ok',
        'tcp': 'timeout',
        'tls': 'skipped',
      },
      reason: 'Server not working, try another',
    );
    final dedicated = await pumpHome(tester, vpn);

    expect(
      find.textContaining('cannot be reached from your network'),
      findsOneWidget,
    );
    expect(find.text('Start a new search on Fortiva FI'), findsOneWidget);

    await tester.tap(find.text('Start a new search on Fortiva FI'));
    await tester.pump();

    // The offer moves the device onto the server it named. Dialling it is
    // the connect button's existing path: one of this device's own goes
    // through ConnectFlow, which picks the door.
    expect(dedicated.selectedServer, _second);
    // The user tapped an offer that names it, so it is a pick.
    expect(dedicated.selectedByUser, isTrue);
  });

  testWidgets('offers the servers Your servers lists first, then the others, '
      'then a shared one', (tester) async {
    const third = Server(
      id: 'dedicated-2',
      name: 'Fortiva NL',
      country: 'Netherlands',
      city: 'Amsterdam',
      connectionUri: 'vless://u@198.51.100.203:443?security=reality#NL',
      flagEmoji: '',
      isDedicated: true,
    );
    _FailedVpn failed() => _FailedVpn(
      diag: const {
        'control': 'ok',
        'dns': 'ok',
        'tcp': 'timeout',
        'tls': 'skipped',
      },
      reason: 'Server not working, try another',
    );

    await pumpHome(
      tester,
      failed(),
      servers: _Servers(shared: const [_shared]),
      own: const [_first, _second, third],
      shown: const [_first, third],
    );
    expect(find.text('Start a new search on Fortiva NL'), findsOneWidget);

    await pumpHome(
      tester,
      failed(),
      servers: _Servers(shared: const [_shared]),
      shown: const [_first],
    );
    expect(find.text('Start a new search on Fortiva FI'), findsOneWidget);
  });

  testWidgets('a shared server offered instead is dialled on the tap', (
    tester,
  ) async {
    final vpn = _FailedVpn(
      diag: const {
        'control': 'ok',
        'dns': 'ok',
        'tcp': 'timeout',
        'tls': 'skipped',
      },
      reason: 'Server not working, try another',
    );
    final servers = _Servers(shared: const [_shared]);
    // Only one server of our own, so the alternative has to come off the
    // shared list. That path does not go through the door checklist.
    await pumpHome(tester, vpn, servers: servers, own: const [_first]);

    expect(find.text('Start a new search on DE Falkenstein'), findsOneWidget);
    await tester.tap(find.text('Start a new search on DE Falkenstein'));
    await tester.pump();
    // The pick's check answers first.
    await tester.pump(const Duration(milliseconds: 100));

    expect(vpn.connects.single.id, _shared.id);
    expect(servers.selectedServer, _shared);
    expect(servers.isChosen, isTrue);
  });

  testWidgets('no internet says so and offers no server', (tester) async {
    final vpn = _FailedVpn(
      diag: const {'control': 'fail'},
      reason: 'Server not working, try another',
    );
    await pumpHome(tester, vpn);

    expect(find.textContaining('no internet connection'), findsOneWidget);
    expect(find.text('Check your internet'), findsOneWidget);
    expect(find.textContaining('Fortiva FI'), findsNothing);
  });

  testWidgets('a permission failure still leads to VPN settings', (
    tester,
  ) async {
    final vpn = _FailedVpn(
      diag: const {'control': 'ok', 'vpn_permission': false},
      reason: 'VPN permission is required',
      needsSettings: true,
    );
    await pumpHome(tester, vpn);

    expect(find.textContaining('does not have permission'), findsOneWidget);
    await tester.tap(find.text('Open VPN settings'));
    await tester.pump();
    expect(vpn.settingsOpened, 1);
  });

  // iOS does not keep an iPad to the portrait lock, and the one column
  // stretched across all of it. It is centred at a readable width, as the
  // other screens are.
  testWidgets('on a tablet held upright the column is centred, not '
      'stretched', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    // The sentence of the error bar, a long one that runs the width of the
    // column, on a screen [width] wide.
    Future<Rect> sentenceAt(double width) async {
      tester.view.physicalSize = Size(width, 1180);
      await pumpHome(
        tester,
        _FailedVpn(
          diag: const {'control': 'ok', 'vpn_permission': false},
          reason: 'VPN permission is required',
        ),
      );
      return tester.getRect(find.textContaining('does not have permission'));
    }

    final column = await sentenceAt(ReadableWidth.maxWidth);
    final tablet = await sentenceAt(820);
    expect(tablet.width, column.width);
    expect(tablet.left, column.left + (820 - ReadableWidth.maxWidth) / 2);
  });

  // iOS has no VPN settings page an app can open, and no always-on VPN
  // like Android's. A button that does nothing is a reason for App Review
  // to reject the app (guideline 2.1).
  testWidgets(
    'on iOS a permission failure offers Try again and names no always-on '
    'VPN',
    (tester) async {
      final en = lookupS(const Locale('en'));
      final vpn = _FailedVpn(
        diag: const {'control': 'ok', 'vpn_permission': false},
        reason: 'Could not start the VPN',
      );
      final servers = _Servers(shared: const [_shared])..selectServer(_shared);
      await pumpHome(tester, vpn, servers: servers);

      expect(find.text(en.diagVerdictNeedsPermissionIos), findsOneWidget);
      expect(find.text(en.diagVerdictNeedsPermission), findsNothing);
      expect(find.textContaining('always on'), findsNothing);
      expect(find.text(en.openVpnSettings), findsNothing);

      await tester.tap(find.text(en.vpnPermissionTryAgain));
      await tester.pump();
      // The pick's check answers first.
      await tester.pump(const Duration(milliseconds: 100));
      expect(vpn.connects.single.id, _shared.id);
      expect(vpn.settingsOpened, 0);
      await tester.pump(const Duration(seconds: 30));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  group('a VPN permission stop', () {
    final en = lookupS(const Locale('en'));
    const owner = 'NPV Tunnel';

    // What the diagnosis of a permission stop reads: the error code names
    // the permission, and a phone offline at the time fails the control
    // fetch too. Neither verdict may replace the platform's own reason.
    const verdicts = {
      'needs permission': {'control': 'ok', 'vpn_permission': false},
      'no internet': {'control': 'fail'},
    };

    for (final MapEntry(key: read, value: diag) in verdicts.entries) {
      testWidgets('without an OK offers Try again, not VPN settings, under '
          'a $read verdict', (tester) async {
        final vpn = _FailedVpn(
          diag: diag,
          reason: 'VPN permission was denied',
          permission: const PermissionFailure(PermissionFailureKind.denied),
        );
        // A shared link on the card, which the button dials straight
        // away. One of this device's own goes through the door checks
        // first, and those need a network the test does not have.
        final servers = _Servers(shared: const [_shared])
          ..selectServer(_shared);
        await pumpHome(tester, vpn, servers: servers);
        // The verdict is in: the screen still says the platform's reason.
        expect(vpn.failureVerdict, isNotNull);

        expect(find.text(en.vpnPermissionDenied), findsOneWidget);
        expect(find.text(en.diagVerdictNeedsPermission), findsNothing);
        expect(find.text(en.diagVerdictNoInternet), findsNothing);
        expect(find.text(en.openVpnSettings), findsNothing);
        expect(find.text(en.diagCheckInternet), findsNothing);

        await tester.tap(find.text(en.vpnPermissionTryAgain));
        await tester.pump();
        // The pick's check answers first.
        await tester.pump(const Duration(milliseconds: 100));

        // The power button's own connect, for the server on the card,
        // once.
        expect(vpn.connects.single.id, _shared.id);
        expect(vpn.settingsOpened, 0);
        await tester.pump(const Duration(seconds: 30));
        expect(vpn.connects, hasLength(1));
      });

      testWidgets('names the app that holds always-on VPN, and a $read '
          'verdict does not replace it', (tester) async {
        final vpn = _FailedVpn(
          diag: diag,
          reason: 'Always-on VPN is held by another app',
          needsSettings: true,
          permission: const PermissionFailure(
            PermissionFailureKind.blocked,
            owner: owner,
          ),
        );
        await pumpHome(tester, vpn);

        expect(find.text(en.vpnPermissionBlockedBy(owner)), findsOneWidget);
        expect(find.text(en.diagVerdictNeedsPermission), findsNothing);
        expect(find.text(en.diagVerdictNoInternet), findsNothing);
        expect(find.text(en.vpnPermissionTryAgain), findsNothing);

        await tester.tap(find.text(en.openVpnSettings));
        await tester.pump();
        expect(vpn.settingsOpened, 1);
        expect(vpn.connects, isEmpty);
      });
    }

    testWidgets('closed by Android with no app named leads to VPN settings', (
      tester,
    ) async {
      final vpn = _FailedVpn(
        diag: verdicts['needs permission'],
        reason: 'The VPN permission dialog did not appear',
        needsSettings: true,
        permission: const PermissionFailure(PermissionFailureKind.blocked),
      );
      await pumpHome(tester, vpn);

      expect(find.text(en.vpnPermissionBlocked), findsOneWidget);
      await tester.tap(find.text(en.openVpnSettings));
      await tester.pump();
      expect(vpn.settingsOpened, 1);
    });

    testWidgets('with no request on the device leads to VPN settings', (
      tester,
    ) async {
      final vpn = _FailedVpn(
        diag: verdicts['needs permission'],
        reason: 'This device has no VPN permission dialog',
        needsSettings: true,
        permission: const PermissionFailure(PermissionFailureKind.unavailable),
      );
      await pumpHome(tester, vpn);

      expect(find.text(en.vpnPermissionUnavailable), findsOneWidget);
      expect(find.text(en.vpnPermissionTryAgain), findsNothing);
      await tester.tap(find.text(en.openVpnSettings));
      await tester.pump();
      expect(vpn.settingsOpened, 1);
    });

    testWidgets('given with nothing to connect offers Try again', (
      tester,
    ) async {
      final vpn = _FailedVpn(
        diag: verdicts['needs permission'],
        reason: 'VPN permission granted',
        permission: const PermissionFailure(
          PermissionFailureKind.grantedNoLink,
        ),
      );
      await pumpHome(tester, vpn);

      expect(find.text(en.vpnPermissionGrantedNoLink), findsOneWidget);
      expect(find.text(en.openVpnSettings), findsNothing);
      expect(find.text(en.vpnPermissionTryAgain), findsOneWidget);
    });

    testWidgets('is said in the language of the app', (tester) async {
      final fa = lookupS(const Locale('fa'));
      final vpn = _FailedVpn(
        diag: verdicts['needs permission'],
        reason: 'Always-on VPN is held by another app',
        needsSettings: true,
        permission: const PermissionFailure(
          PermissionFailureKind.blocked,
          owner: owner,
        ),
      );
      await pumpHome(tester, vpn, locale: const Locale('fa'));

      expect(find.text(fa.vpnPermissionBlockedBy(owner)), findsOneWidget);
      expect(find.text(en.vpnPermissionBlockedBy(owner)), findsNothing);
      expect(find.text(fa.openVpnSettings), findsOneWidget);
    });
  });

  testWidgets('the raw checks are behind a details tap', (tester) async {
    final vpn = _FailedVpn(
      diag: const {
        'control': 'ok',
        'dns': 'ok',
        'tcp': 'ok',
        'tls': 'reset',
        'carrier': 'Irancell',
        'core_log': 'thousands of characters of logcat',
      },
      reason: 'Server not working, try another',
    );
    await pumpHome(tester, vpn);

    expect(find.textContaining('tls: reset'), findsNothing);
    await tester.tap(find.text('Details'));
    await tester.pump();

    expect(find.textContaining('tls: reset'), findsOneWidget);
    expect(find.textContaining('carrier: Irancell'), findsOneWidget);
    // The log is already on the event this failure sent, and it would
    // fill the screen.
    expect(find.textContaining('logcat'), findsNothing);
  });

  testWidgets('a failure with no diagnosis keeps the plain message', (
    tester,
  ) async {
    final vpn = _FailedVpn(diag: null, reason: 'Unexpected error: broken pipe');
    await pumpHome(tester, vpn);

    expect(find.text('Unexpected error: broken pipe'), findsOneWidget);
    expect(find.text('Details'), findsNothing);
  });

  group('an iOS error that is only a code', () {
    // TunnelErrors.message in ios/Runner/TunnelManager.swift. A simulator
    // answers every connect with it, and a phone can too.
    const code = '[NEVPNErrorDomain] code=5';

    testWidgets('says "Could not connect" in the bar, not the code', (
      tester,
    ) async {
      final vpn = _FailedVpn(diag: null, reason: code);
      await pumpHome(tester, vpn);

      expect(find.text(code), findsNothing);
      // The status line and the bar.
      expect(find.text('Could not connect'), findsNWidgets(2));
    });

    testWidgets('is said in the language of the app', (tester) async {
      final vpn = _FailedVpn(diag: null, reason: code);
      await pumpHome(tester, vpn, locale: const Locale('de'));

      expect(find.text(code), findsNothing);
      expect(find.text('Verbindung fehlgeschlagen'), findsNWidgets(2));
    });

    testWidgets('a negative code is a code too', (tester) async {
      final vpn = _FailedVpn(
        diag: null,
        reason: '[NSPOSIXErrorDomain] code=-1',
      );
      await pumpHome(tester, vpn);

      expect(find.textContaining('NSPOSIXErrorDomain'), findsNothing);
      expect(find.text('Could not connect'), findsNWidgets(2));
    });

    testWidgets('a sentence that names a code is kept', (tester) async {
      const sentence = 'The tunnel stopped [NEVPNErrorDomain] code=5';
      final vpn = _FailedVpn(diag: null, reason: sentence);
      await pumpHome(tester, vpn);

      expect(find.text(sentence), findsOneWidget);
    });
  });
}
