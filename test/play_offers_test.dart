import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/services/play_billing.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';

/// Google Play's subscription offers, as GooglePlayBilling reads them.
///
/// Play sends a subscription once per base plan and once per offer this
/// user may have. The app keeps one product per base plan. An offer that
/// carries the tag `in-app` and gives a first price below the plan's own
/// becomes the plan's intro, and the purchase goes through the offer, so
/// Play charges its first price. Play decides who gets an offer and in
/// which countries; the team turns it on and off in Play Console.

PricingPhaseWrapper _phase(
  int micros,
  String period, {
  RecurrenceMode mode = RecurrenceMode.infiniteRecurring,
  int cycles = 0,
  String currency = 'EUR',
}) => PricingPhaseWrapper(
  billingCycleCount: cycles,
  billingPeriod: period,
  formattedPrice: 'EUR ${(micros / 1000000).toStringAsFixed(2)}',
  priceAmountMicros: micros,
  priceCurrencyCode: currency,
  recurrenceMode: mode,
);

const _monthly = 4990000;
const _yearly = 29990000;

SubscriptionOfferDetailsWrapper _base(String id, int micros, String period) =>
    SubscriptionOfferDetailsWrapper(
      basePlanId: id,
      offerTags: const [],
      offerIdToken: 'token-$id',
      pricingPhases: [_phase(micros, period)],
    );

/// An offer on the monthly plan: [first] for [cycles] periods of [period],
/// then the plan's own price.
SubscriptionOfferDetailsWrapper _offer(
  String id,
  int first, {
  String period = 'P1M',
  int cycles = 1,
  List<String> tags = const [PlayIntro.appTag],
  String basePlan = 'monthly',
  int plan = _monthly,
  String planPeriod = 'P1M',
  RecurrenceMode mode = RecurrenceMode.finiteRecurring,
  String currency = 'EUR',
}) => SubscriptionOfferDetailsWrapper(
  basePlanId: basePlan,
  offerId: id,
  offerTags: tags,
  offerIdToken: 'token-$id',
  pricingPhases: [
    _phase(first, period, mode: mode, cycles: cycles, currency: currency),
    _phase(plan, planPeriod),
  ],
);

/// Play's answer for one subscription with these base plans and offers,
/// as the plugin hands it over: one entry per base plan or offer.
List<GooglePlayProductDetails> _play(
  List<SubscriptionOfferDetailsWrapper> offers,
) => GooglePlayProductDetails.fromProductDetails(
  ProductDetailsWrapper(
    description: 'Premium',
    name: 'Premium',
    productId: 'premium',
    productType: ProductType.subs,
    subscriptionOfferDetails: offers,
    title: 'Premium',
  ),
);

/// The offer [product] buys through, or null for the base plan itself.
String? _boughtThrough(PlayProduct product) {
  final details = product.details! as GooglePlayProductDetails;
  return details
      .productDetails
      .subscriptionOfferDetails![details.subscriptionIndex!]
      .offerId;
}

