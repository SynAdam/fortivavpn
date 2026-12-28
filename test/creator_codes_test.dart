import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/billing_service.dart';
import 'package:fortiva_vpn/core/state/billing_state.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/features/codes/code_models.dart';
import 'package:fortiva_vpn/features/codes/code_widgets.dart';
import 'package:fortiva_vpn/features/codes/codes_service.dart';
import 'package:fortiva_vpn/features/codes/codes_state.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/premium_picker.dart';
import 'package:fortiva_vpn/screens/premium_terms.dart';
import 'package:fortiva_vpn/services/install_referrer.dart';
import 'package:fortiva_vpn/services/play_billing.dart';
import 'package:fortiva_vpn/widgets/redeem_code_dialog.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Creators' codes: the terms before a code is applied, the code from the
/// install link, and buying the creator's price on Google Play.

// ── The backend's answers, as its API documents them ──────────────────

Map<String, Object?> _preview({
  String state = 'active',
  bool canUse = true,
  String? reason,
  List<Object?>? benefits,
  Object? next,
  String? mode = 'on',
}) => {
  'code': 'ALIHADI',
  'state': state,
  'mode': ?mode,
  'already_used': false,
  'terms': {
    'version': 1,
    'until': '2027-01-31T12:00:00Z',
    'benefits':
        benefits ??
        [
          {'kind': 'data_gift', 'mb_per_day': 1024, 'days': 30},
          {
            'kind': 'discount',
            'pct': 30,
            'periods': {'monthly': 3},
            'claim_days': 30,
            'new_subscribers_only': true,
          },
        ],
    'not_here': <Object?>[],
  },
  'next': next,
  'ends_at': '2027-01-31T12:00:00Z',
  'can_use': canUse,
  'reason': reason,
};

const _redeemAnswer = {
  'kind': 'creator',
  'code': 'ALIHADI',
  'mode': 'on',
  'state': 'active',
  'version': 1,
  'gift': {'bytes_per_day': 1073741824, 'until': '2027-01-22T12:00:00Z'},
  'discount': null,
  'credited': true,
  'again': false,
  'premium': {'active': false},
  'quota': {
    'unlimited': false,
    'limit_bytes': 2147483648,
    'used_bytes': 0,
    'remaining_bytes': 2147483648,
    'blocked': false,
  },
};

/// POST .../codes/redeem while the backend has codes in shadow: the use
/// is recorded and nothing is given. The gift here stands for an answer
/// that names one anyway; the app must not show it.
const _shadowRedeem = {
  'kind': 'creator',
  'code': 'ALIHADI',
  'mode': 'shadow',
  'state': 'active',
  'version': 1,
  'gift': {'bytes_per_day': 1073741824, 'until': '2027-01-22T12:00:00Z'},
  'discount': {
    'pct': 30,
    'periods': {'monthly': 3},
    'open_until': '2027-01-22T12:00:00Z',
    'open': true,
    'used': false,
  },
  'credited': true,
  'again': false,
  'premium': {'active': false},
  'quota': {
    'unlimited': false,
    'limit_bytes': 1073741824,
    'used_bytes': 0,
    'remaining_bytes': 1073741824,
    'blocked': false,
  },
};

const _offers = {
  'creator': {
    'rail': 'google_play',
    'pct': 30,
    'open_until': '2027-01-22T12:00:00Z',
    'obfuscated_profile_id': 'r_0123456789abcdefghjk',
    'plans': [
      {
        'code': 'premium_monthly',
        'product_id': 'premium',
        'base_plan_id': 'monthly',
        'offer_id': 'cc-30-p3',
        'periods': 3,
      },
    ],
  },
};

/// A backend that answers each path from [routes] and records every call.
ApiClient _backend(
  Map<String, (int, Object?)> routes,
  List<http.Request> heard,
) => ApiClient.forTest(
  direct: MockClient((request) async {
    heard.add(request);
    final key = '${request.method} ${request.url.path}';
    final (status, body) = routes[key] ?? (404, {'detail': 'Not Found'});
    return http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
  }),
);

const _codes = '/api/v1/devices/DEV-1/codes';

// ── Google Play, as the plugin hands it over ───────────────────────────

