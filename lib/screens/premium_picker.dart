import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/design_system.dart';
import '../l10n/generated/app_localizations.dart';
import '../services/play_billing.dart';
import '../utils/number_localizer.dart';
import 'premium_terms.dart';

// The parts of the Premium screen that sell a Google Play plan: one chip
// per plan, one panel with the selected plan's terms, and the Buy bar
// pinned under the page. The screen (premium_screen.dart) puts them
// together, on a phone as one column and on a TV as two.
//
// Every number they show is Play's or the backend's (PremiumTerms). The
// app's own words take the language's digits (NumberLocalizer), and
// Play's prices keep the digits Play wrote, left to right in every
// language.

/// A place in a sentence where a price goes, filled after the sentence's
/// own digits have been localized.
const String _slot = '\uE000';

/// [price] inside a sentence. In a right to left language it is a left
/// to right isolate, so the sentence's full stop stays on its own side.
String premiumPriceInText(BuildContext context, String price) =>
    Directionality.of(context) == TextDirection.rtl
    ? '\u2066$price\u2069'
    : price;

/// The sentence [build] makes around a price, with the language's digits
/// for its own numbers and [price] as Play wrote it.
String premiumWithPrice(
  BuildContext context,
  String Function(String price) build,
  String price,
) => NumberLocalizer.localize(
  build(_slot),
  context,
).replaceAll(_slot, premiumPriceInText(context, price));

/// The number on a plan's chip, in the language's digits.
String premiumCount(BuildContext context, int count) =>
    NumberLocalizer.localize('$count', context);

/// The word under the number on a plan's chip, or null when the chip
/// shows no number (see [premiumChipTitle]).
String? premiumChipUnit(S l10n, PremiumTerms t) {
  final months = t.months;
  if (months != null) return l10n.premiumTermMonths(months);
  final days = t.days;
  if (days != null) return l10n.premiumTermDays(days);
  return null;
}

/// The number on a plan's chip: Play's length in months, else the
/// backend's days, else null.
int? premiumChipNumber(PremiumTerms t) => t.months ?? t.days;

/// What a chip shows in place of a number when neither Play nor the
/// backend gives a length: words that name none.
String premiumChipTitle(S l10n) => l10n.premiumPlanNoDays;

/// "First month only", for how long an offer's first price lasts.
String premiumOfferOnly(BuildContext context, PlayPeriod length) {
  final l10n = S.of(context)!;
  final n = length.count;
  return NumberLocalizer.localize(switch (length.unit) {
    PlayPeriodUnit.day => l10n.premiumOfferOnlyDays(n),
    PlayPeriodUnit.week => l10n.premiumOfferOnlyWeeks(n),
    PlayPeriodUnit.month => l10n.premiumOfferOnlyMonths(n),
    PlayPeriodUnit.year => l10n.premiumOfferOnlyYears(n),
  }, context);
}

/// "First month", the first row of the timeline.
String premiumStepFirst(BuildContext context, PlayPeriod length) {
  final l10n = S.of(context)!;
  final n = length.count;
  return NumberLocalizer.localize(switch (length.unit) {
    PlayPeriodUnit.day => l10n.premiumStepFirstDays(n),
    PlayPeriodUnit.week => l10n.premiumStepFirstWeeks(n),
    PlayPeriodUnit.month => l10n.premiumStepFirstMonths(n),
    PlayPeriodUnit.year => l10n.premiumStepFirstYears(n),
  }, context);
}

/// "After that, every month", the second row of the timeline, or null for
/// a plan that does not bill in months or years.
String? premiumStepAfter(BuildContext context, PlayPeriod? period) {
  if (period == null) return null;
  final l10n = S.of(context)!;
  final n = period.count;
  final text = switch (period.unit) {
    PlayPeriodUnit.month => l10n.premiumStepAfterMonths(n),
    PlayPeriodUnit.year => l10n.premiumStepAfterYears(n),
    PlayPeriodUnit.day || PlayPeriodUnit.week => null,
  };
  return text == null ? null : NumberLocalizer.localize(text, context);
}

/// "for the first 3 months", for a chip's screen reader label.
String premiumOfferFirst(BuildContext context, PlayPeriod length) {
  final l10n = S.of(context)!;
  final n = length.count;
  return NumberLocalizer.localize(switch (length.unit) {
    PlayPeriodUnit.day => l10n.premiumOfferFirstDays(n),
    PlayPeriodUnit.week => l10n.premiumOfferFirstWeeks(n),
    PlayPeriodUnit.month => l10n.premiumOfferFirstMonths(n),
    PlayPeriodUnit.year => l10n.premiumOfferFirstYears(n),
  }, context);
}

/// "Billed every 6 months. Renews automatically until you cancel.", from
/// Play's period, or a line with no period, or null for a plan that does
/// not renew.
String? premiumBilledLine(BuildContext context, PlayProduct product) {
  if (!product.renews) return null;
  final l10n = S.of(context)!;
  final period = PlayPeriod.parse(product.billingPeriod);
  if (period == null) return l10n.premiumRenewsNoPeriod;
  final n = period.count;
  return NumberLocalizer.localize(switch (period.unit) {
    PlayPeriodUnit.day => l10n.premiumRenewsDays(n),
    PlayPeriodUnit.week => l10n.premiumRenewsWeeks(n),
    PlayPeriodUnit.month => l10n.premiumRenewsMonths(n),
    PlayPeriodUnit.year => l10n.premiumRenewsYears(n),
  }, context);
}

/// "Premium costs $19.99 a month.": the plan's own price, which Play
/// charges every period after the offer, said as the price of Premium. It
/// opens the panel of a plan with an offer, whether or not the page may
/// show a saving.
///
/// Null without an offer, because the large price is the plan's own price
/// then and says it already. Null too when Play gives no period that can
/// be read, or the plan does not renew, because the sentence needs the
/// period.
String? premiumBaseLine(BuildContext context, PremiumTerms t) {
  if (t.intro == null) return null;
  final period = t.period;
  if (period == null) return null;
  final l10n = S.of(context)!;
  final n = period.count;
  return premiumWithPrice(
    context,
    (p) => switch (period.unit) {
      PlayPeriodUnit.day => l10n.premiumCostsDays(n, p),
      PlayPeriodUnit.week => l10n.premiumCostsWeeks(n, p),
      PlayPeriodUnit.month => l10n.premiumCostsMonths(n, p),
      PlayPeriodUnit.year => l10n.premiumCostsYears(n, p),
    },
    t.product.price,
  );
}

