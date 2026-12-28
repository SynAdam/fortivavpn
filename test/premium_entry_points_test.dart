import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/billing_service.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/core/design_system.dart';
import 'package:fortiva_vpn/core/form_factor.dart';
import 'package:fortiva_vpn/core/state/app_config_state.dart';
import 'package:fortiva_vpn/core/state/billing_state.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/core/state/referral_state.dart';
import 'package:fortiva_vpn/api/referral_service.dart';
import 'package:fortiva_vpn/data/models/app_config.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/my_servers_screen.dart';
import 'package:fortiva_vpn/screens/premium_picker.dart';
import 'package:fortiva_vpn/screens/premium_screen.dart';
import 'package:fortiva_vpn/screens/settings_screen.dart';
import 'package:fortiva_vpn/services/play_billing.dart';
import 'package:fortiva_vpn/widgets/premium_offers.dart';
import 'package:fortiva_vpn/widgets/quota_card.dart';
import 'package:fortiva_vpn/widgets/settings_premium_card.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The ways into the Premium screen: the card at the top of Settings, and
/// "Get unlimited" on the quota card and on the spent-allowance notice. On
/// My servers neither the quota card nor the notice has one of its own
/// while the Premium card is at the top (the owner, 2026-12-22).
///
/// Payments ship dark. A backend with sales off (the default) or one that
/// cannot be reached shows nothing new, with one exception: a device that
/// has Premium always gets the card, so a paying user can read and copy
/// their key whatever the backend has done to sales.
///
/// "Get unlimited" shows only when this copy can buy something here, and
/// never to a device that has Premium. The backend can turn sales on and
/// offer only the code box. Then the card reads "Enter a code" and opens
/// the code dialog straight away, with no price and no word about buying.
/// So does a copy that cannot buy through Google Play (googleSigned false
/// here), such as the APK posted in the Telegram channel: it is offered
/// nothing to buy anywhere, and the code box stays one tap away.
///
/// My servers also has the Settings card at its top, from the first open
/// (the owner, 2026-12-22), and the locked Premium locations with the
/// crown after this device's own servers, which the backend turns on with
/// their surface. Both hide for sales off, a Premium device, the codes-only
/// answer, a copy that cannot buy and a TV.
///
/// Every way in, old and new, needs the backend's offer block
/// (BillingState.offersAllowed), and with no block nobody is offered
/// Premium. Where the phone is plays no part, see
/// test/offers_every_country_test.dart.

/// Billing with a fixed answer. [googleSigned] is what the signature check
/// said: true for the copy Google Play signed, which has a Play to sell
/// through, and false for any other copy.
class _FixedBilling extends BillingState {
  _FixedBilling(
    BillingInfo info, {
    PlayBilling? play,
    Set<String> owned = const {},
    bool googleSigned = true,
  }) : super(
         service: BillingService(
           client: ApiClient.forTest(
             direct: MockClient((_) async => throw http.ClientException('no')),
           ),
         ),
         playBilling: () => play ?? _IdlePlay(),
         deviceId: () async => 'DEV-1',
       ) {
    adoptForTest(info, owned: owned, googleSigned: googleSigned);
    adoptWorkedForTest();
  }

  @override
  Future<void> refresh() async {}
}

/// A plan Google Play sells.
const _playPlan = Plan(
  code: 'unlimited_30d',
  google: PlayProductRef(productId: 'premium', basePlanId: 'p30'),
);

/// Sales on, with something to buy through Google Play, and the backend's
/// offer block.
const _on = BillingInfo(
  enabled: true,
  plans: [_playPlan],
  rails: Rails(googlePlay: true, codes: true),
  upsell: Upsell(),
);

/// [_on] without the offer block. Nothing offers Premium.
const _onNoBlock = BillingInfo(
  enabled: true,
  plans: [_playPlan],
  rails: Rails(googlePlay: true, codes: true),
);

const _off = BillingInfo(enabled: false);
const _onAndPremium = BillingInfo(
  enabled: true,
  premium: Premium(active: true),
  plans: [_playPlan],
  rails: Rails(googlePlay: true, codes: true),
);

/// What the backend answers when it sells nothing to this device: sales
/// on, no plans, and only the code box.
const _codesOnly = BillingInfo(enabled: true, rails: Rails(codes: true));

/// Sales on and nothing at all on offer, not even the code box.
const _nothing = BillingInfo(enabled: true);

/// Sales off, on a device that bought Premium earlier.
const _offAndPremium = BillingInfo(
  enabled: false,
  premium: Premium(active: true, source: 'voucher', code: _key),
);

const _key = 'K7QD-3MWX-9TZB-H2CF';

/// Sales off, and the backend lets the phone restore from Play.
const _offButRestores = BillingInfo(
  enabled: false,
  rails: Rails(playRestore: true),
);

