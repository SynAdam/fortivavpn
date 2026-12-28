import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart'
    show
        BillingChoiceMode,
        BillingResponse,
        PricingPhaseWrapper,
        RecurrenceMode,
        ReplacementMode,
        SubscriptionOfferDetailsWrapper;
import 'package:in_app_purchase_android/in_app_purchase_android.dart';

import '../data/models/billing.dart' show PlayReplacementMode, upsellCode;

/// One plan as Google Play sells it to this user.
class PlayProduct {
  const PlayProduct({
    required this.productId,
    required this.price,
    this.basePlanId,
    this.renews = false,
    this.billingPeriod,
    this.intro,
    this.details,
    this.priceMicros,
    this.currencyCode,
    this.offers = const [],
    this.offerId,
    this.replacing,
    this.then,
    this.profileId,
    this.creatorOfferMissing = false,
  });

  /// Whether the backend named a creator's offer for this plan
  /// (BillingInfo.creatorOffer) that Play does not give this user, so the
  /// plan sells as it would without the code ([withCreatorOfferMissing]):
  /// at its usual price, or with the backend's discount ([offerId]).
  final bool creatorOfferMissing;

  /// This product, marked as selling in place of the creator's offer the
  /// backend named.
  PlayProduct withCreatorOfferMissing() => PlayProduct(
    productId: productId,
    price: price,
    basePlanId: basePlanId,
    renews: renews,
    billingPeriod: billingPeriod,
    intro: intro,
    details: details,
    priceMicros: priceMicros,
    currencyCode: currencyCode,
    offers: offers,
    offerId: offerId,
    replacing: replacing,
    then: then,
    profileId: profileId,
    creatorOfferMissing: true,
  );

  /// What the purchase carries as Play's obfuscated profile id, or null.
  /// Set only on a creator's offer, with the id the backend sent for it
  /// ([forProfile]).
  final String? profileId;

  /// This product, bought with [id] as the obfuscated profile id.
  PlayProduct forProfile(String id) => PlayProduct(
    productId: productId,
    price: price,
    basePlanId: basePlanId,
    renews: renews,
    billingPeriod: billingPeriod,
    intro: intro,
    details: details,
    priceMicros: priceMicros,
    currencyCode: currencyCode,
    offers: offers,
    offerId: offerId,
    replacing: replacing,
    then: then,
    profileId: id,
  );

  final String productId;

  /// The price after [intro] and before [price], for an offer with three
  /// phases, such as a creator's price: a cheaper first month, then the
  /// code's price for some more months, then the plan's own price. Null
  /// for every other offer.
  final PlayIntro? then;

  /// The subscription's base plan, or null for a product with none.
  final String? basePlanId;

  /// The plan's own price as Play formats it for this user, in their
  /// currency: what each period costs once any [intro] is over. Shown as
  /// is: the app never writes a price of its own.
  final String price;

  /// [price] in millionths of a unit of the currency, as Play gives it
  /// (priceAmountMicros), or null when Play gave none. Only for sums the
  /// screen works out, such as a price per month (see PlayPriceFormat).
  final int? priceMicros;

  /// [price]'s currency, ISO 4217 as Play gives it, or null.
  final String? currencyCode;

  /// The first price Play gives this user before [price], from an offer
  /// on the base plan, or null when there is none for them.
  final PlayIntro? intro;

  /// Whether Play charges for it again and again until the user cancels:
  /// an auto-renewing subscription. False for a one-time product and for a
  /// prepaid plan.
  final bool renews;

  /// How often Play charges for it, as Play gives it, in ISO 8601 (P1M,
  /// P1Y). Null when Play gave none. Read with [PlayPeriod.parse].
  final String? billingPeriod;

  /// The plugin's own object, handed back to [PlayBilling.buy]. With an
  /// [intro] it is the offer's, so Play sells the plan with the offer.
  final Object? details;

  /// Every offer Play gives this user on the base plan that is one or two
  /// cheaper stretches followed by the plan's own price, whatever its tags
  /// ([GooglePlayBilling.stepsOf]). The app sells one of them only when
  /// the backend names it (BillingState.playProductFor): it never picks
  /// one from here by itself.
  final List<PlayOffer> offers;

