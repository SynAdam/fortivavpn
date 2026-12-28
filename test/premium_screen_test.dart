import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/api_routes.dart';
import 'package:fortiva_vpn/api/billing_service.dart';
import 'package:fortiva_vpn/core/design_system.dart';
import 'package:fortiva_vpn/core/state/billing_state.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/premium_picker.dart';
import 'package:fortiva_vpn/screens/premium_screen.dart';
import 'package:fortiva_vpn/services/play_billing.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/app_theme.dart';

/// The Premium screen, the same in every copy of the app.
///
/// Every copy shows Google Play's plans, Restore purchases, the link to
/// manage the subscription and "Enter a code". The Play parts need the
/// copy Google Play signed, because Play sells in no other. A copy Google
/// did not sign, such as the APK posted in the Telegram channel, shows
/// "Enter a code" and one line saying that buying through Google Play
/// needs the Google Play version. No copy ever shows, names or links
/// another way to pay, even when an older backend still sends crypto and
/// Telegram rails. Here the signature check's answer is passed in
/// (googleSigned).

const _plan = Plan(
  code: 'unlimited_30d',
  days: 30,
  google: PlayProductRef(productId: 'premium', basePlanId: 'p30'),
);

const _everything = Rails(googlePlay: true, codes: true);

BillingInfo _info({
  Rails rails = _everything,
  Premium premium = Premium.none,
  bool enabled = true,
}) => BillingInfo(
  enabled: enabled,
  premium: premium,
  plans: const [_plan],
  rails: rails,
);

/// What an older backend sent the channel APK of builds 1.6.16 and 1.6.17,
/// with Google Play turned on as well: USDT and Stars prices, crypto
/// networks and the crypto and Telegram rails.
BillingInfo _olderAnswer({bool enabled = true}) => BillingInfo.fromJson({
  'enabled': enabled,
  'premium': {'active': false},
  'plans': [
    {
      'code': 'unlimited_30d',
      'days': 30,
      'google': {'product_id': 'premium', 'base_plan_id': 'p30'},
      'usdt': '4.99',
      'stars': 350,
    },
  ],
  'rails': {
    'google_play': true,
    'crypto': true,
    'telegram': true,
    'codes': true,
    'play_restore': true,
  },
  'networks': [
    {'id': 'ton_usdt', 'label': 'USDT on TON'},
  ],
  'renewal': {'can_renew': true},
});

/// The line a copy that cannot buy through Google Play shows.
const _needsPlayVersion =
    'To buy through Google Play, you need the Google Play version of Fortiva.';

/// No text that names, prices or links a way to pay outside Google Play.
void _expectNoOtherWayToPay() {
  for (final word in ['Telegram', 'Stars', 'crypto', 'USDT', 'bot']) {
    expect(find.textContaining(word), findsNothing, reason: word);
  }
  expect(find.text('Pay with crypto'), findsNothing);
  expect(find.text('Buy in Telegram'), findsNothing);
}

/// A Play that is there but is never used by these tests.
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

/// Billing with a fixed answer that never loads anything. [googleSigned]
/// is what the signature check said: true for the copy Google Play signed,
/// false for any other, such as the channel APK.
class _FixedBilling extends BillingState {
  _FixedBilling(
    BillingInfo info, {
    List<PlayProduct> products = const [],
    Set<String> owned = const {},
    PlayBilling? play,
    bool googleSigned = true,
  }) : super(
         service: BillingService(client: _noBackend()),
         playBilling: () => play,
         deviceId: () async => 'DEV-1',
       ) {
    adoptForTest(
      info,
      products: products,
      owned: owned,
      googleSigned: googleSigned,
    );
    adoptWorkedForTest();
  }

  /// The places the open Premium screens were opened from, newest last.
  final List<PremiumSource> open = [];

  @override
  void premiumScreenOpened(PremiumSource source) {
    open.add(source);
    super.premiumScreenOpened(source);
  }

  @override
  void premiumScreenClosed(PremiumSource source) {
    open.remove(source);
    super.premiumScreenClosed(source);
  }

  @override
  Future<void> refresh() async {}
}

/// Billing whose Restore purchases ends as the test says.
class _RestoreBilling extends _FixedBilling {
  _RestoreBilling(super.info, this.outcome, {super.products, super.play});

  final RestoreOutcome outcome;

  @override
  Future<RestoreOutcome> restorePlay() async => outcome;
}

/// Billing whose Play flow the test turns on and off: a Buy tap starts
/// it, and [setBusy] stands for a purchase Play finishes or reports later.
class _FlowBilling extends _FixedBilling {
  _FlowBilling(super.info, {super.products, super.play});

  bool _busy = false;
  final bought = <String>[];

  @override
  bool get playBusy => _busy;

  @override
  Future<bool> buyOnPlay(Plan plan) async {
    bought.add(plan.code);
    setBusy(true);
    return true;
  }

  void setBusy(bool busy) {
    _busy = busy;
    notifyListeners();
  }
}

/// A Play whose availability answer waits for [answer], so a restore stays
/// under way until the test lets it end.
class _SlowPlay extends _IdlePlay {
  final answer = Completer<bool>();

  @override
  Future<bool> isAvailable() => answer.future;
}

ApiClient _noBackend() => ApiClient.forTest(
  direct: MockClient((_) async => throw http.ClientException('no backend')),
);

class _FakeDedicated extends DedicatedState {
  @override
  Future<void> refresh({bool? viaTunnel}) async {}
}

Widget _app(BillingState billing, Widget home, {String locale = 'en'}) =>
    MultiProvider(
      providers: [
        ChangeNotifierProvider<BillingState>.value(value: billing),
        ChangeNotifierProvider<DedicatedState>.value(value: _FakeDedicated()),
      ],
      child: MaterialApp(
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        locale: Locale(locale),
        home: home,
      ),
    );

