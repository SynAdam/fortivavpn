import '../data/models/billing.dart';
import '../services/play_billing.dart';
import '../services/play_prices.dart';

/// What the Premium screen says about one plan Google Play sells here.
///
/// Every number in it is Play's or the backend's, read at run time: the
/// plan's length from Play's billing period (the backend's days only when
/// Play gives none), each price as Play wrote it, and the few sums the
/// screen works out from Play's micros (see play_prices.dart). A sum that
/// cannot be worked out is null, and the screen then shows no number for
/// it.
class PremiumTerms {
  const PremiumTerms({
    required this.plan,
    required this.product,
    this.percentOff,
    this.lessThanMonthly,
    this.perMonth,
    this.lowestPerMonth = false,
  });

  final Plan plan;
  final PlayProduct product;

  /// How much less the offer's first period costs than the plan's own
  /// price, in whole percent rounded down from Play's micros. Only while
  /// the backend's savings switch is on; null otherwise. The plan's own
  /// price is struck through only when this is set.
  final int? percentOff;

  /// How much less this plan costs for each month than the monthly plan,
  /// both at their own prices, in whole percent rounded down. Only with the
  /// backend's savings switch on, and only while neither plan shows an
  /// offer.
  final int? lessThanMonthly;

  /// What the price charged today comes to for each month, rounded up, for
  /// a price that covers more than one month. Null otherwise.
  final String? perMonth;

  /// Whether this plan's own price costs strictly the least for each month
  /// of all the plans shown (see lowestPerMonth in play_prices.dart).
  final bool lowestPerMonth;

  /// Play's billing period of the plan, or null when Play gave none that
  /// can be read, or the plan does not renew.
  PlayPeriod? get period =>
      product.renews ? PlayPeriod.parse(product.billingPeriod) : null;

  /// The plan's length in months, from Play's period: the number on its
  /// chip and in Buy. Null for a period in days or weeks, or none.
  int? get months => period?.months;

  /// The backend's length in days, for a chip whose plan Play gives no
  /// period for.
  int? get days => period == null ? plan.days : null;

  /// The offer Play gives this user on the plan, or null.
  PlayIntro? get intro => product.intro;

  /// Whether the first period costs nothing: a free trial.
  bool get free => intro?.free ?? false;

  /// What Play charges today, as Play wrote it: the offer's first price
  /// when there is an offer, else the plan's own price. The screen shows
  /// "Free" for a free trial instead.
  String get today => intro?.price ?? product.price;

  /// [today] in micros, or null.
  int? get todayMicros =>
      intro == null ? product.priceMicros : intro!.priceMicros;

  /// How long the price charged today lasts: the offer's first period
  /// times its cycles. Null without an offer.
  PlayPeriod? get introLength => intro?.length;

  /// The period [today] is charged for: one period of the offer, or the
  /// plan's own.
  PlayPeriod? get todayPeriod =>
      intro == null ? period : PlayPeriod.parse(intro!.billingPeriod);

  /// How many days the plan lasts, to put the plans in order: Play's
  /// period, else the backend's days. Null when neither says.
  int? get termDays => period?.days ?? plan.days;
}

/// The plans Play prices here, shortest first, each with what the screen
/// says about it. Plans whose length nobody gives keep the backend's order
/// after the others.
List<PremiumTerms> premiumTerms({
  required List<Plan> plans,
  required PlayProduct? Function(Plan plan) productFor,
  required bool showSavings,
}) {
  final priced = <({Plan plan, PlayProduct product, int index})>[
    for (final (i, plan) in plans.indexed)
      if (productFor(plan) case final product?)
        (plan: plan, product: product, index: i),
  ];
  final base = [
    for (final p in priced) PremiumTerms(plan: p.plan, product: p.product),
  ];
  final order = [for (var i = 0; i < base.length; i++) i]
    ..sort((a, b) {
      final da = base[a].termDays;
      final db = base[b].termDays;
      if (da != null && db != null && da != db) return da.compareTo(db);
      if (da != null && db == null) return -1;
      if (da == null && db != null) return 1;
      return priced[a].index.compareTo(priced[b].index);
    });
  final sorted = [for (final i in order) base[i]];

  // The monthly plan at its own price, for "less than paying monthly".
  final monthly = sorted
      .where((t) => t.months == 1 && t.intro == null)
      .firstOrNull;
  final lowest = lowestPerMonth([
    for (final t in sorted)
      (
        key: t.plan.code,
        micros: t.product.priceMicros,
        currency: t.product.currencyCode,
        months: t.months,
      ),
  ]);

  return [
    for (final t in sorted)
      PremiumTerms(
        plan: t.plan,
        product: t.product,
        percentOff: showSavings && !t.free ? t.intro?.savingsPercent : null,
        lessThanMonthly:
            showSavings &&
                t.intro == null &&
                monthly != null &&
                monthly != t &&
                monthly.product.currencyCode != null &&
                monthly.product.currencyCode == t.product.currencyCode
            ? playLessThanMonthly(
                planMicros: t.product.priceMicros,
                months: t.months ?? 0,
                monthlyMicros: monthly.product.priceMicros,
              )
            : null,
        perMonth: _perMonth(t),
        lowestPerMonth: lowest == t.plan.code,
      ),
  ];
}

String? _perMonth(PremiumTerms t) {
  if (t.free) return null;
  final months = t.todayPeriod?.months;
  if (months == null || months < 2) return null;
  return playPricePerMonth(t.today, t.todayMicros, months);
}

/// The plan the Premium screen selects when it opens: the one the backend
/// marks (Plan.highlight), else the shortest.
PremiumTerms? premiumOpeningPlan(List<PremiumTerms> terms) =>
    terms.where((t) => t.plan.highlight).firstOrNull ?? terms.firstOrNull;