  /// The offer [details] sells, when it is one the backend named. Null for
  /// the plan's own price and for the offer of [PlayIntro.appTag].
  final String? offerId;

  /// The subscription this purchase replaces, for a plan change. Null for
  /// a new purchase.
  final PlayReplacement? replacing;

  /// The offer in [offers] with [id], or null.
  PlayOffer? offer(String id) =>
      offers.where((o) => o.offerId == id).firstOrNull;

  /// This plan sold with [offer] in place of [intro], as a change from
  /// [replacing] when it is set.
  PlayProduct withOffer(PlayOffer offer, {PlayReplacement? replacing}) =>
      PlayProduct(
        productId: productId,
        basePlanId: basePlanId,
        price: price,
        renews: renews,
        billingPeriod: billingPeriod,
        intro: offer.intro,
        details: offer.details,
        priceMicros: priceMicros,
        currencyCode: currencyCode,
        offers: offers,
        offerId: offer.offerId,
        replacing: replacing,
        then: offer.then,
      );
}

/// One offer Play gives this user on a base plan, by its id.
class PlayOffer {
  const PlayOffer({
    required this.offerId,
    required this.intro,
    this.then,
    this.details,
  });

  final String offerId;

  /// Its first price and how long that lasts.
  final PlayIntro intro;

  /// Its second price and how long that lasts, for an offer with three
  /// phases (PlayProduct.then), or null.
  final PlayIntro? then;

  /// The plugin's own object for the offer, handed back to
  /// [PlayBilling.buy].
  final Object? details;
}

/// The Google Play subscription a purchase replaces, and how Play swaps
/// it: a plan change.
class PlayReplacement {
  const PlayReplacement({required this.purchase, required this.mode});

  /// The running subscription, as Play last listed it ([PlayBilling.owned]).
  final PlayPurchase purchase;
  final PlayReplacementMode mode;
}

/// An offer's first price, such as a cheaper first month or some days
/// free, before the plan's own price (Google Play's subscription offers).
///
/// Google Play decides who gets an offer: in which countries it runs, at
/// what price there, and that only someone new to the subscription gets
/// it. The team turns an offer on and off in Play Console. The app shows
/// only what Play sends, and only an offer that carries the tag [appTag].
class PlayIntro {
  const PlayIntro({
    required this.price,
    required this.billingPeriod,
    this.cycles = 1,
    this.free = false,
    this.savingsPercent,
    this.priceMicros,
    this.currencyCode,
  });

  /// The tag an offer needs in Play Console before the app shows it.
  static const appTag = 'in-app';

  /// The tag of a creator's offer. The app never shows or sells one by
  /// itself, even with [appTag]: only the one the backend names for this
  /// device (BillingInfo.creatorOffer).
  static const creatorTag = 'creator';

  /// The price of each period of the offer, as Play formats it.
  final String price;

  /// [price] in millionths of a unit of the currency, as Play gives it, or
  /// null when Play gave none.
  final int? priceMicros;

  /// [price]'s currency, ISO 4217 as Play gives it, or null.
  final String? currencyCode;

  /// How long each period of the offer is, in ISO 8601 as Play gives it.
  final String billingPeriod;

  /// How many periods the offer lasts.
  final int cycles;

  /// Whether the offer costs nothing: a free trial.
  final bool free;

  /// How much less each period of the offer costs than a period of the
  /// plan, in whole percent rounded down from Play's micros, or null when
  /// the offer is free, bills by a different period than the plan, or
  /// saves less than 1%.
  ///
  /// The Premium screen shows it only while the backend's savings switch
  /// is on (BillingState.showSavings), which alone decides. Play's
  /// `show-savings` offer tag plays no part, and no released app ever read
  /// it: builds before 2.9.0 drop every offer.
  final int? savingsPercent;

  /// The whole offer: [cycles] periods of [billingPeriod], or null when
  /// Play's period cannot be read.
  PlayPeriod? get length {
    final period = PlayPeriod.parse(billingPeriod);
    if (period == null || cycles < 1) return null;
    return PlayPeriod(period.count * cycles, period.unit);
  }
}

/// What a billing period counts in.
enum PlayPeriodUnit { day, week, month, year }

