import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/api_routes.dart';
import 'package:fortiva_vpn/api/billing_service.dart';
import 'package:fortiva_vpn/core/state/billing_state.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/services/play_billing.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the backend learns about sales that nobody makes: what Google Play
/// answered when asked for the prices (PlayAnswer, once per run), and what
/// happened after a buy tap (PurchaseStep).
///
/// The events go with the offer events, under their rules: only while the
/// user shares connection diagnostics, at most BillingService.maxEvents
/// waiting, in the same batches. A code is a short name in lower snake case,
/// never Play's own words and never anything about the user.

const _device = 'DEV-1';

Map<String, Object?> _infoJson({
  bool googlePlay = true,
  bool playRestore = false,
}) => {
  'enabled': true,
  'premium': {'active': false},
  'plans': [
    {
      'code': 'unlimited_30d',
      'google': {'product_id': 'premium', 'base_plan_id': 'p30'},
    },
  ],
  'rails': {
    'google_play': googlePlay,
    'codes': true,
    'play_restore': playRestore,
  },
  'upsell': {
    'surfaces': ['limit_sheet'],
  },
};

const _grant = {
  'premium': {'active': true, 'source': 'google_play', 'auto_renewing': true},
  'quota': {
    'unlimited': true,
    'limit_bytes': 0,
    'used_bytes': 0,
    'remaining_bytes': 0,
    'blocked': false,
  },
};

/// A backend that records every request and answers [routes] by path
/// suffix, 404 otherwise. The billing answer and a confirmed purchase are
/// there from the start.
class _Backend {
  final requests = <http.Request>[];
  final Map<String, (int, Object?)> routes = {
    '/billing': (200, _infoJson()),
    '/billing/google': (200, _grant),
    '/billing/upsell-events': (204, null),
  };

  List<http.Request> to(String suffix) => [
    for (final r in requests)
      if (r.url.path.endsWith(suffix)) r,
  ];

  /// Every event the backend was sent, in order.
  List<Map<String, Object?>> get events => [
    for (final r in to('/billing/upsell-events'))
      for (final e in (jsonDecode(r.body) as Map)['events'] as List)
        (e as Map).cast<String, Object?>(),
  ];

  ApiClient get client => ApiClient.forTest(
    direct: MockClient((request) async {
      requests.add(request);
      final answer =
          [
            for (final e in routes.entries)
              if (request.url.path.endsWith(e.key)) e.value,
          ].firstOrNull ??
          (404, {'detail': 'Not Found'});
      return http.Response(
        answer.$2 == null ? '' : jsonEncode(answer.$2),
        answer.$1,
        headers: {'content-type': 'application/json'},
      );
    }),
  );
}

/// Google Play, answering as the test sets it.
class _Play implements PlayBilling {
  final controller = StreamController<List<PlayPurchase>>.broadcast();
  int calls = 0;

  /// What isAvailable() says, or an error it throws.
  bool available = true;
  Object? availableError;

  /// The prices Play has, the code of a query that failed, and an error
  /// products() throws.
  List<PlayProduct> catalog = const [
    PlayProduct(productId: 'premium', basePlanId: 'p30', price: 'EUR 4,99'),
  ];
  String? queryError;
  Object? productsError;

  /// What products() answers instead of [catalog], when set.
  PlayCatalog? answer;

  /// What buy() says, or an error it throws.
  bool opens = true;
  Object? buyError;

  /// What the Google account owns.
  List<PlayPurchase> holding = const [];

  @override
  Stream<List<PlayPurchase>> get purchases {
    calls++;
    return controller.stream;
  }

  @override
  Future<bool> isAvailable() async {
    calls++;
    final error = availableError;
    if (error != null) throw error;
    return available;
  }

  @override
  Future<PlayCatalog> products(Set<String> productIds) async {
    calls++;
    final error = productsError;
    if (error != null) throw error;
    final fixed = answer;
    if (fixed != null) return fixed;
    // A query that failed returns no products, so every id is not found,
    // as the plugin reports it.
    if (queryError != null) {
      return PlayCatalog(notFound: productIds, errorCode: queryError);
    }
    final found = [
      for (final p in catalog)
        if (productIds.contains(p.productId)) p,
    ];
    return PlayCatalog(
      products: found,
      notFound: productIds.difference({for (final p in found) p.productId}),
    );
  }

