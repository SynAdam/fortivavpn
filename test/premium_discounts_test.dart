import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/api_routes.dart';
import 'package:fortiva_vpn/api/billing_service.dart';
import 'package:fortiva_vpn/core/form_factor.dart';
import 'package:fortiva_vpn/core/state/billing_state.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/premium_picker.dart';
import 'package:fortiva_vpn/screens/premium_screen.dart';
import 'package:fortiva_vpn/services/play_billing.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/premium_page.dart' show premiumLanguages;

/// An offer the backend names for this device on one plan
/// (`discounts` in GET .../billing).
///
/// Google Play gives a developer-determined offer to anyone who asks for
/// it, so the Premium page shows one only while the backend names it, on
/// the plan it names, and buys it the way the backend says: as a new
/// purchase, or as a change from the subscription that runs now with the
/// backend's replacement mode. Every price, percent and length is a test
/// value, as Play would send it.

const _device = 'DEV-1';

Map<String, Object?> _plan(String code, int days, String base) => {
  'code': code,
  'days': days,
  'google': {'product_id': 'premium', 'base_plan_id': base},
};

final _plans = [
  _plan('m1', 30, 'p1'),
  _plan('m3', 90, 'p3'),
  _plan('m12', 365, 'p12'),
];

Map<String, Object?> _discount(
  String plan,
  String base, {
  String offer = 'winback-2027',
  String? mode,
  String rail = 'google_play',
  String? endsAt,
  String product = 'premium',
}) => {
  'code': 'winback-2027',
  'rail': rail,
  'plan': plan,
  'google': rail == 'google_play'
      ? {
          'product_id': product,
          'base_plan_id': base,
          'offer_id': offer,
          'replacement_mode': mode,
        }
      : null,
  'apple': rail == 'google_play' ? null : {'product_id': 'x', 'offer_id': 'y'},
  'ends_at': endsAt,
};

Map<String, Object?> _info({
  List<Map<String, Object?>> discounts = const [],
  bool subscriber = false,
  bool googlePlay = true,
  bool savings = false,
  String plan = 'm1',
  String until = '2027-01-20T10:00:00Z',
  bool autoRenewing = true,
}) => {
  'enabled': true,
  'premium': subscriber
      ? {
          'active': true,
          'until': until,
          'plan': plan,
          'source': 'google_play',
          'auto_renewing': autoRenewing,
        }
      : {'active': false},
  'plans': _plans,
  'rails': {'google_play': googlePlay, 'codes': true, 'play_restore': true},
  'savings': {'show': savings},
  'discounts': discounts,
};

/// The backend: GET .../billing answers [info], POST .../billing/google
/// gives Premium, and POST .../billing/upsell-events takes every batch.
class _Backend {
  Map<String, Object?> info = _info();
  final requests = <http.Request>[];

  int get loads => [
    for (final r in requests)
      if (r.url.path.endsWith('/billing')) r,
  ].length;

  /// The actions of the offer events that arrived, in order.
  List<String> get upsellActions => [
    for (final r in requests)
      if (r.url.path.endsWith('/billing/upsell-events'))
        for (final e in (jsonDecode(r.body) as Map)['events'] as List)
          (e as Map)['action'] as String,
  ];

  ApiClient get client => ApiClient.forTest(
    direct: MockClient((request) async {
      requests.add(request);
      final path = request.url.path;
      final Object? body;
      final int status;
      if (path.endsWith('/billing')) {
        (status, body) = (200, info);
      } else if (path.endsWith('/billing/upsell-events')) {
        (status, body) = (204, null);
      } else if (path.endsWith('/billing/google')) {
        (status, body) = (
          200,
          {
            'premium': {
              'active': true,
              'source': 'google_play',
              'plan': 'm12',
              'auto_renewing': true,
            },
          },
        );
      } else {
        (status, body) = (404, {'detail': 'Not Found'});
      }
      return http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json'},
      );
    }),
  );
}

PlayIntro _first(String price, int micros, String period, {int? savings}) =>
    PlayIntro(
      price: price,
      priceMicros: micros,
      currencyCode: 'USD',
      billingPeriod: period,
      savingsPercent: savings,
    );

PlayProduct _product(
  String base,
  String price,
  int micros,
  String period, {
  PlayIntro? intro,
  List<PlayOffer> offers = const [],
}) => PlayProduct(
  productId: 'premium',
  basePlanId: base,
  price: price,
  priceMicros: micros,
  currencyCode: 'USD',
  renews: true,
  billingPeriod: period,
  intro: intro,
  details: intro == null ? 'base-$base' : 'intro-$base',
  offers: offers,
);

PlayOffer _offer(String base, String id, String price, int micros, String p) =>
    PlayOffer(
      offerId: id,
      // floor(100 x (1 - offer / plan)) from the micros, as
      // GooglePlayBilling works it out.
      intro: _first(price, micros, p, savings: 30),
      details: 'offer-$base-$id',
    );