const _playProducts = [
  PlayProduct(productId: 'premium', basePlanId: 'p30', price: 'EUR 4,99'),
];

/// Two base plans of one Play subscription, as Play gives them.
const _yearPlan = Plan(
  code: 'unlimited_365d',
  days: 365,
  google: PlayProductRef(productId: 'premium', basePlanId: 'p365'),
);

PlayProduct _renewing(String basePlan, String price, String? period) =>
    PlayProduct(
      productId: 'premium',
      basePlanId: basePlan,
      price: price,
      renews: true,
      billingPeriod: period,
    );

final _subscriptions = [
  _renewing('p30', 'EUR 4,99', 'P1M'),
  _renewing('p365', 'EUR 39,99', 'P1Y'),
];

BillingInfo _playInfo({
  Premium premium = Premium.none,
  bool enabled = true,
  Rails rails = const Rails(googlePlay: true, codes: true),
}) => BillingInfo(
  enabled: enabled,
  premium: premium,
  plans: const [_plan, _yearPlan],
  rails: rails,
);

/// What url_launcher was asked to open, for the duration of a test.
List<String> _recordLaunches() {
  final launched = <String>[];
  const channel = MethodChannel('plugins.flutter.io/url_launcher');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'launch') {
      launched.add((call.arguments as Map)['url'] as String);
    }
    return true;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return launched;
}

