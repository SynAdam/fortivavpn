import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/design_system.dart';
import '../core/form_factor.dart';
import '../core/store_rules.dart';
import '../core/state/billing_state.dart';
import '../data/models/billing.dart';
import '../data/models/server.dart';
import '../l10n/generated/app_localizations.dart';
import '../screens/premium_screen.dart';
import '../utils/places.dart';
import 'server_card.dart' show FlagDisc, ServerRow;
import 'redeem_code_dialog.dart';
import 'server_title.dart' show appLanguage;
import 'ui/pressable.dart';

/// The places that offer Premium, outside the Premium screen itself.
///
/// Each one shows only when BillingState.upsellOn says its surface is on
/// (the Premium locations: BillingState.offerListed), and draws nothing
/// without a BillingState above it, so a screen built without payments
/// looks as it did before. The Premium cards are in
/// settings_premium_card.dart. The crest's color means an
/// offer, and protected green means Premium is on. None of them names a
/// number of its own.

/// Notes once per run that [surface] was on screen, then draws [child].
class UpsellShown extends StatefulWidget {
  const UpsellShown({super.key, required this.surface, required this.child});

  final UpsellSurface surface;
  final Widget child;

  @override
  State<UpsellShown> createState() => _UpsellShownState();
}

class _UpsellShownState extends State<UpsellShown> {
  @override
  void initState() {
    super.initState();
    context.read<BillingState?>()?.logUpsell(
      widget.surface,
      UpsellAction.shown,
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The small pill in the home top bar: a "Premium" offer outlined in the
/// crest's color, or a protected "Premium" that says it is on. Neither on
/// a TV, and no offer while [calm] is false (a connect under way, an error
/// on screen).
///
/// The Premium-on pill is status, not an offer, so it follows Premium
/// itself (Premium.active) and nothing else: the backend sends no upsell
/// block to a Premium device, so the block cannot be what turns it on. It
/// names no price and opens the Premium screen.
///
/// A device that can enter a key (BillingState.takesCodes) and is not
/// offered Premium in this place gets a "Premium key" pill instead, which
/// opens the code box itself: every copy that cannot buy through Google
/// Play, and every TV. It names no price and no way to pay. Play's copy
/// with offers on gets the "Premium" pill on a phone, and the Premium
/// screen puts the key box first.
///
/// No pill shows where this platform may not sell Premium
/// (StoreRules.sellsPremium), because the Premium screen does not open
/// there and no code is taken.
class PremiumTopChip extends StatelessWidget {
  const PremiumTopChip({super.key, required this.calm});

  final bool calm;

  /// The "Premium key" pill.
  static const keyPillKey = Key('top-chip-key');

  @override
  Widget build(BuildContext context) {
    final billing = context.watch<BillingState?>();
    if (billing == null || !StoreRules.sellsPremium) {
      return const SizedBox.shrink();
    }
    final l10n = S.of(context)!;
    // The key box one tap from the first screen, wherever a key can be
    // entered and the "Premium" offer pill does not have this place: the
    // channel APK, Windows, macOS, and every TV, which is never offered
    // anything here. Before 2026-12-08 it was only in Settings > Account,
    // and most people with a key did not find it. Not an offer, so it
    // shows while a connect is under way too, and it is never counted as
    // one. On a TV it is the one control here that is not status, by the
    // owner's choice (2026-12-08): the remote starts on the power button
    // and reaches it with Up.
    final offerHere =
        billing.offersAllowed && billing.upsellListed(UpsellSurface.topChip);
    if (billing.takesCodes && !offerHere) {
      return _Pill(
        key: PremiumTopChip.keyPillKey,
        label: l10n.premiumKeyChip,
        icon: Icons.vpn_key_outlined,
        accent: AppDesign.brandBright,
        outlined: true,
        onTap: () => unawaited(showRedeemCodeDialog(context)),
      );
    }
    if (FormFactor.isTv) return const SizedBox.shrink();
    if (billing.premium.active) {
      return _Pill(
        label: l10n.premiumTitle,
        icon: Icons.all_inclusive_rounded,
        accent: AppDesign.accentTeal,
        fill: AppDesign.protectedContainer,
        onTap: () => PremiumScreen.open(context),
      );
    }
    if (!calm || !billing.upsellOn(UpsellSurface.topChip)) {
      return const SizedBox.shrink();
    }
    return UpsellShown(
      surface: UpsellSurface.topChip,
      child: _Pill(
        label: l10n.premiumTitle,
        icon: Icons.workspace_premium_outlined,
        accent: AppDesign.brandBright,
        outlined: true,
        onTap: () {
          billing.logUpsell(UpsellSurface.topChip, UpsellAction.tapped);
          PremiumScreen.open(context, source: PremiumSource.topChip);
        },
      ),
    );
  }
}

/// The pill itself: [height] tall to the eye, with the 48dp tap target a
/// Material button pads around it. The padding is no taller than the top
/// bar's own buttons, so the bar keeps its height.
class _Pill extends StatelessWidget {
  const _Pill({
    super.key,
    required this.label,
    required this.icon,
    required this.accent,
    required this.onTap,
    this.fill = Colors.transparent,
    this.outlined = false,
  });

  static const double height = 30;

  final String label;
  final IconData icon;
  final Color accent;
  final Color fill;
  final VoidCallback onTap;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: accent,
        backgroundColor: fill,
        minimumSize: const Size(0, height),
        padding: const EdgeInsetsDirectional.fromSTEB(10, 0, 12, 0),
        tapTargetSize: MaterialTapTargetSize.padded,
        visualDensity: VisualDensity.standard,
        shape: const StadiumBorder(),
        side: outlined ? BorderSide(color: accent) : BorderSide.none,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: accent),
          const SizedBox(width: AppDesign.space6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppDesign.textTheme.labelMedium?.copyWith(color: accent),
            ),
          ),
        ],
      ),
    );
  }
}