/// Play's answer: each plan at its own price, and on the yearly plan the
/// backend's offer at 30% off for one year.
List<PlayProduct> _catalog({PlayIntro? yearIntro}) => [
  _product('p1', r'$4.99', 4990000, 'P1M'),
  _product('p3', r'$12.99', 12990000, 'P3M'),
  _product(
    'p12',
    r'$39.99',
    39990000,
    'P1Y',
    intro: yearIntro,
    offers: [_offer('p12', 'winback-2027', r'$27.99', 27990000, 'P1Y')],
  ),
];

/// The yearly plan's second base plan, off sale, with the offer.
PlayProduct _legacy({bool offer = true, String product = 'premium'}) =>
    PlayProduct(
      productId: product,
      basePlanId: 'p12l',
      price: r'$44.99',
      priceMicros: 44990000,
      currencyCode: 'USD',
      renews: true,
      billingPeriod: 'P1Y',
      details: 'base-p12l',
      offers: [
        if (offer) _offer('p12l', 'winback-2027', r'$27.99', 27990000, 'P1Y'),
      ],
    );

const _running = PlayPurchase(
  productId: 'premium',
  token: 'running-token',
  status: PlayPurchaseStatus.purchased,
  details: 'running-details',
);

/// Google Play: [catalog] for prices, [holding] for what the account owns,
/// and every purchase sheet opened in [bought].
class _FakePlay implements PlayBilling {
  final controller = StreamController<List<PlayPurchase>>.broadcast();
  List<PlayProduct> catalog = _catalog();
  List<PlayPurchase> holding = const [];
  final bought = <PlayProduct>[];

  /// Every product id the app asked Play to price.
  final asked = <String>{};

  @override
  Stream<List<PlayPurchase>> get purchases => controller.stream;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<PlayCatalog> products(Set<String> productIds) async {
    asked.addAll(productIds);
    return PlayCatalog(
      products: [
        for (final p in catalog)
          if (productIds.contains(p.productId)) p,
      ],
    );
  }

  @override
  Future<bool> buy(PlayProduct product, {required String accountId}) async {
    bought.add(product);
    return true;
  }

  @override
  Future<void> complete(PlayPurchase purchase) async {}

  @override
  Future<List<PlayPurchase>> owned() async => holding;
}

class _FakeDedicated extends DedicatedState {
  @override
  Future<void> refresh({bool? viaTunnel}) async {}
}

BillingState _state(
  _Backend backend,
  _FakePlay play, {
  DateTime Function()? now,
}) => BillingState(
  service: BillingService(client: backend.client),
  playBilling: () => play,
  googleSigned: () async => true,
  deviceId: () async => _device,
  now: now,
);