  @override
  Future<bool> buy(PlayProduct product, {required String accountId}) async {
    calls++;
    final error = buyError;
    if (error != null) throw error;
    return opens;
  }

  @override
  Future<void> complete(PlayPurchase purchase) async {}

  @override
  Future<List<PlayPurchase>> owned() async {
    calls++;
    return holding;
  }

  void deliver(List<PlayPurchase> purchases) => controller.add(purchases);
}

PlayPurchase _paid(String token) => PlayPurchase(
  productId: 'premium',
  token: token,
  status: PlayPurchaseStatus.purchased,
  needsCompleting: true,
);

final _made = <BillingState>[];

BillingState _live(
  _Backend backend, {
  PlayBilling? play,
  Future<bool> Function()? signed,
  bool Function()? sharing,
}) {
  final billing = BillingState(
    service: BillingService(client: backend.client),
    playBilling: () => play,
    googleSigned: signed ?? () async => true,
    deviceId: () async => _device,
    sharing: sharing == null ? null : () async => sharing(),
  );
  _made.add(billing);
  return billing;
}

String _line(Map<String, Object?> e) =>
    [e['surface'], e['action'], ?e['code']].join(' ');

/// The events waiting on the phone, each as "surface action" with its
/// code when it has one.
List<String> _waiting(BillingState billing) => [
  for (final e in billing.pendingUpsellEvents) _line(e),
];