/// What Play charges today as the panel and the chip show it: the price,
/// or "Free" for a free first period.
String premiumToday(S l10n, PremiumTerms t) =>
    t.free ? l10n.premiumOfferFree : t.today;

/// The Buy button's words: the plan's length and what Play charges today.
String premiumBuyLabel(BuildContext context, PremiumTerms t) {
  final l10n = S.of(context)!;
  if (t.free) return l10n.premiumBuyFreeTrial;
  final months = t.months;
  if (months == null) {
    return premiumWithPrice(context, l10n.premiumBuyFor, t.today);
  }
  return premiumWithPrice(
    context,
    (p) => l10n.premiumBuyTerm(months, p),
    t.today,
  );
}

/// The line under Buy: what Play charges after the offer and that the plan
/// renews automatically, or how often it charges, and that the user can
/// cancel in Google Play. Null for a plan that does not renew.
///
/// When a creator's code gave a discount that Play does not sell this user
/// on the plan (PlayProduct.creatorOfferMissing), the line starts by
/// saying so. It adds that this is the usual price only when the plan
/// sells with no offer, because the backend's discount sold in its place
/// (PlayProduct.offerId) is not the usual price.
String? premiumBarLine(BuildContext context, PremiumTerms t) {
  final line = _premiumBarLine(context, t);
  if (t.product.creatorOfferMissing) {
    final l10n = S.of(context)!;
    final notHere = t.product.offerId == null
        ? l10n.codeOfferNotHere
        : l10n.codeOfferNotHereDiscount;
    return [notHere, ?line].join(' ');
  }
  if (line == null || t.product.profileId == null) return line;
  return [?premiumCreatorLine(context, t), line].join(' ');
}

/// On a creator's price (PlayProduct.profileId): that the price comes
/// from the code, and the code's monthly price between the first month
/// and the plan's own price, when the offer has one. Google Play's
/// subscriptions policy asks for every price and how long it lasts.
String? premiumCreatorLine(BuildContext context, PremiumTerms t) {
  final l10n = S.of(context)!;
  final then = t.product.then;
  final period = then == null ? null : PlayPeriod.parse(then.billingPeriod);
  final middle = then != null && period?.months == 1 && period?.count == 1
      ? premiumWithPrice(
          context,
          (p) => l10n.codeOfferNextMonths(then.cycles, p),
          then.price,
        )
      : null;
  return [l10n.codeOfferLine, ?middle].join(' ');
}

String? _premiumBarLine(BuildContext context, PremiumTerms t) {
  final product = t.product;
  if (!product.renews) return null;
  final l10n = S.of(context)!;
  final period = t.period;
  final n = period?.count;
  final String? first = switch (period?.unit) {
    // Google Play's subscriptions policy: the words "renews automatically"
    // next to the price that follows the offer.
    PlayPeriodUnit.month when t.intro != null => premiumWithPrice(
      context,
      (p) => l10n.premiumThenRenewsMonths(n!, p),
      product.price,
    ),
    PlayPeriodUnit.year when t.intro != null => premiumWithPrice(
      context,
      (p) => l10n.premiumThenRenewsYears(n!, p),
      product.price,
    ),
    PlayPeriodUnit.month => NumberLocalizer.localize(
      l10n.premiumBarRenewsMonths(n!),
      context,
    ),
    PlayPeriodUnit.year => NumberLocalizer.localize(
      l10n.premiumBarRenewsYears(n!),
      context,
    ),
    _ => null,
  };
  if (first != null) return '$first ${l10n.premiumCancelAnytime}';
  // A period in days or weeks, or none: the plan card's older words.
  final billed = premiumBilledLine(context, product);
  final then = t.intro == null
      ? null
      : l10n.premiumOfferThen(premiumPriceInText(context, product.price));
  return [?then, ?billed, l10n.premiumCancelAnytime].join(' ');
}

/// "85% off", in the language's digits.
String premiumPercentOff(BuildContext context, int percent) =>
    NumberLocalizer.localize(
      S.of(context)!.premiumOfferPercentOff(percent),
      context,
    );

/// A chip's screen reader label: its length, today's price with how long
/// it lasts, and the percent off when the page shows it.
String premiumChipLabel(BuildContext context, PremiumTerms t) {
  final l10n = S.of(context)!;
  final number = premiumChipNumber(t);
  final unit = premiumChipUnit(l10n, t);
  final term = number == null || unit == null
      ? premiumChipTitle(l10n)
      : '${premiumCount(context, number)} $unit';
  final length = t.introLength;
  final price = length == null
      ? premiumToday(l10n, t)
      : '${premiumToday(l10n, t)} ${premiumOfferFirst(context, length)}';
  final percent = t.percentOff;
  return [
    term,
    price,
    if (percent != null) premiumPercentOff(context, percent),
  ].join('\n');
}