/// How often Play charges for a subscription: [count] times [unit], such
/// as every month or every three months.
///
/// The number comes from Play's product details, never from the app, so
/// the screen can say how often a plan bills without naming a number of
/// its own.
class PlayPeriod {
  const PlayPeriod(this.count, this.unit);

  final int count;
  final PlayPeriodUnit unit;

  /// How many months the period is, or null for one in days or weeks. A
  /// year is twelve months: a change of unit, not a number of the
  /// service's.
  int? get months => switch (unit) {
    PlayPeriodUnit.month => count,
    PlayPeriodUnit.year => count * DateTime.monthsPerYear,
    PlayPeriodUnit.day || PlayPeriodUnit.week => null,
  };

  /// About how many days the period lasts, to compare two periods: a month
  /// counts as 30 days and a year as 365.
  int get days =>
      count *
      switch (unit) {
        PlayPeriodUnit.day => 1,
        PlayPeriodUnit.week => 7,
        PlayPeriodUnit.month => 30,
        PlayPeriodUnit.year => 365,
      };

  /// A period in the one-unit ISO 8601 form Play uses (P1W, P1M, P3M,
  /// P1Y, P7D), or null for anything else, including null.
  static PlayPeriod? parse(String? iso) {
    if (iso == null) return null;
    final match = _iso.firstMatch(iso.trim().toUpperCase());
    if (match == null) return null;
    final count = int.tryParse(match.group(1)!);
    if (count == null || count <= 0) return null;
    final unit = switch (match.group(2)) {
      'D' => PlayPeriodUnit.day,
      'W' => PlayPeriodUnit.week,
      'M' => PlayPeriodUnit.month,
      'Y' => PlayPeriodUnit.year,
      _ => null,
    };
    return unit == null ? null : PlayPeriod(count, unit);
  }

  static final _iso = RegExp(r'^P(\d+)([DWMY])$');
}

/// What Google Play answered when asked for the products
/// ([PlayBilling.products]).
class PlayCatalog {
  const PlayCatalog({
    this.products = const [],
    this.notFound = const {},
    this.errorCode,
  });

  static const empty = PlayCatalog();

  /// One per base plan, with Play's price.
  final List<PlayProduct> products;

  /// The ids asked for that Play did not return: it does not sell them to
  /// this user, or its answer for them failed.
  final Set<String> notFound;

  /// The short code of the query's error, made with upsellCode, or null
  /// when the query did not fail.
  final String? errorCode;
}

/// Google Play could not say what this Google account owns.
class PlayQueryException implements Exception {
  const PlayQueryException(this.message);

  final String message;

  @override
  String toString() => 'PlayQueryException($message)';
}

enum PlayPurchaseStatus {
  pending,
  purchased,
  restored,
  canceled,
  error,

  /// Play took the order but gave no purchase for it: what it answers to
  /// a plan change that starts at the next renewal. It carries no token.
  accepted,
}

/// One purchase as Google Play reports it.
class PlayPurchase {
  const PlayPurchase({
    required this.productId,
    required this.token,
    required this.status,
    this.needsCompleting = false,
    this.errorCode,
    this.details,
  });

  final String productId;

  /// The purchase token, which the backend verifies with Google.
  final String token;
  final PlayPurchaseStatus status;

  /// For a purchase that failed or was canceled: Play's billing response
  /// in lower snake case, such as item_unavailable or user_canceled. Null
  /// when Play gave none.
  final String? errorCode;

  /// Whether Play still waits for the app to complete (acknowledge) it.
  /// Play refunds a purchase nobody acknowledges within a few days.
  final bool needsCompleting;

  /// The plugin's own object, handed back to [PlayBilling.complete].
  final Object? details;
}

/// The part of Google Play Billing the app uses, so the purchase flow can
/// be tested without Play.
abstract interface class PlayBilling {
  /// Purchases as they happen: bought, pending, canceled or failed.
  Stream<List<PlayPurchase>> get purchases;

  /// Whether Play can sell on this phone at all.
  ///
  /// Ask it right before each other call here but [purchases]. Where
  /// Play's billing service cannot be reached, the plugin tries those calls
  /// again and again without end, thousands of times a second, and never
  /// answers. This one only asks whether the service is there.
  ///
  /// When Play cannot be reached, it tries one new connection before it
  /// answers, so the next question sees Play once it is back.
  Future<bool> isAvailable();

