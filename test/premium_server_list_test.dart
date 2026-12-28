import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/billing_service.dart';
import 'package:fortiva_vpn/core/design_system.dart';
import 'package:fortiva_vpn/core/form_factor.dart';
import 'package:fortiva_vpn/core/state/billing_state.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/core/state/server_state.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/premium_screen.dart';
import 'package:fortiva_vpn/screens/server_list_screen.dart';
import 'package:fortiva_vpn/services/play_billing.dart';
import 'package:fortiva_vpn/widgets/premium_offers.dart';
import 'package:fortiva_vpn/widgets/settings_premium_card.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/app_theme.dart';

/// Premium in the shared server list (the owner, 2026-12-22): the
/// Settings card at the top for anyone who can buy, and the backend's
/// Premium locations with the crown after the free servers. Both show
/// from the first open, before any connection has worked. A tap on a
/// location opens the Premium page, which names it. Neither shows on a
/// TV, on a Premium device, in a copy that cannot buy, or over search
/// results.

const _plan = Plan(
  code: 'unlimited_30d',
  google: PlayProductRef(productId: 'premium', basePlanId: 'p30'),
);

const _helsinki = LockedServer(id: 14, countryCode: 'FI', city: 'Helsinki');

/// Sales on, something to buy through Google Play, and an offer block
/// that lists [surfaces].
BillingInfo _on(
  Set<UpsellSurface> surfaces, {
  Premium premium = Premium.none,
}) => BillingInfo(
  enabled: true,
  premium: premium,
  plans: const [_plan],
  rails: const Rails(googlePlay: true, codes: true),
  upsell: Upsell(surfaces: surfaces, lockedServers: const [_helsinki]),
);

class _FixedBilling extends BillingState {
  _FixedBilling(BillingInfo info, {bool googleSigned = true})
    : super(
        service: BillingService(
          client: ApiClient.forTest(
            direct: MockClient((_) async => throw http.ClientException('no')),
          ),
        ),
        playBilling: () => _IdlePlay(),
        deviceId: () async => 'DEV-1',
      ) {
    adoptForTest(info, googleSigned: googleSigned);
    // A new install: no connection has worked yet.
    adoptWorkedForTest(worked: false);
  }

  @override
  Future<void> refresh() async {}
}

class _IdlePlay implements PlayBilling {
  @override
  Stream<List<PlayPurchase>> get purchases => const Stream.empty();
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<PlayCatalog> products(Set<String> productIds) async =>
      PlayCatalog.empty;
  @override
  Future<bool> buy(PlayProduct product, {required String accountId}) async =>
      true;
  @override
  Future<void> complete(PlayPurchase purchase) async {}
  @override
  Future<List<PlayPurchase>> owned() async => const [];
}

class _FakeDedicated extends DedicatedState {
  @override
  Future<void> refresh({bool? viaTunnel}) async {}
}

Server _community(int n, String country) => Server(
  id: '${Server.communityIdPrefix}$n',
  name: country,
  country: country,
  city: '',
  connectionUri: 'vless://u$n@203.0.113.$n:443?security=reality#$country',
  flagEmoji: '',
);

/// The shared list, loaded.
class _Servers extends ServerState {
  _Servers(this.list);

  final List<Server> list;

  @override
  List<Server> get communityServers => list;
  @override
  bool get isLoading => false;
  @override
  bool get isLoadingCommunity => false;
  @override
  bool get communityLoadFailed => false;
  @override
  Future<void> loadServers({bool forceRefresh = false}) async {}
  @override
  Future<void> refreshServers() async {}
  @override
  int? getPingResult(String serverId) => null;
}

/// What happened to [surface]'s offer, as the events waiting to be sent
/// say.
List<Object?> _actions(BillingState billing, UpsellSurface surface) => [
  for (final e in billing.pendingUpsellEvents)
    if (e['surface'] == surface.wire) e['action'],
];

