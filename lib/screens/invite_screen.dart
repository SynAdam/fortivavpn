import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api/referral_service.dart';
import '../core/design_system.dart';
import '../core/form_factor.dart';
import '../core/state/invite_events.dart';
import '../core/state/invite_prompt.dart';
import '../core/state/invite_tree_intro.dart';
import '../core/state/referral_state.dart';
import '../core/store_rules.dart';
import '../utils/number_localizer.dart';
import '../widgets/invite_code_dialog.dart';
import '../widgets/invite_send.dart';
import '../widgets/invite_slots.dart';
import '../widgets/remote_refresh_button.dart';
import '../widgets/ui/pressable.dart';
import '../l10n/generated/app_localizations.dart';
import 'invite_tree_intro_screen.dart';
import 'invite_tree_questions_screen.dart';

/// The invite screen: this device's code, what it has earned, and a way
/// to share it.
///
/// Only the person sharing is rewarded. App Review rejects referral
/// programs that reward the person accepting an invitation, so nothing
/// on this screen or the claim dialog promises a new user anything.
class InviteScreen extends StatefulWidget {
  const InviteScreen({super.key, this.entry = InviteEntry.settings});

  /// Where the screen was opened from, for the invite events.
  final InviteEntry entry;

  @override
  State<InviteScreen> createState() => _InviteScreenState();
}

class _InviteScreenState extends State<InviteScreen> {
  /// Whether the first load has finished. Until then the screen shows that
  /// it is loading, not that loading failed: the load starts after the
  /// first frame, so that frame has no status and no load under way yet.
  bool _asked = false;