  /// The products with these ids, one per base plan, each with the offer
  /// Play gives this user on it, if any (see [PlayIntro]), and the ids Play
  /// did not return. A query that failed is an answer too, with its error
  /// code.
  Future<PlayCatalog> products(Set<String> productIds);

  /// Opens Play's purchase sheet. [accountId] goes to Play as the
  /// obfuscated account id (BillingState.playAccountId). Google hands it
  /// back to the backend with the purchase, which uses it to find this
  /// device for a purchase the phone never reported. The product's
  /// [PlayProduct.profileId], when set, goes to Play as the obfuscated
  /// profile id. False when the sheet did not open; the outcome of one
  /// that did arrives on [purchases].
  ///
  /// [product] carries the offer to buy, and for a plan change the
  /// subscription it replaces (PlayProduct.replacing).
  Future<bool> buy(PlayProduct product, {required String accountId});

  /// Tells Play the purchase was delivered (acknowledges it).
  Future<void> complete(PlayPurchase purchase);

  /// What this Google account owns now, including purchases made on other
  /// phones. Throws when Play could not say, so a failed query never reads
  /// as owning nothing.
  Future<List<PlayPurchase>> owned();
}

/// Google Play Billing on this phone, or null where there is none: Windows,
/// and anything else that is not Android.
///
/// BillingState asks for it only once this copy has been found to be the
/// one Google Play signed (PlaySignature), because Play sells in no other
/// copy. Creating it does not touch Play. The plugin connects to Play on its
/// first call, and the app makes none until the backend has turned Play
/// sales or restores on for this device.
PlayBilling? playBillingOnThisPhone() {
  if (!Platform.isAndroid) return null;
  return GooglePlayBilling();
}

/// [PlayBilling] through the in_app_purchase plugin.
class GooglePlayBilling implements PlayBilling {
  InAppPurchase get _iap => InAppPurchase.instance;

  @override
  Stream<List<PlayPurchase>> get purchases =>
      _iap.purchaseStream.map((list) => [for (final p in list) ?_purchase(p)]);

  /// The plugin's own isAvailable() only says whether its connection to
  /// Play is up. The plugin connects when it starts, and again only after
  /// a call Play turned away, which the app no longer makes while Play
  /// cannot be reached. Its connection also ends with the activity, and
  /// the plugin's question then throws. Either way it would say no until
  /// the app's process ends. So when it says no or throws, this connects
  /// once more and asks again: one new connection for each question,
  /// never a loop.
  @override
  Future<bool> isAvailable() async {
    try {
      if (await _iap.isAvailable()) return true;
    } catch (e) {
      debugPrint('GooglePlayBilling: Play is not connected ($e)');
    }
    await (_connecting ??= _connect().whenComplete(() => _connecting = null));
    return _iap.isAvailable();
  }

  /// The new connection [isAvailable] is waiting for, if any. Questions
  /// asked at the same time share it, because a second one would end the
  /// first before Play answered it, and the plugin would then wait for
  /// that answer forever.
  static Future<void>? _connecting;

  /// Ends the plugin's connection to Play and starts a new one, as the
  /// plugin does when its billing mode changes. The mode stays the same.
  Future<void> _connect() => _iap
      .getPlatformAddition<InAppPurchaseAndroidPlatformAddition>()
      .setBillingChoice(BillingChoiceMode.playBillingOnly);

  @override
  Future<PlayCatalog> products(Set<String> productIds) async {
    if (productIds.isEmpty) return PlayCatalog.empty;
    return catalogFrom(await _iap.queryProductDetails(productIds));
  }

  /// The products in a query's answer.
  ///
  /// The plugin does not throw when the query fails. It reports a failure
  /// of the call as [ProductDetailsResponse.error], whose code is the
  /// platform's, and then returns no products, so every id is in
  /// [ProductDetailsResponse.notFoundIDs] too. A Play that answered but
  /// sells nothing here lists the ids there with no error. So does a Play
  /// that answered the query with a billing error, such as
  /// BILLING_UNAVAILABLE, because the plugin does not pass that response
  /// on.
  @visibleForTesting
  static PlayCatalog catalogFrom(ProductDetailsResponse response) {
    return PlayCatalog(
      products: productsFrom([
        for (final d in response.productDetails)
          if (d is GooglePlayProductDetails) d,
      ]),
      notFound: response.notFoundIDs.toSet(),
      errorCode: upsellCode(response.error?.code),
    );
  }