/// The width [text] takes in [style] on this screen.
double _widthOf(BuildContext context, String text, TextStyle? style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// The height [lines] lines of [style] take on this screen.
double _linesHeight(BuildContext context, TextStyle? style, int lines) {
  final painter = TextPainter(
    text: TextSpan(text: List.filled(lines, ' ').join('\n'), style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final height = painter.height;
  painter.dispose();
  return height;
}

/// The height [text] takes in [style] when it wraps at [width].
double _wrappedHeight(
  BuildContext context,
  String text,
  TextStyle? style,
  double width,
) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textAlign: TextAlign.center,
    textScaler: MediaQuery.textScalerOf(context),
  )..layout(maxWidth: width);
  final height = painter.height;
  painter.dispose();
  return height;
}

/// The keys an OK press on a TV remote or a keyboard's Enter send.
bool premiumIsActivation(LogicalKeyboardKey key) =>
    key == LogicalKeyboardKey.select ||
    key == LogicalKeyboardKey.enter ||
    key == LogicalKeyboardKey.numpadEnter ||
    key == LogicalKeyboardKey.gameButtonA ||
    key == LogicalKeyboardKey.space;

/// The plans as chips, one per plan Play prices here, shortest first.
///
/// On a phone they share one row when they fit, and wrap into two columns
/// when they do not (large text, or more than four plans). On a TV they
/// are a grid of two columns. Tapping a chip selects it and does nothing
/// else. On a TV moving focus onto a chip selects it, OK moves focus to
/// Buy, and the arrow toward Buy from a chip at the end of its row goes to
/// Buy ([onToBuy]). Nothing on a chip ever buys.
class PremiumTermChips extends StatelessWidget {
  const PremiumTermChips({
    super.key,
    required this.terms,
    required this.selected,
    required this.onSelect,
    required this.focusNodeFor,
    this.compact = false,
    this.tv = false,
    this.onToBuy,
  });

  final List<PremiumTerms> terms;

  /// The code of the selected plan.
  final String? selected;
  final ValueChanged<PremiumTerms> onSelect;
  final FocusNode Function(String code) focusNodeFor;
  final bool compact;
  final bool tv;

  /// Moves focus to Buy, on a TV.
  final VoidCallback? onToBuy;

  static const double _gap = 8;
  static const double _tvGap = 12;

  /// A chip's least height on a short phone or with large text.
  static const double compactHeight = 80;
  static const double _minChip = 64;
  static const double _tabHeight = 22;
  static const double _smallestPriceFont = 11;

  static TextStyle? get _priceStyle => AppDesign.textTheme.labelMedium
      ?.copyWith(fontSize: 13, fontWeight: FontWeight.w600);

  static TextStyle? get _unitStyle => AppDesign.textTheme.bodySmall?.copyWith(
    fontWeight: FontWeight.w500,
    color: AppDesign.textSecondary,
  );

  /// The number on a chip.
  static TextStyle? _countStyle({
    required bool tv,
    required bool compact,
    required bool rtl,
  }) => AppDesign.textTheme.headlineSmall?.copyWith(
    fontSize: tv ? 26 : (compact ? 22 : 24),
    fontWeight: FontWeight.w700,
    height: rtl ? 1.25 : 1.1,
    fontFeatures: AppDesign.numberFeatures,
  );

  /// The word under the number on a chip.
  static TextStyle? _unitStyleFor({required bool tv, bool selected = false}) =>
      _unitStyle?.copyWith(
        fontSize: tv ? 14 : 12.5,
        color: selected ? AppDesign.onBrandContainer : AppDesign.textSecondary,
      );

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: l10n.premiumChoosePlan,
      child: LayoutBuilder(
        builder: (context, box) {
          final gap = tv ? _tvGap : _gap;
          final n = terms.length;
          var columns = tv ? 2 : n;
          if (!tv) {
            final need = [
              _minChip,
              for (final t in terms) ...[
                _widthOf(
                      context,
                      premiumChipUnit(l10n, t) ?? premiumChipTitle(l10n),
                      _unitStyle,
                    ) +
                    12,
                // The percent tab at its smallest size. It may reach past
                // its chip into the gap, but never shrinks below that size:
                // where it does not fit, the chips take two columns.
                if (t.percentOff case final percent?)
                  PremiumPercentTab.minWidth(
                        context,
                        premiumPercentOff(context, percent),
                      ) -
                      2 * PremiumPercentTab.overhang,
              ],
            ].reduce((a, b) => a > b ? a : b);
            final each = (box.maxWidth - gap * (n - 1)) / n;
            if (n > 4 || each < need) columns = 2;
          }
          columns = columns.clamp(1, n);
          final width = (box.maxWidth - gap * (columns - 1)) / columns;
          // Every chip shows its price, or none does, so the chips stay
          // comparable. The panel always shows it. On a TV the price sits
          // beside the number and its word, and leaves them their room.
          var room = width - (tv ? 32 : 12);
          if (tv) {
            final rtl = AppDesign.isRtlLocale(Localizations.localeOf(context));
            final countStyle = _countStyle(tv: true, compact: true, rtl: rtl);
            final unitStyle = _unitStyleFor(tv: true);
            var head = 0.0;
            for (final t in terms) {
              final number = premiumChipNumber(t);
              final unit = premiumChipUnit(l10n, t);
              if (number == null || unit == null) continue;
              final w = math.max(
                _widthOf(context, premiumCount(context, number), countStyle),
                _widthOf(context, unit, unitStyle),
              );
              head = math.max(head, w);
            }
            room -= head + 8;
          }
          final small = _priceStyle?.copyWith(fontSize: _smallestPriceFont);
          final prices = terms.every(
            (t) => _widthOf(context, premiumToday(l10n, t), small) <= room,
          );
          final tabs = !tv && terms.any((t) => t.percentOff != null);
          final rows = <List<int>>[
            for (var i = 0; i < n; i += columns)
              [for (var j = i; j < i + columns && j < n; j++) j],
          ];
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (r, row) in rows.indexed) ...[
                if (r > 0) SizedBox(height: gap),
                if (tabs) const SizedBox(height: _tabHeight / 2),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (c, i) in row.indexed) ...[
                        if (c > 0) SizedBox(width: gap),
                        SizedBox(
                          width: width,
                          child: _TermChip(
                            terms: terms[i],
                            selected: terms[i].plan.code == selected,
                            showPrice: prices,
                            compact: compact,
                            tv: tv,
                            // A TV's tab is a line inside the chip.
                            tabWidth: tv
                                ? width - 32
                                : width + 2 * PremiumPercentTab.overhang,
                            focusNode: focusNodeFor(terms[i].plan.code),
                            onSelect: () => onSelect(terms[i]),
                            onKey: tv
                                ? (event) => _tvKey(
                                    context,
                                    event,
                                    index: i,
                                    columns: columns,
                                  )
                                : null,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  KeyEventResult _tvKey(
    BuildContext context,
    KeyEvent event, {
    required int index,
    required int columns,
  }) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final toBuy = onToBuy;
    if (premiumIsActivation(key)) {
      // OK on a chip never buys: it moves to Buy, and Buy asks Play.
      toBuy?.call();
      return KeyEventResult.handled;
    }
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final towardEnd = rtl
        ? LogicalKeyboardKey.arrowLeft
        : LogicalKeyboardKey.arrowRight;
    final atEnd = index % columns == columns - 1 || index == terms.length - 1;
    if (key == towardEnd && atEnd && toBuy != null) {
      toBuy();
      return KeyEventResult.handled;
    }
    final lastRow = index ~/ columns == (terms.length - 1) ~/ columns;
    if (key == LogicalKeyboardKey.arrowDown && lastRow) {
      // Stays: below the grid there is nothing to choose.
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
}

class _TermChip extends StatelessWidget {
  const _TermChip({
    required this.terms,
    required this.selected,
    required this.showPrice,
    required this.compact,
    required this.tv,
    required this.tabWidth,
    required this.focusNode,
    required this.onSelect,
    this.onKey,
  });

  final PremiumTerms terms;
  final bool selected;
  final bool showPrice;
  final bool compact;
  final bool tv;
  final double tabWidth;
  final FocusNode focusNode;
  final VoidCallback onSelect;
  final KeyEventResult Function(KeyEvent event)? onKey;

  static const double _radius = 16;

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final number = premiumChipNumber(terms);
    final unit = premiumChipUnit(l10n, terms);
    final percent = terms.percentOff;
    final rtl = AppDesign.isRtlLocale(Localizations.localeOf(context));
    final countStyle = PremiumTermChips._countStyle(
      tv: tv,
      compact: compact,
      rtl: rtl,
    );
    final unitStyle = PremiumTermChips._unitStyleFor(
      tv: tv,
      selected: selected,
    );
    final Widget count = number == null || unit == null
        ? Text(
            premiumChipTitle(l10n),
            key: const Key('premium-chip-title'),
            textAlign: tv ? TextAlign.start : TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppDesign.textTheme.titleSmall,
          )
        : Text(
            premiumCount(context, number),
            key: PremiumTermChipKeys.count,
            style: countStyle,
          );
    final unitText = number == null || unit == null
        ? null
        : Text(
            unit,
            textAlign: tv ? TextAlign.start : TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: unitStyle,
          );
    final price = showPrice
        ? Directionality(
            textDirection: TextDirection.ltr,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                premiumToday(l10n, terms),
                maxLines: 1,
                softWrap: false,
                style: PremiumTermChips._priceStyle?.copyWith(
                  fontSize: tv ? 16 : 13,
                  color: AppDesign.textPrimary,
                  fontFeatures: AppDesign.numberFeatures,
                ),
              ),
            ),
          )
        : null;
    final tab = percent == null
        ? null
        : PremiumPercentTab(
            text: premiumPercentOff(context, percent),
            maxWidth: tabWidth,
          );

    final Widget inside;
    if (tv) {
      // The tab is a line of its own inside the chip, so the focus ring
      // never cuts it and it takes no room from the length. The unit sits
      // under the number, so a long word ("месяцев") is never cut short.
      inside = Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (tab != null) ...[tab, const SizedBox(height: 6)],
            Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [count, ?unitText],
                  ),
                ),
                if (price != null) ...[const SizedBox(width: 8), price],
              ],
            ),
          ],
        ),
      );
    } else {
      inside = Padding(
        padding: compact
            ? const EdgeInsets.fromLTRB(6, 8, 6, 6)
            : const EdgeInsets.fromLTRB(6, 10, 6, 8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            count,
            ?unitText,
            if (price != null) ...[const SizedBox(height: 5), price],
          ],
        ),
      );
    }

    final chip = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: tv ? 80 : (compact ? PremiumTermChips.compactHeight : 92),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Ink(
          // Ink insets its child by the border's width. The thinner edge
          // gets the difference back, so the chip's words do not move when
          // it is selected.
          padding: EdgeInsets.all(selected ? 0 : 1),
          decoration: BoxDecoration(
            color: selected ? AppDesign.brandContainer : AppDesign.surfaceLow,
            borderRadius: BorderRadius.circular(_radius),
            // An unselected chip's edge is at least 3:1 against the page,
            // so it reads as a control. The selected one is the brand's,
            // and stays so while focus is on Buy.
            border: selected
                ? Border.all(color: AppDesign.brandBright, width: 2)
                : Border.all(color: AppDesign.outline),
          ),
          child: InkWell(
            focusNode: focusNode,
            onTap: onSelect,
            onFocusChange: (focused) {
              if (focused && tv) onSelect();
            },
            customBorder: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(_radius),
            ),
            child: Center(child: inside),
          ),
        ),
      ),
    );

    final key = onKey;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: premiumChipLabel(context, terms),
      onTap: onSelect,
      excludeSemantics: true,
      child: Stack(
        // The chip takes the row's height: a row of chips stretches to the
        // tallest.
        fit: StackFit.passthrough,
        clipBehavior: Clip.none,
        children: [
          if (key == null)
            chip
          else
            Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: (_, event) => key(event),
              child: chip,
            ),
          // The phone's tab sits on the chip's top edge, half outside. It
          // may reach a little past the chip's sides, into the gap.
          if (!tv && tab != null)
            PositionedDirectional(
              top: -PremiumTermChips._tabHeight / 2,
              start: -PremiumPercentTab.overhang,
              end: -PremiumPercentTab.overhang,
              child: IgnorePointer(child: Center(child: tab)),
            ),
        ],
      ),
    );
  }
}