Plan _planOf(BillingState billing, String code) =>
    billing.plans.firstWhere((p) => p.code == code);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiRelays.resetForTest();
  });

  group('what the backend names', () {
    test('only Google Play entries with an offer are read, the first per '
        'plan, and a mode this build does not know drops the entry', () {
      final info = BillingInfo.fromJson(
        _info(
          discounts: [
            _discount('m12', 'p12', mode: 'charge_full_price'),
            _discount('m12', 'p12', offer: 'later-one'),
            _discount('m3', 'p3', rail: 'app_store'),
            _discount('m1', 'p1', mode: 'some_new_mode'),
            {
              'rail': 'google_play',
              'plan': 'm3',
              'google': <String, Object?>{},
            },
          ],
        ),
      );

      expect(info.discounts, hasLength(1));
      final d = info.discounts.single;
      expect(d.plan, 'm12');
      expect(d.offerId, 'winback-2027');
      expect(d.basePlanId, 'p12');
      expect(d.replacementMode, PlayReplacementMode.chargeFullPrice);
      expect(d.changesPlan, isTrue);
    });

    test('every replacement mode the backend names is read', () {
      for (final mode in PlayReplacementMode.values) {
        final info = BillingInfo.fromJson(
          _info(discounts: [_discount('m12', 'p12', mode: mode.wire)]),
        );
        expect(info.discounts.single.replacementMode, mode);
      }
      final info = BillingInfo.fromJson(
        _info(discounts: [_discount('m12', 'p12')]),
      );
      expect(info.discounts.single.replacementMode, isNull);
    });

    test('with sales off, nothing is kept', () {
      final json = _info(discounts: [_discount('m12', 'p12')])
        ..['enabled'] = false;
      expect(BillingInfo.fromJson(json).discounts, isEmpty);
    });

    test('an older backend that sends no list reads as none', () {
      final json = _info()..remove('discounts');
      expect(BillingInfo.fromJson(json).discounts, isEmpty);
    });
  });

  group('a new purchase', () {
    test('with no discount, every plan is sold at Play\'s own price', () async {
      final play = _FakePlay();
      final billing = _state(_Backend(), play);
      await billing.start();

      final year = billing.playProductFor(_planOf(billing, 'm12'))!;
      expect(year.intro, isNull);
      expect(year.offerId, isNull);
      expect(year.details, 'base-p12');
    });

    test('the named offer is sold on the named plan only, and the sheet '
        'opens on it as a new purchase', () async {
      final backend = _Backend()
        ..info = _info(discounts: [_discount('m12', 'p12')]);
      final play = _FakePlay();
      final billing = _state(backend, play);
      await billing.start();

      final year = billing.playProductFor(_planOf(billing, 'm12'))!;
      expect(year.offerId, 'winback-2027');
      expect(year.intro!.price, r'$27.99');
      expect(year.price, r'$39.99');
      expect(billing.playProductFor(_planOf(billing, 'm3'))!.offerId, isNull);
      expect(billing.playChangePlans, isEmpty);

      expect(await billing.buyOnPlay(_planOf(billing, 'm12')), isTrue);
      expect(play.bought.single.details, 'offer-p12-winback-2027');
      expect(play.bought.single.replacing, isNull);
    });

    test('an offer Play does not give here is not shown', () async {
      final backend = _Backend()
        ..info = _info(
          discounts: [_discount('m12', 'p12', offer: 'not-on-play')],
        );
      final play = _FakePlay();
      final billing = _state(backend, play);
      await billing.start();

      final year = billing.playProductFor(_planOf(billing, 'm12'))!;
      expect(year.offerId, isNull);
      expect(year.details, 'base-p12');
    });

    test('after its end, the offer is gone', () async {
      final backend = _Backend()
        ..info = _info(
          discounts: [_discount('m12', 'p12', endsAt: '2027-02-01T00:00:00Z')],
        );
      var now = DateTime.utc(2027, 1, 31, 23);
      final billing = _state(backend, _FakePlay(), now: () => now);
      await billing.start();
      final plan = _planOf(billing, 'm12');

      expect(billing.playProductFor(plan)!.offerId, 'winback-2027');
      expect(billing.offerEndsAt(plan), DateTime.utc(2027, 2, 1));
      now = DateTime.utc(2027, 2, 1, 0, 1);
      expect(billing.playProductFor(plan)!.offerId, isNull);
    });

    test('with Google Play sales off, nothing is offered', () async {
      final backend = _Backend()
        ..info = _info(googlePlay: false, discounts: [_discount('m12', 'p12')]);
      final billing = _state(backend, _FakePlay());
      await billing.start();

      expect(billing.playDiscountFor(_planOf(billing, 'm12')), isNull);
    });

    test('the first-period offer for new subscribers stays when it costs '
        'less than the named one', () async {
      final backend = _Backend()
        ..info = _info(discounts: [_discount('m12', 'p12')]);
      final play = _FakePlay()
        ..catalog = _catalog(yearIntro: _first(r'$3.99', 3990000, 'P1Y'));
      final billing = _state(backend, play);
      await billing.start();

      final year = billing.playProductFor(_planOf(billing, 'm12'))!;
      expect(year.offerId, isNull);
      expect(year.intro!.price, r'$3.99');
      expect(year.details, 'intro-p12');
    });

    test(
      'the named offer wins over a first-period offer that costs more',
      () async {
        final backend = _Backend()
          ..info = _info(discounts: [_discount('m12', 'p12')]);
        final play = _FakePlay()
          ..catalog = _catalog(yearIntro: _first(r'$35.99', 35990000, 'P1Y'));
        final billing = _state(backend, play);
        await billing.start();

        final year = billing.playProductFor(_planOf(billing, 'm12'))!;
        expect(year.offerId, 'winback-2027');
        expect(year.intro!.price, r'$27.99');
      },
    );
  });

  group('a plan change', () {
    Future<(BillingState, _FakePlay, _Backend)> subscriber({
      String? mode = 'charge_full_price',
      List<PlayPurchase> holding = const [_running],
    }) async {
      final backend = _Backend()
        ..info = _info(
          subscriber: true,
          discounts: [_discount('m12', 'p12', mode: mode)],
        );
      final play = _FakePlay()..holding = holding;
      final billing = _state(backend, play);
      await billing.start();
      return (billing, play, backend);
    }

    test('a subscriber is offered the named plan as a change from the '
        'subscription that runs now, with the backend\'s mode', () async {
      final (billing, play, _) = await subscriber();
      final year = _planOf(billing, 'm12');

      expect(billing.playSubscribedTo(year), isTrue);
      expect(billing.playChangePlans.map((p) => p.code), ['m12']);
      expect(await billing.buyOnPlay(year), isTrue);
      final sold = play.bought.single;
      expect(sold.details, 'offer-p12-winback-2027');
      expect(sold.replacing!.purchase.token, 'running-token');
      expect(sold.replacing!.mode, PlayReplacementMode.chargeFullPrice);
    });

    test(
      'a plan with no named offer is still not sold to a subscriber',
      () async {
        final (billing, play, _) = await subscriber();

        expect(await billing.buyOnPlay(_planOf(billing, 'm3')), isFalse);
        expect(play.bought, isEmpty);
      },
    );

    test('with no subscription Play lists on this phone, the change is not '
        'offered', () async {
      final (billing, play, _) = await subscriber(holding: const []);

      expect(billing.playChangePlans, isEmpty);
      expect(
        billing.playProductFor(_planOf(billing, 'm12'))!.replacing,
        isNull,
      );
    });

    test('a change Play starts at the next renewal says so and loads the '
        'offers again', () async {
      final (billing, play, backend) = await subscriber(mode: 'deferred');
      final loads = backend.loads;

      expect(await billing.buyOnPlay(_planOf(billing, 'm12')), isTrue);
      expect(play.bought.single.replacing!.mode, PlayReplacementMode.deferred);
      play.controller.add(const [
        PlayPurchase(
          productId: '',
          token: '',
          status: PlayPurchaseStatus.accepted,
        ),
      ]);
      await pumpEventQueue();

      expect(billing.playFlow, PlayFlow.changeLater);
      expect(backend.loads, greaterThan(loads));
      expect(
        backend.requests.where((r) => r.url.path.endsWith('/google')),
        isEmpty,
      );
    });

    test('a change that goes through now is sent to the backend and loads '
        'the offers again', () async {
      final (billing, play, backend) = await subscriber();
      final loads = backend.loads;

      await billing.buyOnPlay(_planOf(billing, 'm12'));
      play.controller.add(const [
        PlayPurchase(
          productId: 'premium',
          token: 'new-token',
          status: PlayPurchaseStatus.purchased,
          needsCompleting: true,
        ),
      ]);
      await pumpEventQueue();

      final sent = [
        for (final r in backend.requests)
          if (r.url.path.endsWith('/billing/google')) jsonDecode(r.body),
      ];
      expect(sent, hasLength(1));
      expect(sent.single['purchase_token'], 'new-token');
      expect(sent.single['plan'], 'm12');
      expect(sent.single['base_plan_id'], 'p12');
      expect(billing.playFlow, PlayFlow.done);
      expect(backend.loads, greaterThan(loads));
    });

    test('a change Play starts at the next renewal is not offered again, '
        'also after a restart, until the renewal', () async {
      final now = DateTime.utc(2027, 1, 2);
      final backend = _Backend()
        ..info = _info(
          subscriber: true,
          discounts: [_discount('m12', 'p12', mode: 'deferred')],
        );
      final play = _FakePlay()..holding = const [_running];
      final billing = _state(backend, play, now: () => now);
      await billing.start();
      expect(billing.playChangeWaiting, isNull);

      expect(await billing.buyOnPlay(_planOf(billing, 'm12')), isTrue);
      play.controller.add(const [
        PlayPurchase(
          productId: '',
          token: '',
          status: PlayPurchaseStatus.accepted,
        ),
      ]);
      await pumpEventQueue();

      // The backend still names the offer, and Play still lists the old
      // subscription: the phone keeps the change itself.
      expect(billing.playFlow, PlayFlow.changeLater);
      expect(billing.playChangeWaiting, 'm12');
      expect(billing.playChangePlans, isEmpty);
      expect(await billing.buyOnPlay(_planOf(billing, 'm12')), isFalse);
      expect(play.bought, hasLength(1));

      // The app is closed and opened again.
      final again = _state(backend, play, now: () => now);
      await again.start();
      expect(again.playFlow, PlayFlow.idle);
      expect(again.playChangeWaiting, 'm12');
      expect(again.playChangePlans, isEmpty);
      expect(await again.buyOnPlay(_planOf(again, 'm12')), isFalse);
      expect(play.bought, hasLength(1));

      // The renewal: Premium is on the new plan, and nothing waits.
      backend.info = _info(
        subscriber: true,
        plan: 'm12',
        until: '2028-01-20T10:00:00Z',
      );
      await again.refresh();
      expect(again.playChangeWaiting, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('billing_play_change_waiting'), isNull);
    });

    /// A monthly Play subscriber, until 2027-01-20, who took the deferred
    /// change to the yearly plan at [now].
    Future<(BillingState, _FakePlay, _Backend)> tookChange(
      DateTime Function() now,
    ) async {
      final backend = _Backend()
        ..info = _info(
          subscriber: true,
          discounts: [_discount('m12', 'p12', mode: 'deferred')],
        );
      final play = _FakePlay()..holding = const [_running];
      final billing = _state(backend, play, now: now);
      await billing.start();
      await billing.buyOnPlay(_planOf(billing, 'm12'));
      play.controller.add(const [
        PlayPurchase(
          productId: '',
          token: '',
          status: PlayPurchaseStatus.accepted,
        ),
      ]);
      await pumpEventQueue();
      expect(billing.playChangeWaiting, 'm12');
      return (billing, play, backend);
    }

    test('a waiting change is forgotten when the old plan renews instead, '
        'and the offer shows again', () async {
      var now = DateTime.utc(2027, 1, 2);
      final (billing, _, backend) = await tookChange(() => now);

      // The person took the change back in Google Play, and the monthly
      // plan renewed at its end.
      now = DateTime.utc(2027, 1, 21);
      backend.info = _info(
        subscriber: true,
        until: '2027-02-20T10:00:00Z',
        discounts: [_discount('m12', 'p12', mode: 'deferred')],
      );
      await billing.refresh();

      expect(billing.playChangeWaiting, isNull);
      expect(billing.playChangePlans.map((p) => p.code), ['m12']);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('billing_play_change_waiting'), isNull);
    });

    // Premium's end is the end of every license in a row, so it moves
    // without a renewal: an invite reward puts Play's renewal off, or a
    // key adds time after the Play subscription. The change still waits
    // until the end Premium had when it was taken. That end is Play's
    // renewal only when no license followed the subscription then.
    for (final (why, until) in [
      ('the renewal is put off by days', '2027-01-27T10:00:00Z'),
      ('a key adds time after the subscription', '2027-03-20T10:00:00Z'),
    ]) {
      test('a waiting change still waits when Premium\'s end moves before '
          'the renewal: $why', () async {
        final now = DateTime.utc(2027, 1, 2);
        final (billing, play, backend) = await tookChange(() => now);

        backend.info = _info(
          subscriber: true,
          until: until,
          discounts: [_discount('m12', 'p12', mode: 'deferred')],
        );
        await billing.refresh();

        expect(billing.playChangeWaiting, 'm12');
        expect(billing.playChangePlans, isEmpty);
        expect(await billing.buyOnPlay(_planOf(billing, 'm12')), isFalse);
        expect(play.bought, hasLength(1));
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('billing_play_change_waiting'), isNotNull);

        // Also after a restart.
        final again = _state(backend, play, now: () => now);
        await again.start();
        expect(again.playChangeWaiting, 'm12');
        expect(again.playChangePlans, isEmpty);
      });
    }

    test('while Google Play does not renew, a waiting change is not said '
        'and the plans show again, and it waits again once renewal is back '
        'on', () async {
      final now = DateTime.utc(2027, 1, 2);
      final (billing, _, backend) = await tookChange(() => now);

      // The person turned renewal off in Google Play.
      backend.info = _info(
        subscriber: true,
        autoRenewing: false,
        discounts: [_discount('m12', 'p12', mode: 'deferred')],
      );
      await billing.refresh();
      expect(billing.premium.autoRenewing, isFalse);
      expect(billing.playChangeWaiting, isNull);
      expect(billing.playChangePlans.map((p) => p.code), ['m12']);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('billing_play_change_waiting'), isNotNull);

      // And on again, before the renewal.
      backend.info = _info(
        subscriber: true,
        discounts: [_discount('m12', 'p12', mode: 'deferred')],
      );
      await billing.refresh();
      expect(billing.playChangeWaiting, 'm12');
      expect(billing.playChangePlans, isEmpty);
    });

    test(
      'Play\'s answer with no purchase is ignored outside a plan change',
      () async {
        final backend = _Backend();
        final play = _FakePlay();
        final billing = _state(backend, play);
        await billing.start();

        await billing.buyOnPlay(_planOf(billing, 'm1'));
        play.controller.add(const [
          PlayPurchase(
            productId: '',
            token: '',
            status: PlayPurchaseStatus.accepted,
          ),
        ]);
        await pumpEventQueue();

        expect(billing.playFlow, PlayFlow.buying);
      },
    );
  });

  // The backend may name a plan that is off sale in a discount, such as a
  // second base plan made to carry an offer. It is not in `plans`, and the
  // backend still takes a purchase of it.
  group('a plan that is off sale', () {
    Plan playPlan(BillingState billing, String code) =>
        billing.playPlans.firstWhere((p) => p.code == code);

    test('is sold with the offer a discount names on it', () async {
      final backend = _Backend()
        ..info = _info(discounts: [_discount('m12_legacy', 'p12l')]);
      final play = _FakePlay()..catalog = [..._catalog(), _legacy()];
      final billing = _state(backend, play);
      await billing.start();

      expect(billing.plans.map((p) => p.code), ['m1', 'm3', 'm12']);
      expect(billing.playPlans.map((p) => p.code), [
        'm1',
        'm3',
        'm12',
        'm12_legacy',
      ]);
      final plan = playPlan(billing, 'm12_legacy');
      final product = billing.playProductFor(plan)!;
      expect(product.offerId, 'winback-2027');
      expect(product.intro!.price, r'$27.99');

      expect(await billing.buyOnPlay(plan), isTrue);
      expect(play.bought.single.details, 'offer-p12l-winback-2027');
      play.controller.add(const [
        PlayPurchase(
          productId: 'premium',
          token: 'new-token',
          status: PlayPurchaseStatus.purchased,
        ),
      ]);
      await pumpEventQueue();
      final sent = [
        for (final r in backend.requests)
          if (r.url.path.endsWith('/billing/google')) jsonDecode(r.body),
      ];
      expect(sent.single['plan'], 'm12_legacy');
      expect(sent.single['base_plan_id'], 'p12l');
    });

    test('is offered to a subscriber as a change', () async {
      final backend = _Backend()
        ..info = _info(
          subscriber: true,
          discounts: [_discount('m12_legacy', 'p12l', mode: 'deferred')],
        );
      final play = _FakePlay()
        ..catalog = [..._catalog(), _legacy()]
        ..holding = const [_running];
      final billing = _state(backend, play);
      await billing.start();

      expect(billing.playChangePlans.map((p) => p.code), ['m12_legacy']);
      expect(await billing.buyOnPlay(playPlan(billing, 'm12_legacy')), isTrue);
      final sold = play.bought.single;
      expect(sold.details, 'offer-p12l-winback-2027');
      expect(sold.replacing!.purchase.token, 'running-token');
      expect(sold.replacing!.mode, PlayReplacementMode.deferred);
    });

    test('is never sold at its own price: not when Play does not give the '
        'offer, after the discount\'s end, or as a change with no running '
        'subscription', () async {
      Future<BillingState> load(
        Map<String, Object?> discount, {
        bool offer = true,
        bool subscriber = false,
        DateTime Function()? now,
      }) async {
        final backend = _Backend()
          ..info = _info(subscriber: subscriber, discounts: [discount]);
        final play = _FakePlay()
          ..catalog = [..._catalog(), _legacy(offer: offer)];
        final billing = _state(backend, play, now: now);
        await billing.start();
        return billing;
      }

      final noOffer = await load(_discount('m12_legacy', 'p12l'), offer: false);
      final ended = await load(
        _discount('m12_legacy', 'p12l', endsAt: '2027-02-01T00:00:00Z'),
        now: () => DateTime.utc(2027, 2, 2),
      );
      final noRunning = await load(
        _discount('m12_legacy', 'p12l', mode: 'deferred'),
        subscriber: true,
      );
      for (final billing in [noOffer, ended, noRunning]) {
        expect(billing.playPlans.map((p) => p.code), ['m1', 'm3', 'm12']);
        expect(billing.playChangePlans, isEmpty);
        final plan = billing.plans.first;
        expect(billing.playProductFor(plan), isNotNull);
      }
      expect(
        await noOffer.buyOnPlay(
          const Plan(
            code: 'm12_legacy',
            google: PlayProductRef(productId: 'premium', basePlanId: 'p12l'),
          ),
        ),
        isFalse,
      );
    });

    test(
      'Play is asked for its product when no plan on sale names it',
      () async {
        final backend = _Backend()
          ..info = _info(
            discounts: [
              _discount('m12_legacy', 'p12l', product: 'premium_legacy'),
            ],
          );
        final play = _FakePlay()
          ..catalog = [..._catalog(), _legacy(product: 'premium_legacy')];
        final billing = _state(backend, play);
        await billing.start();

        expect(play.asked, {'premium', 'premium_legacy'});
        expect(
          billing.playProductFor(playPlan(billing, 'm12_legacy'))!.offerId,
          'winback-2027',
        );
      },
    );
  });

  group('GooglePlayBilling', () {
    PricingPhaseWrapper phase(
      int micros,
      String period, {
      RecurrenceMode mode = RecurrenceMode.infiniteRecurring,
      int cycles = 0,
    }) => PricingPhaseWrapper(
      billingCycleCount: cycles,
      billingPeriod: period,
      formattedPrice: 'USD ${(micros / 1000000).toStringAsFixed(2)}',
      priceAmountMicros: micros,
      priceCurrencyCode: 'USD',
      recurrenceMode: mode,
    );

    List<GooglePlayProductDetails> answer() =>
        GooglePlayProductDetails.fromProductDetails(
          ProductDetailsWrapper(
            description: 'Premium',
            name: 'Premium',
            productId: 'premium',
            productType: ProductType.subs,
            title: 'Premium',
            subscriptionOfferDetails: [
              SubscriptionOfferDetailsWrapper(
                basePlanId: 'p12',
                offerTags: const [],
                offerIdToken: 'token-base',
                pricingPhases: [phase(39990000, 'P1Y')],
              ),
              SubscriptionOfferDetailsWrapper(
                basePlanId: 'p12',
                offerId: 'winback-2027',
                offerTags: const ['discount'],
                offerIdToken: 'token-winback',
                pricingPhases: [
                  phase(
                    27990000,
                    'P1Y',
                    mode: RecurrenceMode.finiteRecurring,
                    cycles: 1,
                  ),
                  phase(39990000, 'P1Y'),
                ],
              ),
            ],
          ),
        );

    test('an offer without the in-app tag is kept by its id, never as the '
        'first-period offer everyone sees', () {
      final products = GooglePlayBilling.productsFrom(answer());

      expect(products, hasLength(1));
      final year = products.single;
      expect(year.intro, isNull);
      final offer = year.offer('winback-2027')!;
      expect(offer.intro.price, 'USD 27.99');
      expect(offer.intro.savingsPercent, 30);
      final details = offer.details! as GooglePlayProductDetails;
      expect(details.offerToken, 'token-winback');
      expect(year.offer('other'), isNull);
    });

    test('each mode maps to Play\'s own', () {
      expect(
        {
          for (final m in PlayReplacementMode.values)
            m: GooglePlayBilling.replacementModeOf(m),
        },
        {
          PlayReplacementMode.withTimeProration:
              ReplacementMode.withTimeProration,
          PlayReplacementMode.chargeProratedPrice:
              ReplacementMode.chargeProratedPrice,
          PlayReplacementMode.withoutProration:
              ReplacementMode.withoutProration,
          PlayReplacementMode.chargeFullPrice: ReplacementMode.chargeFullPrice,
          PlayReplacementMode.deferred: ReplacementMode.deferred,
        },
      );
    });

    test('Play\'s answer with no purchase in it reads as accepted, and a '
        'paid purchase with no token is still dropped', () {
      PurchaseDetails details(String product, String token) => PurchaseDetails(
        purchaseID: '',
        productID: product,
        status: PurchaseStatus.purchased,
        transactionDate: null,
        verificationData: PurchaseVerificationData(
          localVerificationData: '',
          serverVerificationData: token,
          source: 'google_play',
        ),
      );

      expect(
        GooglePlayBilling.purchaseOf(details('', ''))!.status,
        PlayPurchaseStatus.accepted,
      );
      expect(GooglePlayBilling.purchaseOf(details('premium', '')), isNull);
      expect(
        GooglePlayBilling.purchaseOf(details('premium', 'tok'))!.status,
        PlayPurchaseStatus.purchased,
      );
    });
  });

  group('the Premium page', () {
    Widget app(BillingState billing, {String locale = 'en'}) => MultiProvider(
      providers: [
        ChangeNotifierProvider<BillingState>.value(value: billing),
        ChangeNotifierProvider<DedicatedState>.value(value: _FakeDedicated()),
      ],
      child: MaterialApp(
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        locale: Locale(locale),
        home: const PremiumScreen(),
      ),
    );

    void tall(WidgetTester tester) {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    testWidgets('a subscriber with no offer sees the current plan and how '
        'to manage it, and nothing to buy', (tester) async {
      tall(tester);
      final backend = _Backend()..info = _info(subscriber: true);
      final billing = _state(backend, _FakePlay()..holding = const [_running]);
      await tester.runAsync(billing.start);
      await tester.pumpWidget(app(billing));
      await tester.runAsync(() => pumpEventQueue());
      await tester.pump();

      expect(find.byKey(PremiumScreen.currentPlanKey), findsOneWidget);
      expect(find.text('Change your plan'), findsNothing);
      expect(find.byKey(PremiumBuyButton.buttonKey), findsNothing);
      expect(
        find.textContaining('You already have a Google Play subscription.'),
        findsOneWidget,
      );
    });

    // A subscriber who bought the off-sale plan with its offer: the card
    // names that plan while the discount names it, and no plan once the
    // discount is gone. It never names the first plan of the same product.
    for (final named in [true, false]) {
      testWidgets('a subscriber on a plan that is off sale is never shown '
          'another plan of the product as the current one '
          '(${named ? 'discount still named' : 'discount gone'})', (
        tester,
      ) async {
        tall(tester);
        final backend = _Backend()
          ..info = _info(
            subscriber: true,
            plan: 'm12_legacy',
            until: '2027-12-20T10:00:00Z',
            discounts: [if (named) _discount('m12_legacy', 'p12l')],
          );
        final play = _FakePlay()
          ..catalog = [..._catalog(), _legacy()]
          ..holding = const [_running];
        final billing = _state(backend, play);
        await tester.runAsync(billing.start);
        await tester.pumpWidget(app(billing));
        await tester.runAsync(() => pumpEventQueue());
        await tester.pump();

        expect(billing.currentPlayPlan?.code, named ? 'm12_legacy' : isNull);
        final card = find.byKey(PremiumScreen.currentPlanKey);
        expect(card, findsOneWidget);
        Finder inCard(String text) =>
            find.descendant(of: card, matching: find.text(text));
        expect(inCard('1 month'), findsNothing);
        expect(
          inCard('Billed every month. Renews automatically until you cancel.'),
          findsNothing,
        );
        if (named) {
          expect(inCard('12 months'), findsOneWidget);
          expect(
            inCard('Billed every year. Renews automatically until you cancel.'),
            findsOneWidget,
          );
        } else {
          expect(inCard('Unlimited data'), findsOneWidget);
        }
        expect(inCard('Current plan'), findsOneWidget);
      });
    }

    testWidgets('a subscriber sees the named plan with its offer under the '
        'current plan, and Buy changes the plan', (tester) async {
      tall(tester);
      final backend = _Backend()
        ..info = _info(
          subscriber: true,
          savings: true,
          discounts: [_discount('m12', 'p12', mode: 'charge_full_price')],
        );
      final play = _FakePlay()..holding = const [_running];
      final billing = _state(backend, play);
      await tester.runAsync(billing.start);
      await tester.pumpWidget(app(billing));
      await tester.runAsync(() => pumpEventQueue());
      await tester.pump();

      expect(find.byKey(PremiumScreen.currentPlanKey), findsOneWidget);
      expect(find.text('Change your plan'), findsOneWidget);
      expect(
        find.text(
          'Google Play changes your subscription to the plan you pick. It '
          'shows the price and when it starts before you confirm.',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('You already have a Google Play subscription.'),
        findsNothing,
      );
      // Only the plan the backend named: one chip, at the offer's price,
      // with the percent while the savings switch is on.
      expect(find.byKey(PremiumTermChipKeys.count), findsOneWidget);
      expect(find.textContaining(r'$27.99'), findsWidgets);
      expect(find.textContaining('30%'), findsWidgets);

      await tester.tap(find.byKey(PremiumBuyButton.buttonKey));
      await tester.runAsync(() => pumpEventQueue());
      await tester.pump();

      final sold = play.bought.single;
      expect(sold.offerId, 'winback-2027');
      expect(sold.replacing!.purchase.token, 'running-token');

      // The tap waits in the queue of offer events, as any buy tap does,
      // and goes out with the next batch.
      await tester.pump(billing.upsellSendEvery);
      await tester.runAsync(() => pumpEventQueue());
      expect(backend.upsellActions, contains('buy_tapped'));
    });

    testWidgets('on a TV, the current plan and the plan change share the '
        'two columns', (tester) async {
      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      FormFactor.isTvForTest = true;
      addTearDown(() => FormFactor.isTvForTest = false);
      final backend = _Backend()
        ..info = _info(
          subscriber: true,
          discounts: [_discount('m12', 'p12', mode: 'charge_full_price')],
        );
      final play = _FakePlay()..holding = const [_running];
      final billing = _state(backend, play);
      await tester.runAsync(billing.start);
      await tester.pumpWidget(app(billing));
      await tester.runAsync(() => pumpEventQueue());
      await tester.pump();

      expect(find.byKey(PremiumScreen.currentPlanKey), findsOneWidget);
      expect(find.text('Change your plan'), findsOneWidget);
      expect(find.byType(PremiumTermChips), findsOneWidget);
      expect(find.byKey(PremiumBuyButton.buttonKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('after a restart, a change that waits for the renewal says '
        'so in place of the plans', (tester) async {
      tall(tester);
      SharedPreferences.setMockInitialValues({
        'billing_play_change_waiting': jsonEncode({
          'plan': 'm12',
          'from': 'm1',
          'until': '2027-01-20T10:00:00Z',
        }),
      });
      final backend = _Backend()
        ..info = _info(
          subscriber: true,
          discounts: [_discount('m12', 'p12', mode: 'deferred')],
        );
      final play = _FakePlay()..holding = const [_running];
      final billing = _state(
        backend,
        play,
        now: () => DateTime.utc(2027, 1, 2),
      );
      await tester.runAsync(billing.start);
      await tester.pumpWidget(app(billing));
      await tester.runAsync(() => pumpEventQueue());
      await tester.pump();

      expect(find.byKey(PremiumScreen.currentPlanKey), findsOneWidget);
      expect(
        find.text('Your new plan starts when your current one renews.'),
        findsOneWidget,
      );
      expect(find.text('Change your plan'), findsNothing);
      expect(find.byKey(PremiumBuyButton.buttonKey), findsNothing);
      expect(
        find.textContaining('You already have a Google Play subscription.'),
        findsOneWidget,
      );
    });

    testWidgets('after a restart, a waiting change is not said while Google '
        'Play does not renew, and the plan change shows', (tester) async {
      tall(tester);
      SharedPreferences.setMockInitialValues({
        'billing_play_change_waiting': jsonEncode({
          'plan': 'm12',
          'from': 'm1',
          'until': '2027-01-20T10:00:00Z',
        }),
      });
      final backend = _Backend()
        ..info = _info(
          subscriber: true,
          autoRenewing: false,
          discounts: [_discount('m12', 'p12', mode: 'deferred')],
        );
      final play = _FakePlay()..holding = const [_running];
      final billing = _state(
        backend,
        play,
        now: () => DateTime.utc(2027, 1, 2),
      );
      await tester.runAsync(billing.start);
      await tester.pumpWidget(app(billing));
      await tester.runAsync(() => pumpEventQueue());
      await tester.pump();

      expect(find.byKey(PremiumScreen.currentPlanKey), findsOneWidget);
      expect(
        find.text('Your new plan starts when your current one renews.'),
        findsNothing,
      );
      expect(find.text('Change your plan'), findsOneWidget);
      expect(find.byKey(PremiumBuyButton.buttonKey), findsOneWidget);
    });

    testWidgets('the new words are in every language of the app', (
      tester,
    ) async {
      final english = await S.delegate.load(const Locale('en'));
      for (final code in premiumLanguages) {
        final l10n = await S.delegate.load(Locale(code));
        final words = [
          l10n.premiumChangeTitle,
          l10n.premiumChangeNote,
          l10n.premiumPlayChangeLater,
          l10n.premiumPlayChangeWaiting,
        ];
        expect(words.every((w) => w.trim().isNotEmpty), isTrue, reason: code);
        if (code != 'en') {
          expect(words[0], isNot(english.premiumChangeTitle), reason: code);
          expect(words[1], isNot(english.premiumChangeNote), reason: code);
          expect(words[2], isNot(english.premiumPlayChangeLater), reason: code);
          expect(
            words[3],
            isNot(english.premiumPlayChangeWaiting),
            reason: code,
          );
        }
        // The page names no number of its own in them.
        expect(words.join().contains(RegExp(r'[0-9]')), isFalse, reason: code);
      }
    });
  });
}