  /// One [PlayProduct] per base plan in Play's answer.
  ///
  /// A subscription comes back once per base plan and once per offer on
  /// it, and Play leaves out each offer this user may not have. A base
  /// plan keeps the offer with the lowest first payment among those the
  /// app may show (see [introOf]); the plan's own price, its billing period and whether it
  /// renews still come from the base plan's own entry, whose last pricing
  /// phase is the one that repeats. An offer whose base plan is missing is
  /// dropped.
  @visibleForTesting
  static List<PlayProduct> productsFrom(List<GooglePlayProductDetails> all) {
    final out = <PlayProduct>[];
    for (final d in all) {
      final index = d.subscriptionIndex;
      if (index == null) {
        final once = d.productDetails.oneTimePurchaseOfferDetails;
        out.add(
          PlayProduct(
            productId: d.id,
            price: d.price,
            details: d,
            priceMicros: once?.priceAmountMicros,
            currencyCode: once?.priceCurrencyCode,
          ),
        );
        continue;
      }
      final base = _offerOf(d);
      if (base == null || base.offerId != null) continue;
      final phase = base.pricingPhases.lastOrNull;
      // A prepaid plan is a subscription that does not renew.
      final renews =
          phase == null || phase.recurrenceMode != RecurrenceMode.nonRecurring;
      GooglePlayProductDetails? chosen;
      PlayIntro? intro;
      final offers = <PlayOffer>[];
      if (renews && phase != null) {
        for (final other in all) {
          final offer = _offerOf(other);
          final offerId = offer?.offerId;
          if (other.id != d.id ||
              offer == null ||
              offerId == null ||
              offer.basePlanId != base.basePlanId) {
            continue;
          }
          final steps = stepsOf(offer, phase);
          if (steps != null) {
            offers.add(
              PlayOffer(
                offerId: offerId,
                intro: steps.first,
                then: steps.then,
                details: other,
              ),
            );
          }
          if (offer.offerTags.contains(PlayIntro.creatorTag)) continue;
          final candidate = introOf(offer, phase);
          if (candidate == null) continue;
          final cheaper =
              chosen == null ||
              offer.pricingPhases.first.priceAmountMicros <
                  _offerOf(chosen)!.pricingPhases.first.priceAmountMicros;
          if (cheaper) {
            chosen = other;
            intro = candidate;
          }
        }
      }
      out.add(
        PlayProduct(
          productId: d.id,
          basePlanId: base.basePlanId,
          price: d.price,
          renews: renews,
          billingPeriod: phase?.billingPeriod,
          intro: intro,
          details: chosen ?? d,
          priceMicros: phase?.priceAmountMicros,
          currencyCode: phase?.priceCurrencyCode,
          offers: offers,
        ),
      );
    }
    return out;
  }

