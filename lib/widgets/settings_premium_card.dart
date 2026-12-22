import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/design_system.dart';
import '../core/state/billing_state.dart';
import '../l10n/generated/app_localizations.dart';
import '../screens/premium_screen.dart';
import 'redeem_code_dialog.dart';

/// Premium in Settings: its own card, the first thing on the screen, above
/// the Connection group and outside the groups.
///
/// It is first because people could not find it. It used to be a plain row
/// in the fourth group, Account, under 14 other rows and right above the
/// red Delete account. Here a phone shows it without a scroll, and it is
/// the first thing a TV remote reaches in the list.
///
/// What it shows follows BillingState.tile, as the old row did, so no
/// platform shows Premium where it did not before:
///
/// * PremiumTile.premium, on a device without Premium: the offer, in the
///   crest's color of the home top bar's Premium pill, with "Get unlimited"
///   at the end of the card. When the text has no room beside it, the
///   button moves under the text. It names no price.
/// * PremiumTile.premium, on a device with Premium: the status, in the
///   protected green of the top bar's Premium-on pill, with the end date
///   when the backend sends one.
/// * PremiumTile.enterCode: a plain "Enter a code" card that opens the code
///   box. No price and no word about buying, because nothing is on sale.
/// * PremiumTile.hidden: nothing at all.
///
/// The whole card is one control: one tap target, one focus stop for a TV
/// remote and a keyboard, and one button for a screen reader. Its ripple
/// and focus highlight paint on the card, as a Settings row's paint on its
/// group.
class SettingsPremiumCard extends StatelessWidget {
  const SettingsPremiumCard({super.key});

  /// Whether the card draws anything for [billing]. Settings asks, so that
  /// with no card the Connection group keeps its first-group spacing.
  static bool shows(BillingState? billing) =>
      (billing?.tile ?? PremiumTile.hidden) != PremiumTile.hidden;

  /// The least height of the card, a step taller than a Settings row.
  static const double minHeight = 72;

  /// The rounded square that holds the card's icon.
  static const double badgeSize = 40;

  static const double _gap = AppDesign.space12;

  @override
  Widget build(BuildContext context) {
    final billing = context.watch<BillingState?>();
    final l10n = S.of(context)!;
    switch (billing?.tile ?? PremiumTile.hidden) {
      case PremiumTile.hidden:
        return const SizedBox.shrink();
      case PremiumTile.enterCode:
        return _Card(
          fill: AppDesign.surfaceLow,
          badgeFill: AppDesign.surfaceHigh,
          accent: AppDesign.brandBright,
          chevron: AppDesign.textTertiary,
          icon: Icons.vpn_key_outlined,
          title: l10n.premiumEnterCode,
          line: l10n.redeemSubtitle,
          onTap: () => showRedeemCodeDialog(context),
        );
      case PremiumTile.premium:
        void open() =>
            PremiumScreen.open(context, source: PremiumSource.settings);
        final premium = billing!.premium;
        if (premium.active) {
          final until = premium.until;
          return _Card(
            fill: AppDesign.protectedContainer,
            badgeFill: AppDesign.accentTeal.withValues(alpha: 0.14),
            accent: AppDesign.accentTeal,
            chevron: AppDesign.accentTeal,
            icon: Icons.all_inclusive_rounded,
            title: l10n.premiumTileActive,
            // The date as the Premium screen writes it.
            line: until == null
                ? l10n.premiumActiveNoDate
                : l10n.premiumActiveUntil(premiumDate(context, until)),
            onTap: open,
          );
        }
        return _Card(
          fill: AppDesign.surfaceLow,
          border: AppDesign.brandBright.withValues(alpha: 0.35),
          badgeFill: AppDesign.brandContainer,
          accent: AppDesign.brandBright,
          icon: Icons.workspace_premium_outlined,
          title: l10n.premiumTitle,
          line: l10n.premiumTileSubtitle,
          action: l10n.premiumGetUnlimited,
          onTap: open,
        );
    }
  }
}

/// The card's look. With [action] it ends in that button, and without it
/// in an arrow in the [chevron] color.
class _Card extends StatelessWidget {
  const _Card({
    required this.fill,
    required this.badgeFill,
    required this.accent,
    required this.icon,
    required this.title,
    required this.line,
    required this.onTap,
    this.border,
    this.chevron = AppDesign.textTertiary,
    this.action,
  });

  final Color fill;
  final Color? border;
  final Color badgeFill;
  final Color accent;
  final Color chevron;
  final IconData icon;
  final String title;
  final String line;
  final String? action;
  final VoidCallback onTap;

  static TextStyle? get _titleStyle =>
      AppDesign.textTheme.titleMedium?.copyWith(color: AppDesign.textPrimary);

  static TextStyle? get _lineStyle =>
      AppDesign.textTheme.bodyMedium?.copyWith(color: AppDesign.textSecondary);