/// Keys the tests find a chip's parts by.
abstract final class PremiumTermChipKeys {
  /// The number on a chip: Play's length of the plan.
  static const count = Key('premium-chip-count');
}

/// The percent off on a chip: a brand pill with its word ("85% off"),
/// never a bare number.
///
/// Its words are 12 high when they fit, and smaller when they do not, but
/// never smaller than [minFontSize] (times the user's text size). The chips
/// take two columns where a tab would need to be smaller than that
/// (PremiumTermChips), so it stays readable in every language.
class PremiumPercentTab extends StatelessWidget {
  const PremiumPercentTab({
    super.key,
    required this.text,
    required this.maxWidth,
  });

  final String text;
  final double maxWidth;

  /// The words' size when they fit.
  static const double fontSize = 12;

  /// The smallest the words may be, before the user's text size.
  static const double minFontSize = 10;

  /// How far a phone's tab may reach past each side of its chip, into the
  /// 8 wide gap between chips: 2 are left between two tabs.
  static const double overhang = 3;

  static const double _pad = 6;

  /// The tag icon and its gap.
  static const double _icon = 12 + 3;

  static TextStyle? _style(double size) =>
      AppDesign.textTheme.labelSmall?.copyWith(
        fontSize: size,
        fontWeight: FontWeight.w700,
        color: AppDesign.onBrand,
        height: 1.2,
      );

  /// The narrowest a tab with [text] can be: its words at [minFontSize],
  /// with no icon.
  static double minWidth(BuildContext context, String text) =>
      _widthOf(context, text, _style(minFontSize)) + 2 * _pad;