  /// The prices [offer] charges before the base plan's repeating phase
  /// [plan], whatever its tags: its first phase, and the one after it when
  /// the offer has three. Null when the offer is not one or two phases
  /// that end, followed by the plan's own price; Play's period cannot be
  /// read; the currency differs; or a phase before the plan's own price
  /// costs no less than the plan would for the same time.
  @visibleForTesting
  static ({PlayIntro first, PlayIntro? then})? stepsOf(
    SubscriptionOfferDetailsWrapper offer,
    PricingPhaseWrapper plan,
  ) {
    final phases = offer.pricingPhases;
    if (phases.length < 2 || phases.length > 3) return null;
    final last = phases.last;
    final planPeriod = PlayPeriod.parse(plan.billingPeriod);
    if (planPeriod == null ||
        last.recurrenceMode != RecurrenceMode.infiniteRecurring ||
        last.priceAmountMicros != plan.priceAmountMicros ||
        last.billingPeriod != plan.billingPeriod) {
      return null;
    }
    final steps = <PlayIntro>[];
    for (final p in phases.sublist(0, phases.length - 1)) {
      final period = PlayPeriod.parse(p.billingPeriod);
      if (p.recurrenceMode == RecurrenceMode.infiniteRecurring ||
          period == null ||
          p.priceCurrencyCode != plan.priceCurrencyCode ||
          p.priceAmountMicros < 0) {
        return null;
      }
      // Cheaper for the same time: a price of three months is set against
      // three months of the plan. Months count as 30 days here, only to
      // compare.
      if (p.priceAmountMicros * planPeriod.days >=
          plan.priceAmountMicros * period.days) {
        return null;
      }
      final free = p.priceAmountMicros == 0;
      // Worked out for every offer the app keeps. Whether the page shows it
      // is the backend's savings switch alone (PlayIntro.savingsPercent).
      int? savings;
      if (!free && p.billingPeriod == plan.billingPeriod) {
        final percent =
            (plan.priceAmountMicros - p.priceAmountMicros) *
            100 ~/
            plan.priceAmountMicros;
        if (percent >= 1) savings = percent;
      }
      steps.add(
        PlayIntro(
          price: p.formattedPrice,
          billingPeriod: p.billingPeriod,
          cycles: p.billingCycleCount < 1 ? 1 : p.billingCycleCount,
          free: free,
          savingsPercent: savings,
          priceMicros: p.priceAmountMicros,
          currencyCode: p.priceCurrencyCode,
        ),
      );
    }
    return (first: steps.first, then: steps.length > 1 ? steps[1] : null);
  }

  static SubscriptionOfferDetailsWrapper? _offerOf(GooglePlayProductDetails d) {
    final index = d.subscriptionIndex;
    final offers = d.productDetails.subscriptionOfferDetails;
    if (index == null || offers == null || index >= offers.length) return null;
    return offers[index];
  }

  /// The first price [offer] gives before the base plan's repeating phase
  /// [plan], or null when the app does not show it to everyone: the offer
  /// lacks the tag [PlayIntro.appTag], or [firstPriceOf] reads none.
  @visibleForTesting
  static PlayIntro? introOf(
    SubscriptionOfferDetailsWrapper offer,
    PricingPhaseWrapper plan,
  ) {
    if (!offer.offerTags.contains(PlayIntro.appTag)) return null;
    return firstPriceOf(offer, plan);
  }

  /// The first price [offer] gives before the base plan's repeating phase
  /// [plan], whatever its tags, or null when it is not one first phase
  /// that ends, followed by the plan's own price; Play's period cannot be
  /// read; the currency differs; or the first phase costs no less than the
  /// plan would for the same time. It is what [stepsOf] reads from an
  /// offer with two phases.
  @visibleForTesting
  static PlayIntro? firstPriceOf(
    SubscriptionOfferDetailsWrapper offer,
    PricingPhaseWrapper plan,
  ) {
    final steps = stepsOf(offer, plan);
    if (steps == null || steps.then != null) return null;
    return steps.first;
  }

  @override
  Future<bool> buy(PlayProduct product, {required String accountId}) async {
    final details = product.details;
    if (details is! ProductDetails) return false;
    final replacing = product.replacing;
    ChangeSubscriptionParam? change;
    if (replacing != null) {
      final old = replacing.purchase.details;
      // A plan change needs the running subscription as Play listed it.
      // Without it the purchase would be a second subscription.
      if (old is! GooglePlayPurchaseDetails) return false;
      change = ChangeSubscriptionParam(
        oldPurchaseDetails: old,
        replacementMode: replacementModeOf(replacing.mode),
      );
    }
    return _iap.buyNonConsumable(
      purchaseParam: GooglePlayPurchaseParam(
        productDetails: details,
        applicationUserName: accountId,
        changeSubscriptionParam: change,
        obfuscatedProfileId: product.profileId,
      ),
    );
  }

  /// The plugin's name for [mode].
  @visibleForTesting
  static ReplacementMode replacementModeOf(
    PlayReplacementMode mode,
  ) => switch (mode) {
    PlayReplacementMode.withTimeProration => ReplacementMode.withTimeProration,
    PlayReplacementMode.chargeProratedPrice =>
      ReplacementMode.chargeProratedPrice,
    PlayReplacementMode.withoutProration => ReplacementMode.withoutProration,
    PlayReplacementMode.chargeFullPrice => ReplacementMode.chargeFullPrice,
    PlayReplacementMode.deferred => ReplacementMode.deferred,
  };

