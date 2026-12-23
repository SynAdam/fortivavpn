import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/design_system.dart';
import '../core/form_factor.dart';
import '../core/state/billing_state.dart';
import '../data/models/billing.dart';
import '../l10n/generated/app_localizations.dart';
import '../screens/premium_screen.dart';
import 'gives_way.dart';
import 'premium_offers.dart' show UpsellShown;
import 'redeem_code_dialog.dart';

/// Where a Premium card sits. Each place opens the Premium screen with its
/// own source, so the backend can count which place sells, and outside
/// Settings it counts its own offer events.
enum PremiumCardPlace {
  /// The top of Settings: every state of BillingState.tile, on every
  /// device a tile shows on, a TV included. It counts no offer events.
  settings(PremiumSource.settings, null),

  /// The home screen, above Speed test and Invite friends (the owner,
  /// 2026-12-22): the offer, and the Premium-on status. Nothing for a
  /// device that can only enter a code, whose key pill is in the top bar,
  /// and nothing on a TV.
  home(PremiumSource.homeCard, UpsellSurface.homeCard),

  /// The top of My servers: the offer only.
  myServers(PremiumSource.myServersCard, UpsellSurface.myServersCard),

  /// The top of the shared server list: the offer only.
  serverList(PremiumSource.serverListCard, UpsellSurface.serverListCard);

  const PremiumCardPlace(this.source, this.surface);

  /// What a purchase made from the screen this card opens carries.
  final PremiumSource source;

  /// The offer events' name, or null where none are counted.
  final UpsellSurface? surface;
}

/// Premium as its own card. In Settings it is the first thing on the
/// screen, above the Connection group and outside the groups. The same card
/// sits on the home screen and at the top of both server lists ([place]).
///
/// It is first in Settings because people could not find it. It used to be
/// a plain row in the fourth group, Account, under 14 other rows and right
/// above the red Delete account. Here a phone shows it without a scroll,
/// and it is the first thing a TV remote reaches in the list.
///
/// What it shows in Settings follows BillingState.tile, as the old row
/// did, so no platform shows Premium where it did not before:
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
/// Elsewhere the offer shows where Settings would offer Premium and the
/// device is not a TV (BillingState.cardOffers), without waiting for the
/// backend's surface list or a first working tunnel. There the button
/// never moves under the text, because the card would be twice as tall: a
/// card with no room beside the text drops the button and ends in an arrow,
/// and the whole card is still the button. The home screen also shows the
/// Premium-on status, unless the reminder before Premium ends is up, which
/// says the same and more. Neither "Enter a code" nor the status shows in
/// the server lists.
///
/// The whole card is one control: one tap target, one focus stop for a TV
/// remote and a keyboard, and one button for a screen reader. Its ripple
/// and focus highlight paint on the card, as a Settings row's paint on its
/// group.
class SettingsPremiumCard extends StatelessWidget {
  const SettingsPremiumCard({
    super.key,
    this.place = PremiumCardPlace.settings,
  });

  final PremiumCardPlace place;

  /// Whether the card draws anything for [billing] in [place]. Settings
  /// asks, so that with no card the Connection group keeps its first-group
  /// spacing, and so does the home screen, whose power button gives the
  /// card its room.
  static bool shows(
    BillingState? billing, {
    PremiumCardPlace place = PremiumCardPlace.settings,
  }) => _state(billing, place) != _Shown.nothing;

  /// The least height of the card, a step taller than a Settings row.
  static const double minHeight = 72;

  /// The rounded square that holds the card's icon.
  static const double badgeSize = 40;

  static const double _gap = AppDesign.space12;

  static _Shown _state(BillingState? billing, PremiumCardPlace place) {
    if (billing == null) return _Shown.nothing;
    if (place == PremiumCardPlace.settings) {
      return switch (billing.tile) {
        PremiumTile.hidden => _Shown.nothing,
        PremiumTile.enterCode => _Shown.enterCode,
        PremiumTile.premium =>
          billing.premium.active ? _Shown.status : _Shown.offer,
      };
    }
    if (billing.cardOffers) return _Shown.offer;
    if (place != PremiumCardPlace.home || FormFactor.isTv) {
      return _Shown.nothing;
    }
    if (billing.tile != PremiumTile.premium || !billing.premium.active) {
      return _Shown.nothing;
    }
    // The reminder before the end says when Premium ends, in the same
    // footer, and the two together left the power button no room.
    final reminder =
        billing.renewal?.reminderDue(billing.premium, DateTime.now()) ?? false;
    return reminder ? _Shown.nothing : _Shown.status;
  }