  @override
  Widget build(BuildContext context) {
    final room = maxWidth - 2 * _pad;
    final words = _widthOf(context, text, _style(fontSize));
    // The tag icon goes when the words alone fill the tab.
    final icon = words + _icon <= room;
    final size = words <= room
        ? fontSize
        : math.max(minFontSize, fontSize * room / words);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth, minHeight: 22),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          color: AppDesign.brand,
          borderRadius: BorderRadius.all(Radius.circular(AppDesign.radiusFull)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: _pad, vertical: 3),
          // Only a guard: the size above already fits.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon) ...[
                  const Icon(
                    Icons.local_offer_rounded,
                    size: 12,
                    color: AppDesign.onBrand,
                  ),
                  const SizedBox(width: 3),
                ],
                Text(text, maxLines: 1, softWrap: false, style: _style(size)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The selected plan's terms: with an offer, first the plan's own price as
/// the price of Premium ("Premium costs $19.99 a month.", bold and never
/// struck); then the percent off and how long the first price lasts, the
/// price charged today as the largest number with the plan's own price
/// struck through when the page may show a saving, the price per month,
/// and a timeline of the first period and what follows it. Without a
/// percent, the first period's words ("First month only") sit right under
/// the large price, so they read with the offer's price and not with the
/// price of Premium above it.
///
/// One node for a screen reader, announced politely when the selection
/// changes. The struck price is left out of it, because the first line and
/// the timeline say the plan's own price in words. The first period's
/// words are read with today's price, as one item.
class PremiumPricePanel extends StatelessWidget {
  const PremiumPricePanel({
    super.key,
    required this.terms,
    this.compact = false,
    this.tv = false,
    this.endsOn,
  });

  final PremiumTerms terms;
  final bool compact;
  final bool tv;

  /// "Offer ends {date}", next to the percent, or null.
  final String? endsOn;

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final t = terms;
    final rtl = AppDesign.isRtlLocale(Localizations.localeOf(context));
    final base = premiumBaseLine(context, t);
    final length = t.introLength;
    final percent = t.percentOff;
    final vsMonthly = t.lessThanMonthly;
    final today = premiumToday(l10n, t);
    final ends = percent == null ? null : endsOn;
    final only = length == null ? null : premiumOfferOnly(context, length);
    final first = length == null ? null : premiumStepFirst(context, length);
    final after = t.intro == null ? null : premiumStepAfter(context, t.period);
    final perMonth = t.perMonth == null
        ? null
        : premiumWithPrice(context, l10n.premiumPerMonth, t.perMonth!);
    // A first price that repeats monthly reads "$2.99 a month" in the
    // timeline.
    final intro = t.intro;
    final monthly =
        intro != null &&
        !intro.free &&
        intro.cycles > 1 &&
        PlayPeriod.parse(intro.billingPeriod)?.months == 1;
    final firstPrice = monthly
        ? premiumWithPrice(context, l10n.premiumPerMonth, intro.price)
        : today;
    final billed = t.intro == null
        ? premiumBilledLine(context, t.product)
        : null;
    // Without months or years for the timeline: the plan's own price in
    // the older words.
    final fallback = t.intro != null && after == null
        ? premiumBarLine(context, t)
        : null;

    final badge = percent == null
        ? (vsMonthly == null
              ? null
              : _Badge(
                  text: NumberLocalizer.localize(
                    l10n.premiumLessThanMonthly(vsMonthly),
                    context,
                  ),
                  quiet: true,
                  compact: compact,
                ))
        : _Badge(text: premiumPercentOff(context, percent), compact: compact);
    final spoken = [
      ?base,
      if (percent != null) premiumPercentOff(context, percent),
      if (percent == null && vsMonthly != null)
        NumberLocalizer.localize(
          l10n.premiumLessThanMonthly(vsMonthly),
          context,
        ),
      ?ends,
      only == null ? today : '$only, $today',
      ?perMonth,
      if (t.lowestPerMonth && perMonth != null) l10n.premiumLowestPerMonth,
      if (first != null) '$first, $firstPrice',
      if (after != null)
        '$after, ${t.product.price}, ${l10n.premiumStepUntilCancel}',
      ?billed,
      ?fallback,
    ].join('\n');

    final big = (tv ? 38.0 : (compact ? 36.0 : 40.0));
    final lineGap = compact ? 8.0 : 12.0;
    final onlyText = only == null
        ? null
        : Text(
            only,
            key: PremiumPricePanel.onlyKey,
            style: AppDesign.textTheme.titleSmall?.copyWith(
              fontSize: 15,
              color: AppDesign.brandBright,
            ),
          );
    // With a badge, the first period's words sit beside it. Without one
    // they sit right under the large price, so they are not read as the
    // end of the line above.
    final onlyUnderPrice = badge == null;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Whole, never cut short, and never struck: the price of Premium.
        if (base != null)
          Padding(
            padding: EdgeInsets.only(bottom: baseGap(compact: compact)),
            child: _BaseLine(
              text: base,
              style: baseStyle(tv: tv, compact: compact),
              oneLine: compact,
            ),
          ),
        if (badge != null || ends != null)
          Padding(
            padding: EdgeInsets.only(bottom: compact ? 4 : 6),
            child: Wrap(
              spacing: 10,
              runSpacing: compact ? 4 : 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ?badge,
                if (!onlyUnderPrice) ?onlyText,
                if (ends != null)
                  Text(
                    ends,
                    style: AppDesign.textTheme.bodySmall?.copyWith(
                      color: AppDesign.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            Directionality(
              textDirection: TextDirection.ltr,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  today,
                  key: PremiumPricePanel.priceKey,
                  maxLines: 1,
                  softWrap: false,
                  style: AppDesign.textTheme.displayMedium?.copyWith(
                    fontSize: big,
                    fontWeight: FontWeight.w700,
                    height: rtl ? 1.4 : 1.15,
                    letterSpacing: AppDesign.ls(-0.5),
                    fontFeatures: AppDesign.numberFeatures,
                  ),
                ),
              ),
            ),
            if (percent != null)
              Padding(
                padding: EdgeInsets.only(bottom: big * 0.12),
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(
                    t.product.price,
                    key: PremiumPricePanel.struckKey,
                    style: AppDesign.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: AppDesign.textTertiary,
                      decoration: TextDecoration.lineThrough,
                      decorationColor: AppDesign.textTertiary,
                      decorationThickness: 2,
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (onlyUnderPrice && onlyText != null)
          Padding(
            padding: EdgeInsets.only(top: onlyGap(compact: compact)),
            child: onlyText,
          ),
        if (perMonth != null)
          Padding(
            padding: EdgeInsets.only(top: compact ? 2 : 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  perMonth,
                  key: PremiumPricePanel.perMonthKey,
                  style: AppDesign.textTheme.bodyMedium?.copyWith(
                    color: AppDesign.textSecondary,
                  ),
                ),
                if (t.lowestPerMonth) _Tag(text: l10n.premiumLowestPerMonth),
              ],
            ),
          ),
        if (billed != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              billed,
              style: AppDesign.textTheme.bodyMedium?.copyWith(
                fontSize: 13,
                color: AppDesign.textSecondary,
              ),
            ),
          ),
        if (first != null && after != null) ...[
          Padding(
            padding: EdgeInsets.only(
              top: dividerTop(compact: compact),
              bottom: lineGap - 4,
            ),
            child: const Divider(
              height: 1,
              thickness: 1,
              color: AppDesign.outlineVariant,
            ),
          ),
          _Timeline(
            firstLabel: first,
            firstPrice: firstPrice,
            firstInWords: monthly,
            afterLabel: after,
            afterPrice: t.product.price,
            until: l10n.premiumStepUntilCancel,
            gap: stepGap(compact: compact),
          ),
        ] else if (fallback != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              fallback,
              style: AppDesign.textTheme.bodyMedium?.copyWith(
                fontSize: 13,
                color: AppDesign.textSecondary,
              ),
            ),
          ),
      ],
    );

    return Semantics(
      container: true,
      liveRegion: true,
      label: spoken,
      excludeSemantics: true,
      child: Container(
        key: PremiumPricePanel.panelKey,
        width: double.infinity,
        padding: padding(compact: compact),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppDesign.radiusLarge),
          border: Border.all(color: AppDesign.hairline),
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [AppDesign.surface, AppDesign.surfaceLow],
          ),
        ),
        child: body,
      ),
    );
  }

  /// The first line's words: the price of Premium, bold.
  static TextStyle? baseStyle({required bool tv, required bool compact}) =>
      AppDesign.textTheme.titleMedium?.copyWith(
        fontSize: tv ? 18 : (compact ? 15 : 16),
        fontWeight: FontWeight.w700,
        color: AppDesign.textPrimary,
      );

  /// The space under the first line.
  static double baseGap({required bool compact}) => compact ? 4 : 8;

  /// The space between the large price and the first period's words under
  /// it, when there is no badge for them to sit beside.
  static double onlyGap({required bool compact}) => compact ? 0 : 2;

  /// The space inside the panel's edge. A short phone gets less, so the
  /// whole panel and Buy fit on its first screen.
  static EdgeInsets padding({required bool compact}) => compact
      ? const EdgeInsets.fromLTRB(16, 8, 16, 8)
      : const EdgeInsets.fromLTRB(18, 16, 18, 16);

  /// The space above the divider over the timeline.
  static double dividerTop({required bool compact}) => compact ? 6 : 14;

  /// The space between the timeline's two rows.
  static double stepGap({required bool compact}) => compact ? 4 : 12;

  /// The whole panel.
  static const panelKey = Key('premium-panel');

  /// The first line: the plan's own price as the price of Premium.
  static const baseKey = Key('premium-panel-base');

  /// How long the first price lasts: "First month only".
  static const onlyKey = Key('premium-panel-only');

  /// The smallest the first line is drawn on a short phone or a TV, to
  /// keep a long price on one line: 12 of its 15.
  static const baseMinScale = 0.8;

  /// The price charged today, the largest number on the page.
  static const priceKey = Key('premium-panel-price');

  /// The plan's own price, struck through.
  static const struckKey = Key('premium-panel-struck');

  /// The price per month.
  static const perMonthKey = Key('premium-panel-per-month');
}