  @override
  void initState() {
    super.initState();
    // The first call is what mints the code on the backend, which is why
    // a device that never opens this screen never consumes one.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_firstLoad(context.read<ReferralState>()));
    });
    _log(switch (widget.entry) {
      InviteEntry.homeButton => InviteSurface.homeButton,
      InviteEntry.limitSheet => InviteSurface.limitSheet,
      InviteEntry.quotaLine => InviteSurface.quotaLine,
      InviteEntry.settings => InviteSurface.inviteScreen,
    }, InviteAction.shown);
  }

  Future<void> _firstLoad(ReferralState state) async {
    try {
      await state.refresh();
    } catch (e) {
      debugPrint('InviteScreen: first load failed ($e)');
    } finally {
      if (mounted) setState(() => _asked = true);
    }
    await _maybeOpenIntro(state);
  }

  /// Open the introduction to the invite tree by itself, once per install,
  /// the first time this screen loads a status under the tree rule. Never
  /// under today's rule, never on a TV, and never without the record that
  /// keeps it to once. It opens a moment after the screen has settled, and
  /// only while this screen is still the one on top. Never throws.
  Future<void> _maybeOpenIntro(ReferralState state) async {
    try {
      if (!mounted || state.status?.isTree != true || FormFactor.isTv) return;
      final record = context.read<InviteTreeIntroRecord?>();
      if (record == null) return;
      if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
      if (await record.seen()) return;
      await Future<void>.delayed(AppMotion.slow);
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
      if (state.status?.isTree != true) return;
      await InviteTreeIntroScreen.open(context);
    } catch (e) {
      debugPrint('InviteScreen: tree introduction not opened ($e)');
    }
  }

  /// Note an invite event while the user shares diagnostics. Never throws.
  void _log(InviteSurface surface, InviteAction action) {
    try {
      context.read<InviteEvents?>()?.log(surface, action);
    } catch (e) {
      debugPrint('InviteScreen: invite event not kept ($e)');
    }
  }

  /// A share or a copy here ends the invite card on the home screen for
  /// good.
  void _shared(InviteAction action) {
    _log(InviteSurface.inviteScreen, action);
    try {
      unawaited(context.read<InvitePrompt?>()?.shared());
    } catch (e) {
      debugPrint('InviteScreen: invite card not ended ($e)');
    }
  }

  Future<void> _copy(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    _shared(InviteAction.copyLink);
    _toast(S.of(context)!.inviteCodeCopied);
  }

  Future<void> _share(ReferralStatus status, BuildContext button) async {
    // On a TV the link goes to the phone as a QR code (sendInvite).
    final opened = await sendInvite(context, status, anchor: button);
    if (!mounted || !opened) return;
    _shared(InviteAction.otherApps);
  }

  void _toast(String message) {
    // The theme's snackbar colors: light text on the bar.
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;

    return Scaffold(
      backgroundColor: AppDesign.canvas,
      appBar: AppBar(
        backgroundColor: AppDesign.canvas,
        title: Text(l10n.inviteTitle),
        actions: [
          RemoteRefreshButton(
            onRefresh: () => context.read<ReferralState>().refresh(),
          ),
        ],
      ),
      body: Consumer<ReferralState>(
        builder: (context, state, _) {
          if (!state.hasStatus && (state.isLoading || !_asked)) {
            return const Center(child: CircularProgressIndicator());
          }

          final status = state.status;
          if (status == null) {
            return _ErrorBody(
              message: l10n.inviteLoadFailed,
              retryLabel: l10n.inviteRetry,
              onRetry: () => context.read<ReferralState>().refresh(),
            );
          }

          // Under the tree rule the bonus is live, so the screen also shows
          // the slots and the friends it comes from. Under today's rule it
          // looks as it always has.
          final tree = status.isTree;
          final next = tree
              ? inviteAmount(context, status.nextInviteBytes)
              : null;
          final kept = tree ? inviteAmount(context, status.keptBytes) : null;
          // The bonus never drops below the part kept from the old rule.
          // While it is at that floor, a friend who stops changes nothing,
          // so the screen does not say it goes down.
          final live = tree && status.bonusAboveKept;
          return RefreshIndicator(
            onRefresh: () => context.read<ReferralState>().refresh(),
            color: AppDesign.brandBright,
            backgroundColor: AppDesign.surfaceHigh,
            child: ListView(
              padding: AppDesign.clearOfNavBar(
                context,
                const EdgeInsets.fromLTRB(16, 8, 16, 32),
              ),
              children: [
                // Under the tree rule the line says what friends add,
                // never that the user earns it.
                _InviteHero(
                  text: tree ? l10n.inviteTreeHero : l10n.inviteSubtitle,
                ),
                const SizedBox(height: AppDesign.space24),
                _CodeCard(
                  code: status.code,
                  onCopy: () => _copy(status.code),
                  onShare: (button) => _share(status, button),
                  note: next == null ? null : l10n.inviteTreeNext(next),
                ),
                const SizedBox(height: AppDesign.space12),
                _StatsRow(status: status),
                if (live) ...[
                  const SizedBox(height: AppDesign.space8),
                  _Note(
                    key: const Key('invite-tree-live'),
                    text: l10n.inviteTreeLive,
                  ),
                ],
                if (kept != null) ...[
                  SizedBox(height: live ? AppDesign.space4 : AppDesign.space8),
                  _Note(
                    key: const Key('invite-tree-kept'),
                    text: l10n.inviteTreeKept(kept),
                  ),
                ],
                if (status.pendingCount > 0) ...[
                  const SizedBox(height: AppDesign.space8),
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 4),
                    child: Text(
                      NumberLocalizer.localize(
                        l10n.invitePendingNote(status.pendingCount),
                        context,
                      ),
                      style: AppDesign.textTheme.bodySmall,
                    ),
                  ),
                ],
                // Under the tree the story and the questions are a tap
                // away near the top, where people look when their bonus
                // changes. How it works links to them again at the end.
                if (tree) ...[
                  const SizedBox(height: AppDesign.space4),
                  _TreeLinks(
                    onIntro: () =>
                        unawaited(InviteTreeIntroScreen.open(context)),
                    onQuestions: () =>
                        unawaited(InviteTreeQuestionsScreen.open(context)),
                  ),
                ],
                // A tree answer whose slots could not be read has no slots
                // card. Its How it works then names no number of slots.
                if (tree && status.pairs.isNotEmpty) ...[
                  const SizedBox(height: AppDesign.space24),
                  _PairsCard(pairs: status.pairs),
                ],
                if (tree && status.levels.isNotEmpty) ...[
                  SizedBox(
                    height: status.pairs.isNotEmpty
                        ? AppDesign.space12
                        : AppDesign.space24,
                  ),
                  _FriendsCard(levels: status.levels),
                ],
                // The code and what it has earned are one group, then How it
                // works, then the way in for a code from a friend.
                const SizedBox(height: AppDesign.space24),
                if (tree)
                  _TreeHowItWorksCard(
                    slots: status.treeSlots > 0 ? status.treeSlots : null,
                    days: status.activeDays,
                    window: status.activeWindowDays,
                    cap: inviteAmount(context, status.maxBonusBytes),
                    premiumDays: status.earns ? status.rewardPremiumDays : null,
                    premiumMax: status.premiumDaysMax,
                    claimed: status.hasClaimed,
                    onIntro: () =>
                        unawaited(InviteTreeIntroScreen.open(context)),
                    onQuestions: () =>
                        unawaited(InviteTreeQuestionsScreen.open(context)),
                  )
                else
                  _HowItWorksCard(
                    bonus: inviteAmount(context, status.bonusPerReferralBytes),
                    cap: inviteAmount(context, status.maxBonusBytes),
                    days: status.confirmActiveDays,
                    premiumDays: status.earns ? status.rewardPremiumDays : null,
                    premiumMax: status.premiumDaysMax,
                  ),
                const SizedBox(height: AppDesign.space24),
                if (status.hasClaimed)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 4),
                    child: Text(
                      l10n.inviteJoinedWith(status.claimedCode!),
                      style: AppDesign.textTheme.bodySmall,
                    ),
                  )
                else
                  _HaveACodeTile(
                    subtitle: inviteHaveCodeSubtitleText(
                      context,
                      status.claimWindowHours,
                    ),
                    onTap: () => showInviteCodeDialog(context),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// The space between the letters of the invite code.
///
/// The code is Latin letters and digits in every language, so it keeps
/// this spacing in Persian, Arabic and Urdu too: AppDesign.ls is for text
/// that may be in a joined script, and a code never is.
const double _codeLetterSpacing = 4;

/// The top of the invite screen: a gift in an ember disc over the
/// line that says what invites earn.
class _InviteHero extends StatelessWidget {
  const _InviteHero({required this.text});

  final String text;

  static const double _disc = 56;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const ExcludeSemantics(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AppDesign.brandContainer,
              shape: BoxShape.circle,
            ),
            child: SizedBox.square(
              dimension: _disc,
              child: Icon(
                Icons.card_giftcard_rounded,
                size: 28,
                color: AppDesign.brandBright,
              ),
            ),
          ),
        ),
        const SizedBox(height: AppDesign.space12),
        Text(
          text,
          textAlign: TextAlign.center,
          style: AppDesign.textTheme.titleMedium?.copyWith(
            color: AppDesign.textPrimary,
          ),
        ),
      ],
    );
  }
}