/// A window tall enough for every part of the screen under two plans. The
/// screen is a lazy list, and since "Enter a code" moved above the plans
/// the test window's 800x600 no longer builds the last of them.
void _tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// The numbers on the plans' chips, in the order shown.
List<String> _chipCounts(WidgetTester tester) => [
  for (final w in tester.widgetList<Text>(
    find.byKey(PremiumTermChipKeys.count),
  ))
    w.data!,
];

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiRelays.resetForTest();
  });

  group('the copy Google Play signed', () {
    testWidgets('sells through Google Play with Play\'s price', (tester) async {
      final billing = _FixedBilling(
        _info(),
        products: _playProducts,
        play: _IdlePlay(),
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      // Play gives no period for this product, so the chip has the
      // backend's length.
      expect(_chipCounts(tester), ['30']);
      expect(find.text('days'), findsOneWidget);
      // On the chip and in the panel.
      expect(find.text('EUR 4,99'), findsNWidgets(2));
      expect(find.text('Buy for EUR 4,99'), findsOneWidget);
      expect(find.text('Restore purchases'), findsOneWidget);
      expect(find.text('Enter a code'), findsOneWidget);
    });

    testWidgets('never shows crypto or Telegram, even when an older backend '
        'sends them', (tester) async {
      final billing = _FixedBilling(
        _olderAnswer(),
        products: _playProducts,
        play: _IdlePlay(),
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      expect(find.text('EUR 4,99'), findsNWidgets(2));
      expect(find.text('Buy for EUR 4,99'), findsOneWidget);
      expect(find.text('Enter a code'), findsOneWidget);
      expect(find.text(_needsPlayVersion), findsNothing);
      _expectNoOtherWayToPay();
    });

    testWidgets('says so when Play has no price for the plan', (tester) async {
      final billing = _FixedBilling(_info(), play: _IdlePlay());
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      expect(
        find.text('Google Play is not available right now. Try again later.'),
        findsOneWidget,
      );
      expect(find.text('Buy'), findsNothing);
    });

    testWidgets('the code box shows only when the backend allows it', (
      tester,
    ) async {
      final billing = _FixedBilling(
        _info(rails: const Rails(googlePlay: true)),
        products: _playProducts,
        play: _IdlePlay(),
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      expect(find.text('Enter a code'), findsNothing);
    });
  });

  // Google Play's subscriptions policy: the offer says it renews, how
  // often Play bills, and how to cancel, and the app links to Play's page
  // for managing the subscription. The period is Play's own.
  group('a Play subscription', () {
    testWidgets('says how often it bills, that it renews, and how to '
        'cancel', (tester) async {
      _tall(tester);
      final launched = _recordLaunches();
      final billing = _FixedBilling(
        _playInfo(),
        products: _subscriptions,
        play: _IdlePlay(),
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      // The shortest plan is selected: its panel, its Buy and the line
      // under Buy.
      expect(_chipCounts(tester), ['1', '12']);
      expect(
        find.text('Billed every month. Renews automatically until you cancel.'),
        findsOneWidget,
      );
      expect(find.text('Buy 1 month for EUR 4,99'), findsOneWidget);
      expect(
        find.text('Renews every month. Cancel anytime in Google Play.'),
        findsOneWidget,
      );
      // Each price once on its chip, and the selected one in the panel.
      expect(find.text('EUR 4,99'), findsNWidgets(2));
      expect(find.text('EUR 39,99'), findsOneWidget);
      // Not a pass that ends after a number of days.
      expect(find.textContaining('days'), findsNothing);

      await tester.tap(find.text('12'));
      await tester.pumpAndSettle();
      expect(
        find.text('Billed every year. Renews automatically until you cancel.'),
        findsOneWidget,
      );
      expect(find.text('Buy 12 months for EUR 39,99'), findsOneWidget);
      expect(
        find.text('Renews every year. Cancel anytime in Google Play.'),
        findsOneWidget,
      );
      expect(
        find.text(
          'You can cancel anytime in Google Play. Premium stays on until '
          'the end of the time you paid for.',
        ),
        findsOneWidget,
      );

      final manage = find.text('Manage or cancel subscription');
      await tester.scrollUntilVisible(manage, 100);
      await tester.tap(manage);
      await tester.pump();
      expect(launched, ['https://play.google.com/store/account/subscriptions']);
    });

    testWidgets('a period of several months names Play\'s number', (
      tester,
    ) async {
      final billing = _FixedBilling(
        _playInfo(),
        products: [_renewing('p30', 'EUR 12,99', 'P3M')],
        play: _IdlePlay(),
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      expect(
        find.text(
          'Billed every 3 months. Renews automatically until you cancel.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('with no period from Play, it still says it renews', (
      tester,
    ) async {
      final billing = _FixedBilling(
        _playInfo(),
        products: [_renewing('p30', 'EUR 4,99', null)],
        play: _IdlePlay(),
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      // No period from Play: the chip has the backend's days.
      expect(_chipCounts(tester), ['30']);
      expect(
        find.text('Renews automatically until you cancel.'),
        findsOneWidget,
      );
      expect(find.text('Buy for EUR 4,99'), findsOneWidget);
    });

    testWidgets('the plan this phone is on reads Current plan, and the other '
        'plan of it is not sold', (tester) async {
      _tall(tester);
      final launched = _recordLaunches();
      final billing = _FixedBilling(
        _playInfo(
          premium: const Premium(
            active: true,
            plan: 'unlimited_30d',
            source: 'google_play',
            autoRenewing: true,
          ),
        ),
        products: _subscriptions,
        play: _IdlePlay(),
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      expect(find.text('Current plan'), findsOneWidget);
      expect(find.text('Buy'), findsNothing);
      expect(
        find.text(
          'You already have a Google Play subscription. Manage or cancel it '
          'in Google Play.',
        ),
        findsOneWidget,
      );

      final manage = find.text('Manage or cancel subscription');
      await tester.scrollUntilVisible(manage, 100);
      await tester.tap(manage);
      await tester.pump();
      expect(launched, [
        'https://play.google.com/store/account/subscriptions'
            '?sku=premium&package=com.vpn.fortivavpn',
      ]);
    });

    testWidgets('a subscriber who turned renewing off sees the end date and '
        'the link to Google Play, and no Renew', (tester) async {
      // The backend never lets a Play subscription renew here
      // (can_renew false); the link to manage it does not depend on that.
      final until = DateTime.now().add(const Duration(hours: 30));
      final billing = _FixedBilling(
        BillingInfo(
          enabled: true,
          premium: Premium(
            active: true,
            until: until,
            plan: 'unlimited_30d',
            source: 'google_play',
            autoRenewing: false,
          ),
          plans: const [_plan, _yearPlan],
          rails: const Rails(googlePlay: true, codes: true),
          renewal: Renewal(until: until, noticeHours: 72),
        ),
        products: _subscriptions,
        play: _IdlePlay(),
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      expect(find.textContaining('Unlimited data until'), findsOneWidget);
      expect(find.textContaining('Renew to keep unlimited data'), findsNothing);
      expect(find.text('Renew'), findsNothing);
      final manage = find.text('Manage or cancel subscription');
      await tester.scrollUntilVisible(manage, 100);
      expect(manage, findsOneWidget);
    });

    testWidgets('an account that owns the product is not sold it again, '
        'whatever this phone\'s Premium came from', (tester) async {
      _tall(tester);
      final billing = _FixedBilling(
        _playInfo(),
        products: _subscriptions,
        owned: const {'premium'},
        play: _IdlePlay(),
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      expect(find.text('Buy'), findsNothing);
      expect(find.text('Current plan'), findsNothing);
      expect(
        find.textContaining('You already have a Google Play subscription.'),
        findsOneWidget,
      );
    });

    testWidgets('with sales off, a phone that may restore gets Restore and '
        'the manage link, and nothing on sale', (tester) async {
      final billing = _FixedBilling(
        _playInfo(enabled: false, rails: const Rails(playRestore: true)),
        products: _subscriptions,
        owned: const {'premium'},
        play: _IdlePlay(),
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      expect(find.text('Premium is not on sale right now.'), findsOneWidget);
      expect(find.text('Restore purchases'), findsOneWidget);
      expect(find.text('Manage or cancel subscription'), findsOneWidget);
      expect(find.text('Choose a plan'), findsNothing);
      expect(find.text('Buy'), findsNothing);
      expect(find.text('Enter a code'), findsNothing);
    });

    testWidgets('with sales and restores off, there is no Restore', (
      tester,
    ) async {
      final billing = _FixedBilling(
        _playInfo(enabled: false, rails: Rails.none),
        play: _IdlePlay(),
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      expect(find.text('Restore purchases'), findsNothing);
      expect(find.text('Manage or cancel subscription'), findsNothing);
    });
  });

  // An offer from Google Play (test/play_offers_test.dart) leads with its
  // first price, says how long it lasts, and says what the plan costs
  // after it, as Google Play's subscriptions policy asks. Every number is
  // Play's.
  group('a Play offer', () {
    PlayProduct offered(PlayIntro intro) => PlayProduct(
      productId: 'premium',
      basePlanId: 'p30',
      price: 'EUR 4,99',
      renews: true,
      billingPeriod: 'P1M',
      intro: intro,
    );

    Future<void> show(
      WidgetTester tester,
      PlayIntro intro, {
      String locale = 'en',
      bool showSavings = false,
    }) async {
      final billing = _FixedBilling(
        BillingInfo(
          enabled: true,
          plans: const [_plan, _yearPlan],
          rails: const Rails(googlePlay: true, codes: true),
          showSavings: showSavings,
        ),
        products: [offered(intro), _subscriptions.last],
        play: _IdlePlay(),
      );
      await tester.pumpWidget(
        _app(billing, const PremiumScreen(), locale: locale),
      );
      await tester.pump();
    }

    testWidgets('leads with the first price and says what follows', (
      tester,
    ) async {
      _tall(tester);
      await show(
        tester,
        const PlayIntro(price: 'EUR 0,99', billingPeriod: 'P1M'),
      );

      // On the chip, in the panel and in the timeline.
      expect(find.text('EUR 0,99'), findsNWidgets(3));
      expect(find.text('First month only'), findsOneWidget);
      expect(find.text('First month'), findsOneWidget);
      expect(find.text('After that, every month'), findsOneWidget);
      expect(find.text('Until you cancel'), findsOneWidget);
      expect(
        find.text(
          'Then EUR 4,99 every month. Renews automatically. '
          'Cancel anytime in Google Play.',
        ),
        findsOneWidget,
      );
      expect(find.text('Buy 1 month for EUR 0,99'), findsOneWidget);
      // The plan's own price only in the timeline: with the savings switch
      // off nothing is struck through and no percent shows.
      expect(find.text('EUR 4,99'), findsOneWidget);
      expect(find.byKey(PremiumPricePanel.struckKey), findsNothing);
      expect(find.textContaining('% off'), findsNothing);
      // The yearly plan has no offer and reads as before.
      expect(find.text('EUR 39,99'), findsOneWidget);
      expect(find.byKey(PremiumBuyButton.buttonKey), findsOneWidget);
    });

    testWidgets('a free trial reads Free, for Play\'s number of days', (
      tester,
    ) async {
      _tall(tester);
      await show(
        tester,
        const PlayIntro(price: 'Free', billingPeriod: 'P7D', free: true),
      );

      // On the chip, as the panel's price and in the timeline.
      expect(find.text('Free'), findsNWidgets(3));
      expect(find.text('First 7 days only'), findsOneWidget);
      expect(find.text('First 7 days'), findsOneWidget);
      expect(find.text('After that, every month'), findsOneWidget);
      expect(find.text('Start free trial'), findsOneWidget);
      expect(
        find.text(
          'Then EUR 4,99 every month. Renews automatically. '
          'Cancel anytime in Google Play.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('% off'), findsNothing);
    });

    testWidgets('several months at the first price', (tester) async {
      _tall(tester);
      await show(
        tester,
        const PlayIntro(price: 'EUR 1,99', billingPeriod: 'P1M', cycles: 3),
      );

      expect(find.text('First 3 months only'), findsOneWidget);
      expect(find.text('First 3 months'), findsOneWidget);
      // The first price repeats each month.
      expect(find.text('EUR 1,99 per month'), findsOneWidget);
      // Play charges one month's price first.
      expect(find.text('Buy 1 month for EUR 1,99'), findsOneWidget);
    });

    testWidgets('the saving shows only when the offer carries it and the '
        'backend\'s savings switch is on', (tester) async {
      _tall(tester);
      const intro = PlayIntro(
        price: 'EUR 0,99',
        billingPeriod: 'P1M',
        savingsPercent: 80,
      );
      await show(tester, intro, showSavings: true);
      // On the chip's tab and in the panel's badge, always with its word.
      expect(find.text('80% off'), findsNWidgets(2));
      expect(find.byKey(PremiumPricePanel.struckKey), findsOneWidget);

      await show(tester, intro);
      expect(find.textContaining('80'), findsNothing);
      expect(find.byKey(PremiumPricePanel.struckKey), findsNothing);

      await show(
        tester,
        const PlayIntro(price: 'EUR 0,99', billingPeriod: 'P1M'),
        showSavings: true,
      );
      expect(find.textContaining('% off'), findsNothing);
      expect(find.byKey(PremiumPricePanel.struckKey), findsNothing);
    });

    testWidgets('in Persian, with Persian digits in the app\'s own words and '
        'Play\'s prices as Play wrote them', (tester) async {
      _tall(tester);
      await show(
        tester,
        const PlayIntro(
          price: 'EUR 0,99',
          billingPeriod: 'P1M',
          cycles: 2,
          savingsPercent: 80,
        ),
        locale: 'fa',
        showSavings: true,
      );

      // Play's prices as Play wrote them, left to right.
      final price = find.byKey(PremiumPricePanel.priceKey);
      expect(tester.widget<Text>(price).data, 'EUR 0,99');
      expect(
        tester
            .widget<Directionality>(
              find
                  .ancestor(of: price, matching: find.byType(Directionality))
                  .first,
            )
            .textDirection,
        TextDirection.ltr,
      );
      // The app's own numbers in Persian digits.
      expect(_chipCounts(tester), ['۱', '۱۲']);
      expect(find.textContaining('۲'), findsWidgets);
      expect(find.textContaining('2'), findsNothing);
      expect(find.textContaining('80'), findsNothing);
    });
  });

  // The channel APK runs the same code, signed with our upload key. Google
  // Play refuses to sell in it, so it shows no Play part at all.
  group('a copy Google did not sign', () {
    testWidgets('shows Enter a code and one line about the Google Play '
        'version, and nothing else to buy', (tester) async {
      final billing = _FixedBilling(
        _info(),
        products: _playProducts,
        play: _IdlePlay(),
        googleSigned: false,
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      expect(find.text(_needsPlayVersion), findsOneWidget);
      expect(find.text('Enter a code'), findsOneWidget);
      expect(find.text('Choose a plan'), findsNothing);
      expect(find.text('EUR 4,99'), findsNothing);
      expect(find.text('Buy'), findsNothing);
      expect(find.text('Restore purchases'), findsNothing);
      expect(find.text('Manage or cancel subscription'), findsNothing);
      _expectNoOtherWayToPay();

      // The code box comes first, and the line follows it.
      expect(
        tester.getTopLeft(find.text('Enter a code')).dy,
        lessThan(tester.getTopLeft(find.text(_needsPlayVersion)).dy),
      );
    });

    testWidgets('names no other way to pay, even when an older backend '
        'sends crypto and Telegram', (tester) async {
      final billing = _FixedBilling(
        _olderAnswer(),
        play: _IdlePlay(),
        googleSigned: false,
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      expect(find.text(_needsPlayVersion), findsOneWidget);
      expect(find.text('Enter a code'), findsOneWidget);
      expect(find.text('Restore purchases'), findsNothing);
      _expectNoOtherWayToPay();
    });

    testWidgets('says it in Persian', (tester) async {
      final billing = _FixedBilling(_info(), googleSigned: false);
      await tester.pumpWidget(
        _app(billing, const PremiumScreen(), locale: 'fa'),
      );
      await tester.pump();

      expect(
        find.text(
          'برای خرید از طریق گوگل پلی به نسخه گوگل پلی فورتیوا نیاز دارید.',
        ),
        findsOneWidget,
      );
      expect(find.text('وارد کردن کد'), findsOneWidget);
    });

    // Every copy sends store=play, so the backend's codes rail decides the
    // code box here as well (BILLING_PLAY_CODES on the backend). The channel
    // APKs of 1.6.16 and 1.6.17 sent store=direct and got the box whatever
    // that setting said.
    testWidgets('the code box shows only when the backend allows it, as in '
        'the copy Google signed', (tester) async {
      final billing = _FixedBilling(
        _info(rails: const Rails(googlePlay: true)),
        play: _IdlePlay(),
        googleSigned: false,
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      expect(find.text(_needsPlayVersion), findsOneWidget);
      expect(find.text('Enter a code'), findsNothing);
    });

    testWidgets('with nothing sold through Play, the line is left out', (
      tester,
    ) async {
      final billing = _FixedBilling(
        _info(rails: const Rails(codes: true)),
        googleSigned: false,
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      expect(find.text(_needsPlayVersion), findsNothing);
      expect(find.text('Enter a code'), findsOneWidget);
    });

    testWidgets('with sales off, it says nothing is on sale and shows no '
        'Restore', (tester) async {
      final billing = _FixedBilling(
        _olderAnswer(enabled: false),
        play: _IdlePlay(),
        googleSigned: false,
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      expect(find.text('Premium is not on sale right now.'), findsOneWidget);
      expect(find.text(_needsPlayVersion), findsNothing);
      expect(find.text('Restore purchases'), findsNothing);
      expect(find.text('Manage or cancel subscription'), findsNothing);
    });

    testWidgets('a Premium device still sees its key and status', (
      tester,
    ) async {
      final billing = _FixedBilling(
        _info(
          premium: Premium(
            active: true,
            until: DateTime.utc(2026, 11, 8, 10),
            source: 'stars',
            code: 'K7QD-3MWX-9TZB-H2CF',
          ),
        ),
        googleSigned: false,
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      expect(find.text('Premium is on'), findsOneWidget);
      expect(find.text('Activated with a key'), findsOneWidget);
      expect(find.text('K7QD-3MWX-9TZB-H2CF'), findsOneWidget);
      _expectNoOtherWayToPay();
    });
  });

  group('status', () {
    testWidgets('an active Premium shows its end, its source and its key', (
      tester,
    ) async {
      final billing = _FixedBilling(
        _info(
          premium: Premium(
            active: true,
            until: DateTime.utc(2026, 11, 8, 10),
            source: 'voucher',
            code: 'K7QD-3MWX-9TZB-H2CF',
          ),
        ),
        products: _playProducts,
        play: _IdlePlay(),
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      expect(find.text('Premium is on'), findsOneWidget);
      expect(find.text('Unlimited data until Nov 8, 2026'), findsOneWidget);
      expect(find.text('Activated with a key'), findsOneWidget);
      expect(find.text('Your key'), findsOneWidget);
      expect(find.text('K7QD-3MWX-9TZB-H2CF'), findsOneWidget);
      expect(
        find.text(
          'A key can move to another phone only a limited number of times.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('in Persian the end is on the Jalali calendar', (tester) async {
      final billing = _FixedBilling(
        _info(
          premium: Premium(
            active: true,
            until: DateTime.utc(2026, 11, 8, 10),
            source: 'voucher',
          ),
        ),
        products: _playProducts,
        play: _IdlePlay(),
      );
      await tester.pumpWidget(
        _app(billing, const PremiumScreen(), locale: 'fa'),
      );
      await tester.pump();
      expect(find.text('حجم نامحدود تا ۱۷ آبان ۱۴۰۵'), findsOneWidget);
    });

    for (final source in ['crypto', 'stars', 'card']) {
      for (final signed in [true, false]) {
        testWidgets('every copy calls $source Premium a key (signed by '
            'Google: $signed)', (tester) async {
          // It reaches the app only as a typed key, and no copy names a way
          // to pay outside Google Play.
          final billing = _FixedBilling(
            _info(premium: Premium(active: true, source: source)),
            products: _playProducts,
            play: _IdlePlay(),
            googleSigned: signed,
          );
          await tester.pumpWidget(_app(billing, const PremiumScreen()));
          await tester.pump();

          expect(find.text('Activated with a key'), findsOneWidget);
          _expectNoOtherWayToPay();
        });
      }
    }

    testWidgets('Premium days from an event are named so', (tester) async {
      final billing = _FixedBilling(
        _info(
          premium: Premium(
            active: true,
            until: DateTime(2026, 11, 15),
            source: 'event_gift',
          ),
        ),
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();
      expect(find.text('A gift from an event'), findsOneWidget);
      await tester.pumpWidget(
        _app(billing, const PremiumScreen(), locale: 'fa'),
      );
      await tester.pump();
      expect(find.text('هدیه مناسبتی'), findsOneWidget);
    });

    testWidgets('the move limit is the one the backend sends', (tester) async {
      await tester.pumpWidget(
        _app(
          _FixedBilling(_info()),
          const Scaffold(
            body: PremiumKeyCard(
              code: 'K7QD-3MWX-9TZB-H2CF',
              moveLimit: 3,
              moveWindowDays: 30,
            ),
          ),
        ),
      );
      expect(
        find.text('A key can move to another phone up to 3 times in 30 days.'),
        findsOneWidget,
      );
    });

    group('a key on several devices', () {
      const oneDeviceHint =
          'Keep this key safe. Enter it on another phone to move Premium '
          'there.';
      const threeDevicesHint =
          'Keep this key safe. It works on 3 devices at once: enter it on '
          'each of them.';
      const movesLine =
          'A key can move to another phone up to 3 times in 30 days.';

      Widget card(int? devices, {String locale = 'en'}) => _app(
        _FixedBilling(_info()),
        Scaffold(
          body: PremiumKeyCard(
            code: 'K7QD-3MWX-9TZB-H2CF',
            devices: devices,
            moveLimit: 3,
            moveWindowDays: 30,
          ),
        ),
        locale: locale,
      );

      testWidgets('says how many and to enter it on each of them', (
        tester,
      ) async {
        // Entering it on another device adds that device and keeps
        // Premium here, so the hint about moving Premium would be wrong.
        // Nor does it ever move: the backend keeps it on the devices it
        // was first entered on, so the move limit is not shown either.
        await tester.pumpWidget(card(3));

        expect(find.text(threeDevicesHint), findsOneWidget);
        expect(find.text(oneDeviceHint), findsNothing);
        expect(find.text(movesLine), findsNothing);
        expect(find.textContaining('can move'), findsNothing);
      });

      for (final devices in <int?>[null, 1]) {
        testWidgets('a key on one device, or no count (devices: $devices), '
            'keeps the hint about moving it', (tester) async {
          await tester.pumpWidget(card(devices));

          expect(find.text(oneDeviceHint), findsOneWidget);
          expect(find.textContaining('at once'), findsNothing);
          expect(find.text(movesLine), findsOneWidget);
        });
      }

      testWidgets('the count is the plural the language needs', (tester) async {
        await tester.pumpWidget(card(5, locale: 'ru'));
        expect(find.textContaining('на 5 устройствах:'), findsOneWidget);

        await tester.pumpWidget(card(21, locale: 'ru'));
        expect(find.textContaining('на 21 устройстве:'), findsOneWidget);

        await tester.pumpWidget(card(2, locale: 'de'));
        expect(
          find.textContaining('auf 2 Geräten gleichzeitig'),
          findsOneWidget,
        );
      });

      testWidgets('the count is in the language\'s own digits', (tester) async {
        await tester.pumpWidget(card(3, locale: 'fa'));

        expect(find.textContaining('روی ۳ دستگاه'), findsOneWidget);
        // The key itself keeps Latin digits: it is typed on another device.
        expect(find.text('K7QD-3MWX-9TZB-H2CF'), findsOneWidget);
      });

      testWidgets('the Premium screen passes the count from the backend', (
        tester,
      ) async {
        final billing = _FixedBilling(
          _info(
            premium: const Premium(
              active: true,
              source: 'crypto',
              code: 'K7QD-3MWX-9TZB-H2CF',
              devices: 3,
            ),
          ),
        );
        await tester.pumpWidget(_app(billing, const PremiumScreen()));
        await tester.pump();

        expect(find.text('K7QD-3MWX-9TZB-H2CF'), findsOneWidget);
        expect(
          find.textContaining('It works on 3 devices at once'),
          findsOneWidget,
        );
        expect(find.text(oneDeviceHint), findsNothing);
      });
    });

    group('a Google Play purchase', () {
      const otherDevicesLine =
          'Works on your other devices too, through Google Play. Just open '
          'Fortiva there.';

      testWidgets('has no key to show, and says it works on the other '
          'devices too', (tester) async {
        final billing = _FixedBilling(
          _info(
            premium: Premium(
              active: true,
              until: DateTime.utc(2026, 11, 8, 10),
              source: 'google_play',
              autoRenewing: true,
            ),
          ),
          products: _playProducts,
          play: _IdlePlay(),
        );
        await tester.pumpWidget(_app(billing, const PremiumScreen()));
        await tester.pump();

        expect(find.text('Paid through Google Play'), findsOneWidget);
        expect(find.text(otherDevicesLine), findsOneWidget);
        // Nothing to type on another device, and nothing that moves.
        expect(find.byType(PremiumKeyCard), findsNothing);
        expect(find.textContaining('Keep this key safe'), findsNothing);
        expect(find.textContaining('can move'), findsNothing);
        _expectNoOtherWayToPay();
      });

      testWidgets('Premium from a key does not say so', (tester) async {
        final billing = _FixedBilling(
          _info(
            premium: const Premium(
              active: true,
              source: 'crypto',
              code: 'K7QD-3MWX-9TZB-H2CF',
              devices: 3,
            ),
          ),
        );
        await tester.pumpWidget(_app(billing, const PremiumScreen()));
        await tester.pump();

        expect(find.text(otherDevicesLine), findsNothing);
        expect(find.textContaining('other devices too'), findsNothing);
      });

      testWidgets('Restore on one device too many says so and points to '
          'Support', (tester) async {
        final billing = _RestoreBilling(
          _info(),
          RestoreOutcome.devicesFull,
          products: _playProducts,
          play: _IdlePlay(),
        );
        await tester.pumpWidget(_app(billing, const PremiumScreen()));
        await tester.pump();

        final restore = find.text('Restore purchases');
        await tester.scrollUntilVisible(restore, 100);
        await tester.tap(restore);
        await tester.pump();
        await tester.pump();

        expect(
          find.text(
            'This purchase is already on as many devices as it can be. '
            'Write to «Support» and we will help.',
          ),
          findsOneWidget,
        );
      });
    });

    testWidgets('a load that fails says so and offers to try again', (
      tester,
    ) async {
      final billing = BillingState(
        service: BillingService(client: _noBackend()),
        playBilling: () => null,
        googleSigned: () async => false,
        deviceId: () async => 'DEV-1',
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      // Waiting for the first load, not failed yet.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.text(
          'Could not load Premium. Check your connection and try again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Try again'), findsOneWidget);
      expect(find.text('Enter a code'), findsNothing);
    });

    testWidgets('with sales off and no Premium, nothing is on sale', (
      tester,
    ) async {
      final billing = _FixedBilling(_info(enabled: false));
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();

      expect(find.text('Premium is not on sale right now.'), findsOneWidget);
      expect(find.text('Enter a code'), findsNothing);
      expect(find.text('Choose a plan'), findsNothing);
    });

    testWidgets('a plan with no length from the backend names none', (
      tester,
    ) async {
      // A Play product that does not renew, so the title is the plan's.
      final billing = _FixedBilling(
        const BillingInfo(
          enabled: true,
          plans: [
            Plan(
              code: 'p',
              google: PlayProductRef(productId: 'premium', basePlanId: 'p30'),
            ),
          ],
          rails: _everything,
        ),
        products: _playProducts,
        play: _IdlePlay(),
      );
      await tester.pumpWidget(_app(billing, const PremiumScreen()));
      await tester.pump();
      expect(find.text('Unlimited data'), findsWidgets);
      expect(find.textContaining('days'), findsNothing);
    });
  });

  group('what the screen leads with', () {
    for (final (source, headline) in [
      (PremiumSource.settings, 'Get unlimited data'),
      (PremiumSource.topChip, 'Get unlimited data'),
      (PremiumSource.calmCard, 'Get unlimited data'),
      (PremiumSource.limitSheet, 'No daily limit'),
      (PremiumSource.serverCard, 'No daily limit'),
      (PremiumSource.quotaLine, 'No daily limit'),
      (PremiumSource.quotaCard, 'No daily limit'),
      (PremiumSource.spentNotice, 'No daily limit'),
    ]) {
      testWidgets('opened from ${source.wire}: $headline', (tester) async {
        await tester.pumpWidget(
          _app(
            _FixedBilling(_info(), products: _playProducts, play: _IdlePlay()),
            PremiumScreen(source: source),
          ),
        );
        await tester.pump();
        expect(find.text(headline), findsOneWidget);
      });
    }

    testWidgets('opened from a locked location, it names the place', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          _FixedBilling(_info(), products: _playProducts, play: _IdlePlay()),
          const PremiumScreen(
            source: PremiumSource.lockedServer,
            place: 'Helsinki',
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Unlock Helsinki with Premium'), findsOneWidget);
    });

    testWidgets('says under the plans that the free plan keeps working', (
      tester,
    ) async {
      _tall(tester);
      await tester.pumpWidget(
        _app(
          _FixedBilling(_info(), products: _playProducts, play: _IdlePlay()),
          const PremiumScreen(),
        ),
      );
      await tester.pump();
      final line = find.text('The free plan keeps working without Premium.');
      expect(line, findsOneWidget);
      expect(
        tester.getTopLeft(line).dy,
        greaterThan(
          tester.getBottomLeft(find.byKey(PremiumPricePanel.panelKey)).dy,
        ),
      );
    });

    testWidgets('does not say it to a Premium device', (tester) async {
      await tester.pumpWidget(
        _app(
          _FixedBilling(
            _info(premium: const Premium(active: true)),
            products: _playProducts,
            play: _IdlePlay(),
          ),
          const PremiumScreen(),
        ),
      );
      await tester.pump();
      expect(
        find.text('The free plan keeps working without Premium.'),
        findsNothing,
      );
    });

    testWidgets('has a back button from the first frame', (tester) async {
      final billing = _FixedBilling(
        _info(),
        products: _playProducts,
        play: _IdlePlay(),
      );
      await tester.pumpWidget(
        _app(
          billing,
          Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  PremiumScreen.open(context, source: PremiumSource.topChip),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.byType(BackButton), findsOneWidget);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(PremiumScreen), findsNothing);
    });

    testWidgets('tells billing where it was opened from, until it closes, '
        'so a purchase made on it carries that', (tester) async {
      final billing = _FixedBilling(
        _info(),
        products: _playProducts,
        play: _IdlePlay(),
      );
      await tester.pumpWidget(
        _app(
          billing,
          Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) =>
                      const PremiumScreen(source: PremiumSource.calmCard),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(billing.open, [PremiumSource.calmCard]);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(billing.open, isEmpty);
    });
  });

  // No copy has a Renew button: a Google Play subscription is turned back
  // on in Google Play, and a key is bought outside the app.
  group('when Premium ends', () {
    for (final signed in [true, false]) {
      testWidgets('a key about to end names the end alone, with no call to '
          'renew (signed by Google: $signed)', (tester) async {
        final until = DateTime.now().add(const Duration(hours: 20));
        await tester.pumpWidget(
          _app(
            _FixedBilling(
              BillingInfo(
                enabled: true,
                premium: Premium(active: true, until: until, source: 'voucher'),
                plans: const [_plan],
                rails: _everything,
                renewal: Renewal(until: until, noticeHours: 72),
              ),
              products: _playProducts,
              play: _IdlePlay(),
              googleSigned: signed,
            ),
            const PremiumScreen(),
          ),
        );
        await tester.pump();
        expect(find.textContaining('Unlimited data until'), findsOneWidget);
        expect(find.textContaining('Renew'), findsNothing);
      });
    }

    testWidgets('after the end it says when Premium ended', (tester) async {
      await tester.pumpWidget(
        _app(
          _FixedBilling(
            BillingInfo(
              enabled: true,
              plans: const [_plan],
              rails: _everything,
              renewal: Renewal(endedAt: DateTime.utc(2026, 11, 8, 10)),
            ),
            products: _playProducts,
            play: _IdlePlay(),
          ),
          const PremiumScreen(),
        ),
      );
      await tester.pump();
      expect(
        find.text('Premium ended on Nov 8, 2026. Your free plan is back.'),
        findsOneWidget,
      );
    });
  });

  // The look of the screen: what the redesign keeps true on purpose.
  group('the look', () {
    Widget themed(BillingState billing, {String locale = 'en'}) =>
        MultiProvider(
          providers: [
            ChangeNotifierProvider<BillingState>.value(value: billing),
            ChangeNotifierProvider<DedicatedState>.value(
              value: _FakeDedicated(),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            locale: Locale(locale),
            theme: appThemeFor(Locale(locale)),
            home: const PremiumScreen(),
          ),
        );

    testWidgets('in Persian the chips run from the right, and Play\'s '
        'prices read left to right', (tester) async {
      _tall(tester);
      final billing = _FixedBilling(
        _playInfo(),
        products: _subscriptions,
        play: _IdlePlay(),
      );
      await tester.pumpWidget(themed(billing, locale: 'fa'));
      await tester.pump();
      final one = find.text('۱');
      final twelve = find.text('۱۲');
      // The shortest plan at the right, where a right to left page starts.
      expect(
        tester.getRect(one).left,
        greaterThan(tester.getRect(twelve).right),
      );
      final price = find.byKey(PremiumPricePanel.priceKey);
      expect(
        tester
            .widget<Directionality>(
              find
                  .ancestor(of: price, matching: find.byType(Directionality))
                  .first,
            )
            .textDirection,
        TextDirection.ltr,
      );
    });

    testWidgets('Buy is one full-width button, solid brand behind white '
        'text, at least 56 high', (tester) async {
      final billing = _FixedBilling(
        _playInfo(),
        products: _subscriptions,
        play: _IdlePlay(),
      );
      await tester.pumpWidget(themed(billing));
      await tester.pump();
      final buy = find.byKey(PremiumBuyButton.buttonKey);
      expect(buy, findsOneWidget);
      expect(tester.getSize(buy).height, greaterThanOrEqualTo(56));
      // The page is 800 wide with 16 on each side.
      expect(tester.getSize(buy).width, closeTo(800 - 32, 0.5));
      final style = tester.widget<FilledButton>(buy).style!;
      expect(style.backgroundColor!.resolve({}), AppDesign.brand);
      expect(style.foregroundColor!.resolve({}), AppDesign.onBrand);
      // No gradient behind its words.
      expect(
        find.descendant(
          of: buy,
          matching: find.byWidgetPredicate(
            (w) =>
                w is DecoratedBox &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).gradient != null,
          ),
        ),
        findsNothing,
      );
    });

    testWidgets('the offer leads with the shield, and a Premium device with '
        'its status', (tester) async {
      await tester.pumpWidget(
        themed(
          _FixedBilling(
            _playInfo(),
            products: _subscriptions,
            play: _IdlePlay(),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(Image), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Get unlimited data')).dy,
        lessThan(tester.getTopLeft(find.byType(PremiumTermChips)).dy),
      );

      await tester.pumpWidget(
        themed(
          _FixedBilling(
            _playInfo(
              premium: Premium(active: true, until: DateTime(2026, 11, 8)),
            ),
            products: _subscriptions,
            play: _IdlePlay(),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(Image), findsNothing);
      expect(find.text('Get unlimited data'), findsNothing);
      expect(
        tester.getTopLeft(find.text('Premium is on')).dy,
        lessThan(tester.getTopLeft(find.byType(PremiumTermChips)).dy),
      );
    });

    testWidgets('Restore stays a button while it runs, with a spinner in '
        'it, and a second tap does nothing', (tester) async {
      final play = _SlowPlay();
      final billing = _FixedBilling(
        _info(),
        products: _playProducts,
        play: play,
      );
      await tester.pumpWidget(themed(billing));
      await tester.pump();
      final restore = find.ancestor(
        of: find.text('Restore purchases'),
        matching: find.byWidgetPredicate((w) => w is TextButton),
      );
      expect(
        find.descendant(
          of: restore,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );

      await tester.tap(find.text('Restore purchases'));
      await tester.pump();
      expect(billing.isRestoring, isTrue);
      // Enabled, so a TV remote keeps its focus on it.
      expect(tester.widget<TextButton>(restore).onPressed, isNotNull);
      expect(
        find.descendant(
          of: restore,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Restore purchases'));
      await tester.pump();
      // The second tap reached no restore, so no "not available" line.
      expect(
        find.text('Google Play is not available right now. Try again later.'),
        findsNothing,
      );

      play.answer.complete(true);
      await tester.pump();
      await tester.pump();
      expect(billing.isRestoring, isFalse);
      expect(
        find.text('Google Play has no purchase to restore.'),
        findsOneWidget,
      );
    });

    testWidgets('during a purchase Buy spins and keeps its words, a second '
        'tap buys nothing, and the selection is locked', (tester) async {
      final billing = _FlowBilling(
        _playInfo(),
        products: _subscriptions,
        play: _IdlePlay(),
      );
      await tester.pumpWidget(themed(billing));
      await tester.pump();
      final buy = find.byKey(PremiumBuyButton.buttonKey);
      final spinner = find.descendant(
        of: buy,
        matching: find.byType(CircularProgressIndicator),
      );
      expect(spinner, findsNothing);

      await tester.tap(buy);
      await tester.pump();
      expect(billing.bought, ['unlimited_30d']);
      expect(spinner, findsOneWidget);
      expect(find.text('Buy 1 month for EUR 4,99'), findsOneWidget);
      // Enabled while Play's sheet is open, so a TV remote keeps its
      // focus, and a second tap buys nothing.
      expect(tester.widget<FilledButton>(buy).onPressed, isNotNull);
      await tester.tap(buy);
      await tester.pump();
      expect(billing.bought, ['unlimited_30d']);
      // The plan being bought stays selected. (The spinner never
      // settles, so the test waits out the cross-fade.)
      await tester.tap(find.text('12'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Buy 1 month for EUR 4,99'), findsOneWidget);

      billing.setBusy(false);
      await tester.pump();
      expect(spinner, findsNothing);
      await tester.tap(find.text('12'));
      await tester.pumpAndSettle();
      expect(find.text('Buy 12 months for EUR 39,99'), findsOneWidget);
    });
  });
}