/// A Play that is there and is never used by these tests.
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
  _FakeDedicated(this._fixed);

  final QuotaStatus _fixed;

  @override
  QuotaStatus? get quota => _fixed;

  @override
  bool get isBlocked => _fixed.blocked;

  @override
  bool get isLoading => false;

  @override
  Server? get selectedServer => null;

  @override
  bool get hasServers => false;

  @override
  Future<void> refresh({bool? viaTunnel}) async {}
}

/// With one server of its own.
class _WithServer extends _FakeDedicated {
  _WithServer() : super(_quota());

  @override
  bool get hasServers => true;

  @override
  List<Server> get servers => const [_own];

  @override
  int? pingFor(String serverId) => null;

  @override
  bool isPinging(String serverId) => false;
}

const _own = Server(
  id: 'dedicated-0',
  name: 'Fortiva DE',
  country: 'Germany',
  city: 'Falkenstein',
  connectionUri: 'vless://u@198.51.100.201:443?security=reality#DE',
  flagEmoji: '\u{1F1E9}\u{1F1EA}',
  isDedicated: true,
);

const _helsinki = LockedServer(id: 14, countryCode: 'FI', city: 'Helsinki');

/// [info] with the upsell block naming [surfaces].
BillingInfo _with(
  BillingInfo info,
  Set<UpsellSurface> surfaces, {
  List<LockedServer> locked = const [_helsinki],
}) => BillingInfo(
  enabled: info.enabled,
  premium: info.premium,
  plans: info.plans,
  rails: info.rails,
  upsell: Upsell(surfaces: surfaces, lockedServers: locked),
);

QuotaStatus _quota({bool blocked = false}) => QuotaStatus(
  unlimited: false,
  limitBytes: 5 << 30,
  usedBytes: blocked ? 5 << 30 : 1 << 30,
  remainingBytes: blocked ? 0 : 4 << 30,
  blocked: blocked,
);

const _languages = [
  'ar',
  'bn',
  'de',
  'en',
  'es',
  'fa',
  'fr',
  'hi',
  'id',
  'ja',
  'ko',
  'pt',
  'ru',
  'tr',
  'uk',
  'ur',
  'uz',
  'vi',
  'zh',
];

final _digit = RegExp(r'\p{Nd}', unicode: true);

Widget _app(
  Widget home, {
  BillingState? billing,
  DedicatedState? dedicated,
  AppConfigState? config,
  ReferralState? referrals,
  String locale = 'en',
}) => MultiProvider(
  providers: [
    if (billing != null)
      ChangeNotifierProvider<BillingState>.value(value: billing),
    ChangeNotifierProvider<DedicatedState>.value(
      value: dedicated ?? _FakeDedicated(_quota()),
    ),
    if (config != null)
      ChangeNotifierProvider<AppConfigState>.value(value: config)
    else
      ChangeNotifierProvider<AppConfigState>(
        create: (_) => AppConfigState(
          fetch: () async => throw StateError('no fetch in tests'),
        ),
      ),
    ChangeNotifierProvider<LocaleState>(create: (_) => LocaleState()),
    if (referrals != null)
      ChangeNotifierProvider<ReferralState>.value(value: referrals)
    else
      ChangeNotifierProvider<ReferralState>(create: (_) => ReferralState()),
  ],
  child: MaterialApp(
    localizationsDelegates: S.localizationsDelegates,
    supportedLocales: S.supportedLocales,
    locale: Locale(locale),
    home: home,
  ),
);

/// The app config as it arrives, with invites on or off.
Future<AppConfigState> _config({required bool invites}) async {
  final config = AppConfigState(
    fetch: () async => AppConfig.fromJson({
      'privacy_policy_url': 'https://example.com/privacy',
      'terms_of_service_url': 'https://example.com/terms',
      'eula_url': 'https://example.com/eula',
      'support_email': 'support@example.com',
      'force_update': {
        for (final os in ['ios', 'android'])
          os: {
            'latest_version': '1.6.11',
            'minimum_version': '1.6.9',
            'update_url': 'https://example.com/update',
          },
      },
      'feature_flags': {'enable_referrals': invites},
    }),
  );
  await config.load();
  return config;
}

/// This device's invites, as the invite screen loaded them.
ReferralState _invited({required int bonus, int? most}) =>
    ReferralState()..adoptForTest(
      ReferralStatus(
        code: 'ABC',
        shareUrl: 'https://example.com/i/ABC',
        invitedCount: 0,
        confirmedCount: 0,
        bonusBytes: bonus,
        maxBonusBytes: most,
      ),
    );

/// "Get unlimited" on the quota card.
final _quotaOffer = find.descendant(
  of: find.byType(QuotaCard),
  matching: find.text('Get unlimited'),
);