/// The code on a recessed strip, then Share and Copy code.
class _CodeCard extends StatelessWidget {
  final String code;
  final VoidCallback onCopy;

  /// Gets the Share button's own context, which the share sheet points at.
  final ValueChanged<BuildContext> onShare;

  /// A line under the buttons, or null for none. Under the tree rule it
  /// says what the next friend adds.
  final String? note;

  const _CodeCard({
    required this.code,
    required this.onCopy,
    required this.onShare,
    this.note,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    // Spacing goes after every letter, the last one too, so the code is
    // moved over by the same amount to sit in the middle.
    const tracking = _codeLetterSpacing;
    // Unlike the other cards on this screen, the code card keeps a hairline
    // edge, because the design draws the code that way.
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        color: AppDesign.surfaceLow,
        borderRadius: AppDesign.borderRadiusLarge,
        border: Border.all(color: AppDesign.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.inviteYourCode,
            textAlign: TextAlign.center,
            style: AppDesign.textTheme.labelMedium?.copyWith(
              color: AppDesign.textTertiary,
            ),
          ),
          const SizedBox(height: AppDesign.space8),
          Container(
            padding: const EdgeInsets.fromLTRB(12 + tracking, 8, 12, 8),
            decoration: BoxDecoration(
              color: AppDesign.canvasDeep,
              borderRadius: AppDesign.borderRadiusMedium,
            ),
            // Latin letters and digits, the same in every language, read
            // left to right. The locale and the fonts to fall back on are
            // fixed to Latin ones, so the app's language cannot change the
            // code's face.
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: SelectableText(
                code,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontFamilyFallback: <String>[],
                  locale: Locale('en'),
                  fontSize: 34,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                  letterSpacing: tracking,
                  color: AppDesign.textPrimary,
                ),
              ),
            ),
          ),
          const SizedBox(height: AppDesign.space16),
          LayoutBuilder(
            builder: (context, constraints) {
              final share = Builder(
                builder: (button) => FilledButton.icon(
                  onPressed: () => onShare(button),
                  icon: const Icon(Icons.share_rounded, size: 18),
                  label: Text(l10n.inviteShareAction),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                ),
              );
              const gap = AppDesign.space8;
              final half = (constraints.maxWidth - gap) / 2;
              final scaler = MediaQuery.textScalerOf(context);
              final side = [
                l10n.inviteShareAction,
                l10n.inviteCopyAction,
              ].every((label) => _fitsHalf(label, half, scaler, context));
              final copy = OutlinedButton.icon(
                onPressed: onCopy,
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: Text(l10n.inviteCopyAction),
                // Under Share it is a step lower than the one filled
                // button. Beside it, it is as tall, so the pair lines up.
                style: OutlinedButton.styleFrom(
                  minimumSize: Size.fromHeight(side ? 52 : 48),
                ),
              );
              // Side by side where both labels fit half the card, as on a
              // tablet or in a short language; one above the other on most
              // phones, Share first.
              if (side) {
                return Row(
                  children: [
                    Expanded(child: copy),
                    const SizedBox(width: gap),
                    Expanded(child: share),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  share,
                  const SizedBox(height: gap),
                  copy,
                ],
              );
            },
          ),
          if (note case final note?) ...[
            const SizedBox(height: AppDesign.space12),
            Text(
              note,
              key: const Key('invite-tree-next'),
              textAlign: TextAlign.center,
              style: AppDesign.textTheme.bodySmall?.copyWith(
                color: AppDesign.protected,
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Whether a button with [label] and its icon fits in [room] on one
  /// line: the theme's button text, its side padding, the icon and the gap
  /// after it.
  static bool _fitsHalf(
    String label,
    double room,
    TextScaler scaler,
    BuildContext context,
  ) {
    const chrome = 2 * 24 + 18 + 8;
    final painter = TextPainter(
      text: TextSpan(text: label, style: AppDesign.textTheme.labelLarge),
      textDirection: Directionality.of(context),
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final fits = painter.width + chrome <= room;
    painter.dispose();
    return fits;
  }
}

class _StatsRow extends StatelessWidget {
  final ReferralStatus status;

  const _StatsRow({required this.status});

  /// Below this width the three tiles do not fit in one row with their
  /// captions whole.
  static const double _narrow = 340;

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final earned = status.bonusBytes > 0;
    final bonus = earned
        ? l10n.inviteBonusPerDay(inviteAmountText(context, status.bonusBytes))
        : l10n.inviteNoBonusYet;
    String count(int n) => NumberLocalizer.localize('$n', context);

    final invited = _Stat(
      label: l10n.inviteStatInvited,
      value: count(status.invitedCount),
    );
    final qualified = _Stat(
      label: l10n.inviteStatEarning,
      value: count(status.confirmedCount),
    );
    final bonusTile = _Stat(
      label: l10n.inviteStatBonus,
      value: bonus,
      phrase: true,
      highlight: earned,
    );
    // On a narrow phone the two counts share a row and the bonus has a row
    // of its own, so no caption is squeezed. The tiles of a row stand as
    // tall as the tallest, so their captions line up.
    return LayoutBuilder(
      key: const Key('invite-stats'),
      builder: (context, constraints) {
        if (constraints.maxWidth < _narrow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: invited),
                    const SizedBox(width: AppDesign.space8),
                    Expanded(child: qualified),
                  ],
                ),
              ),
              const SizedBox(height: AppDesign.space8),
              bonusTile,
            ],
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: invited),
              const SizedBox(width: AppDesign.space8),
              Expanded(child: qualified),
              const SizedBox(width: AppDesign.space8),
              Expanded(flex: 2, child: bonusTile),
            ],
          ),
        );
      },
    );
  }
}

