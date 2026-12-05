import 'dart:async';

import 'package:flutter/material.dart';

import '../core/design_system.dart';
import '../l10n/generated/app_localizations.dart';
import '../utils/site_links.dart';
import 'outside_link.dart';

/// The notice the support chat shows before the first question goes to the
/// assistant: that an AI service that works on our behalf writes the
/// answers, what it gets with a question, a link to the privacy policy, and
/// what Not now does instead. The words are the privacy policy's own
/// (section 1.5). It names no AI service.
///
/// The chat shows it once, and again from the line at its top after Not
/// now. The same on every platform.
class SupportAiNotice extends StatelessWidget {
  const SupportAiNotice({super.key, this.open});

  static const agreeKey = ValueKey('support-ai-agree');
  static const notNowKey = ValueKey('support-ai-not-now');
  static const policyKey = ValueKey('support-ai-policy');

  /// Opens the privacy policy. Null opens it outside the app, as Settings
  /// does. The chat passes its own, which tests replace.
  final Future<void> Function(Uri url)? open;

  /// Show the notice. True for Agree, false for Not now, and null when it
  /// was closed without an answer (back, or a tap outside), which changes
  /// nothing. Never throws.
  static Future<bool?> ask(
    BuildContext context, {
    Future<void> Function(Uri url)? open,
  }) async {
    try {
      return await showDialog<bool>(
        context: context,
        builder: (_) => SupportAiNotice(open: open),
      );
    } catch (e) {
      debugPrint('SupportAiNotice: could not show the notice ($e)');
      return null;
    }
  }

  /// The same page as Settings, About, Privacy Policy, in the app's
  /// language. The notice stays open, so the person can answer after
  /// reading it.
  Future<void> _openPolicy(BuildContext context) async {
    final url = sitePage(
      '/privacy',
      Localizations.localeOf(context).languageCode,
    );
    try {
      final open = this.open;
      if (open != null) {
        await open(url);
      } else {
        await openOutside(url);
      }
    } catch (e) {
      debugPrint('SupportAiNotice: could not open the privacy policy ($e)');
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
            const SizedBox(height: AppDesign.space4),
            // At the start of the line, under the text it explains: on
            // the left, and on the right in Persian, Arabic and Urdu. A
            // long label wraps.
            TextButton.icon(
              key: policyKey,
              onPressed: () => unawaited(_openPolicy(context)),
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              label: Text(l10n.privacyPolicy),
              style: TextButton.styleFrom(
                padding: const EdgeInsetsDirectional.fromSTEB(4, 0, 12, 0),
              ),
            ),
            const SizedBox(height: AppDesign.space4),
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
