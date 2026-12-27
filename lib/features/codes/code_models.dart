/// What the backend answers about a creator's code, read leniently.
///
/// A creator's code can give more free data for some days and a discount
/// on Premium. The backend sends facts (numbers, dates and a state), and
/// the app writes the sentences in the person's language (code_terms.dart).
///
/// As in billing.dart, a field that is missing or has the wrong type reads
/// as null, false or empty instead of failing the whole answer. The app
/// never fills in a number the backend did not send.
library;

import '../../api/config_service.dart';
import '../../data/models/billing.dart';

/// Whether the backend gives what creators' codes promise, from the
/// `mode` each of its answers carries. Only `on` gives. In `shadow` the
/// backend records a use and gives nothing, so the app shows no gift and
/// no discount. A missing mode reads as giving nothing.
bool codesGive(Object? mode) => mode == 'on';

/// More free data each day, for a number of days.
class CodeGift {
  const CodeGift({required this.bytesPerDay, this.days, this.until});

  /// How much more data each day, in bytes.
  final int bytesPerDay;

  /// For how many days, in a preview. Null once the gift has started.
  final int? days;

  /// When the gift ends, once it has started. Null in a preview.
  final DateTime? until;

  /// A `data_gift` benefit of a preview: `mb_per_day` for `days`.
  static CodeGift? fromBenefit(Map<Object?, Object?> json) {
    final mb = readPositiveInt(json['mb_per_day']);
    if (mb == null) return null;
    return CodeGift(
      bytesPerDay: mb * 1024 * 1024,
      days: readPositiveInt(json['days']),
    );
  }

  /// The `gift` of a redeem answer or of a code in the list:
  /// `bytes_per_day` until `until`.
  static CodeGift? fromGrant(Object? json) {
    if (json is! Map) return null;
    final bytes = readPositiveInt(json['bytes_per_day']);
    if (bytes == null) return null;
    return CodeGift(bytesPerDay: bytes, until: readTime(json['until']));
  }
}

/// A percent off Premium, for some periods of each plan.
class CodeDiscount {
  const CodeDiscount({
    required this.percent,
    this.periods = const {},
    this.claimDays,
    this.newSubscribersOnly = false,
    this.openUntil,
    this.open = false,
    this.used = false,
  });

  /// The percent off, 1 to 99.
  final int percent;

  /// For how many billing periods of each base plan (`monthly`,
  /// `quarterly`, `semiannual`, `annual`) the discount lasts.
  final Map<String, int> periods;

  /// In a preview: how many days from now the person has to buy.
  final int? claimDays;

  /// In a preview: only someone who never had Premium gets it.
  final bool newSubscribersOnly;

  /// Once applied: until when the discount can be bought.
  final DateTime? openUntil;

  /// Once applied: whether it can still be bought.
  final bool open;

  /// Once applied: whether a purchase used it already.
  final bool used;

  /// Months of each base plan's billing period, to say how many months the
  /// discount lasts.
  static const planMonths = {
    'monthly': 1,
    'quarterly': 3,
    'semiannual': 6,
    'annual': 12,
  };

  /// How many months the discount lasts, when it lasts as long on every
  /// plan it names. Null when the plans differ, name a plan of unknown
  /// length, or there are none.
  int? get months {
    final all = <int>{
      for (final e in periods.entries)
        if (planMonths[e.key] case final m?) m * e.value else -1,
    };
    if (all.length != 1 || all.single <= 0) return null;
    return all.single;
  }

  /// A `discount` benefit of a preview.
  static CodeDiscount? fromBenefit(Map<Object?, Object?> json) {
    final pct = _percent(json['pct']);
    if (pct == null) return null;
    return CodeDiscount(
      percent: pct,
      periods: _periods(json['periods']),
      claimDays: readPositiveInt(json['claim_days']),
      newSubscribersOnly: json['new_subscribers_only'] == true,
    );
  }

  /// The `discount` of a redeem answer or of a code in the list.
  static CodeDiscount? fromGrant(Object? json) {
    if (json is! Map) return null;
    final pct = _percent(json['pct']);
    if (pct == null) return null;
    return CodeDiscount(
      percent: pct,
      periods: _periods(json['periods']),
      openUntil: readTime(json['open_until']),
      open: json['open'] == true,
      used: json['used'] == true,
    );
  }
}

int? _percent(Object? value) {
  final n = readPositiveInt(value);
  return n != null && n < 100 ? n : null;
}

Map<String, int> _periods(Object? json) {
  if (json is! Map) return const {};
  return {
    for (final e in json.entries)
      if (e.key is String) e.key as String: ?readPositiveInt(e.value),
  };
}

/// What a version of a code's terms gives this device.
class CodeBenefits {
  const CodeBenefits({this.gift, this.discount});

  static const none = CodeBenefits();

  final CodeGift? gift;
  final CodeDiscount? discount;

  bool get isEmpty => gift == null && discount == null;