/// One tonal tile: the value large, its caption under it.
class _Stat extends StatelessWidget {
  final String label;
  final String value;

  /// The value is words, not a count, so it is drawn smaller and may wrap.
  final bool phrase;
  final bool highlight;

  const _Stat({
    required this.label,
    required this.value,
    this.phrase = false,
    this.highlight = false,
  });

  @override
  Widget build(BuildContext context) {
    final valueStyle = phrase
        ? AppDesign.textTheme.titleMedium
        : AppDesign.textTheme.headlineSmall;
    return Container(
      padding: const EdgeInsets.all(AppDesign.space12),
      decoration: BoxDecoration(
        color: AppDesign.surfaceLow,
        borderRadius: AppDesign.borderRadiusMedium,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            value,
            style: valueStyle?.copyWith(
              color: highlight ? AppDesign.protected : AppDesign.textPrimary,
              fontFeatures: AppDesign.numberFeatures,
            ),
          ),
          const SizedBox(height: AppDesign.space4),
          // One line: a caption never breaks inside a word, which tears a
          // Persian word apart. A long one is drawn a little smaller.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: AppDesign.textTheme.labelMedium?.copyWith(
                color: AppDesign.textTertiary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A quiet line under the stats, set in from the edge like the pending
/// note.
class _Note extends StatelessWidget {
  final String text;

  const _Note({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 4),
      child: Text(text, style: AppDesign.textTheme.bodySmall),
    );
  }
}

/// The step by step story and the questions, as two links in a row under
/// the stats. They wrap to two rows when the words are long.
class _TreeLinks extends StatelessWidget {
  final VoidCallback onIntro;
  final VoidCallback onQuestions;

  const _TreeLinks({required this.onIntro, required this.onQuestions});

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    return Wrap(
      key: const Key('invite-tree-links'),
      spacing: AppDesign.space4,
      children: [
        for (final (key, icon, label, onPressed) in [
          (
            const Key('invite-tree-intro-open-top'),
            Icons.auto_stories_outlined,
            l10n.inviteTreeIntroOpen,
            onIntro,
          ),
          (
            const Key('invite-tree-qa-open-top'),
            Icons.help_outline_rounded,
            l10n.inviteTreeQaTitle,
            onQuestions,
          ),
        ])
          TextButton.icon(
            key: key,
            onPressed: onPressed,
            icon: Icon(icon, size: 18),
            label: Text(label),
            style: TextButton.styleFrom(
              foregroundColor: AppDesign.brandBright,
              minimumSize: const Size(48, 48),
              padding: const EdgeInsetsDirectional.fromSTEB(4, 0, 12, 0),
            ),
          ),
      ],
    );
  }
}

/// The shared card look of the tree cards: a tone above the canvas, no
/// edge, with a title.
class _TreeCard extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _TreeCard({super.key, required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppDesign.space16),
      decoration: BoxDecoration(
        color: AppDesign.surfaceLow,
        borderRadius: AppDesign.borderRadiusLarge,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: AppDesign.textTheme.titleSmall?.copyWith(
                color: AppDesign.textPrimary,
              ),
            ),
          ),
          ...children,
        ],
      ),
    );
  }
}

