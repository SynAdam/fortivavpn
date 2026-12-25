import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../api/billing_service.dart';
import '../../core/design_system.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../utils/app_date.dart';
import '../../utils/number_localizer.dart';
import '../../widgets/quota_card.dart';
import 'code_models.dart';
import 'code_terms.dart';
import 'codes_service.dart';
import 'codes_state.dart';

/// A code's terms, one sentence a line, as the code box and the install
/// link's dialog show them before the person applies the code.
class CodeTermsView extends StatelessWidget {
  const CodeTermsView({super.key, required this.preview});

  final CodePreview preview;

  @override
  Widget build(BuildContext context) {
    final lines = codeTermsLines(context, preview);
    final style = AppDesign.textTheme.bodyMedium?.copyWith(
      color: AppDesign.textSecondary,
    );
    return Column(
      key: const Key('code-terms'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: AppDesign.space8),
            child: Text(line, style: style),
          ),
      ],
    );
  }
}

/// The terms of the code the install link carried, with Apply and Cancel.
/// Apply sends the code with source link; Cancel applies nothing. Either
/// way the code is not shown again (CodesState.linkAnswered). Returns
/// what the code gave, or null.
Future<CreatorRedeem?> showLinkCodeDialog(
  BuildContext context,
  CodePreview preview,
) async {
  final codes = context.read<CodesState>();
  final result = await showDialog<CreatorRedeem>(
    context: context,
    builder: (_) => _LinkCodeDialog(preview: preview, codes: codes),
  );
  await codes.linkAnswered();
  return result;
}

class _LinkCodeDialog extends StatefulWidget {
  const _LinkCodeDialog({required this.preview, required this.codes});

  final CodePreview preview;
  final CodesState codes;

  @override
  State<_LinkCodeDialog> createState() => _LinkCodeDialogState();
}

class _LinkCodeDialogState extends State<_LinkCodeDialog> {
  bool _busy = false;
  String? _error;

  Future<void> _apply() async {
    if (_busy) return;
    final l10n = S.of(context)!;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.codes.redeem(
        widget.preview.code,
        source: CodesService.link,
      );
      if (!mounted) return;
      final text = codeAppliedText(context, result);
      navigator.pop(result);
      messenger?.showSnackBar(
        SnackBar(
          content: Text(text),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 5),
        ),
      );
    } on BillingException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = codeRefusalText(l10n, e.reason);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final error = _error;
    return AlertDialog(
      title: Text(l10n.codeTermsTitle(widget.preview.code)),
      content: SingleChildScrollView(
        child: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CodeTermsView(preview: widget.preview),
              if (error != null)
                Text(
                  error,
                  style: AppDesign.textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('link-code-cancel'),
          onPressed: () {
            if (!_busy) Navigator.of(context).pop();
          },
          style: TextButton.styleFrom(foregroundColor: AppDesign.textSecondary),
          child: Text(l10n.redeemCancel),
        ),
        if (widget.preview.canUse)
          FilledButton(
            key: const Key('link-code-apply'),
            onPressed: _apply,
            style: FilledButton.styleFrom(minimumSize: const Size(88, 48)),
            child: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppDesign.onBrand,
                    ),
                  )
                : Text(l10n.redeemApply),
          ),
      ],
    );
  }
}

/// The creator's code in Settings, under the Premium card.
///
/// With a code in use: "Your code", with the gift and until when, and the
/// discount and until when it can be bought. With none, and only where
/// [offersEntry] is set (Settings shows no other way to the code box):
/// "Enter a creator's code". Nothing while the backend has codes off.
class CreatorCodeCard extends StatelessWidget {
  const CreatorCodeCard({
    super.key,
    required this.offersEntry,
    required this.onEnter,
  });

  final bool offersEntry;
  final VoidCallback onEnter;

  static const cardKey = Key('creator-code-card');

  @override
  Widget build(BuildContext context) {
    final codes = context.watch<CodesState?>();
    if (codes == null || !codes.available) return const SizedBox.shrink();
    final l10n = S.of(context)!;
    final mine = codes.codes.firstOrNull;
    if (mine == null) {
      if (!offersEntry) return const SizedBox.shrink();
      return _CodeCard(
        icon: Icons.redeem_outlined,
        title: l10n.creatorCodeEnter,
        lines: [l10n.creatorCodeLine],
        onTap: onEnter,
      );
    }
    final now = codes.now();
    final gift = mine.runningGift(now);
    final discount = mine.openDiscount(now);
    final lines = <String>[
      if (gift != null && gift.until != null)
        NumberLocalizer.localizeAmount(
          l10n.yourCodeGift(
            QuotaCard.formatAllowance(gift.bytesPerDay),
            appDate(context, gift.until!),
          ),
          context,
        ),
      if (discount != null && discount.openUntil != null)
        NumberLocalizer.localize(
          l10n.yourCodeDiscount(
            discount.percent,
            appDate(context, discount.openUntil!),
          ),
          context,
        ),
    ];
    return _CodeCard(
      icon: Icons.redeem_outlined,
      title: l10n.yourCodeTitle(mine.code),
      lines: lines.isEmpty ? [l10n.yourCodeSupports] : lines,
      onTap: null,
    );
  }
}

class _CodeCard extends StatelessWidget {
  const _CodeCard({
    required this.icon,
    required this.title,
    required this.lines,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final List<String> lines;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    return Padding(
      padding: const EdgeInsets.only(top: AppDesign.space16),
      child: _material(radius),
    );
  }

  Widget _material(BorderRadius radius) {
    return Material(
      key: CreatorCodeCard.cardKey,
      color: AppDesign.surfaceLow,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppDesign.space16),
          child: Row(
            children: [
              Icon(icon, color: AppDesign.brandBright),
              const SizedBox(width: AppDesign.space16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppDesign.textTheme.titleMedium?.copyWith(
                        color: AppDesign.textPrimary,
                      ),
                    ),
                    for (final line in lines)
                      Text(
                        line,
                        style: AppDesign.textTheme.bodyMedium?.copyWith(
                          color: AppDesign.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
              if (onTap != null)
                const Icon(Icons.chevron_right, color: AppDesign.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}