  factory CodeBenefits.fromJson(Object? json) {
    CodeGift? gift;
    CodeDiscount? discount;
    for (final b in readList(json)) {
      if (b is! Map) continue;
      switch (b['kind']) {
        case 'data_gift':
          gift ??= CodeGift.fromBenefit(b);
        case 'discount':
          discount ??= CodeDiscount.fromBenefit(b);
      }
    }
    return CodeBenefits(gift: gift, discount: discount);
  }
}

/// The version of the terms that starts next, with its dates.
class CodeTermsNext {
  const CodeTermsNext({
    this.from,
    this.until,
    this.benefits = CodeBenefits.none,
  });

  final DateTime? from;
  final DateTime? until;
  final CodeBenefits benefits;

  static CodeTermsNext? fromJson(Object? json) {
    if (json is! Map) return null;
    final from = readTime(json['from']);
    if (from == null) return null;
    return CodeTermsNext(
      from: from,
      until: readTime(json['until']),
      benefits: CodeBenefits.fromJson(json['benefits']),
    );
  }
}

/// The state of a code as the backend names it.
enum CodeState {
  active('active'),
  paused('paused'),
  notStarted('not_started'),
  ended('ended');

  const CodeState(this.wire);

  final String wire;

  static CodeState? parse(Object? value) {
    for (final s in values) {
      if (s.wire == value) return s;
    }
    return null;
  }
}

/// GET .../codes/{code}/preview: the terms before the person applies a
/// code. Nothing is written by asking.
class CodePreview {
  const CodePreview({
    required this.code,
    this.state = CodeState.active,
    this.alreadyUsed = false,
    this.benefits = CodeBenefits.none,
    this.notHere = const [],
    this.until,
    this.next,
    this.canUse = false,
    this.reason,
    this.live = false,
  });

  /// The code as the backend writes it, such as ALIHADI.
  final String code;
  final CodeState state;
  final bool alreadyUsed;

  /// What this device would get.
  final CodeBenefits benefits;

  /// The kinds of benefit this device would not get here.
  final List<String> notHere;

  /// The last day the code can be entered: `ends_at`, or the terms'
  /// `until` when it is missing.
  final DateTime? until;

  /// The version that starts next, or null.
  final CodeTermsNext? next;

  /// Whether Apply may send the code.
  final bool canUse;

  /// Why it cannot be used, when [canUse] is false: already_used, paused,
  /// not_started, ended, not_eligible or one_code_only.
  final String? reason;

  /// Whether the backend gives what the code promises ([codesGive]).
  /// While it does not, [benefits] and the next version's are empty, and
  /// the install link's code waits.
  final bool live;

  factory CodePreview.fromJson(Object? json) {
    if (json is! Map) throw const FormatException('preview: not an object');
    final code = readText(json['code']);
    if (code == null) throw const FormatException('preview: no code');
    final terms = json['terms'] is Map ? json['terms'] as Map : const {};
    final canUse = json['can_use'] == true;
    final live = codesGive(json['mode']);
    final next = CodeTermsNext.fromJson(json['next']);
    return CodePreview(
      code: code,
      state: CodeState.parse(json['state']) ?? CodeState.active,
      alreadyUsed: json['already_used'] == true,
      benefits: live
          ? CodeBenefits.fromJson(terms['benefits'])
          : CodeBenefits.none,
      notHere: live
          ? [for (final k in readList(terms['not_here'])) ?readText(k)]
          : const [],
      until: readTime(json['ends_at']) ?? readTime(terms['until']),
      next: live || next == null
          ? next
          : CodeTermsNext(from: next.from, until: next.until),
      canUse: canUse,
      reason: canUse ? null : readText(json['reason']),
      live: live,
    );
  }
}

/// What applying a creator's code did. The same answer comes from
/// POST .../codes/redeem and from the code box's POST .../billing/redeem
/// (`kind: creator`).
class CreatorRedeem {
  const CreatorRedeem({
    required this.code,
    this.state,
    this.gift,
    this.discount,
    this.again = false,
    this.premium = Premium.none,
    this.quota,
  });

  final String code;
  final CodeState? state;

  /// The data gift, or null when this device got none.
  final CodeGift? gift;

  /// The discount, or null when this device got none.
  final CodeDiscount? discount;

  /// Whether the code was applied before, and this answer repeats what it
  /// gave then.
  final bool again;
  final Premium premium;

  /// The allowance with the gift in it, or null.
  final QuotaStatus? quota;

  /// While the backend gives nothing ([codesGive]), [gift] and [discount]
  /// are null whatever the answer names.
  factory CreatorRedeem.fromJson(Object? json) {
    if (json is! Map) throw const FormatException('redeem: not an object');
    final code = readText(json['code']);
    if (code == null) throw const FormatException('redeem: no code');
    final live = codesGive(json['mode']);
    return CreatorRedeem(
      code: code,
      state: CodeState.parse(json['state']),
      gift: live ? CodeGift.fromGrant(json['gift']) : null,
      discount: live ? CodeDiscount.fromGrant(json['discount']) : null,
      again: json['again'] == true,
      premium: Premium.fromJson(json['premium']),
      quota: readQuota(json['quota']),
    );
  }
}

/// One code this device uses, from GET .../codes.
class MyCode {
  const MyCode({required this.code, this.usedAt, this.gift, this.discount});