void main() {
  test('a plan with no offer is sold at its own price', () {
    final products = GooglePlayBilling.productsFrom(
      _play([
        _base('monthly', _monthly, 'P1M'),
        _base('yearly', _yearly, 'P1Y'),
      ]),
    );

    expect(products.map((p) => p.basePlanId), ['monthly', 'yearly']);
    expect(products.first.price, 'EUR 4.99');
    expect(products.first.renews, isTrue);
    expect(products.first.billingPeriod, 'P1M');
    expect(products.first.intro, isNull);
    expect(_boughtThrough(products.first), isNull);
    // Play's micros and currency, for the sums the Premium screen makes.
    expect(products.first.priceMicros, _monthly);
    expect(products.first.currencyCode, 'EUR');
    expect(products.last.priceMicros, _yearly);
  });

  test('an offer tagged in-app becomes the plan\'s intro, and the purchase '
      'goes through it', () {
    final products = GooglePlayBilling.productsFrom(
      _play([
        _base('monthly', _monthly, 'P1M'),
        _offer('ramadan', 990000),
        _base('yearly', _yearly, 'P1Y'),
      ]),
    );

    expect(products, hasLength(2));
    final monthly = products.first;
    expect(monthly.basePlanId, 'monthly');
    // The plan's own price stays the plan's.
    expect(monthly.price, 'EUR 4.99');
    expect(monthly.billingPeriod, 'P1M');
    expect(monthly.intro!.price, 'EUR 0.99');
    expect(monthly.intro!.free, isFalse);
    expect(monthly.intro!.length!.count, 1);
    expect(monthly.intro!.length!.unit, PlayPeriodUnit.month);
    // Worked out from Play's micros; the page shows it only while the
    // backend's savings switch is on.
    expect(monthly.intro!.savingsPercent, 80);
    expect(monthly.intro!.priceMicros, 990000);
    expect(monthly.intro!.currencyCode, 'EUR');
    expect(monthly.priceMicros, _monthly);
    expect(_boughtThrough(monthly), 'ramadan');
    // The offer is on the monthly plan only.
    expect(products.last.intro, isNull);
    expect(_boughtThrough(products.last), isNull);
  });

  test('an offer without the tag is not shown or used', () {
    final products = GooglePlayBilling.productsFrom(
      _play([
        _base('monthly', _monthly, 'P1M'),
        _offer('winback', 990000, tags: const ['winback']),
      ]),
    );

    expect(products.single.intro, isNull);
    expect(_boughtThrough(products.single), isNull);
  });

  test('a free trial counts its days', () {
    final products = GooglePlayBilling.productsFrom(
      _play([
        _base('monthly', _monthly, 'P1M'),
        _offer('trial', 0, period: 'P1W'),
      ]),
    );

    final intro = products.single.intro!;
    expect(intro.free, isTrue);
    expect(intro.length!.count, 1);
    expect(intro.length!.unit, PlayPeriodUnit.week);
    expect(intro.savingsPercent, isNull);
  });

  test('several periods at the first price add up', () {
    final intro = GooglePlayBilling.productsFrom(
      _play([
        _base('monthly', _monthly, 'P1M'),
        _offer('three', 1990000, cycles: 3),
      ]),
    ).single.intro!;

    expect(intro.length!.count, 3);
    expect(intro.length!.unit, PlayPeriodUnit.month);
  });

  test('the saving is worked out for every offer the app keeps, from '
      'Play\'s micros, rounded down, with no show-savings tag', () {
    // The live offers carry only the in-app tag. Whether the page shows the
    // percent is the backend's savings switch alone.
    final intro = GooglePlayBilling.productsFrom(
      _play([_base('monthly', _monthly, 'P1M'), _offer('sale', 990000)]),
    ).single.intro!;

    // 0.99 of 4.99 is 80.16% off.
    expect(intro.savingsPercent, 80);
  });

  test('a saving under 1% is no saving', () {
    final intro = GooglePlayBilling.productsFrom(
      _play([
        _base('monthly', _monthly, 'P1M'),
        _offer('cent', _monthly - 10000),
      ]),
    ).single.intro!;

    expect(intro.savingsPercent, isNull);
  });

  test('no saving for a first price that bills by another period', () {
    final intro = GooglePlayBilling.productsFrom(
      _play([
        _base('monthly', _monthly, 'P1M'),
        _offer(
          'quarter',
          4990000,
          period: 'P3M',
          mode: RecurrenceMode.nonRecurring,
        ),
      ]),
    ).single.intro!;

    expect(intro.savingsPercent, isNull);
    expect(intro.length!.count, 3);
    expect(intro.cycles, 1);
  });

  test('of two offers, the one with the lower first price is kept', () {
    final products = GooglePlayBilling.productsFrom(
      _play([
        _base('monthly', _monthly, 'P1M'),
        _offer('half', 2490000),
        _offer('fifth', 990000),
        _offer('third', 1490000),
      ]),
    );

    expect(products.single.intro!.price, 'EUR 0.99');
    expect(_boughtThrough(products.single), 'fifth');
  });

  test('an offer is left out when it is not a cheaper start to the plan', () {
    PlayIntro? introWith(SubscriptionOfferDetailsWrapper offer) =>
        GooglePlayBilling.productsFrom(
          _play([_base('monthly', _monthly, 'P1M'), offer]),
        ).single.intro;

    // Costs the same as the plan, or more.
    expect(introWith(_offer('same', _monthly)), isNull);
    expect(introWith(_offer('more', 5990000)), isNull);
    // A first price that never ends is another price, not a start.
    expect(
      introWith(
        _offer('forever', 990000, mode: RecurrenceMode.infiniteRecurring),
      ),
      isNull,
    );
    // Another currency than the plan's.
    expect(introWith(_offer('usd', 990000, currency: 'USD')), isNull);
    // A period Play's answer does not say in a form the app reads.
    expect(introWith(_offer('odd', 990000, period: 'P1M2D')), isNull);
    // Followed by something other than the plan's own price.
    expect(introWith(_offer('after', 990000, plan: 3990000)), isNull);
  });

  test('an offer with three phases is left out', () {
    final products = GooglePlayBilling.productsFrom(
      _play([
        _base('monthly', _monthly, 'P1M'),
        SubscriptionOfferDetailsWrapper(
          basePlanId: 'monthly',
          offerId: 'trial-then-half',
          offerTags: const [PlayIntro.appTag],
          offerIdToken: 'token-trial-then-half',
          pricingPhases: [
            _phase(0, 'P1W', mode: RecurrenceMode.finiteRecurring, cycles: 1),
            _phase(
              2490000,
              'P1M',
              mode: RecurrenceMode.finiteRecurring,
              cycles: 1,
            ),
            _phase(_monthly, 'P1M'),
          ],
        ),
      ]),
    );

    expect(products.single.intro, isNull);
    expect(_boughtThrough(products.single), isNull);
  });

  test('an offer whose base plan Play left out is dropped', () {
    final products = GooglePlayBilling.productsFrom(
      _play([_offer('alone', 990000), _base('yearly', _yearly, 'P1Y')]),
    );

    expect(products.single.basePlanId, 'yearly');
    expect(products.single.intro, isNull);
  });

  test('a prepaid plan gets no intro', () {
    final products = GooglePlayBilling.productsFrom(
      _play([
        SubscriptionOfferDetailsWrapper(
          basePlanId: 'pass',
          offerTags: const [],
          offerIdToken: 'token-pass',
          pricingPhases: [
            _phase(_monthly, 'P1M', mode: RecurrenceMode.nonRecurring),
          ],
        ),
        _offer(
          'pass-offer',
          990000,
          basePlan: 'pass',
          mode: RecurrenceMode.nonRecurring,
        ),
      ]),
    );

    expect(products.single.renews, isFalse);
    expect(products.single.intro, isNull);
  });
}