/// The spent-allowance notice on My servers, and its own "Get unlimited".
final _spentNotice = find.byWidgetPredicate(
  (w) => w.runtimeType.toString() == '_BlockedNotice',
);
final _noticeOffer = find.descendant(
  of: _spentNotice,
  matching: find.text('Get unlimited'),
);

/// What happened to [surface]'s offer, as the events waiting to be sent
/// say.
List<Object?> _actions(BillingState billing, UpsellSurface surface) => [
  for (final e in billing.pendingUpsellEvents)
    if (e['surface'] == surface.wire) e['action'],
];

/// Take the screen away and stop [billing]'s wait before offer events are
/// sent.
Future<void> _done(WidgetTester tester, BillingState billing) async {
  await tester.pumpWidget(const SizedBox());
  billing.dispose();
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find.byType(Scrollable).first,
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Settings, the Premium card at the top', () {
    final deleteTile = find.text('Delete account');

    /// [text] in the Premium card.
    Finder inCard(String text) => find.descendant(
      of: find.byType(SettingsPremiumCard),
      matching: find.text(text),
    );

    /// No Premium anywhere in Settings: not at the top, where the card
    /// would be, and not in Account at the end, where the row used to be.
    Future<void> expectNoPremium(WidgetTester tester) async {
      for (final where in ['top', 'Account']) {
        expect(find.byType(SettingsPremiumCard), findsNothing, reason: where);
        for (final text in ['Premium', 'Premium is on', 'Enter a code']) {
          expect(find.text(text), findsNothing, reason: '$text at $where');
        }
        if (where == 'top') await _scrollTo(tester, deleteTile);
      }
    }

    /// Account, at the end, has no Premium row: Premium shows once, in the
    /// card.
    Future<void> expectNotInAccount(WidgetTester tester) async {
      await _scrollTo(tester, deleteTile);
      await tester.pumpAndSettle();
      for (final text in ['Premium', 'Premium is on', 'Enter a code']) {
        expect(
          find.text(text).hitTestable(),
          findsNothing,
          reason: '$text in Account',
        );
      }
    }

    testWidgets('no Premium card while sales are off', (tester) async {
      await tester.pumpWidget(
        _app(const SettingsScreen(), billing: _FixedBilling(_off)),
      );
      await tester.pumpAndSettle();

      await expectNoPremium(tester);
    });

    testWidgets('with sales off, no card shows where the backend lets the '
        'phone restore, even when the Google account pays for a '
        'subscription', (tester) async {
      // The subscription is restored in the background, and the card then
      // shows because the device has Premium.
      await tester.pumpWidget(
        _app(
          const SettingsScreen(),
          billing: _FixedBilling(
            _offButRestores,
            play: _IdlePlay(),
            owned: const {'premium'},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await expectNoPremium(tester);
    });

    testWidgets('no Premium card on a build without payments state', (
      tester,
    ) async {
      await tester.pumpWidget(_app(const SettingsScreen()));
      await tester.pumpAndSettle();

      await expectNoPremium(tester);
    });

    testWidgets('the card offers Premium and opens the Premium screen while '
        'sales are on', (tester) async {
      await tester.pumpWidget(
        _app(const SettingsScreen(), billing: _FixedBilling(_on)),
      );
      await tester.pumpAndSettle();

      // At the top, without a scroll.
      expect(inCard('Premium').hitTestable(), findsOneWidget);
      expect(inCard('Unlimited data with no daily limit'), findsOneWidget);
      expect(inCard('Get unlimited'), findsOneWidget);

      await tester.tap(find.byType(SettingsPremiumCard));
      await tester.pumpAndSettle();
      expect(find.byType(PremiumScreen), findsOneWidget);
      expect(
        tester.widget<PremiumScreen>(find.byType(PremiumScreen)).source,
        PremiumSource.settings,
      );
    });

    testWidgets('Account has no Premium row while the card offers Premium', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(const SettingsScreen(), billing: _FixedBilling(_on)),
      );
      await tester.pumpAndSettle();

      await expectNotInAccount(tester);
    });

    testWidgets('with no offer block, the card reads Enter a code', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(const SettingsScreen(), billing: _FixedBilling(_onNoBlock)),
      );
      await tester.pumpAndSettle();

      expect(inCard('Enter a code'), findsOneWidget);
      expect(find.text('Premium'), findsNothing);
    });

    testWidgets('in a copy that cannot buy through Google Play, the card '
        'reads Enter a code and opens the code dialog', (tester) async {
      await tester.pumpWidget(
        _app(
          const SettingsScreen(),
          billing: _FixedBilling(_on, googleSigned: false),
        ),
      );
      await tester.pumpAndSettle();

      expect(inCard('Enter a code'), findsOneWidget);
      expect(find.text('Premium'), findsNothing);
      expect(find.text('Unlimited data with no daily limit'), findsNothing);

      await tester.tap(find.byType(SettingsPremiumCard));
      await tester.pumpAndSettle();
      expect(find.byType(PremiumScreen), findsNothing);
      expect(find.byType(AlertDialog), findsOneWidget);
    });

    testWidgets('where Play says it cannot sell, the card reads Enter a '
        'code', (tester) async {
      final billing = _FixedBilling(_on)
        ..adoptForTest(_on, playAvailable: false);
      await tester.pumpWidget(_app(const SettingsScreen(), billing: billing));
      await tester.pumpAndSettle();

      expect(inCard('Enter a code'), findsOneWidget);
      expect(find.text('Premium'), findsNothing);
    });

    testWidgets('a Premium device keeps its card in a copy that cannot buy '
        'through Google Play', (tester) async {
      await tester.pumpWidget(
        _app(
          const SettingsScreen(),
          billing: _FixedBilling(_onAndPremium, googleSigned: false),
        ),
      );
      await tester.pumpAndSettle();

      expect(inCard('Premium is on'), findsOneWidget);
      expect(inCard('Unlimited data'), findsOneWidget);
    });

    testWidgets('turning off diagnostics drops the offer events waiting', (
      tester,
    ) async {
      final billing = _FixedBilling(_on)
        ..logUpsell(UpsellSurface.topChip, UpsellAction.shown);
      expect(billing.pendingUpsellEvents, hasLength(1));
      await tester.pumpWidget(_app(const SettingsScreen(), billing: billing));
      await tester.pumpAndSettle();
      // Not the one above it, which blocks adult content.
      final share = find.descendant(
        of: find.ancestor(
          of: find.text('Share connection diagnostics'),
          matching: find.byType(MergeSemantics),
        ),
        matching: find.byType(Switch),
      );
      await _scrollTo(tester, share);
      await tester.ensureVisible(share);
      await tester.pumpAndSettle();

      await tester.tap(share);
      await tester.pumpAndSettle();
      expect(billing.pendingUpsellEvents, isEmpty);
      billing.logUpsell(UpsellSurface.topChip, UpsellAction.tapped);
      expect(billing.pendingUpsellEvents, isEmpty);
      await tester.pumpWidget(const SizedBox());
      billing.dispose();
    });

    testWidgets('a Premium device sees that it is on', (tester) async {
      await tester.pumpWidget(
        _app(const SettingsScreen(), billing: _FixedBilling(_onAndPremium)),
      );
      await tester.pumpAndSettle();

      expect(inCard('Premium is on'), findsOneWidget);
      // Status, not an offer.
      expect(find.text('Get unlimited'), findsNothing);
      await expectNotInAccount(tester);
    });

    testWidgets('a Premium device keeps the card and its key while sales '
        'are off', (tester) async {
      await tester.pumpWidget(
        _app(const SettingsScreen(), billing: _FixedBilling(_offAndPremium)),
      );
      await tester.pumpAndSettle();

      expect(inCard('Premium is on'), findsOneWidget);

      await tester.tap(find.byType(SettingsPremiumCard));
      await tester.pumpAndSettle();
      expect(find.byType(PremiumScreen), findsOneWidget);
      expect(find.text(_key), findsOneWidget);
      expect(find.text('Copy'), findsOneWidget);
      // Nothing is offered for sale.
      expect(find.byKey(PremiumBuyButton.buttonKey), findsNothing);
      expect(find.byType(PremiumTermChips), findsNothing);
    });

    testWidgets('with only the code box on offer, the card reads Enter a '
        'code and opens the code dialog', (tester) async {
      await tester.pumpWidget(
        _app(const SettingsScreen(), billing: _FixedBilling(_codesOnly)),
      );
      await tester.pumpAndSettle();

      expect(inCard('Enter a code'), findsOneWidget);
      expect(inCard('A Premium key or a gift code'), findsOneWidget);
      expect(find.text('Premium'), findsNothing);
      expect(find.text('Unlimited data with no daily limit'), findsNothing);
      expect(find.text('Get unlimited'), findsNothing);

      await tester.tap(find.byType(SettingsPremiumCard));
      await tester.pumpAndSettle();
      expect(find.byType(PremiumScreen), findsNothing);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Account has no Enter a code row', (tester) async {
      await tester.pumpWidget(
        _app(const SettingsScreen(), billing: _FixedBilling(_codesOnly)),
      );
      await tester.pumpAndSettle();

      await expectNotInAccount(tester);
    });

    testWidgets('a Premium device with only the code box on offer still '
        'opens the Premium screen', (tester) async {
      const premiumCodesOnly = BillingInfo(
        enabled: true,
        premium: Premium(active: true, code: _key),
        rails: Rails(codes: true),
      );
      await tester.pumpWidget(
        _app(const SettingsScreen(), billing: _FixedBilling(premiumCodesOnly)),
      );
      await tester.pumpAndSettle();

      expect(inCard('Premium is on'), findsOneWidget);
      await tester.tap(find.byType(SettingsPremiumCard));
      await tester.pumpAndSettle();
      expect(find.byType(PremiumScreen), findsOneWidget);
      expect(find.text(_key), findsOneWidget);
    });

    // Every copy sends store=play, so the backend's codes rail decides the
    // key box in every copy (BILLING_PLAY_CODES on the backend). The channel
    // APKs of 1.6.16 and 1.6.17 sent store=direct and got the box whatever
    // that setting said.
    for (final signed in [true, false]) {
      final copy = signed
          ? 'the copy Google signed'
          : 'a copy Google did not sign';
      for (final codes in [true, false]) {
        testWidgets('in $copy the Enter a code card follows the codes rail '
            '(codes: $codes)', (tester) async {
          // Sales on with a Play plan, and no offer block.
          final info = BillingInfo(
            enabled: true,
            plans: const [_playPlan],
            rails: Rails(googlePlay: true, codes: codes),
          );
          await tester.pumpWidget(
            _app(
              const SettingsScreen(),
              billing: _FixedBilling(info, googleSigned: signed),
            ),
          );
          await tester.pumpAndSettle();

          expect(inCard('Enter a code'), codes ? findsOneWidget : findsNothing);
          expect(find.text('Premium'), findsNothing);
          if (!codes) await expectNoPremium(tester);
        });
      }
    }

    testWidgets('with nothing on offer and no code box, there is no card', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(const SettingsScreen(), billing: _FixedBilling(_nothing)),
      );
      await tester.pumpAndSettle();

      await expectNoPremium(tester);
    });

    for (final lang in _languages) {
      testWidgets('[$lang] the Enter a code card names no number and no '
          'price', (tester) async {
        await tester.pumpWidget(
          _app(
            const SettingsScreen(),
            billing: _FixedBilling(_codesOnly),
            locale: lang,
          ),
        );
        await tester.pumpAndSettle();
        final s = lookupS(Locale(lang));

        expect(inCard(s.premiumEnterCode), findsOneWidget);
        expect(inCard(s.redeemSubtitle), findsOneWidget);
        for (final text in [s.premiumEnterCode, s.redeemSubtitle]) {
          expect(_digit.hasMatch(text), isFalse, reason: text);
        }
        // Neither the buy texts nor the sales pitch are on the screen.
        for (final text in [
          s.premiumBuy,
          s.premiumGetUnlimited,
          s.premiumTileSubtitle,
          s.premiumTitle,
        ]) {
          expect(find.text(text), findsNothing, reason: text);
        }
      });
    }
  });

  group('the quota card', () {
    // Under the Premium card at the top of My servers the quota card has no
    // Get unlimited of its own, so a free user sees it once (the owner,
    // 2026-12-22). Where the card is not at the top, the quota card keeps
    // its own.
    testWidgets('has no Get unlimited of its own under the Premium card', (
      tester,
    ) async {
      final billing = _FixedBilling(_on);
      await tester.pumpWidget(
        _app(
          const MyServersScreen(),
          billing: billing,
          dedicated: _WithServer(),
        ),
      );
      await tester.pump();

      expect(find.byType(SettingsPremiumCard), findsOneWidget);
      expect(find.byType(QuotaCard), findsOneWidget);
      expect(_quotaOffer, findsNothing);
      // The card's own, once on the screen.
      expect(find.text('Get unlimited'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SettingsPremiumCard),
          matching: find.text('Get unlimited'),
        ),
        findsOneWidget,
      );
      await _done(tester, billing);
    });

    testWidgets('offers Get unlimited while the Premium card waits for the '
        'next open, and gives it up once the card is at the top', (
      tester,
    ) async {
      // The payments answer once the rows are drawn, so the card waits
      // for the next open (PremiumCardHold).
      final billing = _FixedBilling(_off);
      Future<void> open() async {
        await tester.pumpWidget(
          _app(
            const MyServersScreen(),
            billing: billing,
            dedicated: _WithServer(),
          ),
        );
        await tester.pump();
      }

      await open();
      billing.adoptForTest(_on);
      await tester.pump();
      expect(find.byType(SettingsPremiumCard), findsNothing);
      expect(_quotaOffer, findsOneWidget);
      await tester.tap(_quotaOffer);
      await tester.pumpAndSettle();
      expect(
        tester.widget<PremiumScreen>(find.byType(PremiumScreen)).source,
        PremiumSource.quotaCard,
      );
      expect(find.text('No daily limit'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await open();
      expect(find.byType(SettingsPremiumCard), findsOneWidget);
      expect(_quotaOffer, findsNothing);
      expect(find.text('Get unlimited'), findsOneWidget);
      await _done(tester, billing);
    });

    testWidgets('offers Get unlimited on a TV, where no Premium card shows', (
      tester,
    ) async {
      FormFactor.isTvForTest = true;
      addTearDown(() => FormFactor.isTvForTest = false);
      await tester.pumpWidget(
        _app(
          const MyServersScreen(),
          billing: _FixedBilling(_on),
          dedicated: _WithServer(),
        ),
      );
      await tester.pump();

      expect(find.byType(SettingsPremiumCard), findsNothing);
      expect(_quotaOffer, findsOneWidget);
    });

    for (final (name, info) in [
      ('sales are off', _off),
      ('the device has Premium', _onAndPremium),
      ('only the code box is on offer', _codesOnly),
      ('nothing is on offer', _nothing),
      ('sales are off on a Premium device', _offAndPremium),
      ('the backend sent no offer block', _onNoBlock),
      // No copy shows these rails, so they offer nothing.
      (
        'an older backend sells only through crypto and Telegram',
        BillingInfo.fromJson({
          'enabled': true,
          'plans': [
            {'code': 'p', 'usdt': '4.99', 'stars': 350},
          ],
          'rails': {'crypto': true, 'telegram': true, 'codes': true},
          'networks': [
            {'id': 'ton_usdt', 'label': 'USDT on TON'},
          ],
          'upsell': <String, Object?>{},
        }),
      ),
    ]) {
      testWidgets('has no Get unlimited when $name', (tester) async {
        await tester.pumpWidget(
          _app(const MyServersScreen(), billing: _FixedBilling(info)),
        );
        await tester.pump();

        expect(find.text('Get unlimited'), findsNothing);
      });
    }

    testWidgets('has no Get unlimited in a copy that cannot buy through '
        'Google Play', (tester) async {
      await tester.pumpWidget(
        _app(
          const MyServersScreen(),
          billing: _FixedBilling(_on, googleSigned: false),
        ),
      );
      await tester.pump();

      expect(find.text('Get unlimited'), findsNothing);
    });

    testWidgets('has no Get unlimited without payments state', (tester) async {
      await tester.pumpWidget(_app(const MyServersScreen()));
      await tester.pump();

      expect(find.text('Get unlimited'), findsNothing);
    });
  });

  group('the Premium card on My servers', () {
    final card = find.byType(SettingsPremiumCard);

    testWidgets('offers Premium at the top, from the first open', (
      tester,
    ) async {
      // No surface listed and no connection yet: the card waits for
      // neither (the owner, 2026-12-22).
      final billing = _FixedBilling(_on)..adoptWorkedForTest(worked: false);
      await tester.pumpWidget(
        _app(
          const MyServersScreen(),
          billing: billing,
          dedicated: _WithServer(),
        ),
      );
      await tester.pump();

      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text('Premium')),
        findsOneWidget,
      );
      // Above everything else on the screen.
      final top = tester.getRect(card).bottom;
      expect(top, lessThan(tester.getTopLeft(find.byType(QuotaCard)).dy));
      expect(top, lessThan(tester.getTopLeft(find.text('Fortiva DE')).dy));
      // The card that waited for invites to run out is gone.
      expect(find.text('The next step is Premium'), findsNothing);

      await tester.tap(card);
      await tester.pumpAndSettle();
      final page = tester.widget<PremiumScreen>(find.byType(PremiumScreen));
      expect(page.source, PremiumSource.myServersCard);
      expect(_actions(billing, UpsellSurface.myServersCard), [
        'shown',
        'tapped',
      ]);
      await _done(tester, billing);
    });

    testWidgets('shows while invites can still add data', (tester) async {
      final billing = _FixedBilling(_on);
      await tester.pumpWidget(
        _app(
          const MyServersScreen(),
          billing: billing,
          dedicated: _WithServer(),
          config: await _config(invites: true),
          referrals: _invited(bonus: 2 << 30, most: 10 << 30),
        ),
      );
      await tester.pump();
      expect(card, findsOneWidget);
      await _done(tester, billing);
    });

    testWidgets('a card the payments offer once the rows are drawn waits for '
        'the next open, so no row moves under a tap', (tester) async {
      // The payments answer some seconds after the app starts.
      final billing = _FixedBilling(_off);
      Future<void> open() async {
        await tester.pumpWidget(
          _app(
            const MyServersScreen(),
            billing: billing,
            dedicated: _WithServer(),
          ),
        );
        await tester.pump();
      }

      await open();
      expect(card, findsNothing);
      // The first block under the place the card would take. The quota
      // card grows its own Get unlimited when the payments answer, which
      // is older than this card, so the rows under it are not measured.
      final quota = find.byType(QuotaCard);
      final top = tester.getTopLeft(quota);

      billing.adoptForTest(_on);
      await tester.pump();
      expect(card, findsNothing);
      expect(tester.getTopLeft(quota), top);

      // The next time the screen opens, the card is at the top.
      await tester.pumpWidget(const SizedBox());
      await open();
      expect(card, findsOneWidget);
      expect(
        tester.getRect(card).bottom,
        lessThan(tester.getTopLeft(find.text('Fortiva DE')).dy),
      );

      // A card in the list stays while it is offered, and goes when it is
      // not.
      billing.adoptForTest(_off);
      await tester.pump();
      expect(card, findsNothing);
      await _done(tester, billing);
    });

    for (final (name, info, signed) in [
      ('sales are off', _off, true),
      ('the device has Premium', _onAndPremium, true),
      ('only the code box is on offer', _codesOnly, true),
      ('the backend sent no offer block', _onNoBlock, true),
      ('this copy cannot buy through Google Play', _on, false),
    ]) {
      testWidgets('is not there when $name', (tester) async {
        await tester.pumpWidget(
          _app(
            const MyServersScreen(),
            billing: _FixedBilling(info, googleSigned: signed),
            dedicated: _WithServer(),
          ),
        );
        await tester.pump();
        expect(card, findsNothing);
      });
    }

    testWidgets('is not there on a TV', (tester) async {
      FormFactor.isTvForTest = true;
      addTearDown(() => FormFactor.isTvForTest = false);
      await tester.pumpWidget(
        _app(
          const MyServersScreen(),
          billing: _FixedBilling(_on),
          dedicated: _WithServer(),
        ),
      );
      await tester.pump();
      expect(card, findsNothing);
    });
  });

  group('locked Premium locations', () {
    final tile = find.byType(LockedServerTile);

    testWidgets('show with the crown after this device\'s servers, from the '
        'first open, and a tap opens the Premium page', (tester) async {
      final billing = _FixedBilling(_with(_on, {UpsellSurface.lockedServers}))
        ..adoptWorkedForTest(worked: false);
      await tester.pumpWidget(
        _app(
          const MyServersScreen(),
          billing: billing,
          dedicated: _WithServer(),
        ),
      );
      await tester.pump();

      expect(tile, findsOneWidget);
      expect(
        find.descendant(of: tile, matching: find.text('Helsinki')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tile, matching: find.text('Premium')),
        findsOneWidget,
      );
      final crown = tester.widget<Icon>(
        find.descendant(
          of: tile,
          matching: find.byIcon(Icons.workspace_premium_outlined),
        ),
      );
      expect(crown.color, AppDesign.brandBright);
      expect(
        find.descendant(of: tile, matching: find.byIcon(Icons.lock_outline)),
        findsNothing,
      );
      // Below the device's own server.
      expect(
        tester.getTopLeft(tile).dy,
        greaterThan(tester.getTopLeft(find.text('Fortiva DE')).dy),
      );

      await tester.tap(tile);
      await tester.pumpAndSettle();
      final page = tester.widget<PremiumScreen>(find.byType(PremiumScreen));
      expect(page.source, PremiumSource.lockedServer);
      expect(page.place, 'Helsinki');
      // The Premium screen leads with the place.
      expect(find.text('Unlock Helsinki with Premium'), findsOneWidget);
      expect(_actions(billing, UpsellSurface.lockedServers), [
        'shown',
        'tapped',
      ]);
      await tester.pumpWidget(const SizedBox());
      billing.dispose();
    });

    for (final (name, info) in [
      ('sales are off', _off),
      ('the device has Premium', _onAndPremium),
      ('only the code box is on offer', _codesOnly),
    ]) {
      testWidgets('are not there when $name', (tester) async {
        await tester.pumpWidget(
          _app(
            const MyServersScreen(),
            billing: _FixedBilling(_with(info, {UpsellSurface.lockedServers})),
            dedicated: _WithServer(),
          ),
        );
        await tester.pump();
        expect(tile, findsNothing);
      });
    }

    testWidgets('are not there in a copy that cannot buy through Google '
        'Play', (tester) async {
      await tester.pumpWidget(
        _app(
          const MyServersScreen(),
          billing: _FixedBilling(
            _with(_on, {
              UpsellSurface.lockedServers,
              UpsellSurface.myServersCard,
            }),
            googleSigned: false,
          ),
          dedicated: _WithServer(),
          config: await _config(invites: false),
        ),
      );
      await tester.pump();
      expect(tile, findsNothing);
      expect(find.byType(SettingsPremiumCard), findsNothing);
    });

    testWidgets('are not there on a TV', (tester) async {
      FormFactor.isTvForTest = true;
      addTearDown(() => FormFactor.isTvForTest = false);
      await tester.pumpWidget(
        _app(
          const MyServersScreen(),
          billing: _FixedBilling(_with(_on, {UpsellSurface.lockedServers})),
          dedicated: _WithServer(),
        ),
      );
      await tester.pump();
      expect(tile, findsNothing);
    });

    testWidgets('are not there when the backend lists none', (tester) async {
      final billing = _FixedBilling(
        _with(_on, {UpsellSurface.lockedServers}, locked: const []),
      );
      await tester.pumpWidget(
        _app(
          const MyServersScreen(),
          billing: billing,
          dedicated: _WithServer(),
        ),
      );
      await tester.pump();
      expect(tile, findsNothing);
      await _done(tester, billing);
    });

    testWidgets('are not there while the surface is off', (tester) async {
      final billing = _FixedBilling(_with(_on, {UpsellSurface.topChip}));
      await tester.pumpWidget(
        _app(
          const MyServersScreen(),
          billing: billing,
          dedicated: _WithServer(),
        ),
      );
      await tester.pump();
      expect(tile, findsNothing);
      await _done(tester, billing);
    });
  });

  group('the spent-allowance notice', () {
    // Under the Premium card at the top of My servers the notice has no
    // Get unlimited of its own (the owner, 2026-12-22). It still says the
    // data is used up and that it resets. Where the card is not at the
    // top, the notice keeps its own.
    testWidgets('has no Get unlimited of its own under the Premium card', (
      tester,
    ) async {
      final billing = _FixedBilling(_on);
      await tester.pumpWidget(
        _app(
          const MyServersScreen(),
          billing: billing,
          dedicated: _FakeDedicated(_quota(blocked: true)),
        ),
      );
      await tester.pump();

      expect(find.byType(SettingsPremiumCard), findsOneWidget);
      expect(_spentNotice, findsOneWidget);
      expect(find.text('You have used today\'s data'), findsOneWidget);
      expect(
        find.text('Your allowance resets automatically. Check back soon.'),
        findsOneWidget,
      );
      expect(_noticeOffer, findsNothing);
      expect(_quotaOffer, findsNothing);
      // The card's own, once on the screen.
      expect(find.text('Get unlimited'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SettingsPremiumCard),
          matching: find.text('Get unlimited'),
        ),
        findsOneWidget,
      );
      await _done(tester, billing);
    });

    testWidgets('offers Get unlimited while the Premium card waits for the '
        'next open, and gives it up once the card is at the top', (
      tester,
    ) async {
      // The payments answer once the screen is drawn, so the card waits
      // for the next open (PremiumCardHold).
      final billing = _FixedBilling(_off);
      Future<void> open() async {
        await tester.pumpWidget(
          _app(
            const MyServersScreen(),
            billing: billing,
            dedicated: _FakeDedicated(_quota(blocked: true)),
          ),
        );
        await tester.pump();
      }

      await open();
      billing.adoptForTest(_on);
      await tester.pump();
      expect(find.byType(SettingsPremiumCard), findsNothing);
      expect(_noticeOffer, findsOneWidget);
      await tester.tap(_noticeOffer);
      await tester.pumpAndSettle();
      expect(
        tester.widget<PremiumScreen>(find.byType(PremiumScreen)).source,
        PremiumSource.spentNotice,
      );

      await tester.pumpWidget(const SizedBox());
      await open();
      expect(find.byType(SettingsPremiumCard), findsOneWidget);
      expect(_noticeOffer, findsNothing);
      expect(find.text('You have used today\'s data'), findsOneWidget);
      expect(find.text('Get unlimited'), findsOneWidget);
      await _done(tester, billing);
    });

    testWidgets('offers Get unlimited on a TV, where no Premium card shows', (
      tester,
    ) async {
      FormFactor.isTvForTest = true;
      addTearDown(() => FormFactor.isTvForTest = false);
      await tester.pumpWidget(
        _app(
          const MyServersScreen(),
          billing: _FixedBilling(_on),
          dedicated: _FakeDedicated(_quota(blocked: true)),
        ),
      );
      await tester.pump();

      expect(find.byType(SettingsPremiumCard), findsNothing);
      expect(_noticeOffer, findsOneWidget);
    });

    for (final (name, info, signed) in [
      ('sales are off', _off, true),
      ('only the code box is on offer', _codesOnly, true),
      ('the backend sent no offer block', _onNoBlock, true),
      ('this copy cannot buy through Google Play', _on, false),
    ]) {
      testWidgets('stays as it was when $name', (tester) async {
        await tester.pumpWidget(
          _app(
            const MyServersScreen(),
            billing: _FixedBilling(info, googleSigned: signed),
            dedicated: _FakeDedicated(_quota(blocked: true)),
          ),
        );
        await tester.pump();

        expect(find.text('You have used today\'s data'), findsOneWidget);
        expect(find.text('Get unlimited'), findsNothing);
      });
    }
  });
}