  final String code;
  final DateTime? usedAt;

  /// The gift while it runs, or null once it ended.
  final CodeGift? gift;
  final CodeDiscount? discount;

  /// The discount while it can still be bought, or null.
  CodeDiscount? openDiscount(DateTime now) {
    final d = discount;
    if (d == null || !d.open || d.used) return null;
    final until = d.openUntil;
    if (until != null && !until.isAfter(now)) return null;
    return d;
  }

  /// The gift while it runs, or null.
  CodeGift? runningGift(DateTime now) {
    final g = gift;
    if (g == null) return null;
    final until = g.until;
    if (until != null && !until.isAfter(now)) return null;
    return g;
  }

  static MyCode? fromJson(Object? json) {
    if (json is! Map) return null;
    final code = readText(json['code']);
    if (code == null) return null;
    return MyCode(
      code: code,
      usedAt: readTime(json['used_at']),
      gift: CodeGift.fromGrant(json['gift']),
      discount: CodeDiscount.fromGrant(json['discount']),
    );
  }
}

/// GET .../codes: the codes this device uses, and whether the backend
/// gives what they promise.
class CodeList {
  const CodeList({this.live = false, this.codes = const []});

  /// Whether the backend gives what codes promise ([codesGive]).
  final bool live;

  /// The codes this device uses, newest first. Empty while [live] is
  /// false: a use recorded then gives nothing, and does not count once
  /// the backend gives.
  final List<MyCode> codes;

  factory CodeList.fromJson(Object? json) {
    if (json is! Map) throw const FormatException('codes: not an object');
    final live = codesGive(json['mode']);
    return CodeList(
      live: live,
      codes: live
          ? [for (final c in readList(json['codes'])) ?MyCode.fromJson(c)]
          : const [],
    );
  }
}

/// One plan the creator's price is sold on, and the Play offer that sells
/// it.
class CreatorOfferPlan {
  const CreatorOfferPlan({
    required this.code,
    required this.productId,
    required this.basePlanId,
    required this.offerId,
    this.periods,
  });

  /// The plan's code, such as premium_monthly.
  final String code;
  final String productId;
  final String basePlanId;

  /// The one Play offer to buy for this plan.
  final String offerId;

  /// For how many periods the discount lasts.
  final int? periods;

  static CreatorOfferPlan? fromJson(Object? json) {
    if (json is! Map) return null;
    final code = readText(json['code']);
    final product = readText(json['product_id']);
    final base = readText(json['base_plan_id']);
    final offer = readText(json['offer_id']);
    if (code == null || product == null || base == null || offer == null) {
      return null;
    }
    return CreatorOfferPlan(
      code: code,
      productId: product,
      basePlanId: base,
      offerId: offer,
      periods: readPositiveInt(json['periods']),
    );
  }
}

/// `offers.creator` of GET .../billing: the creator's price this device
/// may buy, while its discount is open and the store's switch is on.
///
/// The app buys exactly the offer named here, and never picks a creator
/// offer by itself.
class CreatorOffer {
  const CreatorOffer({
    required this.rail,
    required this.percent,
    required this.profileId,
    this.openUntil,
    this.plans = const [],
  });

  /// The store it is sold in, such as google_play.
  final String rail;
  final int percent;

  /// What the purchase carries as Play's obfuscated profile id.
  final String profileId;
  final DateTime? openUntil;
  final List<CreatorOfferPlan> plans;

  static const googlePlay = 'google_play';

  /// The offer for [productId]'s base plan [basePlanId], or null.
  CreatorOfferPlan? planFor(String productId, String? basePlanId) {
    for (final p in plans) {
      if (p.productId == productId && p.basePlanId == basePlanId) return p;
    }
    return null;
  }

  static final _token = RegExp(r'^[A-Za-z0-9_-]{16,24}$');

  /// `offers.creator.link`: the token that names this device to the
  /// website, so its page gives the code's price. The backend sends it only
  /// where Premium is bought on the website and only while the discount is
  /// open. Null at every other time, and for a value that is no token.
  static String? websiteToken(Object? offers) {
    if (offers is! Map) return null;
    final json = offers['creator'];
    if (json is! Map) return null;
    final token = readText(json['link']);
    return token != null && _token.hasMatch(token) ? token : null;
  }

  /// `offers.creator`, or null when it is missing or cannot be used.
  static CreatorOffer? fromOffers(Object? offers) {
    if (offers is! Map) return null;
    final json = offers['creator'];
    if (json is! Map) return null;
    final rail = readText(json['rail']);
    final pct = _percent(json['pct']);
    final profile = readText(json['obfuscated_profile_id']);
    // Play takes at most 64 characters.
    if (rail == null || pct == null || profile == null || profile.length > 64) {
      return null;
    }
    final plans = [
      for (final p in readList(json['plans'])) ?CreatorOfferPlan.fromJson(p),
    ];
    if (plans.isEmpty) return null;
    return CreatorOffer(
      rail: rail,
      percent: pct,
      profileId: profile,
      openUntil: readTime(json['open_until']),
      plans: plans,
    );
  }
}
