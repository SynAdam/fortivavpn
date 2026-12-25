import 'package:flutter/widgets.dart';

import '../../api/billing_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../utils/app_date.dart';
import '../../utils/number_localizer.dart';
import '../../widgets/quota_card.dart';
import 'code_models.dart';

/// The sentences of a code's terms, written by the app from the backend's
/// facts: the extra data a day and for how many days, the discount and for
/// how many months, the end date, the next change, and why the code
/// cannot be used when it cannot.
///
/// Every number is the backend's. The app names none of its own.
List<String> codeTermsLines(BuildContext context, CodePreview p) {
  final l10n = S.of(context)!;
  final lines = <String>[];
  final gift = p.benefits.gift;
  if (gift != null) lines.add(codeGiftText(context, gift));
  final discount = p.benefits.discount;
  if (discount != null) {
    lines.add(codeDiscountText(context, discount));
    final days = discount.claimDays;
    if (days != null) {
      final by = DateTime.now().add(Duration(days: days));
      lines.add(l10n.codeBuyBy(appDate(context, by)));
    }
    if (discount.newSubscribersOnly) lines.add(l10n.codeNewSubscribers);
  }
  // Only a backend that gives may say a code gives nothing here: in
  // shadow the line would not hold once it gives.
  if (p.benefits.isEmpty && p.canUse && p.live) {
    lines.add(l10n.codeNothingHere);
  }
  final until = p.until;
  if (until != null && p.state != CodeState.ended) {
    lines.add(l10n.codeUntil(appDate(context, until)));
  }
  final next = p.next?.from;
  if (next != null && p.state != CodeState.ended) {
    lines.add(l10n.codeTermsChange(appDate(context, next)));
  }
  if (!p.canUse) lines.add(codeRefusalText(l10n, p.reason ?? p.state.wire));
  return [for (final line in lines) NumberLocalizer.localize(line, context)];
}

/// "1 GB more data a day, for 30 days".
String codeGiftText(BuildContext context, CodeGift gift) {
  final l10n = S.of(context)!;
  final amount = QuotaCard.formatAllowance(gift.bytesPerDay);
  final days = gift.days;
  final text = days == null
      ? l10n.codeGiftDaily(amount)
      : l10n.codeGiftLine(amount, days);
  return NumberLocalizer.localizeAmount(text, context);
}

/// "30% off Premium for the first 3 months", or "30% off Premium" when
/// the plans differ in how long it lasts.
String codeDiscountText(BuildContext context, CodeDiscount d) {
  final l10n = S.of(context)!;
  final months = d.months;
  final text = months == null
      ? l10n.codeDiscountLine(d.percent)
      : l10n.codeDiscountMonths(d.percent, months);
  return NumberLocalizer.localize(text, context);
}

/// Why a creator's code was not taken, for each reason the backend sends.
/// Anything else falls back to the code box's own words.
String codeRefusalText(S l10n, String reason) => switch (reason) {
  'ended' => l10n.codeEnded,
  'paused' => l10n.codePaused,
  'not_started' => l10n.codeNotStarted,
  'already_used' => l10n.codeAlreadyUsed,
  'one_code_only' => l10n.codeOneOnly,
  'not_eligible' => l10n.codeNotEligible,
  'too_many' => l10n.redeemRateLimited,
  'invalid_code' => l10n.redeemInvalid,
  'unknown_code' => l10n.redeemUnknown,
  BillingException.rateLimited => l10n.redeemRateLimited,
  BillingException.network => l10n.redeemNetwork,
  BillingException.unavailable ||
  BillingException.server => l10n.redeemUnavailable,
  _ => l10n.redeemFailed,
};

/// What to say once a creator's code was applied: the gift and until when,
/// or the discount and until when, or only that it was applied.
String codeAppliedText(BuildContext context, CreatorRedeem r) {
  final l10n = S.of(context)!;
  final gift = r.gift;
  final giftUntil = gift?.until;
  if (gift != null && giftUntil != null) {
    return NumberLocalizer.localizeAmount(
      l10n.codeAppliedGift(
        QuotaCard.formatAllowance(gift.bytesPerDay),
        appDate(context, giftUntil),
      ),
      context,
    );
  }
  final discount = r.discount;
  final discountUntil = discount?.openUntil;
  if (discount != null && discountUntil != null) {
    return NumberLocalizer.localize(
      l10n.codeAppliedDiscount(
        discount.percent,
        appDate(context, discountUntil),
      ),
      context,
    );
  }
  return l10n.codeApplied;
}