/// What a pair or a level gives a day now: "+1 GB a day now", or "Nothing
/// yet" at zero. Null when the backend did not say.
String? _paysNow(BuildContext context, int? bytes) {
  if (bytes == null) return null;
  final l10n = S.of(context)!;
  if (bytes == 0) return l10n.inviteTreeNothingYet;
  return l10n.inviteTreePaysNow(inviteAmountText(context, bytes));
}

/// This device's own slots under the tree rule, one row per pair: the two
/// slots, what the pair gives now, and what it gives once both are active.
class _PairsCard extends StatelessWidget {
  final List<TreePair> pairs;

  const _PairsCard({required this.pairs});

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    return _TreeCard(
      key: const Key('invite-tree-pairs'),
      title: l10n.inviteTreeSlotsTitle,
      children: [
        const SizedBox(height: AppDesign.space8),
        const SlotLegend(),
        for (final (i, pair) in pairs.indexed) ...[
          if (i > 0)
            const Divider(height: 1, thickness: 1, color: AppDesign.hairline),
          _PairRow(key: Key('invite-tree-pair-$i'), pair: pair),
        ],
      ],
    );
  }
}

class _PairRow extends StatelessWidget {
  final TreePair pair;

  const _PairRow({super.key, required this.pair});

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final now = _paysNow(context, pair.nowBytes);
    final fullBytes = pair.fullBytes;
    // Once both are active the pair already gives the full amount, so the
    // second line would say the same thing again.
    final full = fullBytes == null || pair.full
        ? null
        : l10n.inviteTreePairFull(inviteAmountText(context, fullBytes));
    final paying = (pair.nowBytes ?? 0) > 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppDesign.space12),
      child: Row(
        children: [
          for (final (i, slot) in pair.slots.indexed) ...[
            if (i > 0) const SizedBox(width: AppDesign.space4),
            SlotMark(slot: slot),
          ],
          const SizedBox(width: AppDesign.space12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (now != null)
                  Text(
                    now,
                    style: AppDesign.textTheme.bodyMedium?.copyWith(
                      color: paying
                          ? AppDesign.protected
                          : AppDesign.textSecondary,
                      fontWeight: paying ? FontWeight.w600 : null,
                      fontFeatures: AppDesign.numberFeatures,
                    ),
                  ),
                if (full != null)
                  Text(
                    full,
                    style: AppDesign.textTheme.bodySmall?.copyWith(
                      color: AppDesign.textTertiary,
                      fontFeatures: AppDesign.numberFeatures,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "Through your friends" under the tree rule: one row for this device's
/// own friends, one for the people in their slots, and one for each step
/// further out, with how many people and how many of them are active, and
/// what each row gives now. The text talks about friends and data. It
/// never says level, and never says people are under the user or earn for
/// them.
class _FriendsCard extends StatelessWidget {
  final List<TreeLevel> levels;

  const _FriendsCard({required this.levels});

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    return _TreeCard(
      key: const Key('invite-tree-friends'),
      title: l10n.inviteTreeFriendsTitle,
      children: [
        // Keyed by position, so two rows can never share a key.
        for (final (i, level) in levels.indexed)
          Padding(
            key: Key('invite-tree-friends-$i'),
            padding: const EdgeInsets.only(top: AppDesign.space12),
            child: _FriendsRow(level: level),
          ),
      ],
    );
  }
}

class _FriendsRow extends StatelessWidget {
  final TreeLevel level;

  const _FriendsRow({required this.level});

  /// The row's name: the people in the device's own slots, then how many
  /// steps away the people are, from 2 on, so no step is skipped.
  static String label(BuildContext context, int level) {
    final l10n = S.of(context)!;
    return switch (level) {
      1 => l10n.inviteTreeRowFriends,
      _ => NumberLocalizer.localize(l10n.inviteTreeRowSteps(level), context),
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final now = _paysNow(context, level.bytes);
    final paying = (level.bytes ?? 0) > 0;
    // The name and its amount on one line, the counts under them, so a
    // long language wraps the counts and never pushes the amount off.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Each side as wide as it needs and at most half, with the space
        // between them, so the amount sits at the end of the line.
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: Text(
                label(context, level.level),
                style: AppDesign.textTheme.bodyMedium?.copyWith(
                  color: AppDesign.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (now != null) ...[
              const SizedBox(width: AppDesign.space8),
              Flexible(
                child: Text(
                  now,
                  textAlign: TextAlign.end,
                  style: AppDesign.textTheme.bodyMedium?.copyWith(
                    color: paying
                        ? AppDesign.protected
                        : AppDesign.textSecondary,
                    fontWeight: paying ? FontWeight.w600 : null,
                    fontFeatures: AppDesign.numberFeatures,
                  ),
                ),
              ),
            ],
          ],
        ),
        Text(
          NumberLocalizer.localize(
            l10n.inviteTreeRowPeople(level.people, level.active),
            context,
          ),
          style: AppDesign.textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _HowItWorksCard extends StatelessWidget {
  /// The per-friend reward, already formatted, or null to name no amount.
  final String? bonus;

  /// The most invites can add per day, already formatted, or null to
  /// leave the limit out.
  final String? cap;

  /// On how many different days a friend must use the VPN before the
  /// invite pays, or null to name no number.
  final int? days;

  /// The Premium days the next confirmed friend gives, or null for no line.
  final int? premiumDays;

  /// The most Premium days invites can give, or null for no line.
  final int? premiumMax;

  const _HowItWorksCard({
    required this.bonus,
    required this.cap,
    required this.days,
    this.premiumDays,
    this.premiumMax,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final max = cap;
    final body = switch ((bonus, days)) {
      (final String amount, final int days) => l10n.inviteHowItWorksBody(
        amount,
        days,
      ),
      (final String amount, null) => l10n.inviteHowItWorksBodyNoDays(amount),
      (null, final int days) => l10n.inviteHowItWorksBodyNoAmount(days),
      (null, null) => l10n.inviteHowItWorksBodyNoAmountNoDays,
    };
    // Each sentence on its own row with an icon for what it is about. The
    // sentences stay whole, as they were written.
    return _HowItWorksRows(
      rows: [
        (Icons.group_add_outlined, NumberLocalizer.localize(body, context)),
        if (max != null)
          (Icons.add_circle_outline_rounded, l10n.inviteHowItWorksCap(max)),
        ..._premiumRows(context, premiumDays, premiumMax, tree: false),
      ],
    );
  }
}

/// Reward B: Premium days per confirmed friend and the most invites give,
/// as the backend says. Nothing while it is off. Under the tree rule
/// ([tree]) the rows say what invites add, never that the user earns it.
/// Nothing on a platform that may not offer Premium (StoreRules.sellsPremium),
/// as on iOS, where the app names no Premium it does not sell.
List<(IconData, String)> _premiumRows(
  BuildContext context,
  int? premiumDays,
  int? premiumMax, {
  required bool tree,
}) {
  if (!StoreRules.sellsPremium) return const [];
  final l10n = S.of(context)!;
  return [
    if (premiumDays case final days?)
      (
        Icons.card_giftcard_outlined,
        NumberLocalizer.localize(
          tree
              ? l10n.inviteTreePremiumEach(days)
              : l10n.inviteHowItWorksPremium(days),
          context,
        ),
      ),
    if (premiumMax case final most?)
      (
        Icons.event_available_outlined,
        NumberLocalizer.localize(
          tree
              ? l10n.inviteTreePremiumCap(most)
              : l10n.inviteHowItWorksPremiumCap(most),
          context,
        ),
      ),
  ];
}

/// "How it works" under the tree rule. It never says the bonus stays,
/// because under this rule it goes down when a friend stops.
class _TreeHowItWorksCard extends StatelessWidget {
  /// How many slots this device has, counted from the pairs the backend
  /// sent, or null to name no number.
  final int? slots;

  /// A friend counts while they used the VPN on at least [days] days in
  /// the last [window] days. Null when either is not known, and then the
  /// line names no number.
  final int? days;
  final int? window;

  /// The most invites can add per day, already formatted, or null.
  final String? cap;

  final int? premiumDays;
  final int? premiumMax;

  /// Whether this device joined with someone's code. Only such a device
  /// can hold people it did not invite, in its first pair.
  final bool claimed;

  /// Opens the introduction to the invite tree, step by step.
  final VoidCallback onIntro;

  /// Opens the questions and answers about the invite tree.
  final VoidCallback onQuestions;

  const _TreeHowItWorksCard({
    required this.slots,
    required this.days,
    required this.window,
    required this.cap,
    required this.claimed,
    required this.onIntro,
    required this.onQuestions,
    this.premiumDays,
    this.premiumMax,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final slots = this.slots;
    final cap = this.cap;
    final active = switch ((days, window)) {
      (final int days, final int window) => NumberLocalizer.localize(
        l10n.inviteTreeHowActive(days, window),
        context,
      ),
      _ => l10n.inviteTreeHowActiveNoNumber,
    };
    return _HowItWorksRows(
      rows: [
        (
          Icons.group_add_outlined,
          slots == null
              ? l10n.inviteTreeHowSlotsNoNumber
              : NumberLocalizer.localize(
                  l10n.inviteTreeHowSlots(slots),
                  context,
                ),
        ),
        (Icons.people_outline_rounded, l10n.inviteTreeHowPair),
        (Icons.groups_outlined, l10n.inviteTreeHowFriendsSlots),
        if (claimed) (Icons.person_add_alt_outlined, l10n.inviteTreeHowOthers),
        (Icons.event_repeat_outlined, active),
        (
          Icons.add_circle_outline_rounded,
          cap == null
              ? l10n.inviteTreeHowCapNoAmount
              : l10n.inviteTreeHowCap(cap),
        ),
        ..._premiumRows(context, premiumDays, premiumMax, tree: true),
      ],
      footer: Padding(
        padding: const EdgeInsets.only(top: AppDesign.space8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (key, icon, label, onPressed) in [
              (
                const Key('invite-tree-intro-open'),
                Icons.auto_stories_outlined,
                l10n.inviteTreeIntroOpen,
                onIntro,
              ),
              (
                const Key('invite-tree-qa-open'),
                Icons.help_outline_rounded,
                l10n.inviteTreeQaTitle,
                onQuestions,
              ),
            ])
              TextButton.icon(
                key: key,
                onPressed: onPressed,
                icon: Icon(icon, size: 18),
                label: Text(label),
                style: TextButton.styleFrom(
                  foregroundColor: AppDesign.brandBright,
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsetsDirectional.fromSTEB(8, 0, 12, 0),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The "How it works" card: its title, then each sentence on its own row
/// with an icon for what it is about, then [footer] when there is one.
class _HowItWorksRows extends StatelessWidget {
  final List<(IconData, String)> rows;
  final Widget? footer;

  const _HowItWorksRows({required this.rows, this.footer});

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    // The shared card look: a tone above the canvas, no edge.
    return Container(
      padding: const EdgeInsets.all(AppDesign.space16),
      decoration: BoxDecoration(
        color: AppDesign.surfaceLow,
        borderRadius: AppDesign.borderRadiusLarge,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              l10n.inviteHowItWorks,
              style: AppDesign.textTheme.titleSmall?.copyWith(
                color: AppDesign.textPrimary,
              ),
            ),
          ),
          for (final (icon, text) in rows)
            Padding(
              padding: const EdgeInsets.only(top: AppDesign.space12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 20, color: AppDesign.steelLight),
                  const SizedBox(width: AppDesign.space12),
                  Expanded(
                    child: Text(text, style: AppDesign.textTheme.bodyMedium),
                  ),
                ],
              ),
            ),
          ?footer,
        ],
      ),
    );
  }
}

/// The way in for a code from a friend, drawn as a Settings row: the icon
/// in a small rounded square, the title and its line, and a chevron.
class _HaveACodeTile extends StatelessWidget {
  final String subtitle;
  final VoidCallback onTap;

  const _HaveACodeTile({required this.subtitle, required this.onTap});

  /// The Settings row's least height and icon square.
  static const double _minHeight = 64;
  static const double _iconBox = 36;

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    return Pressable(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: _minHeight),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 12, 12),
          child: Row(
            children: [
              Container(
                width: _iconBox,
                height: _iconBox,
                decoration: BoxDecoration(
                  color: AppDesign.surfaceHigh,
                  borderRadius: AppDesign.borderRadiusSmall,
                ),
                // Steel, as in Settings: the ember on this screen is the
                // gift at the top and the Share button.
                child: const Icon(
                  Icons.redeem_outlined,
                  size: 20,
                  color: AppDesign.steelLight,
                ),
              ),
              const SizedBox(width: AppDesign.space12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      l10n.inviteHaveCodeTitle,
                      style: AppDesign.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w500,
                        color: AppDesign.textPrimary,
                      ),
                    ),
                    const SizedBox(height: AppDesign.space2),
                    Text(subtitle, style: AppDesign.textTheme.bodySmall),
                  ],
                ),
              ),
              const SizedBox(width: AppDesign.space8),
              const Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: AppDesign.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ErrorBody extends StatelessWidget {
  final String message;
  final String retryLabel;
  final VoidCallback onRetry;

  const _ErrorBody({
    required this.message,
    required this.retryLabel,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppDesign.space24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: const BoxDecoration(
                color: AppDesign.surfaceHigh,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.cloud_off_rounded,
                color: AppDesign.textTertiary,
                size: 26,
              ),
            ),
            const SizedBox(height: AppDesign.space16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: AppDesign.textTheme.bodyLarge?.copyWith(
                color: AppDesign.textSecondary,
              ),
            ),
            const SizedBox(height: AppDesign.space16),
            FilledButton(onPressed: onRetry, child: Text(retryLabel)),
          ],
        ),
      ),
    );
  }
}

/// Where the invite screen was opened from. [quotaLine] is the invite
/// link on the home data line.
enum InviteEntry { homeButton, limitSheet, quotaLine, settings }