PricingPhaseWrapper _phase(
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

const _monthly = 2000000;

SubscriptionOfferDetailsWrapper _base() => SubscriptionOfferDetailsWrapper(
  basePlanId: 'monthly',
  offerTags: const [],
  offerIdToken: 'token-monthly',
  pricingPhases: [_phase(_monthly, 'P1M')],
);

/// The campaign's offer everyone sees: a cheaper first month.
SubscriptionOfferDetailsWrapper _campaign() => SubscriptionOfferDetailsWrapper(
  basePlanId: 'monthly',
  offerId: 'campaign',
  offerTags: const [PlayIntro.appTag],
  offerIdToken: 'token-campaign',
  pricingPhases: [
    _phase(200000, 'P1M', mode: RecurrenceMode.finiteRecurring, cycles: 1),
    _phase(_monthly, 'P1M'),
  ],
);

/// A creator's offer: the first month with the campaign and the code,
/// two more months with the code, then the plan's own price. Tagged
/// in-app as well, so only the creator tag keeps it from everyone.
SubscriptionOfferDetailsWrapper _creator() => SubscriptionOfferDetailsWrapper(
  basePlanId: 'monthly',
  offerId: 'cc-30-p3',
  offerTags: const [PlayIntro.creatorTag, PlayIntro.appTag],
  offerIdToken: 'token-cc-30-p3',
  pricingPhases: [
    _phase(140000, 'P1M', mode: RecurrenceMode.finiteRecurring, cycles: 1),
    _phase(1400000, 'P1M', mode: RecurrenceMode.finiteRecurring, cycles: 2),
    _phase(_monthly, 'P1M'),
  ],
);

/// A discount the backend may name in `discounts`: a first month cheaper
/// than the campaign's, without the in-app tag, so Play sells it only when
/// the backend names it.
SubscriptionOfferDetailsWrapper _winback() => SubscriptionOfferDetailsWrapper(
  basePlanId: 'monthly',
  offerId: 'winback',
  offerTags: const ['discount'],
  offerIdToken: 'token-winback',
  pricingPhases: [
    _phase(100000, 'P1M', mode: RecurrenceMode.finiteRecurring, cycles: 1),
    _phase(_monthly, 'P1M'),
  ],
);

List<GooglePlayProductDetails> _play() =>
    GooglePlayProductDetails.fromProductDetails(
      ProductDetailsWrapper(
        description: 'Premium',
        name: 'Premium',
        productId: 'premium',
        productType: ProductType.subs,
        subscriptionOfferDetails: [
          _base(),
          _creator(),
          _campaign(),
          _winback(),
        ],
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

class _Play implements PlayBilling {
  final bought = <PlayProduct>[];
  final _purchases = StreamController<List<PlayPurchase>>.broadcast();

  @override
  Stream<List<PlayPurchase>> get purchases => _purchases.stream;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<PlayCatalog> products(Set<String> productIds) async =>
      PlayCatalog(products: GooglePlayBilling.productsFrom(_play()));

  @override
  Future<bool> buy(PlayProduct product, {required String accountId}) async {
    bought.add(product);
    return true;
  }

  @override
  Future<void> complete(PlayPurchase purchase) async {}

  @override
  Future<List<PlayPurchase>> owned() async => const [];
}

const _plan = Plan(
  code: 'premium_monthly',
  days: 30,
  google: PlayProductRef(productId: 'premium', basePlanId: 'monthly'),
);

BillingInfo _info({Object? offers, Object? discounts, Object? campaign}) =>
    BillingInfo.fromJson({
      'enabled': true,
      'premium': {'active': false},
      'rails': {'google_play': true, 'codes': true},
      'plans': [
        {
          'code': 'premium_monthly',
          'days': 30,
          'google': {'product_id': 'premium', 'base_plan_id': 'monthly'},
        },
      ],
      'offers': ?offers,
      'discounts': ?discounts,
      'campaign': ?campaign,
    });

Future<(BillingState, _Play)> _billing({
  Object? offers,
  Object? discounts,
  Object? campaign,
  List<PlayPurchase> owned = const [],
}) async {
  final play = _Play();
  final billing = BillingState(
    service: BillingService(client: _backend(const {}, [])),
    playBilling: () => play,
    googleSigned: () async => true,
    deviceId: () async => 'DEV-1',
  );
  billing.adoptForTest(
    _info(offers: offers, discounts: discounts, campaign: campaign),
    products: GooglePlayBilling.productsFrom(_play()),
    ownedPurchases: owned,
  );
  return (billing, play);
}

/// One entry of `discounts` for the monthly plan, sold with [offer], as a
/// plan change when [mode] is set.
Map<String, Object?> _discount(String offer, {String? mode, String? endsAt}) =>
    {
      'code': 'discount-$offer',
      'plan': 'premium_monthly',
      'rail': 'google_play',
      'google': {
        'product_id': 'premium',
        'base_plan_id': 'monthly',
        'offer_id': offer,
        'replacement_mode': ?mode,
      },
      'ends_at': ?endsAt,
    };

/// The subscription this Google account pays for now.
const _running = PlayPurchase(
  productId: 'premium',
  token: 'running-token',
  status: PlayPurchaseStatus.purchased,
);

Widget _app(Widget child, {List<SingleChildWidget> providers = const []}) {
  final app = MaterialApp(
    localizationsDelegates: S.localizationsDelegates,
    supportedLocales: S.supportedLocales,
    locale: const Locale('en'),
    home: Scaffold(body: child),
  );
  return providers.isEmpty
      ? app
      : MultiProvider(providers: providers, child: app);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the backend\'s answers', () {
    test('a preview reads its terms, end date and state', () {
      final p = CodePreview.fromJson(_preview());
      expect(p.code, 'ALIHADI');
      expect(p.canUse, isTrue);
      expect(p.state, CodeState.active);
      expect(p.until, DateTime.utc(2027, 1, 31, 12));
      expect(p.benefits.gift!.bytesPerDay, 1024 * 1024 * 1024);
      expect(p.benefits.gift!.days, 30);
      expect(p.benefits.discount!.percent, 30);
      expect(p.benefits.discount!.months, 3);
      expect(p.benefits.discount!.newSubscribersOnly, isTrue);
    });

    test('a paused or ended preview says why it cannot be used', () {
      final paused = CodePreview.fromJson(
        _preview(state: 'paused', canUse: false, reason: 'paused'),
      );
      expect(paused.state, CodeState.paused);
      expect(paused.reason, 'paused');
      final ended = CodePreview.fromJson(
        _preview(state: 'ended', canUse: false, reason: 'ended'),
      );
      expect(ended.state, CodeState.ended);
      expect(ended.canUse, isFalse);
    });

    test('offers.creator names the offer and the profile id', () {
      final info = _info(offers: _offers);
      final offer = info.creatorOffer!;
      expect(offer.rail, CreatorOffer.googlePlay);
      expect(offer.profileId, 'r_0123456789abcdefghjk');
      expect(offer.planFor('premium', 'monthly')!.offerId, 'cc-30-p3');
      expect(_info().creatorOffer, isNull);
    });

    test('offers.creator.link is the token for the website\'s page', () {
      const token = 'a_test-token_1234567';
      String? of(Object? link) => _info(
        offers: {
          'creator': {'rail': 'crypto', 'pct': 30, 'plans': [], 'link': link},
        },
      ).websiteToken;
      expect(of(token), token);
      for (final bad in [
        null,
        '',
        'short',
        'x' * 25,
        'a token&more=12345',
        7,
      ]) {
        expect(of(bad), isNull, reason: '$bad');
      }
      // A store's offer has none, and neither has an answer without offers.
      expect(_info(offers: _offers).websiteToken, isNull);
      expect(_info().websiteToken, isNull);
      // It is no Google Play offer.
      expect(
        CreatorOffer.fromOffers({
          'creator': {'rail': 'crypto', 'pct': 30, 'plans': [], 'link': token},
        }),
        isNull,
      );
    });

    test('the code box reads a creator answer from /billing/redeem', () {
      final r = RedeemResult.fromJson(_redeemAnswer);
      expect(r.creator!.code, 'ALIHADI');
      expect(r.creator!.gift!.until, DateTime.utc(2027, 1, 22, 12));
      expect(r.quota!.limitBytes, 2147483648);
    });
  });

  group('the install link', () {
    test('utm_source=cr_<code> carries a creator\'s code', () {
      expect(
        InstallReferrer.parseCreatorCode('utm_source=cr_alihadi'),
        'ALIHADI',
      );
      expect(
        InstallReferrer.parseCreatorCode(
          'utm_source%3Dcr_ALIHADI&utm_medium=video',
        ),
        isNull,
      );
      expect(
        InstallReferrer.parseCreatorCode('utm_source=cr_ALIHADI&ref=ABC123'),
        'ALIHADI',
      );
      expect(
        InstallReferrer.parseCreatorCode(
          'utm_source=google-play&utm_medium=organic',
        ),
        isNull,
      );
      expect(InstallReferrer.parseCreatorCode('utm_source=cr_ab'), isNull);
      expect(InstallReferrer.parseCreatorCode('utm_source=cr_A-B!C'), isNull);
    });

    test('the link\'s code is read as the backend reads a code', () {
      // The prefix in any case, and the code without spaces, dashes or
      // underscores, as the backend folds a typed code.
      for (final source in [
        'CR_alihadi',
        'Cr_ALIHADI',
        'cr_ali-hadi',
        'cr_ALI_HADI',
        'CR_ali-hadi',
        'cr_ali%20hadi',
        'cr_ali+hadi',
      ]) {
        expect(
          InstallReferrer.parseCreatorCode('utm_source=$source'),
          'ALIHADI',
          reason: source,
        );
      }
      // Persian and Arabic digits as 0-9.
      expect(
        InstallReferrer.parseCreatorCode(
          'utm_source=cr_ali${Uri.encodeQueryComponent('۲۰۲۶')}',
        ),
        'ALI2026',
      );
      expect(
        InstallReferrer.parseCreatorCode(
          'utm_source=cr_ali${Uri.encodeQueryComponent('٢٠٢٦')}',
        ),
        'ALI2026',
      );
      // What is left after the folding still needs the code's shape.
      expect(InstallReferrer.parseCreatorCode('utm_source=CR_a-b'), isNull);
      expect(InstallReferrer.parseCreatorCode('utm_source=CR_A-B!C'), isNull);
      expect(
        InstallReferrer.parseCreatorCode('utm_source=xcr_alihadi'),
        isNull,
      );
    });

    test('the code is shown first, and never applied without a yes', () async {
      final heard = <http.Request>[];
      var answered = 0;
      final codes = CodesState(
        service: CodesService(
          client: _backend({
            'GET $_codes': (200, {'mode': 'on', 'codes': <Object?>[]}),
            'GET $_codes/ALIHADI/preview': (200, _preview()),
            'POST $_codes/redeem': (200, _redeemAnswer),
          }, heard),
        ),
        deviceId: () async => 'DEV-1',
        linkCode: () async => 'ALIHADI',
        linkAnswered: () async => answered++,
      );

      await codes.refresh();

      expect(codes.available, isTrue);
      expect(codes.linkPreview?.code, 'ALIHADI');
      expect(answered, 0);
      expect(heard.where((r) => r.method == 'POST'), isEmpty);

      // The person said no: nothing is applied, and it is not shown again.
      await codes.linkAnswered();
      expect(codes.linkPreview, isNull);
      expect(answered, 1);
      expect(heard.where((r) => r.method == 'POST'), isEmpty);
    });

    test('a link code that cannot be used is dropped without a word', () async {
      var answered = 0;
      final codes = CodesState(
        service: CodesService(
          client: _backend({
            'GET $_codes': (200, {'mode': 'on', 'codes': <Object?>[]}),
            'GET $_codes/ALIHADI/preview': (
              200,
              _preview(state: 'ended', canUse: false, reason: 'ended'),
            ),
          }, []),
        ),
        deviceId: () async => 'DEV-1',
        linkCode: () async => 'ALIHADI',
        linkAnswered: () async => answered++,
      );

      await codes.refresh();

      expect(codes.linkPreview, isNull);
      expect(answered, 1);
    });

    test(
      'a paused link code, or one not started, waits for the next check',
      () async {
        for (final reason in ['paused', 'not_started']) {
          var answered = 0;
          var answer = _preview(state: reason, canUse: false, reason: reason);
          final codes = CodesState(
            service: CodesService(
              client: ApiClient.forTest(
                direct: MockClient((request) async {
                  final body = request.url.path.endsWith('/preview')
                      ? answer
                      : {'mode': 'on', 'codes': <Object?>[]};
                  return http.Response(
                    jsonEncode(body),
                    200,
                    headers: {'content-type': 'application/json'},
                  );
                }),
              ),
            ),
            deviceId: () async => 'DEV-1',
            linkCode: () async => 'ALIHADI',
            linkAnswered: () async => answered++,
          );

          await codes.refresh();
          expect(codes.linkPreview, isNull, reason: reason);
          expect(answered, 0, reason: '$reason is not final');

          // The code is active again: its terms wait for the person.
          answer = _preview();
          await codes.refresh();
          expect(codes.linkPreview?.code, 'ALIHADI', reason: reason);
          expect(answered, 0, reason: reason);
        }
      },
    );

    test('a link code refused for good is dropped', () async {
      for (final reason in [
        'ended',
        'already_used',
        'one_code_only',
        'not_eligible',
      ]) {
        var answered = 0;
        final codes = CodesState(
          service: CodesService(
            client: _backend({
              'GET $_codes': (200, {'mode': 'on', 'codes': <Object?>[]}),
              'GET $_codes/ALIHADI/preview': (
                200,
                _preview(canUse: false, reason: reason),
              ),
            }, []),
          ),
          deviceId: () async => 'DEV-1',
          linkCode: () async => 'ALIHADI',
          linkAnswered: () async => answered++,
        );

        await codes.refresh();
        expect(codes.linkPreview, isNull, reason: reason);
        expect(answered, 1, reason: reason);
      }
    });

    test('while codes are off, the link code is not even read', () async {
      var read = 0;
      final codes = CodesState(
        service: CodesService(client: _backend(const {}, [])),
        deviceId: () async => 'DEV-1',
        linkCode: () async {
          read++;
          return 'ALIHADI';
        },
        linkAnswered: () async {},
      );

      await codes.refresh();

      expect(codes.available, isFalse);
      expect(read, 0);
    });

    testWidgets('the link dialog applies the code only on Apply', (
      tester,
    ) async {
      final heard = <http.Request>[];
      var answered = 0;
      final codes = CodesState(
        service: CodesService(
          client: _backend({
            'POST $_codes/redeem': (200, _redeemAnswer),
            'GET $_codes': (200, {'mode': 'on', 'codes': <Object?>[]}),
          }, heard),
        ),
        deviceId: () async => 'DEV-1',
        linkCode: () async => null,
        linkAnswered: () async => answered++,
      );
      final preview = CodePreview.fromJson(_preview());
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showLinkCodeDialog(context, preview),
              child: const Text('open'),
            ),
          ),
          providers: [ChangeNotifierProvider<CodesState>.value(value: codes)],
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Code ALIHADI'), findsOneWidget);
      expect(heard, isEmpty);

      await tester.tap(find.byKey(const Key('link-code-apply')));
      await tester.pumpAndSettle();

      final post = heard.singleWhere((r) => r.method == 'POST');
      expect(post.url.path, '$_codes/redeem');
      expect(jsonDecode(post.body), {'code': 'ALIHADI', 'source': 'link'});
      expect(answered, 1);
    });
  });

  group('the terms', () {
    Future<void> show(WidgetTester tester, Map<String, Object?> json) => tester
        .pumpWidget(_app(CodeTermsView(preview: CodePreview.fromJson(json))));

    testWidgets('show the gift, the discount and the end date', (tester) async {
      await show(tester, _preview());
      expect(find.text('1 GB more data a day, for 30 days'), findsOneWidget);
      expect(
        find.text('30% off Premium for the first 3 months'),
        findsOneWidget,
      );
      expect(find.text('Only if you never had Premium.'), findsOneWidget);
      expect(
        find.text('You can enter this code until Jan 31, 2027.'),
        findsOneWidget,
      );
    });

    testWidgets('say when a code has ended', (tester) async {
      await show(
        tester,
        _preview(state: 'ended', canUse: false, reason: 'ended'),
      );
      expect(find.text('This code has ended.'), findsOneWidget);
    });

    testWidgets('say when a code is paused, with its end date', (tester) async {
      await show(
        tester,
        _preview(state: 'paused', canUse: false, reason: 'paused'),
      );
      expect(
        find.text('This code is paused. Try again later.'),
        findsOneWidget,
      );
      expect(
        find.text('You can enter this code until Jan 31, 2027.'),
        findsOneWidget,
      );
    });

    testWidgets('say when the terms change', (tester) async {
      await show(
        tester,
        _preview(
          next: {
            'from': '2027-02-01T12:00:00Z',
            'until': '2027-03-01T00:00:00Z',
            'benefits': <Object?>[],
          },
        ),
      );
      expect(find.text('Its terms change on Feb 1, 2027.'), findsOneWidget);
    });

    testWidgets('a code that gives this device nothing says so', (
      tester,
    ) async {
      await show(tester, _preview(benefits: const []));
      expect(
        find.text(
          'This code adds nothing on this device. Entering it supports its '
          'creator.',
        ),
        findsOneWidget,
      );
    });
  });

  group('the code box', () {
    testWidgets('shows a creator\'s terms before it applies the code', (
      tester,
    ) async {
      final heard = <http.Request>[];
      final client = _backend({
        'GET $_codes/ALIHADI/preview': (200, _preview()),
        'POST $_codes/redeem': (200, _redeemAnswer),
        'GET $_codes': (200, {'mode': 'on', 'codes': <Object?>[]}),
      }, heard);
      final dedicated = DedicatedState();
      final codes = CodesState(
        service: CodesService(client: client),
        deviceId: () async => 'DEV-1',
        adoptQuota: dedicated.adoptQuota,
        linkCode: () async => null,
        linkAnswered: () async {},
      )..adoptForTest();
      final billing = BillingState(
        service: BillingService(client: client),
        playBilling: () => null,
        deviceId: () async => 'DEV-1',
      );
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showRedeemCodeDialog(context),
              child: const Text('open'),
            ),
          ),
          providers: [
            ChangeNotifierProvider<BillingState>.value(value: billing),
            ChangeNotifierProvider<CodesState>.value(value: codes),
          ],
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'ALIHADI');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
      await tester.pumpAndSettle();

      // The terms, and nothing applied yet.
      expect(find.text('Code ALIHADI'), findsOneWidget);
      expect(find.byKey(const Key('code-terms')), findsOneWidget);
      expect(heard.where((r) => r.method == 'POST'), isEmpty);

      await tester.tap(find.byKey(const Key('redeem-creator-apply')));
      await tester.pumpAndSettle();

      final post = heard.singleWhere((r) => r.method == 'POST');
      expect(post.url.path, '$_codes/redeem');
      expect(jsonDecode(post.body), {'code': 'ALIHADI', 'source': 'typed'});
      expect(dedicated.quota?.limitBytes, 2147483648);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets(
      'a TV remote gets from the field to the terms and applies them',
      (tester) async {
        Future<void> press(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        final heard = <http.Request>[];
        final client = _backend({
          'GET $_codes/ALIHADI/preview': (200, _preview()),
          'POST $_codes/redeem': (200, _redeemAnswer),
          'GET $_codes': (200, {'mode': 'on', 'codes': <Object?>[]}),
        }, heard);
        final dedicated = DedicatedState();
        final codes = CodesState(
          service: CodesService(client: client),
          deviceId: () async => 'DEV-1',
          adoptQuota: dedicated.adoptQuota,
          linkCode: () async => null,
          linkAnswered: () async {},
        )..adoptForTest();
        final billing = BillingState(
          service: BillingService(client: client),
          playBilling: () => null,
          deviceId: () async => 'DEV-1',
        );
        await tester.pumpWidget(
          _app(
            Builder(
              builder: (context) => TextButton(
                onPressed: () => showRedeemCodeDialog(context),
                child: const Text('open'),
              ),
            ),
            providers: [
              ChangeNotifierProvider<BillingState>.value(value: billing),
              ChangeNotifierProvider<CodesState>.value(value: codes),
            ],
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'ALIHADI');
        await tester.pump();
        await press(LogicalKeyboardKey.arrowDown);
        await press(LogicalKeyboardKey.select);

        // The terms, and nothing applied yet.
        expect(find.text('Code ALIHADI'), findsOneWidget);
        expect(find.byKey(const Key('code-terms')), findsOneWidget);
        expect(heard.where((r) => r.method == 'POST'), isEmpty);

        // OK pressed twice does not apply terms nobody has read.
        await press(LogicalKeyboardKey.select);
        expect(heard.where((r) => r.method == 'POST'), isEmpty);
        expect(find.byKey(const Key('code-terms')), findsOneWidget);

        await press(LogicalKeyboardKey.arrowDown);
        await press(LogicalKeyboardKey.arrowRight);
        await press(LogicalKeyboardKey.select);

        final post = heard.singleWhere((r) => r.method == 'POST');
        expect(post.url.path, '$_codes/redeem');
        expect(jsonDecode(post.body), {'code': 'ALIHADI', 'source': 'typed'});
        expect(dedicated.quota?.limitBytes, 2147483648);
        expect(find.byType(AlertDialog), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    // With codes on, a channel code is asked about as a creator's first.
    // A preview that does not know it sends it on to /billing/redeem.
    for (final (status, reason) in [
      (422, 'unknown_code'),
      (422, 'invalid_code'),
      (404, null),
    ]) {
      testWidgets('a preview answering ${reason ?? status} sends the code on '
          'to /billing/redeem', (tester) async {
        final heard = <http.Request>[];
        final client = _backend({
          'GET $_codes/WELCOME/preview': (
            status,
            reason == null
                ? {'detail': 'Not Found'}
                : {
                    'detail': {'reason': reason, 'message': 'x'},
                  },
          ),
          'POST /api/v1/devices/DEV-1/billing/redeem': (
            200,
            {
              'kind': 'promo',
              'bonus_bytes': 2 << 30,
              'premium': {'active': false},
              'moved': false,
            },
          ),
        }, heard);
        final codes = CodesState(
          service: CodesService(client: client),
          deviceId: () async => 'DEV-1',
          linkCode: () async => null,
          linkAnswered: () async {},
        )..adoptForTest();
        final billing = BillingState(
          service: BillingService(client: client),
          playBilling: () => null,
          deviceId: () async => 'DEV-1',
        );
        await tester.pumpWidget(
          _app(
            Builder(
              builder: (context) => TextButton(
                onPressed: () => showRedeemCodeDialog(context),
                child: const Text('open'),
              ),
            ),
            providers: [
              ChangeNotifierProvider<BillingState>.value(value: billing),
              ChangeNotifierProvider<CodesState>.value(value: codes),
            ],
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'WELCOME');
        await tester.pump();
        await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
        await tester.pumpAndSettle();

        expect(heard.map((r) => r.url.path), [
          '$_codes/WELCOME/preview',
          '/api/v1/devices/DEV-1/billing/redeem',
        ]);
        expect(
          find.text('Code accepted. 2 GB of extra data added.'),
          findsOneWidget,
        );
      });
    }

    testWidgets('a key goes straight to /billing/redeem', (tester) async {
      final heard = <http.Request>[];
      final client = _backend({
        'POST /api/v1/devices/DEV-1/billing/redeem': (
          200,
          {
            'kind': 'premium',
            'premium': {'active': true},
          },
        ),
      }, heard);
      final codes = CodesState(
        service: CodesService(client: client),
        deviceId: () async => 'DEV-1',
        linkCode: () async => null,
        linkAnswered: () async {},
      )..adoptForTest();
      final billing = BillingState(
        service: BillingService(client: client),
        playBilling: () => null,
        deviceId: () async => 'DEV-1',
      );
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showRedeemCodeDialog(context),
              child: const Text('open'),
            ),
          ),
          providers: [
            ChangeNotifierProvider<BillingState>.value(value: billing),
            ChangeNotifierProvider<CodesState>.value(value: codes),
          ],
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'K7QD-3MWX-9TZB-H2CF');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
      await tester.pumpAndSettle();

      expect(heard.map((r) => r.url.path), [
        '/api/v1/devices/DEV-1/billing/redeem',
      ]);
    });
  });

  group('while codes are in shadow', () {
    test('a preview, a redeem and the list promise nothing', () {
      for (final mode in ['shadow', 'off', null]) {
        final p = CodePreview.fromJson(_preview(mode: mode));
        expect(p.live, isFalse, reason: '$mode');
        expect(p.benefits.isEmpty, isTrue, reason: '$mode');
        expect(p.canUse, isTrue, reason: 'the backend still records a use');
      }
      expect(CodePreview.fromJson(_preview()).live, isTrue);

      final r = CreatorRedeem.fromJson(_shadowRedeem);
      expect(r.gift, isNull);
      expect(r.discount, isNull);
      expect(RedeemResult.fromJson(_shadowRedeem).creator!.gift, isNull);

      final mine = {
        'code': 'ALIHADI',
        'gift': {'bytes_per_day': 1073741824, 'until': '2027-01-22T12:00:00Z'},
      };
      final shadow = CodeList.fromJson({
        'mode': 'shadow',
        'codes': [mine],
      });
      expect(shadow.live, isFalse);
      expect(shadow.codes, isEmpty);
      final on = CodeList.fromJson({
        'mode': 'on',
        'codes': [mine],
      });
      expect(on.live, isTrue);
      expect(on.codes.single.code, 'ALIHADI');
    });

    testWidgets('the terms name no gift and no discount', (tester) async {
      await tester.pumpWidget(
        _app(
          CodeTermsView(
            preview: CodePreview.fromJson(_preview(mode: 'shadow')),
          ),
        ),
      );
      expect(find.textContaining('more data a day'), findsNothing);
      expect(find.textContaining('off Premium'), findsNothing);
      expect(find.textContaining('adds nothing'), findsNothing);
      expect(
        find.text('You can enter this code until Jan 31, 2027.'),
        findsOneWidget,
      );
    });

    testWidgets('the code box applies the code and says only that', (
      tester,
    ) async {
      final heard = <http.Request>[];
      final client = _backend({
        'GET $_codes': (200, {'mode': 'shadow', 'codes': <Object?>[]}),
        'GET $_codes/ALIHADI/preview': (200, _preview(mode: 'shadow')),
        'POST $_codes/redeem': (200, _shadowRedeem),
      }, heard);
      final codes = CodesState(
        service: CodesService(client: client),
        deviceId: () async => 'DEV-1',
        linkCode: () async => null,
        linkAnswered: () async {},
      );
      await tester.runAsync(codes.refresh);
      expect(codes.available, isTrue);
      final billing = BillingState(
        service: BillingService(client: client),
        playBilling: () => null,
        deviceId: () async => 'DEV-1',
      );
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showRedeemCodeDialog(context),
              child: const Text('open'),
            ),
          ),
          providers: [
            ChangeNotifierProvider<BillingState>.value(value: billing),
            ChangeNotifierProvider<CodesState>.value(value: codes),
          ],
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'ALIHADI');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
      await tester.pumpAndSettle();

      expect(find.text('Code ALIHADI'), findsOneWidget);
      expect(find.textContaining('more data a day'), findsNothing);

      await tester.tap(find.byKey(const Key('redeem-creator-apply')));
      await tester.pumpAndSettle();

      final post = heard.singleWhere((r) => r.method == 'POST');
      expect(jsonDecode(post.body), {'code': 'ALIHADI', 'source': 'typed'});
      expect(find.text('Code applied.'), findsOneWidget);
      expect(codes.codes, isEmpty);
    });

    test('the install link code waits until codes are on', () async {
      var answered = 0;
      final heard = <http.Request>[];
      var listMode = 'shadow';
      var previewMode = 'shadow';
      final codes = CodesState(
        service: CodesService(
          client: ApiClient.forTest(
            direct: MockClient((request) async {
              heard.add(request);
              final body = request.url.path.endsWith('/preview')
                  ? _preview(mode: previewMode)
                  : {'mode': listMode, 'codes': <Object?>[]};
              return http.Response(
                jsonEncode(body),
                200,
                headers: {'content-type': 'application/json'},
              );
            }),
          ),
        ),
        deviceId: () async => 'DEV-1',
        linkCode: () async => 'ALIHADI',
        linkAnswered: () async => answered++,
      );
      int previews() =>
          heard.where((r) => r.url.path.endsWith('/preview')).length;

      // Shadow: the code is not even asked about.
      await codes.refresh();
      expect(codes.available, isTrue);
      expect(codes.linkPreview, isNull);
      expect(previews(), 0);
      expect(answered, 0);

      // The list says on, but the preview still says shadow: it waits.
      listMode = 'on';
      await codes.refresh();
      expect(previews(), 1);
      expect(codes.linkPreview, isNull);
      expect(answered, 0);

      // On: the terms wait for the person, with the gift.
      previewMode = 'on';
      await codes.refresh();
      expect(codes.linkPreview?.benefits.gift, isNotNull);
      expect(answered, 0);
    });
  });

  group('Google Play', () {
    test('a creator offer is never the price everyone sees', () {
      final monthly = GooglePlayBilling.productsFrom(_play()).single;
      // The campaign's offer, though the creator's is cheaper and tagged
      // in-app too.
      expect(_boughtThrough(monthly), 'campaign');
      expect(monthly.intro!.price, 'USD 0.20');
      expect(monthly.offerId, isNull);
      expect(monthly.profileId, isNull);
      // Kept only so the backend can name it.
      final named = monthly.withOffer(monthly.offer('cc-30-p3')!);
      expect(named.intro!.price, 'USD 0.14');
      expect(named.then!.price, 'USD 1.40');
      expect(named.then!.cycles, 2);
      expect(named.price, 'USD 2.00');
    });

    test('with offers.creator the phone buys exactly that offer, with the '
        'profile id', () async {
      final (billing, play) = await _billing(offers: _offers);

      expect(await billing.buyOnPlay(_plan), isTrue);

      final product = play.bought.single;
      expect(product.offerId, 'cc-30-p3');
      expect(_boughtThrough(product), 'cc-30-p3');
      expect(product.profileId, 'r_0123456789abcdefghjk');
    });

    test(
      'without offers.creator the phone never buys a creator offer',
      () async {
        final (billing, play) = await _billing();

        expect(await billing.buyOnPlay(_plan), isTrue);

        final product = play.bought.single;
        expect(_boughtThrough(product), 'campaign');
        expect(product.profileId, isNull);
        expect(product.offerId, isNull);
      },
    );

    test(
      'an offer Play does not give this user sells the usual price',
      () async {
        final offers = jsonDecode(jsonEncode(_offers)) as Map<String, dynamic>;
        offers['creator']['plans'][0]['offer_id'] = 'cc-50-p3';
        final (billing, play) = await _billing(offers: offers);

        expect(await billing.buyOnPlay(_plan), isTrue);

        final product = play.bought.single;
        expect(_boughtThrough(product), 'campaign');
        expect(product.profileId, isNull);
      },
    );

    testWidgets('the Premium screen says when the code\'s price is not sold '
        'here', (tester) async {
      final missing = jsonDecode(jsonEncode(_offers)) as Map<String, dynamic>;
      missing['creator']['plans'][0]['offer_id'] = 'cc-50-p3';
      final lines = <String, String?>{};
      for (final (name, offers) in [
        ('missing', missing),
        ('sold', _offers),
        ('none', null),
      ]) {
        final (billing, _) = await _billing(offers: offers);
        final product = billing.playProductFor(_plan)!;
        expect(product.creatorOfferMissing, name == 'missing', reason: name);
        await tester.pumpWidget(
          _app(
            Builder(
              builder: (context) {
                lines[name] = premiumBarLine(
                  context,
                  PremiumTerms(plan: _plan, product: product),
                );
                return const SizedBox.shrink();
              },
            ),
          ),
        );
      }
      const notHere =
          'The price with your creator\'s code is not available here. This '
          'is the usual price.';
      expect(lines['missing'], startsWith(notHere));
      expect(lines['sold'], isNot(contains(notHere)));
      expect(lines['none'], isNot(contains(notHere)));
    });
  });

  group('a creator\'s price and a Play discount on the same plan', () {
    test(
      'a new purchase takes the creator\'s offer, with the profile id',
      () async {
        final (billing, play) = await _billing(
          offers: _offers,
          discounts: [_discount('winback')],
        );

        expect(await billing.buyOnPlay(_plan), isTrue);

        final product = play.bought.single;
        expect(product.offerId, 'cc-30-p3');
        expect(_boughtThrough(product), 'cc-30-p3');
        expect(product.profileId, 'r_0123456789abcdefghjk');
      },
    );

    test('a plan change keeps the discount, with no profile id', () async {
      final (billing, _) = await _billing(
        offers: _offers,
        discounts: [_discount('winback', mode: 'charge_full_price')],
        owned: const [_running],
      );

      final product = billing.playProductFor(_plan)!;
      expect(product.offerId, 'winback');
      expect(product.replacing!.purchase.token, 'running-token');
      expect(product.profileId, isNull);
      expect(product.creatorOfferMissing, isFalse);
      expect(billing.playChangePlans.map((p) => p.code), ['premium_monthly']);
    });

    test('a creator\'s price ends at the earlier of the code\'s last day to '
        'buy and the team\'s offer\'s end, never at a discount\'s', () async {
      /// The offer Play sells on the plan and the end the Premium page
      /// shows next to it.
      Future<(String?, DateTime?)> shown({
        String? openUntil,
        String? campaignEnd,
        bool discount = false,
      }) async {
        final offers = jsonDecode(jsonEncode(_offers)) as Map<String, dynamic>;
        offers['creator']['open_until'] = openUntil;
        final (billing, _) = await _billing(
          offers: offers,
          campaign: campaignEnd == null ? null : {'ends_at': campaignEnd},
          discounts: [
            if (discount) _discount('winback', endsAt: '2098-06-01T00:00:00Z'),
          ],
        );
        return (
          billing.playProductFor(_plan)!.offerId,
          billing.offerEndsAt(_plan),
        );
      }

      const early = '2098-03-01T00:00:00Z';
      const late = '2099-01-01T00:00:00Z';
      final earlyEnd = DateTime.utc(2098, 3);

      // The code's last day to buy comes before the team's offer ends.
      expect(await shown(openUntil: early, campaignEnd: late), (
        'cc-30-p3',
        earlyEnd,
      ));
      // The team's offer ends first.
      expect(await shown(openUntil: late, campaignEnd: early), (
        'cc-30-p3',
        earlyEnd,
      ));
      // With no team's offer, the code's last day to buy.
      expect(await shown(openUntil: early), ('cc-30-p3', earlyEnd));
      // With no last day to buy named, the team's offer's end.
      expect(await shown(campaignEnd: late), ('cc-30-p3', DateTime.utc(2099)));
      // A discount named for the same plan does not change it.
      expect(await shown(openUntil: early, campaignEnd: late, discount: true), (
        'cc-30-p3',
        earlyEnd,
      ));
      // After the last day to buy, no end is shown.
      expect(
        await shown(openUntil: '2020-01-01T00:00:00Z', campaignEnd: late),
        ('cc-30-p3', null),
      );

      // The discount alone still shows its own end.
      final (discount, _) = await _billing(
        campaign: {'ends_at': late},
        discounts: [_discount('winback', endsAt: '2098-06-01T00:00:00Z')],
      );
      expect(discount.playProductFor(_plan)!.offerId, 'winback');
      expect(discount.offerEndsAt(_plan), DateTime.utc(2098, 6));
    });

    testWidgets('a creator\'s offer Play does not give leaves the discount, '
        'and the line says the code\'s price is not sold here without '
        'saying it is the usual price', (tester) async {
      final offers = jsonDecode(jsonEncode(_offers)) as Map<String, dynamic>;
      offers['creator']['plans'][0]['offer_id'] = 'cc-50-p3';
      final (billing, _) = await _billing(
        offers: offers,
        discounts: [_discount('winback')],
      );

      final product = billing.playProductFor(_plan)!;
      expect(product.offerId, 'winback');
      expect(product.profileId, isNull);
      expect(product.creatorOfferMissing, isTrue);

      String? line;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) {
              line = premiumBarLine(
                context,
                PremiumTerms(plan: _plan, product: product),
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(
        line,
        startsWith(
          'The price with your creator\'s code is not available here. ',
        ),
      );
      expect(line, isNot(contains('usual price')));
    });

    test('a discount is never sold with a three-phase offer', () async {
      final (billing, _) = await _billing(discounts: [_discount('cc-30-p3')]);

      final product = billing.playProductFor(_plan)!;
      expect(product.offerId, isNull);
      expect(_boughtThrough(product), 'campaign');
      expect(product.then, isNull);
    });

    test('an offer is kept only while each phase before the plan\'s price '
        'costs less than the plan', () {
      final plan = _phase(_monthly, 'P1M');
      SubscriptionOfferDetailsWrapper offer(int middle) =>
          SubscriptionOfferDetailsWrapper(
            basePlanId: 'monthly',
            offerId: 'flat',
            offerTags: const [PlayIntro.creatorTag],
            offerIdToken: 'token-flat',
            pricingPhases: [
              _phase(
                140000,
                'P1M',
                mode: RecurrenceMode.finiteRecurring,
                cycles: 1,
              ),
              _phase(
                middle,
                'P1M',
                mode: RecurrenceMode.finiteRecurring,
                cycles: 2,
              ),
              _phase(_monthly, 'P1M'),
            ],
          );

      expect(GooglePlayBilling.stepsOf(offer(1400000), plan)!.then!.cycles, 2);
      expect(GooglePlayBilling.stepsOf(offer(_monthly), plan), isNull);
      expect(GooglePlayBilling.stepsOf(_creator(), plan), isNotNull);
      // Two phases: the same first price firstPriceOf reads.
      final steps = GooglePlayBilling.stepsOf(_winback(), plan)!;
      expect(steps.then, isNull);
      expect(steps.first.price, 'USD 0.10');
      expect(steps.first.savingsPercent, 95);
      expect(
        GooglePlayBilling.firstPriceOf(_winback(), plan)!.price,
        'USD 0.10',
      );
      expect(GooglePlayBilling.firstPriceOf(_creator(), plan), isNull);
    });
  });

  group('how often the list is asked', () {
    int lists(List<http.Request> heard) =>
        heard.where((r) => r.url.path == _codes).length;

    /// Long enough for a call started by [CodesState.resumed] to end.
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 50));

    test(
      'while codes are off, a return within 10 minutes asks nothing',
      () async {
        final heard = <http.Request>[];
        var at = DateTime.utc(2027, 1, 1, 12);
        final codes = CodesState(
          service: CodesService(client: _backend(const {}, heard)),
          deviceId: () async => 'DEV-1',
          linkCode: () async => null,
          linkAnswered: () async {},
          now: () => at,
        );

        await codes.refresh();
        expect(codes.available, isFalse);
        expect(lists(heard), 1);

        for (var i = 0; i < 3; i++) {
          at = at.add(const Duration(minutes: 1));
          codes.resumed();
          await settle();
        }
        expect(lists(heard), 1);

        at = at.add(CodesState.refreshAfter);
        codes.resumed();
        await settle();
        expect(lists(heard), 2);
      },
    );

    test(
      'a call that got no answer is tried again on the next return',
      () async {
        final heard = <http.Request>[];
        final at = DateTime.utc(2027, 1, 1, 12);
        final codes = CodesState(
          service: CodesService(
            client: ApiClient.forTest(
              direct: MockClient((request) async {
                heard.add(request);
                throw http.ClientException('no route');
              }),
            ),
          ),
          deviceId: () async => 'DEV-1',
          linkCode: () async => null,
          linkAnswered: () async {},
          now: () => at,
        );

        await codes.refresh();
        final first = lists(heard);
        expect(first, greaterThan(0));
        codes.resumed();
        await settle();
        await codes.refresh();
        expect(lists(heard), greaterThan(first));
      },
    );
  });
}