  @override
  Widget build(BuildContext context) {
    final action = this.action;
    final border = this.border;
    final badge = Container(
      width: SettingsPremiumCard.badgeSize,
      height: SettingsPremiumCard.badgeSize,
      decoration: BoxDecoration(
        color: badgeFill,
        borderRadius: AppDesign.borderRadiusSmall,
      ),
      child: Icon(icon, color: accent, size: 22),
    );
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: _titleStyle),
        const SizedBox(height: AppDesign.space2),
        Text(line, style: _lineStyle),
      ],
    );
    final Widget body;
    if (action == null) {
      body = Row(
        children: [
          badge,
          const SizedBox(width: SettingsPremiumCard._gap),
          Expanded(child: texts),
          const SizedBox(width: AppDesign.space8),
          // Mirrors itself in Persian, Arabic and Urdu, so it points the
          // way the line reads.
          Icon(Icons.chevron_right_rounded, color: chevron, size: 20),
        ],
      );
    } else {
      body = LayoutBuilder(
        builder: (context, constraints) {
          final button = _ActionLabel(action);
          if (_fitsBeside(context, constraints.maxWidth, action)) {
            return Row(
              children: [
                badge,
                const SizedBox(width: SettingsPremiumCard._gap),
                Expanded(child: texts),
                const SizedBox(width: SettingsPremiumCard._gap),
                button,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  badge,
                  const SizedBox(width: SettingsPremiumCard._gap),
                  Expanded(child: texts),
                ],
              ),
              const SizedBox(height: AppDesign.space12),
              Align(alignment: AlignmentDirectional.centerEnd, child: button),
            ],
          );
        },
      );
    }
    // The end inset of a Settings row's arrow, whose glyph has about 7 of
    // empty room on each side, so its ink sits 16 from the edge.
    final double end = action == null ? 9 : AppDesign.space16;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: Material(
          color: fill,
          shape: RoundedRectangleBorder(
            borderRadius: AppDesign.borderRadiusLarge,
            side: border == null ? BorderSide.none : BorderSide(color: border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: SettingsPremiumCard.minHeight,
              ),
              child: Padding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  AppDesign.space16,
                  14,
                  end,
                  14,
                ),
                child: body,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Whether the button fits at the end of a card [width] wide while the
  /// title stays on one line and the line under it takes at most two. In
  /// long languages, at a large text size or on a narrow phone it does
  /// not, and the button goes under the text.
  bool _fitsBeside(BuildContext context, double width, String action) {
    final button =
        _measure(context, action, _ActionLabel.style).width +
        2 * _ActionLabel.across;
    final room =
        width -
        SettingsPremiumCard.badgeSize -
        2 * SettingsPremiumCard._gap -
        button;
    if (room < _leastTextWidth) return false;
    return _fitsIn(context, title, _titleStyle, room, 1) &&
        _fitsIn(context, line, _lineStyle, room, 2);
  }

  /// Below this the text beside the button would be a thin column.
  static const double _leastTextWidth = 96;

  static Size _measure(BuildContext context, String text, TextStyle? style) {
    final painter = _painter(context, text, style)..layout();
    final size = painter.size;
    painter.dispose();
    return size;
  }

  static bool _fitsIn(
    BuildContext context,
    String text,
    TextStyle? style,
    double width,
    int lines,
  ) {
    final painter = _painter(context, text, style, maxLines: lines)
      ..layout(maxWidth: width);
    final fits = !painter.didExceedMaxLines;
    painter.dispose();
    return fits;
  }

  /// A painter that sets [text] as a Text widget here would.
  static TextPainter _painter(
    BuildContext context,
    String text,
    TextStyle? style, {
    int? maxLines,
  }) {
    var effective = DefaultTextStyle.of(context).style.merge(style);
    if (MediaQuery.boldTextOf(context)) {
      effective = effective.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    return TextPainter(
      text: TextSpan(text: text, style: effective),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
      maxLines: maxLines,
    );
  }
}

/// "Get unlimited", drawn as the app's filled button, with the fill and
/// corners of the theme's FilledButton. It is not a control of its own:
/// the card around it takes the tap, the focus and the screen reader's
/// press, so a TV remote stops on the card once. Its words wrap rather
/// than overflow when the card is narrow.
class _ActionLabel extends StatelessWidget {
  const _ActionLabel(this.text);

  final String text;

  /// The space on each side of the words.
  static const double across = AppDesign.space16;

  static TextStyle? get style =>
      AppDesign.textTheme.labelLarge?.copyWith(color: AppDesign.onBrand);

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppDesign.brand,
        // The theme's button corners (AppDesign, filledButtonTheme).
        borderRadius: BorderRadius.circular(AppDesign.radiusMedium + 2),
      ),
      child: Padding(
        // About 40 tall with one line of words.
        padding: const EdgeInsets.symmetric(horizontal: across, vertical: 10),
        child: Text(text, textAlign: TextAlign.center, style: style),
      ),
    );
  }
}