  @override
  Widget build(BuildContext context) {
    final billing = context.watch<BillingState?>();
    final l10n = S.of(context)!;
    final surface = place.surface;
    switch (_state(billing, place)) {
      case _Shown.nothing:
        return const SizedBox.shrink();
      case _Shown.enterCode:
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
      case _Shown.status:
        final until = billing!.premium.until;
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
          lineGivesWay: place == PremiumCardPlace.home,
          onTap: () => PremiumScreen.open(context, source: place.source),
        );
      case _Shown.offer:
        final card = _Card(
          fill: AppDesign.surfaceLow,
          border: AppDesign.brandBright.withValues(alpha: 0.35),
          badgeFill: AppDesign.brandContainer,
          accent: AppDesign.brandBright,
          // Arrow in the crest's color, when the button gave way.
          chevron: AppDesign.brandBright,
          icon: Icons.workspace_premium_outlined,
          title: l10n.premiumTitle,
          line: l10n.premiumTileSubtitle,
          action: l10n.premiumGetUnlimited,
          stacks: place == PremiumCardPlace.settings,
          lineGivesWay: place == PremiumCardPlace.home,
          onTap: () {
            if (surface != null) {
              billing!.logUpsell(surface, UpsellAction.tapped);
            }
            PremiumScreen.open(context, source: place.source);
          },
        );
        if (surface == null) return card;
        return UpsellShown(surface: surface, child: card);
    }
  }
}

/// Keeps a server list's Premium card from moving rows the user can see.
/// The payments answer some seconds after the app starts. A card that
/// joined the top of a list then pushed every row down by its height, so
/// a tap meant for one server landed on the one above it and connected to
/// that one. So the card joins a list only in the list's first build with
/// rows, or before it. Once the rows are drawn without it, it waits for
/// the next time the screen opens. A card already in the list stays while
/// it is offered.
class PremiumCardHold {
  bool _rowsDrawn = false;
  bool _inList = false;

  /// Whether the card is in the list, for a build that draws the list's
  /// rows. [offered] is whether the card would show now
  /// (SettingsPremiumCard.shows).
  bool admit({required bool offered}) {
    _inList = offered && (_inList || !_rowsDrawn);
    _rowsDrawn = true;
    return _inList;
  }
}

/// What a card draws.
enum _Shown { nothing, offer, status, enterCode }

/// The card's look. With [action] it ends in that button, and without it
/// in an arrow in the [chevron] color. Where the button has no room beside
/// the text, it goes under the text when [stacks] is set, and otherwise
/// gives way to the arrow.
///
/// With [lineGivesWay], on the home screen, the line under the title goes
/// to one line with an ellipsis where the phone's footer does not fit even
/// once the parts before it gave way (GivesWay, the owner, 2026-12-22).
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
    this.stacks = true,
    this.lineGivesWay = false,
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
  final bool stacks;
  final bool lineGivesWay;
  final VoidCallback onTap;

  static TextStyle? get _titleStyle =>
      AppDesign.textTheme.titleMedium?.copyWith(color: AppDesign.textPrimary);

  static TextStyle? get _lineStyle =>
      AppDesign.textTheme.bodyMedium?.copyWith(color: AppDesign.textSecondary);

  /// The end inset of a Settings row's arrow, whose glyph has about 7 of
  /// empty room on each side, so its ink sits 16 from the edge.
  static const double _arrowEnd = 9;

  @override
  Widget build(BuildContext context) {
    final action = this.action;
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
        if (lineGivesWay)
          GivesWay(
            turn: GiveWayTurn.premiumLine,
            // The card grows in once the payments answer.
            growsIn: true,
            short: Text(
              line,
              style: _lineStyle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            child: Text(line, style: _lineStyle),
          )
        else
          Text(line, style: _lineStyle),
      ],
    );
    final arrowed = Row(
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
    // Every card is built under the same widgets, so a card that changes
    // state, as when Premium comes on, keeps its element and a TV remote's
    // focus.
    return LayoutBuilder(
      builder: (context, constraints) {
        if (action == null) return _frame(arrowed, end: _arrowEnd);
        // The room inside the card's padding, 16 on each side.
        final inner = constraints.maxWidth - 2 * AppDesign.space16;
        final button = _ActionLabel(action);
        if (_fitsBeside(context, inner, action)) {
          return _frame(
            Row(
              children: [
                badge,
                const SizedBox(width: SettingsPremiumCard._gap),
                Expanded(child: texts),
                const SizedBox(width: SettingsPremiumCard._gap),
                button,
              ],
            ),
            end: AppDesign.space16,
          );
        }
        if (!stacks) return _frame(arrowed, end: _arrowEnd);
        return _frame(
          Column(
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
          ),
          end: AppDesign.space16,
        );
      },
    );
  }

  /// The card around [body], [end] from its end edge.
  Widget _frame(Widget body, {required double end}) {
    final border = this.border;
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