/// The reminder before Premium that does not renew by itself ends, and the
/// note once after it ended, on the home screen.
///
/// The reminder shows while the end is within the backend's notice hours
/// (Renewal.reminderDue). The note after the end shows once per end: the
/// end is kept on the phone ([lapseSeenKey]) as soon as the note shows,
/// and it is closed for good with its close button. Both say the date and
/// nothing else: no copy has a Renew button, because a Google Play
/// subscription is renewed or turned back on in Google Play, and a key is
/// bought outside the app. Nothing on a TV, and nothing while [calm] is
/// false.
class RenewalCard extends StatefulWidget {
  const RenewalCard({super.key, required this.calm, this.now});

  final bool calm;

  /// The clock, for tests.
  final DateTime Function()? now;

  /// The end of Premium the note after the end was last shown for, as ISO
  /// text. Cleared when the account is deleted.
  static const lapseSeenKey = _RenewalCardState._seenKey;

  @override
  State<RenewalCard> createState() => _RenewalCardState();
}

class _RenewalCardState extends State<RenewalCard> {
  static const _seenKey = 'renewal_lapse_seen';

  /// What [RenewalCard.lapseSeenKey] held when this screen first looked,
  /// and whether it has been read.
  String? _seenBefore;
  bool _seenRead = false;
  bool _closed = false;
  String? _marked;

  @override
  void initState() {
    super.initState();
    unawaited(_readSeen());
  }

  Future<void> _readSeen() async {
    String? seen;
    try {
      final prefs = await SharedPreferences.getInstance();
      seen = prefs.getString(_seenKey);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _seenBefore = seen;
      _seenRead = true;
    });
  }

  Future<void> _markSeen(String endedAt) async {
    if (_marked == endedAt) return;
    _marked = endedAt;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_seenKey, endedAt);
    } catch (e) {
      debugPrint('RenewalCard: could not note the end ($e)');
    }
  }

  @override
  Widget build(BuildContext context) {
    final billing = context.watch<BillingState?>();
    if (billing == null || FormFactor.isTv || !widget.calm) {
      return const SizedBox.shrink();
    }
    final renewal = billing.renewal;
    if (renewal == null) return const SizedBox.shrink();
    final l10n = S.of(context)!;
    final now = (widget.now ?? DateTime.now)();
    final premium = billing.premium;
    final until = renewal.until;
    if (until != null && renewal.reminderDue(premium, now)) {
      return _shell(
        accent: AppDesign.accentTeal,
        icon: Icons.event_outlined,
        title: l10n.premiumEndsOn(premiumDate(context, until)),
      );
    }
    final endedAt = renewal.endedAt;
    if (premium.active || endedAt == null || !_seenRead || _closed) {
      return const SizedBox.shrink();
    }
    final key = endedAt.toUtc().toIso8601String();
    if (_seenBefore == key) return const SizedBox.shrink();
    WidgetsBinding.instance.addPostFrameCallback((_) => _markSeen(key));
    return _shell(
      accent: AppDesign.textTertiary,
      icon: Icons.event_busy_outlined,
      title: l10n.premiumEndedOn(premiumDate(context, endedAt)),
      onClose: () => setState(() => _closed = true),
    );
  }

  /// The shared card look, kept as short as the line in it: this sits in
  /// the home footer, whose height the power button needs.
  Widget _shell({
    required Color accent,
    required IconData icon,
    required String title,
    VoidCallback? onClose,
  }) {
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 10, 20, 0),
      padding: const EdgeInsetsDirectional.only(
        start: AppDesign.space16,
        end: AppDesign.space4,
      ),
      decoration: BoxDecoration(
        color: AppDesign.surfaceLow,
        borderRadius: AppDesign.borderRadiusLarge,
        border: Border.all(color: AppDesign.hairline),
      ),
      child: Row(
        children: [
          Icon(icon, color: accent, size: 20),
          const SizedBox(width: AppDesign.space12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppDesign.space12),
              child: Text(
                title,
                style: AppDesign.textTheme.bodyMedium?.copyWith(
                  color: AppDesign.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          if (onClose != null)
            IconButton(
              onPressed: onClose,
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              icon: const Icon(
                Icons.close,
                color: AppDesign.textTertiary,
                size: 20,
              ),
            )
          else
            const SizedBox(width: AppDesign.space12),
        ],
      ),
    );
  }
}