/// Every event [backend] was sent and every one still waiting, in order,
/// without what Play answered at launch. A Premium screen that opens sends
/// what is waiting, so a buy tap made on it can go in that batch.
List<String> _steps(BillingState billing, _Backend backend) => [
  for (final e in [
    for (final sent in backend.events) _line(sent),
    ..._waiting(billing),
  ])
    if (!e.startsWith('${PlayAnswer.surface} ')) e,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiRelays.resetForTest();
  });

  tearDown(() {
    for (final billing in _made) {
      billing.dispose();
    }
    _made.clear();
  });

  group('what Google Play answered', () {
    test('a price for a plan on sale is play_ready, once per run', () async {
      final backend = _Backend();
      final billing = _live(backend, play: _Play());
      await billing.start();
      await billing.refresh();
      expect(_waiting(billing), ['play play_ready']);

      await billing.sendUpsellEvents();
      final sent = backend.events.single;
      expect(sent['surface'], 'play');
      expect(sent['action'], 'play_ready');
      // No code, so no key at all.
      expect(sent.containsKey('code'), isFalse);
      expect(DateTime.parse(sent['at'] as String).isUtc, isTrue);
    });

    for (final (name, setUp, want) in <(String, void Function(_Play), String)>[
      (
        'Play does not list the products',
        (p) => p.catalog = const [],
        'play play_no_price not_found',
      ),
      (
        'the query failed',
        (p) => p.queryError = 'channel_error',
        'play play_no_price channel_error',
      ),
      (
        'the query failed, as the plugin reports it',
        (p) => p.answer = GooglePlayBilling.catalogFrom(
          ProductDetailsResponse(
            productDetails: const [],
            notFoundIDs: const ['premium'],
            error: IAPError(
              source: 'google_play',
              code: 'UNAVAILABLE',
              message: 'BillingClient is unset. Try reconnecting.',
            ),
          ),
        ),
        'play play_no_price unavailable',
      ),
      (
        'Play answered the query with a billing error, as the plugin '
            'reports it',
        (p) => p.answer = GooglePlayBilling.catalogFrom(
          ProductDetailsResponse(
            productDetails: const [],
            notFoundIDs: const ['premium'],
          ),
        ),
        'play play_no_price not_found',
      ),
      (
        'Play lists another base plan only',
        (p) => p.catalog = const [
          PlayProduct(productId: 'premium', basePlanId: 'p90', price: 'X'),
        ],
        'play play_no_price',
      ),
      (
        'Play cannot sell here',
        (p) => p.available = false,
        'play play_unavailable',
      ),
      (
        'asking Play failed with a code',
        (p) => p.availableError = PlatformException(
          code: 'BILLING_UNAVAILABLE',
          message: 'Billing is not available on this device.',
        ),
        'play play_unavailable billing_unavailable',
      ),
      (
        'the price query threw',
        (p) => p.productsError = PlatformException(code: 'channel-error'),
        'play play_unavailable channel_error',
      ),
      (
        'asking Play failed with no code',
        (p) => p.availableError = Exception('Play said something long'),
        'play play_unavailable',
      ),
    ]) {
      test('$name: $want', () async {
        final play = _Play();
        setUp(play);
        final billing = _live(_Backend(), play: play);
        await billing.start();
        expect(_waiting(billing), [want]);
      });
    }

    test('a copy Google did not sign sends nothing about Play', () async {
      final play = _Play();
      final billing = _live(_Backend(), play: play, signed: () async => false);
      await billing.start();
      expect(_waiting(billing), isEmpty);
      expect(play.calls, 0);
    });

    test('nothing is noted while Play sells nothing here, as with only '
        'restores on', () async {
      final backend = _Backend()
        ..routes['/billing'] = (
          200,
          _infoJson(googlePlay: false, playRestore: true),
        );
      final billing = _live(backend, play: _Play());
      await billing.start();
      expect(_waiting(billing), isEmpty);
    });

    test('nothing is kept while the user does not share diagnostics, and a '
        'later load notes it once they do', () async {
      var share = false;
      final backend = _Backend();
      final billing = _live(backend, play: _Play(), sharing: () => share);
      await billing.start();
      expect(_waiting(billing), isEmpty);
      await billing.sendUpsellEvents();
      expect(backend.to('/billing/upsell-events'), isEmpty);

      share = true;
      billing.sharingChanged(true);
      await billing.refresh();
      await billing.refresh();
      expect(_waiting(billing), ['play play_ready']);
    });

    test('deleting the account lets the new device note it again', () async {
      final billing = _live(_Backend(), play: _Play());
      await billing.start();
      billing.reset();
      expect(_waiting(billing), isEmpty);
      await billing.refresh();
      expect(_waiting(billing), ['play play_ready']);
    });
  });

  group('after a buy tap', () {
    Future<(BillingState, _Play, _Backend)> ready({
      bool Function()? sharing,
    }) async {
      final backend = _Backend();
      final play = _Play();
      final billing = _live(backend, play: play, sharing: sharing);
      await billing.start();
      return (billing, play, backend);
    }

    test('a purchase on the Premium screen is buy_tapped, then purchased, '
        'on the surface the screen was opened from', () async {
      final (billing, play, backend) = await ready();
      billing.premiumScreenOpened(PremiumSource.limitSheet);
      expect(await billing.buyOnPlay(billing.playPlans.single), isTrue);
      play.deliver([_paid('token-1')]);
      await pumpEventQueue();

      expect(billing.premium.active, isTrue);
      expect(_steps(billing, backend), [
        'limit_sheet buy_tapped',
        'limit_sheet purchased',
      ]);
      // The purchase names its offer too, as before.
      expect(
        jsonDecode(backend.to('/billing/google').single.body)['source'],
        'limit_sheet',
      );
    });

    test('with no Premium screen open the surface is unknown', () async {
      final (billing, _, backend) = await ready();
      await billing.buyOnPlay(billing.playPlans.single);
      expect(_steps(billing, backend), ['unknown buy_tapped']);
    });

    test('a sheet that does not open is sheet_failed, with the platform\'s '
        'code when it threw one', () async {
      final (billing, play, backend) = await ready();
      billing.premiumScreenOpened(PremiumSource.settings);
      play.opens = false;
      expect(await billing.buyOnPlay(billing.playPlans.single), isFalse);
      play.buyError = PlatformException(code: 'ITEM_UNAVAILABLE');
      expect(await billing.buyOnPlay(billing.playPlans.single), isFalse);
      play.buyError = StateError('Play said: no');
      expect(await billing.buyOnPlay(billing.playPlans.single), isFalse);
      // The batch the opened screen sent may still be on its way.
      await pumpEventQueue();
      expect(_steps(billing, backend), [
        'settings buy_tapped',
        'settings sheet_failed',
        'settings buy_tapped',
        'settings sheet_failed item_unavailable',
        'settings buy_tapped',
        'settings sheet_failed',
      ]);
      expect(billing.playFlow, PlayFlow.failed);
    });

    test('closing Play\'s sheet is canceled', () async {
      final (billing, play, backend) = await ready();
      billing.premiumScreenOpened(PremiumSource.topChip);
      await billing.buyOnPlay(billing.playPlans.single);
      play.deliver([
        const PlayPurchase(
          productId: '',
          token: '',
          status: PlayPurchaseStatus.canceled,
          errorCode: 'user_canceled',
        ),
      ]);
      await pumpEventQueue();
      expect(_steps(billing, backend), [
        'top_chip buy_tapped',
        'top_chip canceled',
      ]);
      expect(billing.playFlow, PlayFlow.idle);
    });

    test(
      'a pending payment is pending, and its payment later purchased',
      () async {
        final (billing, play, backend) = await ready();
        billing.premiumScreenOpened(PremiumSource.calmCard);
        await billing.buyOnPlay(billing.playPlans.single);
        play.deliver([
          const PlayPurchase(
            productId: 'premium',
            token: 'token-p',
            status: PlayPurchaseStatus.pending,
          ),
        ]);
        await pumpEventQueue();
        play.deliver([_paid('token-p')]);
        await pumpEventQueue();
        expect(_steps(billing, backend), [
          'calm_card buy_tapped',
          'calm_card pending',
          'calm_card purchased',
        ]);
      },
    );

    test('an error from Play is play_error with its billing response, and '
        'with no code when what Play gave cannot be one', () async {
      final (billing, play, backend) = await ready();
      billing.premiumScreenOpened(PremiumSource.quotaLine);
      for (final code in ['item_unavailable', 'Item is not available']) {
        await billing.buyOnPlay(billing.playPlans.single);
        play.deliver([
          PlayPurchase(
            productId: '',
            token: '',
            status: PlayPurchaseStatus.error,
            errorCode: code,
          ),
        ]);
        await pumpEventQueue();
      }
      expect(_steps(billing, backend), [
        'quota_line buy_tapped',
        'quota_line play_error item_unavailable',
        'quota_line buy_tapped',
        'quota_line play_error',
      ]);
    });

    test(
      'a purchase the backend refuses is refused, with its reason',
      () async {
        final (billing, play, backend) = await ready();
        backend.routes['/billing/google'] = (
          422,
          {
            'detail': {'reason': 'invalid_purchase', 'message': 'No'},
          },
        );
        billing.premiumScreenOpened(PremiumSource.serverCard);
        await billing.buyOnPlay(billing.playPlans.single);
        play.deliver([_paid('token-r')]);
        await pumpEventQueue();
        expect(_steps(billing, backend), [
          'server_card buy_tapped',
          'server_card purchased',
          'server_card refused invalid_purchase',
        ]);
        expect(billing.playFlow, PlayFlow.refused);
      },
    );

    for (final (name, answer) in <(String, (int, Object?))>[
      ('the backend is busy', (503, {'detail': 'Busy'})),
      (
        'the plan is not set up on the backend yet',
        (
          422,
          {
            'detail': {'reason': 'unknown_product'},
          },
        ),
      ),
    ]) {
      test('$name: a send the phone makes again later is not refused, and '
          'nothing more is noted when it goes through', () async {
        final (billing, play, backend) = await ready();
        backend.routes['/billing/google'] = answer;
        billing.premiumScreenOpened(PremiumSource.serverCard);
        await billing.buyOnPlay(billing.playPlans.single);
        play.deliver([_paid('token-n')]);
        await pumpEventQueue();
        expect(billing.playFlow, PlayFlow.retrying);
        expect(await billing.savedPlayTokens(), ['token-n']);
        expect(_steps(billing, backend), [
          'server_card buy_tapped',
          'server_card purchased',
        ]);

        backend.routes['/billing/google'] = (200, _grant);
        billing.resumed();
        await pumpEventQueue();
        expect(billing.premium.active, isTrue);
        expect(await billing.savedPlayTokens(), isEmpty);
        expect(_steps(billing, backend), [
          'server_card buy_tapped',
          'server_card purchased',
        ]);
      });
    }

    const notActive = (
      422,
      {
        'detail': {'reason': 'not_active'},
      },
    );

    test('a purchase sent again and refused then is refused, on the surface '
        'it was bought from', () async {
      final (billing, play, backend) = await ready();
      backend.routes['/billing/google'] = (503, {'detail': 'Busy'});
      billing.premiumScreenOpened(PremiumSource.quotaCard);
      await billing.buyOnPlay(billing.playPlans.single);
      play.deliver([_paid('token-s')]);
      await pumpEventQueue();

      backend.routes['/billing/google'] = notActive;
      billing.resumed();
      await pumpEventQueue();
      expect(await billing.savedPlayTokens(), isEmpty);
      // Once: the token is forgotten with the refusal.
      billing.resumed();
      await pumpEventQueue();
      expect(_steps(billing, backend), [
        'quota_card buy_tapped',
        'quota_card purchased',
        'quota_card refused not_active',
      ]);
    });

    test('a purchase refused when the next run sends it again is refused '
        'then, on the surface it was bought from', () async {
      final (billing, play, backend) = await ready();
      backend.routes['/billing/google'] = (503, {'detail': 'Busy'});
      billing.premiumScreenOpened(PremiumSource.myServersCard);
      await billing.buyOnPlay(billing.playPlans.single);
      play.deliver([_paid('token-x')]);
      await pumpEventQueue();
      billing.dispose();
      _made.remove(billing);

      final next = _Backend()..routes['/billing/google'] = notActive;
      final again = _live(next, play: _Play());
      await again.start();
      expect(await again.savedPlayTokens(), isEmpty);
      expect(_steps(again, next), ['my_servers_card refused not_active']);
    });

    test('Play reporting the purchase again while it is sent counts it '
        'once', () async {
      final (billing, play, backend) = await ready();
      billing.premiumScreenOpened(PremiumSource.limitSheet);
      await billing.buyOnPlay(billing.playPlans.single);
      play.deliver([_paid('token-2'), _paid('token-2')]);
      await pumpEventQueue();
      expect(_steps(billing, backend), [
        'limit_sheet buy_tapped',
        'limit_sheet purchased',
      ]);
    });

    test('purchases the user did not start in the app note nothing', () async {
      final backend = _Backend()
        ..routes['/billing'] = (200, _infoJson(playRestore: true));
      // One waiting to be completed, and one the account pays for.
      final play = _Play()
        ..holding = [
          _paid('token-held'),
          const PlayPurchase(
            productId: 'premium',
            token: 'token-owned',
            status: PlayPurchaseStatus.purchased,
          ),
        ];
      final billing = _live(backend, play: play);
      await billing.start();
      // Bought outside the app while it runs, and the sheet of nobody.
      play.deliver([
        _paid('token-outside'),
        const PlayPurchase(
          productId: '',
          token: '',
          status: PlayPurchaseStatus.canceled,
        ),
      ]);
      await pumpEventQueue();
      await billing.restorePlay();
      expect(backend.to('/billing/google'), isNotEmpty);
      expect(_steps(billing, backend), isEmpty);
    });

    test('none are kept while the user does not share diagnostics, and the '
        'purchase still names its offer', () async {
      final (billing, play, backend) = await ready(sharing: () => false);
      billing.premiumScreenOpened(PremiumSource.lockedServer);
      await billing.buyOnPlay(billing.playPlans.single);
      play.deliver([_paid('token-3')]);
      await pumpEventQueue();
      expect(_waiting(billing), isEmpty);
      await billing.sendUpsellEvents();
      expect(backend.to('/billing/upsell-events'), isEmpty);
      expect(
        jsonDecode(backend.to('/billing/google').single.body)['source'],
        'locked_server',
      );
    });
  });

  group('in the batch', () {
    test('they go with the offer events, each with its code only when it '
        'has one', () async {
      final backend = _Backend();
      final play = _Play();
      final billing = _live(backend, play: play);
      await billing.start();
      billing.logUpsell(UpsellSurface.limitSheet, UpsellAction.tapped);
      billing.premiumScreenOpened(PremiumSource.limitSheet);
      // The screen opening sent what was waiting.
      await pumpEventQueue();
      play.buyError = PlatformException(code: 'SERVICE_UNAVAILABLE');
      await billing.buyOnPlay(billing.playPlans.single);
      await billing.sendUpsellEvents();

      expect(
        [
          for (final e in backend.events)
            {
              for (final k in e.keys)
                if (k != 'at') k: e[k],
            },
        ],
        [
          {'surface': 'play', 'action': 'play_ready'},
          {'surface': 'limit_sheet', 'action': 'tapped'},
          {'surface': 'limit_sheet', 'action': 'buy_tapped'},
          {
            'surface': 'limit_sheet',
            'action': 'sheet_failed',
            'code': 'service_unavailable',
          },
        ],
      );
      expect(billing.pendingUpsellEvents, isEmpty);
    });

    test('they count toward the most that may wait, newest kept', () async {
      final billing = _live(_Backend(), play: _Play());
      await billing.start();
      for (var i = 0; i < BillingService.maxEvents + 5; i++) {
        billing.logUpsell(UpsellSurface.topChip, UpsellAction.tapped);
      }
      await billing.buyOnPlay(billing.playPlans.single);
      expect(billing.pendingUpsellEvents, hasLength(BillingService.maxEvents));
      expect(_waiting(billing).last, 'unknown buy_tapped');
    });

    test('they are dropped when diagnostics are turned off', () async {
      final billing = _live(_Backend(), play: _Play());
      await billing.start();
      await billing.buyOnPlay(billing.playPlans.single);
      expect(_waiting(billing), hasLength(2));
      billing.sharingChanged(false);
      expect(_waiting(billing), isEmpty);
    });
  });

  group('codes', () {
    test('are lower snake case, 1 to 40 characters', () {
      for (final (raw, code) in <(Object?, String?)>[
        ('item_unavailable', 'item_unavailable'),
        ('itemUnavailable', 'item_unavailable'),
        ('ITEM_UNAVAILABLE', 'item_unavailable'),
        ('channel-error', 'channel_error'),
        (' not_found ', 'not_found'),
        ('error', 'error'),
        ('a' * 40, 'a' * 40),
        // Never free text.
        ('Item is not available', null),
        ('a' * 41, null),
        ('---', null),
        ('', null),
        (null, null),
        (42, null),
      ]) {
        expect(upsellCode(raw), code, reason: '$raw');
      }
    });

    test('every action name fits upsell_events.action', () {
      for (final wire in [
        for (final a in PlayAnswer.values) a.wire,
        for (final s in PurchaseStep.values) s.wire,
      ]) {
        expect(wire.length, lessThanOrEqualTo(16), reason: wire);
        expect(wire, matches(RegExp(r'^[a-z_]+$')));
      }
    });

    test('Play\'s billing responses become their names in lower snake '
        'case', () {
      final want = {
        BillingResponse.serviceTimeout: 'service_timeout',
        BillingResponse.featureNotSupported: 'feature_not_supported',
        BillingResponse.serviceDisconnected: 'service_disconnected',
        BillingResponse.ok: 'ok',
        BillingResponse.userCanceled: 'user_canceled',
        BillingResponse.serviceUnavailable: 'service_unavailable',
        BillingResponse.billingUnavailable: 'billing_unavailable',
        BillingResponse.itemUnavailable: 'item_unavailable',
        BillingResponse.developerError: 'developer_error',
        BillingResponse.error: 'error',
        BillingResponse.itemAlreadyOwned: 'item_already_owned',
        BillingResponse.itemNotOwned: 'item_not_owned',
        BillingResponse.networkError: 'network_error',
      };
      expect(want.keys.toSet(), BillingResponse.values.toSet());
      for (final MapEntry(key: response, value: code) in want.entries) {
        // As the plugin reports a failed purchase.
        final error = IAPError(
          source: 'google_play',
          code: 'purchase_error',
          message: response.toString(),
          details: 'Play\'s own words',
        );
        expect(GooglePlayBilling.responseCode(error), code);
      }
      for (final message in ['', 'Something went wrong', 'purchase_error']) {
        expect(
          GooglePlayBilling.responseCode(
            IAPError(source: 'google_play', code: 'x', message: message),
          ),
          isNull,
          reason: message,
        );
      }
      expect(GooglePlayBilling.responseCode(null), isNull);
    });

    PurchaseDetails failed(PurchaseStatus status, String message) =>
        PurchaseDetails(
            productID: '',
            verificationData: PurchaseVerificationData(
              localVerificationData: '',
              serverVerificationData: '',
              source: 'google_play',
            ),
            transactionDate: null,
            status: status,
          )
          ..error = IAPError(
            source: 'google_play',
            code: 'purchase_error',
            message: message,
          );

    test('a failed purchase carries its billing response', () {
      final error = GooglePlayBilling.purchaseOf(
        failed(PurchaseStatus.error, 'BillingResponse.itemUnavailable'),
      );
      expect(error?.status, PlayPurchaseStatus.error);
      expect(error?.errorCode, 'item_unavailable');
      final canceled = GooglePlayBilling.purchaseOf(
        failed(PurchaseStatus.canceled, 'BillingResponse.userCanceled'),
      );
      expect(canceled?.status, PlayPurchaseStatus.canceled);
      expect(canceled?.errorCode, 'user_canceled');
      // A purchase in an unknown state comes with no response.
      expect(
        GooglePlayBilling.purchaseOf(
          failed(PurchaseStatus.error, ''),
        )?.errorCode,
        isNull,
      );
    });

    test('a paid purchase carries none', () {
      final paid = GooglePlayPurchaseDetails.fromPurchase(
        const PurchaseWrapper(
          orderId: 'GPA.1',
          packageName: 'com.vpn.fortivavpn',
          purchaseTime: 0,
          purchaseToken: 'token-paid',
          signature: 'sig',
          products: ['premium'],
          isAutoRenewing: true,
          originalJson: '{}',
          isAcknowledged: false,
          purchaseState: PurchaseStateWrapper.purchased,
        ),
      ).single;
      final purchase = GooglePlayBilling.purchaseOf(paid);
      expect(purchase?.token, 'token-paid');
      expect(purchase?.errorCode, isNull);
    });

    test('a price query names the ids Play did not return and its '
        'error', () {
      final failed = GooglePlayBilling.catalogFrom(
        ProductDetailsResponse(
          productDetails: const [],
          notFoundIDs: const ['premium'],
          error: IAPError(
            source: 'google_play',
            code: 'channel-error',
            message: 'Unable to establish connection on channel.',
          ),
        ),
      );
      expect(failed.products, isEmpty);
      expect(failed.notFound, {'premium'});
      expect(failed.errorCode, 'channel_error');

      final none = GooglePlayBilling.catalogFrom(
        ProductDetailsResponse(
          productDetails: const [],
          notFoundIDs: const ['premium'],
        ),
      );
      expect(none.notFound, {'premium'});
      expect(none.errorCode, isNull);
    });

    test('an error thrown by a call to Play gives its code, never its '
        'text', () {
      expect(
        playErrorCode(
          PlatformException(code: 'BILLING_UNAVAILABLE', message: 'Long text'),
        ),
        'billing_unavailable',
      );
      expect(
        playErrorCode(
          InAppPurchaseException(
            source: 'google_play',
            code: 'restore_transactions_failed',
            message: '3, 6',
          ),
        ),
        'restore_transactions_failed',
      );
      expect(playErrorCode(PlatformException(code: 'has a space')), isNull);
      expect(playErrorCode(Exception('item_unavailable')), isNull);
      expect(playErrorCode(StateError('x')), isNull);
    });
  });
}
