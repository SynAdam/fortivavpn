import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/billing_service.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/api/event_gift_service.dart';
import 'package:fortiva_vpn/core/state/billing_state.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/core/state/event_gift_state.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/core/state/server_state.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/data/models/connection_info.dart';
import 'package:fortiva_vpn/data/models/gift_event.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/home_screen.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/widgets/focus_ring.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_theme.dart';

/// What the tests of Home's gift card share: a device with one server, an
/// event the test sets, and a claim the test answers.

const giftServer = Server(
  id: 'dedicated-0',
  name: 'Fortiva DE',
  country: 'Germany',
  city: 'Falkenstein',
  connectionUri: 'vless://u@198.51.100.201:443?security=reality#DE',
  flagEmoji: '\u{1F1E9}\u{1F1EA}',
  isDedicated: true,
);

/// An event that ends in three days, with the app's own words.
GiftEvent giftEvent({
  int id = 7,
  bool claimed = false,
  GiftEventText? text,
  GiftPicture picture = GiftPicture.tree,
}) => GiftEvent(
  id: id,
  endsAt: DateTime.now().toUtc().add(const Duration(days: 3)),
  bytesPerDay: 3 << 30,
  picture: picture,
  claimed: claimed,
  text: text,
);

/// The same event on a device with Premium: [days] Premium days, no data.
GiftEvent premiumGiftEvent({
  int id = 7,
  int days = 7,
  bool claimed = false,
  GiftEventText? text,
}) => GiftEvent(
  id: id,
  endsAt: DateTime.now().toUtc().add(const Duration(days: 3)),
  bytesPerDay: 0,
  premiumDays: days,
  picture: GiftPicture.tree,
  claimed: claimed,
  text: text,
);

/// The allowance of a device with Premium.
const unlimitedQuota = QuotaStatus(
  unlimited: true,
  limitBytes: 0,
  usedBytes: 0,
  remainingBytes: 0,
  blocked: false,
);

QuotaStatus giftQuota({bool blocked = false, int giftBytes = 0}) => QuotaStatus(
  unlimited: false,
  limitBytes: (1 << 30) + giftBytes,
  usedBytes: blocked ? (1 << 30) + giftBytes : 100 << 20,
  remainingBytes: blocked ? 0 : (1 << 30) + giftBytes - (100 << 20),
  blocked: blocked,
  resetsAt: DateTime.now().add(const Duration(hours: 3)),
  eventGiftBytes: giftBytes,
);

/// The device's servers state with a fixed allowance and event.
class GiftDedicated extends DedicatedState {
  GiftDedicated({this.gift, QuotaStatus? quota})
    : fixedQuota = quota ?? giftQuota();

  GiftEvent? gift;
  QuotaStatus fixedQuota;
  int refreshes = 0;

  @override
  GiftEvent? get giftEvent => gift;

  @override
  QuotaStatus? get quota => fixedQuota;

  @override
  bool get isBlocked => fixedQuota.blocked;

  @override
  Server? get selectedServer => fixedQuota.blocked ? null : giftServer;

  @override
  bool get hasServers => !fixedQuota.blocked;

  @override
  List<Server> get servers =>
      fixedQuota.blocked ? const [] : const [giftServer];

  @override
  List<Server> get paths => servers;

  @override
  void adoptQuota(QuotaStatus quota) {
    fixedQuota = quota;
    notifyListeners();
  }

  @override
  Future<void> refresh({bool? viaTunnel}) async => refreshes++;

  @override
  int? pingFor(String serverId) => null;

  @override
  Future<void> pingServer(Server server) async {}
}

class GiftServers extends ServerState {
  @override
  Future<void> loadServers({bool forceRefresh = false}) async {}

  @override
  int? getPingResult(String serverId) => 42;

  @override
  Future<void> pingServer(Server server) async {}
}

/// A tunnel that is down and stays down.
class GiftVpn extends VpnService {
  @override
  VpnStatus get status => VpnStatus.disconnected;

  @override
  bool get isConnected => false;

  @override
  bool get isConnecting => false;