/// A Premium location this device may not use yet, in the server lists:
/// flag, city, the Premium tag and the crown. It sits between the rows of
/// a list, so it has their look (ServerRow): the same fill, corners,
/// padding, height and flag disc. Its city is a step dimmer, in the text
/// color rather than an Opacity layer. It carries no address.
///
/// A tap opens the Premium screen for that place (PremiumSource
/// lockedServer), whose headline names the city, and counts as a tap on
/// the offer (UpsellSurface.lockedServers). Until 2026-12-22 it opened a
/// sheet first, and the crown was a lock.
class LockedServerTile extends StatelessWidget {
  const LockedServerTile({super.key, required this.server});

  final LockedServer server;

  /// Above and below the row's content, as on ServerRow.
  static const double _rowPadding = 12;

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    return Pressable(
      onTap: () {
        context.read<BillingState?>()?.logUpsell(
          UpsellSurface.lockedServers,
          UpsellAction.tapped,
        );
        unawaited(
          PremiumScreen.open(
            context,
            source: PremiumSource.lockedServer,
            place: server.city,
          ),
        );
      },
      color: AppDesign.surfaceLow,
      padding: const EdgeInsetsDirectional.fromSTEB(
        AppDesign.space12,
        _rowPadding,
        AppDesign.space16,
        _rowPadding,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: ServerRow.minHeight - 2 * _rowPadding,
        ),
        child: Row(
          children: [
            FlagDisc(flag: Server.flagFor(server.countryCode)),
            const SizedBox(width: AppDesign.space12),
            Expanded(
              child: Text(
                PlaceNames.cityIn(server.city, appLanguage(context)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppDesign.textTheme.titleMedium?.copyWith(
                  color: AppDesign.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: AppDesign.space8),
            // Tinted, with light text on it: white on the old amber tag
            // read at about 2:1.
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppDesign.space8,
                vertical: AppDesign.space2,
              ),
              decoration: const BoxDecoration(
                color: AppDesign.brandContainer,
                borderRadius: BorderRadius.all(
                  Radius.circular(AppDesign.radiusFull),
                ),
              ),
              child: Text(
                l10n.premiumLockedTag,
                style: AppDesign.textTheme.labelSmall?.copyWith(
                  color: AppDesign.onBrandContainer,
                ),
              ),
            ),
            const SizedBox(width: AppDesign.space12),
            // The crest's crown, as on the Premium cards and the top bar's
            // pill: a place Premium opens, not one that is shut.
            const Icon(
              Icons.workspace_premium_outlined,
              color: AppDesign.brandBright,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

/// The Premium locations a server list shows for [billing]: those the
/// backend sends, while it lists the surface (BillingState.offerListed).
/// They show from the first open, before any tunnel has worked. None on a
/// TV, on a platform that may not sell Premium, for a copy that cannot
/// buy, and for a device that has Premium.
List<LockedServer> lockedServersFor(BillingState? billing) {
  if (billing == null || !billing.offerListed(UpsellSurface.lockedServers)) {
    return const [];
  }
  return billing.upsell?.lockedServers ?? const [];
}

/// [servers] as rows, each [gap] above the next, counted once per run as
/// the Premium locations shown (UpsellSurface.lockedServers).
class LockedServerList extends StatelessWidget {
  const LockedServerList({super.key, required this.servers, this.gap = 8});

  final List<LockedServer> servers;
  final double gap;

  @override
  Widget build(BuildContext context) {
    return UpsellShown(
      surface: UpsellSurface.lockedServers,
      child: Column(
        children: [
          for (final server in servers)
            Padding(
              key: ValueKey('locked-${server.id}'),
              padding: EdgeInsets.only(bottom: gap),
              child: LockedServerTile(server: server),
            ),
        ],
      ),
    );
  }
}