  @override
  Future<void> complete(PlayPurchase purchase) async {
    final details = purchase.details;
    if (details is PurchaseDetails && details.pendingCompletePurchase) {
      await _iap.completePurchase(details);
    }
  }

  @override
  Future<List<PlayPurchase>> owned() async {
    final android = _iap
        .getPlatformAddition<InAppPurchaseAndroidPlatformAddition>();
    return ownedFrom(await android.queryPastPurchases());
  }

  /// The purchases in a query's answer.
  ///
  /// The plugin does not throw when Play fails. It asks for one-time
  /// products and for subscriptions separately, and reports a failure as
  /// [QueryPurchaseDetailsResponse.error] next to whatever did come back.
  /// A failed query with nothing in it throws [PlayQueryException], so
  /// Restore purchases says Play is not available instead of telling a
  /// subscriber they own nothing. Purchases that did come back are kept
  /// even when the other half failed.
  @visibleForTesting
  static List<PlayPurchase> ownedFrom(QueryPurchaseDetailsResponse response) {
    final error = response.error;
    if (error != null && response.pastPurchases.isEmpty) {
      throw PlayQueryException('${error.code}: ${error.message}');
    }
    return [for (final p in response.pastPurchases) ?_purchase(p)];
  }

  /// Play's billing response behind [error], in lower snake case, or null.
  ///
  /// For a failed purchase the plugin puts the response in the message, as
  /// the enum prints itself ("BillingResponse.itemUnavailable"), and its
  /// own code (purchase_error) in the code. Only a message that is exactly
  /// one of the responses is read, so Play's own words never become a
  /// code.
  @visibleForTesting
  static String? responseCode(IAPError? error) {
    final message = error?.message.trim();
    if (message == null || message.isEmpty) return null;
    for (final response in BillingResponse.values) {
      if (message == response.toString() || message == response.name) {
        return upsellCode(response.name);
      }
    }
    return null;
  }

  /// Null for a purchase that says it was paid but carries no token,
  /// because there is nothing the backend could verify. When Play took an
  /// order and listed no purchase at all, as for a plan change that starts
  /// at the next renewal, the plugin reports one paid purchase with no
  /// product and no token: that is [PlayPurchaseStatus.accepted].
  @visibleForTesting
  static PlayPurchase? purchaseOf(PurchaseDetails p) => _purchase(p);

  static PlayPurchase? _purchase(PurchaseDetails p) {
    final token = p.verificationData.serverVerificationData;
    final status = switch (p.status) {
      PurchaseStatus.pending => PlayPurchaseStatus.pending,
      PurchaseStatus.purchased => PlayPurchaseStatus.purchased,
      PurchaseStatus.restored => PlayPurchaseStatus.restored,
      PurchaseStatus.canceled => PlayPurchaseStatus.canceled,
      PurchaseStatus.error => PlayPurchaseStatus.error,
    };
    final paid =
        status == PlayPurchaseStatus.purchased ||
        status == PlayPurchaseStatus.restored;
    if (paid && token.isEmpty && p.productID.isEmpty && p.error == null) {
      return const PlayPurchase(
        productId: '',
        token: '',
        status: PlayPurchaseStatus.accepted,
      );
    }
    if (paid && token.isEmpty) return null;
    final failed =
        status == PlayPurchaseStatus.error ||
        status == PlayPurchaseStatus.canceled;
    return PlayPurchase(
      productId: p.productID,
      token: token,
      status: status,
      needsCompleting: p.pendingCompletePurchase,
      errorCode: failed ? responseCode(p.error) : null,
      details: p,
    );
  }
}

/// The short code of an error a call to Play threw, for the offer events:
/// the platform's code of a [PlatformException], or the plugin's code of
/// an [InAppPurchaseException], made with upsellCode. Null for anything
/// else, because the text of an error is never sent.
String? playErrorCode(Object error) => switch (error) {
  PlatformException(:final code) => upsellCode(code),
  InAppPurchaseException(:final code) => upsellCode(code),
  _ => null,
};
