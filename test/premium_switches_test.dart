import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/billing_service.dart';
import 'package:fortiva_vpn/core/state/billing_state.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/screens/premium_terms.dart';
import 'package:fortiva_vpn/services/play_billing.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The backend's switches for the Premium page: which plan is selected on
/// open (plans[].highlight), whether a percent off and a struck price may
/// show (savings.show), and when the team's offer ends (campaign.ends_at).
/// Each is read leniently: a field that is missing or of another type
/// means its default, so an older backend changes nothing.

Map<String, Object?> _answer({
  Object? highlight,
  Object? savings,
  Object? campaign,
  bool enabled = true,
}) => {
  'enabled': enabled,
  'premium': {'active': false},
  'plans': [
    {
      'code': 'm1',
      'days': 30,
      'google': {'product_id': 'premium', 'base_plan_id': 'p1'},
    },
    {
      'code': 'm12',
      'days': 365,
      'google': {'product_id': 'premium', 'base_plan_id': 'p12'},
      'highlight': ?highlight,
    },
  ],
  'rails': {'google_play': true},
  'savings': ?savings,
  'campaign': ?campaign,
};

void main() {
  group('the backend\'s answer', () {
    test('an older answer turns nothing on', () {
      final info = BillingInfo.fromJson(_answer());
      expect(info.plans.map((p) => p.highlight), [false, false]);
      expect(info.showSavings, isFalse);
      expect(info.campaignEndsAt, isNull);
    });

    test('reads the three switches', () {
      final info = BillingInfo.fromJson(
        _answer(
          highlight: true,
          savings: {'show': true},
          campaign: {'ends_at': '2027-01-10T20:30:00Z'},
        ),
      );
      expect(info.plans.map((p) => p.highlight), [false, true]);
      expect(info.showSavings, isTrue);
      expect(info.campaignEndsAt, DateTime.utc(2027, 1, 10, 20, 30));
    });

    test('anything but a true is off, and a bad date is none', () {
      for (final (highlight, savings, campaign) in [
        ('true', {'show': 'true'}, {'ends_at': 'soon'}),
        (1, {'show': 1}, {'ends_at': 5}),
        (null, true, 'x'),
        (false, {'show': false}, null),
        (false, <String, Object?>{}, <String, Object?>{}),
      ]) {
        final info = BillingInfo.fromJson(
          _answer(highlight: highlight, savings: savings, campaign: campaign),
        );
        expect(info.plans.last.highlight, isFalse, reason: '$highlight');
        expect(info.showSavings, isFalse, reason: '$savings');
        expect(info.campaignEndsAt, isNull, reason: '$campaign');
      }
    });

    test('while sales are off, nothing shows', () {
      final info = BillingInfo.fromJson(
        _answer(
          enabled: false,
          savings: {'show': true},
          campaign: {'ends_at': '2027-01-10T20:30:00Z'},
        ),
      );
      expect(info.showSavings, isFalse);
      expect(info.campaignEndsAt, isNull);
    });
  });

  group('the offer\'s end', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    BillingState billing(DateTime now) =>
        BillingState(
          service: BillingService(
            client: ApiClient.forTest(
              direct: MockClient((_) async => throw http.ClientException('no')),
            ),
          ),
          playBilling: () => null,
          deviceId: () async => 'DEV-1',
          now: () => now,
        )..adoptForTest(
          BillingInfo.fromJson(
            _answer(
              savings: {'show': true},
              campaign: {'ends_at': '2027-01-10T20:30:00Z'},
            ),
          ),
        );

    test('shows while it is ahead', () {
      expect(
        billing(DateTime.utc(2027, 1, 9)).campaignEndsAt,
        DateTime.utc(2027, 1, 10, 20, 30),
      );
    });

    test('is gone once it has passed', () {
      expect(billing(DateTime.utc(2027, 1, 11)).campaignEndsAt, isNull);
    });
  });

  group('the plan selected on open', () {
    const productFor = {
      'p1': PlayProduct(
        productId: 'premium',
        basePlanId: 'p1',
        price: r'$19.99',
        renews: true,
        billingPeriod: 'P1M',
      ),
      'p3': PlayProduct(
        productId: 'premium',
        basePlanId: 'p3',
        price: r'$49.99',
        renews: true,
        billingPeriod: 'P3M',
      ),
      'p12': PlayProduct(
        productId: 'premium',
        basePlanId: 'p12',
        price: r'$149.99',
        renews: true,
        billingPeriod: 'P1Y',
      ),
    };
    Plan plan(String code, String base, {bool highlight = false}) => Plan(
      code: code,
      google: PlayProductRef(productId: 'premium', basePlanId: base),
      highlight: highlight,
    );
    List<PremiumTerms> terms(List<Plan> plans) => premiumTerms(
      plans: plans,
      productFor: (p) => productFor[p.google!.basePlanId],
      showSavings: false,
    );

    test('is the one the backend marks', () {
      final shown = terms([
        plan('m12', 'p12'),
        plan('m3', 'p3', highlight: true),
        plan('m1', 'p1'),
      ]);
      expect(shown.map((t) => t.plan.code), ['m1', 'm3', 'm12']);
      expect(premiumOpeningPlan(shown)!.plan.code, 'm3');
    });

    test('is the shortest when none is marked, whatever the backend\'s '
        'order', () {
      final shown = terms([plan('m12', 'p12'), plan('m1', 'p1')]);
      expect(premiumOpeningPlan(shown)!.plan.code, 'm1');
    });

    test('is never a plan Play has no price for', () {
      final shown = terms([
        plan('m6', 'p6', highlight: true),
        plan('m12', 'p12'),
      ]);
      expect(shown.map((t) => t.plan.code), ['m12']);
      expect(premiumOpeningPlan(shown)!.plan.code, 'm12');
    });
  });
}