void main() {
  final card = find.byType(SettingsPremiumCard);
  final tile = find.byType(LockedServerTile);

  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => FormFactor.isTvForTest = false);

  Future<void> pump(WidgetTester tester, BillingState? billing) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ServerState>.value(
            value: _Servers([
              _community(1, 'Austria'),
              _community(2, 'Belgium'),
              _community(3, 'Canada'),
            ]),
          ),
          ChangeNotifierProvider<DedicatedState>.value(value: _FakeDedicated()),
          if (billing != null)
            ChangeNotifierProvider<BillingState>.value(value: billing),
        ],
        child: MaterialApp(
          theme: appThemeFor(null),
          localizationsDelegates: S.localizationsDelegates,
          supportedLocales: S.supportedLocales,
          locale: const Locale('en'),
          home: const ServerListScreen(),
        ),
      ),
    );
    await tester.pump();
  }

  /// Take the screen away and stop the wait before offer events are sent.
  Future<void> done(WidgetTester tester, BillingState billing) async {
    await tester.pumpWidget(const SizedBox());
    billing.dispose();
  }

  testWidgets('the Premium card leads the list, from the first open', (
    tester,
  ) async {
    final billing = _FixedBilling(_on(const {}));
    await pump(tester, billing);

    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text('Premium')),
      findsOneWidget,
    );
    expect(
      tester.getRect(card).bottom,
      lessThan(tester.getTopLeft(find.text('Austria')).dy),
    );

    await tester.tap(card);
    await tester.pumpAndSettle();
    final page = tester.widget<PremiumScreen>(find.byType(PremiumScreen));
    expect(page.source, PremiumSource.serverListCard);
    expect(page.source.wire, 'server_list_card');
    expect(UpsellSurface.serverListCard.wire, 'server_list_card');
    expect(_actions(billing, UpsellSurface.serverListCard), [
      'shown',
      'tapped',
    ]);
    await done(tester, billing);
  });

  testWidgets('the Premium locations come after the free servers, with the '
      'crown, from the first open', (tester) async {
    final billing = _FixedBilling(_on({UpsellSurface.lockedServers}));
    await pump(tester, billing);

    expect(tile, findsOneWidget);
    expect(
      find.descendant(of: tile, matching: find.text('Helsinki')),
      findsOneWidget,
    );
    final crown = tester.widget<Icon>(
      find.descendant(
        of: tile,
        matching: find.byIcon(Icons.workspace_premium_outlined),
      ),
    );
    expect(crown.color, AppDesign.brandBright);
    for (final free in ['Austria', 'Belgium', 'Canada']) {
      expect(
        tester.getTopLeft(tile).dy,
        greaterThan(tester.getTopLeft(find.text(free)).dy),
        reason: free,
      );
    }

    await tester.tap(tile);
    await tester.pumpAndSettle();
    final page = tester.widget<PremiumScreen>(find.byType(PremiumScreen));
    expect(page.source, PremiumSource.lockedServer);
    expect(page.place, 'Helsinki');
    expect(find.text('Unlock Helsinki with Premium'), findsOneWidget);
    expect(_actions(billing, UpsellSurface.lockedServers), ['shown', 'tapped']);
    await done(tester, billing);
  });

  testWidgets('the locations wait for the backend to list them', (
    tester,
  ) async {
    final billing = _FixedBilling(_on(const {}));
    await pump(tester, billing);
    expect(card, findsOneWidget);
    expect(tile, findsNothing);
    await done(tester, billing);
  });

  testWidgets('neither shows over search results', (tester) async {
    final billing = _FixedBilling(_on({UpsellSurface.lockedServers}));
    await pump(tester, billing);
    expect(card, findsOneWidget);
    expect(tile, findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Belgium');
    await tester.pump();
    expect(find.text('Belgium'), findsWidgets);
    expect(card, findsNothing);
    expect(tile, findsNothing);

    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(card, findsOneWidget);
    expect(tile, findsOneWidget);
    await done(tester, billing);
  });

  testWidgets('a card the payments offer once the rows are drawn waits for '
      'the next open, so no row moves under a tap', (tester) async {
    // The payments answer some seconds after the app starts. A card that
    // joined the top then pushed every row down, and a tap meant for one
    // server connected to the one above it.
    final billing = _FixedBilling(const BillingInfo(enabled: false));
    await pump(tester, billing);
    expect(card, findsNothing);
    final node = Focus.of(tester.element(find.text('Belgium')))..requestFocus();
    await tester.pump();
    final rows = {
      for (final name in ['Austria', 'Belgium', 'Canada'])
        name: tester.getTopLeft(find.text(name)),
    };

    billing.adoptForTest(_on({UpsellSurface.lockedServers}));
    await tester.pump();
    expect(card, findsNothing);
    for (final MapEntry(key: name, value: at) in rows.entries) {
      expect(tester.getTopLeft(find.text(name)), at, reason: name);
    }
    expect(FocusManager.instance.primaryFocus, same(node));
    // The Premium places go after the last row, which moves nothing.
    expect(tile, findsOneWidget);

    // A search and its end keep the card out too.
    await tester.enterText(find.byType(TextField), 'Belgium');
    await tester.pump();
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(card, findsNothing);

    // The next time the screen opens, the card leads the list.
    await tester.pumpWidget(const SizedBox());
    await pump(tester, billing);
    expect(card, findsOneWidget);
    expect(
      tester.getRect(card).bottom,
      lessThan(tester.getTopLeft(find.text('Austria')).dy),
    );
    await done(tester, billing);
  });

  for (final (name, info, signed) in [
    ('sales are off', const BillingInfo(enabled: false), true),
    (
      'the device has Premium',
      _on({UpsellSurface.lockedServers}, premium: const Premium(active: true)),
      true,
    ),
    (
      'only the code box is on offer',
      BillingInfo(
        enabled: true,
        rails: const Rails(codes: true),
        upsell: Upsell(
          surfaces: const {UpsellSurface.lockedServers},
          lockedServers: const [_helsinki],
        ),
      ),
      true,
    ),
    (
      'this copy cannot buy through Google Play',
      _on({UpsellSurface.lockedServers}),
      false,
    ),
  ]) {
    testWidgets('neither shows when $name', (tester) async {
      final billing = _FixedBilling(info, googleSigned: signed);
      await pump(tester, billing);
      expect(card, findsNothing);
      expect(tile, findsNothing);
      expect(find.text('Austria'), findsOneWidget);
      await done(tester, billing);
    });
  }

  testWidgets('neither shows on a TV', (tester) async {
    FormFactor.isTvForTest = true;
    final billing = _FixedBilling(_on({UpsellSurface.lockedServers}));
    await pump(tester, billing);
    expect(card, findsNothing);
    expect(tile, findsNothing);
    await done(tester, billing);
  });

  testWidgets('neither shows without payments state', (tester) async {
    await pump(tester, null);
    expect(card, findsNothing);
    expect(tile, findsNothing);
    expect(find.text('Austria'), findsOneWidget);
  });
}