/// The panel's first line, the price of Premium. With [oneLine] (a short
/// phone, or a TV) a line too long for the panel, as a long local price
/// makes it, is drawn a little smaller to stay on one line, so the panel
/// keeps its height and Buy stays on the first screen. It is never made
/// smaller than [PremiumPricePanel.baseMinScale]: a line that needs more
/// wraps at its full size.
class _BaseLine extends StatelessWidget {
  const _BaseLine({
    required this.text,
    required this.style,
    required this.oneLine,
  });

  final String text;
  final TextStyle? style;
  final bool oneLine;

  @override
  Widget build(BuildContext context) {
    final line = Text(text, key: PremiumPricePanel.baseKey, style: style);
    if (!oneLine) return line;
    return LayoutBuilder(
      builder: (context, box) {
        final painter = TextPainter(
          text: TextSpan(
            text: text,
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
          maxLines: 1,
        )..layout();
        final width = painter.width;
        painter.dispose();
        if (width <= box.maxWidth ||
            width * PremiumPricePanel.baseMinScale > box.maxWidth) {
          return line;
        }
        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            text,
            key: PremiumPricePanel.baseKey,
            style: style,
            maxLines: 1,
            softWrap: false,
          ),
        );
      },
    );
  }
}

/// The large "85% off" badge in the panel, or the quieter "49% less than
/// paying monthly".
class _Badge extends StatelessWidget {
  const _Badge({required this.text, this.quiet = false, this.compact = false});

  final String text;
  final bool quiet;

  /// A short phone or large text: a little slimmer.
  final bool compact;

  /// The least height of a badge.
  static double minHeight({required bool compact}) => compact ? 28 : 30;

  /// The space above and under a badge's words.
  static double padY({required bool compact}) => compact ? 2 : 4;

  /// The words of the large badge, which sets the badge row's height.
  static TextStyle? get style =>
      AppDesign.textTheme.titleMedium?.copyWith(fontSize: 16);

