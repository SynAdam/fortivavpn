import 'package:flutter/material.dart';

import '../core/design_system.dart';
import '../l10n/generated/app_localizations.dart';

/// The notice the support chat shows before the first question goes to the
/// assistant: that an AI assistant answers, what it gets with a question,
/// and what Not now does instead. It names no AI service.
///
/// The chat shows it once, and again from the line at its top after Not
/// now. The same on every platform.
class SupportAiNotice extends StatelessWidget {
  const SupportAiNotice({super.key});

  static const agreeKey = ValueKey('support-ai-agree');
  static const notNowKey = ValueKey('support-ai-not-now');

  /// Show the notice. True for Agree, false for Not now, and null when it
  /// was closed without an answer (back, or a tap outside), which changes
  /// nothing. Never throws.
  static Future<bool?> ask(BuildContext context) async {
    try {
      return await showDialog<bool>(
        context: context,
        builder: (_) => const SupportAiNotice(),
      );
    } catch (e) {
      debugPrint('SupportAiNotice: could not show the notice ($e)');
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final body = AppDesign.textTheme.bodyMedium?.copyWith(
      color: AppDesign.textSecondary,
      fontSize: 15,
    );
    return AlertDialog(
      title: Text(l10n.supportAiNoticeTitle),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.supportAiNoticeBody, style: body),
            const SizedBox(height: AppDesign.space12),
            Text(l10n.supportAiNoticeTeam, style: body),
          ],
        ),
      ),
      actions: [
        // Not now has the focus, so a TV remote that opened this by a
        // press meant for something else sends nothing to the assistant.
        TextButton(
          key: notNowKey,
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          style: TextButton.styleFrom(foregroundColor: AppDesign.textPrimary),
          child: Text(l10n.supportAiNoticeNotNow),
        ),
        TextButton(
          key: agreeKey,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.supportAiNoticeAgree),
        ),
      ],
    );
  }
}