  @override
  bool get isVerifying => false;

  @override
  ConnectionInfo? get currentConnection => null;

  @override
  Future<void> connect(
    Server server, {
    String? attemptId,
    List<Server> standby = const [],
    LinkSource? source,
  }) async {}

  @override
  Future<void> disconnect() async {}
}

/// The claims a test answers, one at a time, and the seen reports.
class GiftBackend {
  final claims = <int>[];
  final seen = <int>[];

  /// Whether each of [claims] and [seen] was for Premium days.
  final premiumClaims = <bool>[];
  final premiumSeen = <bool>[];

  /// The answer to the next claim. Each claim waits for its own.
  final _answers = <Completer<GiftClaim>>[];

  Future<GiftClaim> claim(
    String deviceId,
    int eventId, {
    bool premiumDays = false,
  }) {
    claims.add(eventId);
    premiumClaims.add(premiumDays);
    final answer = Completer<GiftClaim>();
    _answers.add(answer);
    return answer.future;
  }

  /// Answer the oldest claim still waiting.
  void answer(GiftClaim result) => _answers.removeAt(0).complete(result);

  Future<void> seenCall(
    String deviceId,
    int eventId, {
    bool premiumDays = false,
  }) async {
    seen.add(eventId);
    premiumSeen.add(premiumDays);
  }
}

/// A device with Premium until [until], which asks the backend nothing.
class GiftBilling extends BillingState {
  GiftBilling({required DateTime until})
    : super(
        service: BillingService(
          client: ApiClient.forTest(
            direct: MockClient((_) async => throw http.ClientException('no')),
          ),
        ),
        playBilling: () => null,
        deviceId: () async => 'DEV-1',
      ) {
    adoptForTest(
      BillingInfo(
        enabled: true,
        premium: Premium(active: true, until: until, source: 'voucher'),
        plans: const [],
        rails: const Rails(),
      ),
    );
  }

  int refreshes = 0;

  @override
  Future<void> refresh() async => refreshes++;
}

const _tunnel = MethodChannel('fortiva/tunnel');
const _status = EventChannel('fortiva/tunnel/status');

/// The platform channels Home reads, answered with a tunnel that is down.
void mockGiftChannels() {
  SharedPreferences.setMockInitialValues({});
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    _tunnel,
    (call) async => call.method == 'getStatus' ? 'disconnected' : null,
  );
  messenger.setMockStreamHandler(
    _status,
    MockStreamHandler.inline(onListen: (_, _) {}),
  );
  addTearDown(() {
    messenger.setMockMethodCallHandler(_tunnel, null);
    messenger.setMockStreamHandler(_status, null);
  });
}

/// Home in [locale] with [dedicated]'s event, and a gift state whose calls
/// go to [backend]. Returns the gift state. [billing] is the device's
/// Premium; without it Home is built as without payments.
Future<EventGiftState> pumpGiftHome(
  WidgetTester tester, {
  required GiftDedicated dedicated,
  required GiftBackend backend,
  Locale locale = const Locale('en'),
  bool sharing = true,
  BillingState? billing,
}) async {
  final gifts = EventGiftState(
    dedicated: dedicated,
    deviceId: () async => 'DEV-1',
    claim: backend.claim,
    seen: backend.seenCall,
    premiumExtended: billing?.premiumExtended,
    sharing: () async => sharing,
  );
  addTearDown(gifts.dispose);
  final vpn = GiftVpn();
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<DedicatedState>.value(value: dedicated),
        if (billing != null)
          ChangeNotifierProvider<BillingState>.value(value: billing),
        ChangeNotifierProvider<EventGiftState>.value(value: gifts),
        ChangeNotifierProvider<ServerState>.value(value: GiftServers()),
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
        theme: appThemeFor(locale),
        builder: (context, child) => FocusRing(child: child!),
        home: const HomeScreen(),
      ),
    ),
  );
  // The lists kept on the phone are read, then the post-frame work and the
  // service's start-up status poll run, so no timer is left at the end.
  await tester.pump();
  await tester.pump(const Duration(seconds: 3));
  return gifts;
}