  @override
  Widget build(BuildContext context) {
    final y = padY(compact: compact);
    // Solid brand behind white text: 4.84 to 1. The brand gradient's light
    // end is 3.73 to 1, too little for text this size.
    return Container(
      constraints: BoxConstraints(minHeight: minHeight(compact: compact)),
      padding: EdgeInsetsDirectional.fromSTEB(10, y, 12, y),
      decoration: BoxDecoration(
        color: quiet ? AppDesign.surfaceHighest : AppDesign.brand,
        borderRadius: const BorderRadius.all(
          Radius.circular(AppDesign.radiusFull),
        ),
        border: quiet ? Border.all(color: AppDesign.outline) : null,
        boxShadow: quiet ? null : AppDesign.shadowGlow,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            quiet ? Icons.trending_down_rounded : Icons.local_offer_rounded,
            size: 16,
            color: quiet ? AppDesign.textSecondary : AppDesign.onBrand,
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              text,
              style: style?.copyWith(
                fontSize: quiet ? 13 : null,
                fontWeight: quiet ? FontWeight.w600 : FontWeight.w700,
                color: quiet ? AppDesign.textPrimary : AppDesign.onBrand,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Lowest price per month", a small pill on the per-month line.
class _Tag extends StatelessWidget {
  const _Tag({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('premium-lowest-per-month'),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: const BoxDecoration(
        color: AppDesign.brandContainer,
        borderRadius: BorderRadius.all(Radius.circular(AppDesign.radiusFull)),
      ),
      child: Text(
        text,
        style: AppDesign.textTheme.labelSmall?.copyWith(
          color: AppDesign.onBrandContainer,
        ),
      ),
    );
  }
}

/// The first period at its price, then the plan's own price until the user
/// cancels, as two rows joined by a rail.
class _Timeline extends StatelessWidget {
  const _Timeline({
    required this.firstLabel,
    required this.firstPrice,
    this.firstInWords = false,
    required this.afterLabel,
    required this.afterPrice,
    required this.until,
    required this.gap,
  });

  final String firstLabel;
  final String firstPrice;

  /// Whether [firstPrice] is a sentence ("$2.99 a month") rather than a
  /// price alone. A sentence follows the language's direction, and its
  /// price is isolated inside it.
  final bool firstInWords;
  final String afterLabel;
  final String afterPrice;
  final String until;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final label = AppDesign.textTheme.titleSmall;
    final price = AppDesign.textTheme.titleMedium?.copyWith(
      fontFeatures: AppDesign.numberFeatures,
    );
    Widget row({
      required bool now,
      required String text,
      String? sub,
      required String value,
      bool words = false,
    }) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 18,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: 4, top: 6),
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: now ? AppDesign.brandBright : AppDesign.surfaceLow,
                border: now
                    ? null
                    : Border.all(color: AppDesign.steelMid, width: 2),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text, style: label),
              if (sub != null)
                Text(
                  sub,
                  style: AppDesign.textTheme.bodySmall?.copyWith(
                    color: AppDesign.textTertiary,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        if (words)
          Text(value, style: price)
        else
          Directionality(
            textDirection: TextDirection.ltr,
            child: Text(value, style: price),
          ),
      ],
    );
    return Stack(
      children: [
        PositionedDirectional(
          start: 8,
          top: 14,
          bottom: 26,
          width: 2,
          child: const ColoredBox(color: AppDesign.outlineVariant),
        ),
        Column(
          children: [
            row(
              now: true,
              text: firstLabel,
              value: firstPrice,
              words: firstInWords,
            ),
            SizedBox(height: gap),
            row(now: false, text: afterLabel, sub: until, value: afterPrice),
          ],
        ),
      ],
    );
  }
}

/// The bar pinned under the page with the one Buy button and the line
/// under it. A fade above it lets the page scroll under it cleanly. The
/// line has room for two lines, or for the tallest of [reserve] when that
/// is taller, whatever it says now, so the bar keeps its height when the
/// selection changes.
class PremiumBuyBar extends StatelessWidget {
  const PremiumBuyBar({
    super.key,
    required this.button,
    this.line,
    this.reserve = const [],
    this.compact = false,
  });

  final Widget button;
  final Widget? line;

  /// A short phone or large text: a little less space around Buy.
  final bool compact;

  /// Every line the bar may show for the plans on the page.
  final List<String> reserve;

  /// The line's words.
  static TextStyle? get lineStyle =>
      AppDesign.textTheme.bodySmall?.copyWith(color: AppDesign.textSecondary);

  static const double fade = 22;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        IgnorePointer(
          child: Container(
            height: fade,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  AppDesign.canvas.withValues(alpha: 0),
                  AppDesign.canvas,
                ],
              ),
            ),
          ),
        ),
        DecoratedBox(
          decoration: const BoxDecoration(
            color: AppDesign.canvas,
            border: Border(top: BorderSide(color: AppDesign.hairline)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                compact ? 10 : 12,
                16,
                compact ? 6 : 8,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  button,
                  SizedBox(height: compact ? 6 : 8),
                  LayoutBuilder(
                    builder: (context, box) {
                      var height = _linesHeight(context, lineStyle, 2);
                      for (final text in reserve) {
                        height = math.max(
                          height,
                          _wrappedHeight(
                            context,
                            text,
                            lineStyle,
                            box.maxWidth,
                          ),
                        );
                      }
                      return ConstrainedBox(
                        constraints: BoxConstraints(minHeight: height),
                        child: Center(child: line ?? const SizedBox.shrink()),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The one Buy button: the plan's length and what Play charges today in
/// its words. Solid brand behind white text. While a purchase runs it
/// shows a spinner, keeps its words and its focus, and ignores taps: it is
/// never disabled, because a disabled button loses a TV remote's focus.
class PremiumBuyButton extends StatelessWidget {
  const PremiumBuyButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
    this.focusNode,
    this.height = 56,
  });

  final String label;
  final VoidCallback onPressed;
  final bool busy;
  final FocusNode? focusNode;
  final double height;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: AppDesign.shadowGlow,
      ),
      child: FilledButton(
        key: PremiumBuyButton.buttonKey,
        focusNode: focusNode,
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: AppDesign.brand,
          foregroundColor: AppDesign.onBrand,
          minimumSize: Size.fromHeight(height),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: AppDesign.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy) ...[
              const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: AppDesign.onBrand,
                ),
              ),
              const SizedBox(width: 10),
            ],
            Flexible(child: Text(label, textAlign: TextAlign.center)),
          ],
        ),
      ),
    );
  }

  static const buttonKey = Key('premium-buy');
}

/// Chips and a panel at their final size while Play's prices load, so the
/// page does not jump when they arrive. No shimmer.
///
/// Each part takes the height the real one will: the chips with room for
/// their percent tabs when the backend's savings switch is on ([tabs]), and
/// a panel with the line that gives the price of Premium, the badge row
/// when the switch is on, the offer's end ([ends]), the large price (the
/// first period's words under it when the switch is off), the price per
/// month when the plan selected on open is longer than a month
/// ([perMonth]), the divider and the two rows of the timeline. Each line's
/// height comes from the style the real line uses.
class PremiumPickerSkeleton extends StatelessWidget {
  const PremiumPickerSkeleton({
    super.key,
    required this.count,
    this.compact = false,
    this.tv = false,
    this.chips = true,
    this.panel = true,
    this.tabs = false,
    this.ends = false,
    this.perMonth = false,
  });

  final int count;
  final bool compact;
  final bool tv;
  final bool chips;
  final bool panel;

  /// The backend's savings switch is on: the chips carry percent tabs and
  /// the panel a badge.
  final bool tabs;

  /// The offer's end shows next to the percent.
  final bool ends;

  /// The plan selected on open is longer than a month, so the panel has a
  /// price per month.
  final bool perMonth;

  /// The key of the whole skeleton.
  static const skeletonKey = Key('premium-skeleton');

  @override
  Widget build(BuildContext context) {
    final rtl = AppDesign.isRtlLocale(Localizations.localeOf(context));
    double line(TextStyle? style) => _linesHeight(context, style, 1);
    // A placeholder bar inside a box of a real line's height.
    Widget bar(double width, double height, {double fill = 0.7}) => SizedBox(
      height: height,
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Container(
          width: width,
          height: height * fill,
          decoration: BoxDecoration(
            color: AppDesign.surfaceHighest,
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
    );

    final n = count.clamp(1, 6);
    final columns = tv || n > 4 ? 2 : n;
    final countLine = line(
      PremiumTermChips._countStyle(tv: tv, compact: compact, rtl: rtl),
    );
    final unitLine = line(PremiumTermChips._unitStyleFor(tv: tv));
    final priceLine = line(
      PremiumTermChips._priceStyle?.copyWith(fontSize: tv ? 16 : 13),
    );
    final double chipHeight = tv
        ? math.max(
            80.0,
            16 +
                (tabs ? 22 + 6 : 0) +
                math.max(countLine + unitLine, priceLine),
          )
        : math.max(
            compact ? PremiumTermChips.compactHeight : 92.0,
            (compact ? 14 : 18) + countLine + unitLine + 5 + priceLine,
          );
    final gap = tv ? PremiumTermChips._tvGap : PremiumTermChips._gap;

    final big = tv ? 38.0 : (compact ? 36.0 : 40.0);
    final onlyLine = line(
      AppDesign.textTheme.titleSmall?.copyWith(fontSize: 15),
    );
    final endsLine = line(AppDesign.textTheme.bodySmall);
    final runGap = compact ? 4.0 : 6.0;
    final badge = math.max(
      _Badge.minHeight(compact: compact),
      line(_Badge.style) + 2 * _Badge.padY(compact: compact),
    );
    // Without the percent there is no badge row: the first period's words
    // sit under the large price.
    final badgeRow = math.max(badge, onlyLine) + (ends ? runGap + endsLine : 0);
    final bigLine = line(
      AppDesign.textTheme.displayMedium?.copyWith(
        fontSize: big,
        height: rtl ? 1.4 : 1.15,
      ),
    );
    final perMonthLine = line(AppDesign.textTheme.bodyMedium);
    final baseLine = line(
      PremiumPricePanel.baseStyle(tv: tv, compact: compact),
    );
    final stepLabel = line(AppDesign.textTheme.titleSmall);
    final stepPrice = line(AppDesign.textTheme.titleMedium);
    final stepSub = line(AppDesign.textTheme.bodySmall);
    final lineGap = compact ? 8.0 : 12.0;

    return ExcludeSemantics(
      child: Column(
        key: skeletonKey,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (chips)
            LayoutBuilder(
              builder: (context, box) {
                final width = (box.maxWidth - gap * (columns - 1)) / columns;
                return Wrap(
                  spacing: gap,
                  runSpacing:
                      gap + (!tv && tabs ? PremiumTermChips._tabHeight / 2 : 0),
                  children: [
                    for (var i = 0; i < n; i++)
                      Padding(
                        // Room for the tab on the chip's top edge.
                        padding: EdgeInsets.only(
                          top: !tv && tabs && i < columns
                              ? PremiumTermChips._tabHeight / 2
                              : 0,
                        ),
                        child: Container(
                          width: width,
                          height: chipHeight,
                          decoration: BoxDecoration(
                            color: AppDesign.surfaceLow,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: AppDesign.outline),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              bar(26, countLine),
                              bar(44, unitLine, fill: 0.5),
                              const SizedBox(height: 5),
                              bar(48, priceLine, fill: 0.6),
                            ],
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          if (chips && panel) SizedBox(height: compact ? 8 : 16),
          if (panel)
            Container(
              width: double.infinity,
              padding: PremiumPricePanel.padding(compact: compact),
              decoration: BoxDecoration(
                color: AppDesign.surfaceLow,
                borderRadius: BorderRadius.circular(AppDesign.radiusLarge),
                border: Border.all(color: AppDesign.hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  bar(200, baseLine, fill: 0.65),
                  SizedBox(height: PremiumPricePanel.baseGap(compact: compact)),
                  if (tabs) ...[
                    bar(160, badgeRow, fill: 0.9),
                    SizedBox(height: compact ? 4 : 6),
                  ],
                  bar(140, bigLine, fill: 0.85),
                  if (!tabs) ...[
                    SizedBox(
                      height: PremiumPricePanel.onlyGap(compact: compact),
                    ),
                    bar(120, onlyLine, fill: 0.6),
                  ],
                  if (perMonth) ...[
                    SizedBox(height: compact ? 2 : 4),
                    bar(110, perMonthLine, fill: 0.6),
                  ],
                  SizedBox(
                    height:
                        PremiumPricePanel.dividerTop(compact: compact) +
                        1 +
                        lineGap -
                        4,
                  ),
                  bar(220, math.max(stepLabel, stepPrice), fill: 0.6),
                  SizedBox(height: PremiumPricePanel.stepGap(compact: compact)),
                  bar(
                    double.infinity,
                    math.max(stepLabel + stepSub, stepPrice),
                    fill: 0.5,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
