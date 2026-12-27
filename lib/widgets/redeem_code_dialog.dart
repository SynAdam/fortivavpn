import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api/billing_service.dart';
import '../core/design_system.dart';
import '../core/state/billing_state.dart';
import '../core/store_rules.dart';
import '../data/models/billing.dart';
import '../features/codes/code_models.dart';
import '../features/codes/code_terms.dart';
import '../features/codes/code_widgets.dart';
import '../features/codes/codes_state.dart';
import '../l10n/generated/app_localizations.dart';
import '../utils/invite_code.dart';
import '../utils/number_localizer.dart';
import 'arrows_leave_field.dart';
import 'quota_card.dart';

/// Ask for a code and redeem it: a Premium key (K7QD-3MWX-9TZB-H2CF) or a
/// promo code.
///
/// Separate from the invite dialog on purpose. Invite codes are short and
/// go to /referral/claim, which answers any success with the invite text;
/// these go to /billing/redeem, which tries the code as a key and then as
/// a promo code, and says which it was.
///
/// The field takes 4 to 32 characters of letters, digits, dashes and
/// spaces, so a key can be typed in groups or pasted as shown. Digits of
/// other scripts and full-width letters become plain ones
/// (InviteCode.toAscii). The backend normalises the rest.
///
/// On success BillingState hands the new allowance to DedicatedState and
/// refreshes it, so the quota card shows Unlimited at once. The dialog
/// closes and says what the code did. Returns the result, or null when the
/// user closed the dialog.
///
/// A creator's code is shown with its terms before it is applied. While
/// the backend takes creators' codes (CodesState.available), a code that
/// does not look like a key is first asked for its terms
/// (GET .../codes/{code}/preview). A creator's code then shows them in the
/// same dialog, and Apply sends it to POST .../codes/redeem. A code the
/// backend does not know as a creator's goes on to /billing/redeem as
/// before. While codes are off, nothing changes.
///
/// Where this platform may not take a code for Premium
/// (StoreRules.sellsPremium), the dialog takes creators' codes only, and
/// opens only while the backend takes them. Returns null when it does not
/// open.
Future<RedeemResult?> showRedeemCodeDialog(BuildContext context) async {
  final creatorOnly = !StoreRules.sellsPremium;
  if (creatorOnly && !(context.read<CodesState?>()?.available ?? false)) {
    return null;
  }
  return showDialog<RedeemResult>(
    context: context,
    builder: (_) => _RedeemCodeDialog(creatorOnly: creatorOnly),
  );
}

/// A Premium key as the backend writes it: four groups of four.
final _keyShape = RegExp(r'^[A-Z0-9]{4}(-[A-Z0-9]{4}){3}$');

/// Whether [code] is written as a Premium key, which is never a creator's
/// code, so the code box sends it straight to /billing/redeem.
bool looksLikeKey(String code) =>
    _keyShape.hasMatch(code.replaceAll(' ', '').toUpperCase());

/// The refusals of a preview that mean "not a creator's code": the code
/// box then tries it as a key or a channel code.
const _notCreator = {'unknown_code', 'invalid_code', BillingException.notFound};

/// The fewest letters and digits worth sending.
const _shortestCode = 4;

/// What to tell the user when a code was refused, for every reason the
/// backend sends and for the failures that are not about the code.
String redeemFailureText(S l10n, BillingException e) {
  if (e.statusCode == 429) return l10n.redeemRateLimited;
  return switch (e.reason) {
    'invalid_code' => l10n.redeemInvalid,
    'unknown_code' => l10n.redeemUnknown,
    'expired' => l10n.redeemExpired,
    'revoked' => l10n.redeemRevoked,
    'moved_too_often' => l10n.redeemMovedTooOften,
    'devices_full' => l10n.redeemDevicesFull,
    'exhausted' => l10n.redeemExhausted,
    'already_redeemed' => l10n.redeemAlreadyUsed,
    'unmetered' => l10n.redeemUnmetered,
    BillingException.notAvailable => l10n.premiumNotAvailable,
    BillingException.rateLimited => l10n.redeemRateLimited,
    BillingException.unavailable => l10n.redeemUnavailable,
    BillingException.server => l10n.redeemUnavailable,
    BillingException.network => l10n.redeemNetwork,
    _ => l10n.redeemFailed,
  };
}

/// What to tell the user once a code worked.
String redeemSuccessText(BuildContext context, RedeemResult result) {
  final l10n = S.of(context)!;
  final creator = result.creator;
  if (creator != null) return codeAppliedText(context, creator);
  if (result.isPremium) {
    return result.moved ? l10n.redeemMoved : l10n.premiumNowOn;
  }
  final bytes = result.bonusBytes;
  if (bytes == null) return l10n.redeemPromoNoAmount;
  // The amount's decimal sign as the quota card writes it ("۱٫۵ GB").
  return NumberLocalizer.localizeAmount(
    l10n.redeemPromo(QuotaCard.formatAllowance(bytes)),
    context,
  );
}

/// The most characters the field takes.
const _longestCode = 32;

/// What a keyboard typed, in ASCII and upper case.
String _folded(String text) => InviteCode.toAscii(text).toUpperCase();

final _codeFormatter = TextInputFormatter.withFunction(
  (_, next) => next.copyWith(text: _folded(next.text)),
);

/// Groups of letters and digits joined by dashes, as a key is written.
final _codeRun = RegExp(r'[A-Za-z0-9]+(?:-[A-Za-z0-9]+)*');

/// The code in [text], such as a message a key was pasted from, with
/// digits made Latin and letters in capitals, or null when no run of
/// letters and digits is long enough to send. Used by the Paste button,
/// which fills the field and sends nothing.
///
/// A run of letters with a digit or a dash looks most like a code, then a
/// run written all in capitals, then a number, then any other; the longest
/// wins within the first kind found. So "your code is WELCOME" gives
/// WELCOME, not the longest word, and "Code ALIHADI: ... until 31 Jan
/// 2027" gives ALIHADI, not the year.
String? redeemCodeIn(String text) {
  int kind(String run) {
    final letters = run.contains(RegExp(r'[A-Za-z]'));
    if (letters && run.contains(RegExp(r'[0-9-]'))) return 0;
    if (letters && run == run.toUpperCase()) return 1;
    return letters ? 3 : 2;
  }

  String? best;
  var bestKind = 4;
  for (final match in _codeRun.allMatches(InviteCode.toAscii(text))) {
    final run = match.group(0)!;
    if (run.replaceAll('-', '').length < _shortestCode) continue;
    final k = kind(run);
    if (k < bestKind || (k == bestKind && run.length > best!.length)) {
      best = run;
      bestKind = k;
    }
  }
  if (best == null) return null;
  final code = best.toUpperCase();
  return code.length <= _longestCode ? code : code.substring(0, _longestCode);
}

class _RedeemCodeDialog extends StatefulWidget {
  const _RedeemCodeDialog({this.creatorOnly = false});

  /// Takes creators' codes only (StoreRules.sellsPremium is false).
  final bool creatorOnly;

  @override
  State<_RedeemCodeDialog> createState() => _RedeemCodeDialogState();
}

class _RedeemCodeDialogState extends State<_RedeemCodeDialog> {
  final TextEditingController _controller = TextEditingController();

  /// Apply's, so a TV remote's Down goes from the field to it.
  final FocusNode _applyFocus = FocusNode(debugLabel: 'code apply');
  String? _error;
  bool _busy = false;

  /// The terms of the creator's code typed in, once the backend sent them.
  /// The dialog then shows them in place of the field.
  CodePreview? _preview;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    _applyFocus.dispose();
    super.dispose();
  }

  /// Letters and digits typed so far, without the dashes and spaces.
  int get _length =>
      _controller.text.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').length;

  /// Read the clipboard, only on this tap, and put the code found in it
  /// in the field. Nothing is sent until Apply.
  Future<void> _paste() async {
    if (_busy) return;
    final l10n = S.of(context)!;
    String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } catch (e) {
      debugPrint('RedeemCodeDialog: clipboard unreadable ($e)');
    }
    if (!mounted) return;
    final code = text == null ? null : redeemCodeIn(text);
    if (code == null) {
      setState(() => _error = l10n.redeemInvalid);
      return;
    }
    _controller.value = TextEditingValue(
      text: code,
      selection: TextSelection.collapsed(offset: code.length),
    );
    setState(() => _error = null);
  }

  Future<void> _submit() async {
    if (_busy || _length < _shortestCode) return;
    final l10n = S.of(context)!;
    final codes = context.read<CodesState?>();
    final code = _controller.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    if (codes != null && codes.available && !looksLikeKey(code)) {
      try {
        final preview = await codes.preview(code);
        if (!mounted) return;
        setState(() {
          _busy = false;
          _preview = preview;
        });
        return;
      } on BillingException catch (e) {
        if (!mounted) return;
        if (widget.creatorOnly || !_notCreator.contains(e.reason)) {
          setState(() {
            _busy = false;
            _error = widget.creatorOnly
                ? codeRefusalText(l10n, e.reason)
                : redeemFailureText(l10n, e);
          });
          return;
        }
      }
    } else if (widget.creatorOnly) {
      setState(() {
        _busy = false;
        _error = l10n.redeemUnknown;
      });
      return;
    }
    await _redeem(code);
  }

  /// POST .../billing/redeem: a key or a channel code.
  Future<void> _redeem(String code) async {
    final l10n = S.of(context)!;
    final billing = context.read<BillingState>();
    final codes = context.read<CodesState?>();
    try {
      final result = await billing.redeem(code);
      final creator = result.creator;
      if (creator != null) codes?.applied(creator);
      if (!mounted) return;
      _done(result);
    } on BillingException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = redeemFailureText(l10n, e);
      });
    } catch (e) {
      debugPrint('RedeemCodeDialog: redeem failed ($e)');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = l10n.redeemFailed;
      });
    }
  }

  /// Apply the creator's code whose terms are shown.
  Future<void> _applyCreator() async {
    final preview = _preview;
    if (_busy || preview == null || !preview.canUse) return;
    final l10n = S.of(context)!;
    final codes = context.read<CodesState>();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await codes.redeem(preview.code);
      if (!mounted) return;
      _done(RedeemResult.ofCreator(result));
    } on BillingException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = codeRefusalText(l10n, e.reason);
      });
    }
  }

  /// Close the dialog and say what the code did.
  void _done(RedeemResult result) {
    final text = redeemSuccessText(context, result);
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop(result);
    // The theme's snackbar colors: light text on the bar.
    messenger.showSnackBar(
      SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
      ),
    );
  }

  /// The terms of a creator's code, with Apply when it can be used.
  Widget _termsDialog(BuildContext context, S l10n, CodePreview preview) {
    final error = _error;
    return AlertDialog(
      title: Text(l10n.codeTermsTitle(preview.code)),
      content: SingleChildScrollView(
        child: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CodeTermsView(preview: preview),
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
          onPressed: () {
            if (!_busy) Navigator.of(context).pop();
          },
          style: TextButton.styleFrom(foregroundColor: AppDesign.textSecondary),
          child: Text(l10n.redeemCancel),
        ),
        if (preview.canUse)
          FilledButton(
            key: const Key('redeem-creator-apply'),
            onPressed: _applyCreator,
            style: FilledButton.styleFrom(minimumSize: const Size(88, 48)),
            child: _busy ? const CodeSendingSpinner() : Text(l10n.redeemApply),
          ),
      ],
      actionsPadding: codeDialogActionsPadding,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final preview = _preview;
    if (preview != null) return _termsDialog(context, l10n, preview);
    // Apply waits for a code long enough to send. It is not disabled while
    // the code is sent, nor are the other buttons, because a disabled
    // button loses a TV remote's focus: a tap then is ignored.
    final ready = _length >= _shortestCode;
    return AlertDialog(
      title: Text(
        widget.creatorOnly ? l10n.creatorCodeEnter : l10n.redeemTitle,
      ),
      // The lines and the field under the title scroll, and the buttons
      // stay below them, so a small phone with large text or with the
      // keyboard up keeps Apply in view instead of overflowing. Not
      // AlertDialog.scrollable: that asks the content for its height, which
      // the field's LayoutBuilder cannot give.
      content: SingleChildScrollView(
        // As wide as the dialog may be, in every language, so this dialog
        // and the invite code dialog come up the same width. Shrink wrapped,
        // each took the width of its own longest line.
        child: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.creatorOnly ? l10n.creatorCodeLine : l10n.redeemSubtitle,
                style: AppDesign.textTheme.bodyMedium?.copyWith(
                  color: AppDesign.textSecondary,
                ),
              ),
              const SizedBox(height: AppDesign.space16),
              LayoutBuilder(
                builder: (context, constraints) => ArrowsLeaveField(
                  below: _applyFocus,
                  child: TextField(
                    controller: _controller,
                    autofocus: true,
                    // Read only while the code is sent, not disabled, so the
                    // field keeps focus.
                    readOnly: _busy,
                    autocorrect: false,
                    enableSuggestions: false,
                    // A code is Latin letters and digits, so it is typed left to
                    // right in every language, in the middle of the field. The
                    // label and the error follow the app's language.
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.center,
                    textCapitalization: TextCapitalization.characters,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submit(),
                    inputFormatters: [
                      _codeFormatter,
                      FilteringTextInputFormatter.allow(RegExp(r'[A-Z0-9\- ]')),
                      LengthLimitingTextInputFormatter(_longestCode),
                    ],
                    style: codeFieldStyle,
                    decoration: codeFieldDecoration(
                      context,
                      width: constraints.maxWidth,
                      label: l10n.redeemHint,
                      error: _error,
                      pasteKey: const Key('redeem-paste'),
                      onPaste: _paste,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (!_busy) Navigator.of(context).pop();
          },
          style: TextButton.styleFrom(foregroundColor: AppDesign.textSecondary),
          child: Text(l10n.redeemCancel),
        ),
        FilledButton(
          focusNode: _applyFocus,
          onPressed: ready ? _submit : null,
          style: FilledButton.styleFrom(minimumSize: const Size(88, 48)),
          child: _busy ? const CodeSendingSpinner() : Text(l10n.redeemApply),
        ),
      ],
      actionsPadding: codeDialogActionsPadding,
    );
  }
}

/// Around the action row of the two code dialogs: the same 24 as the
/// content, so the buttons end on the code field's edges. The theme's 20
/// is for the message dialog, whose long button labels need the width.
/// With it, the row here stuck out 4 past the field on each side.
const EdgeInsets codeDialogActionsPadding = EdgeInsets.fromLTRB(24, 0, 24, 24);

/// The space between the letters of a code typed into a code field.
///
/// A code is Latin letters and digits in every language, so it keeps this
/// spacing in Persian, Arabic and Urdu too: AppDesign.ls is for text that
/// may be in a joined script, and a code never is.
const double _codeFieldLetterSpacing = 2;

/// What a code looks like as it is typed into a code field: monospace, so
/// like characters line up, with a little space between them. The same in
/// every language, so the locale and the fonts to fall back on are fixed
/// to Latin ones. Shared by the invite code dialog.
TextStyle get codeFieldStyle => const TextStyle(
  fontFamily: 'monospace',
  fontFamilyFallback: <String>[],
  locale: Locale('en'),
  fontSize: 18,
  fontWeight: FontWeight.w600,
  letterSpacing: _codeFieldLetterSpacing,
  color: AppDesign.textPrimary,
);

/// The share of its size the field draws a floating label at. Material
/// scales the label to three quarters when it moves to the field's edge.
const double _floatingLabelScale = 0.75;

/// A code field's label, in the app's own font and language with no extra
/// spacing. It is drawn at three quarters of this size, so it shows at
/// 13sp, which keeps Persian above its 12.5sp floor.
TextStyle? get codeLabelStyle => AppDesign.textTheme.bodyLarge?.copyWith(
  color: AppDesign.textTertiary,
  fontSize: 13 / _floatingLabelScale,
  letterSpacing: 0,
  // The field's own style is a Latin code's, and the label is built on
  // it, so the label sets its language back to the app's.
  locale: AppDesign.activeLocale,
);

/// How a code field is decorated, in the redeem and the invite dialog.
/// [width] is the field's width.
///
/// The field is centred, so the words that say what goes in it are a label
/// on its top edge rather than a hint inside it: a centred caret drew
/// through the middle of a hint. The Paste button at the end is balanced
/// by an empty space of the same width at the start, so the caret and the
/// code sit in the middle of the whole field, not of the room left of the
/// button. On a narrow phone or with large text the space gives way
/// first: it never takes room that an invite code at its longest needs.
InputDecoration codeFieldDecoration(
  BuildContext context, {
  required double width,
  required String label,
  required String? error,
  required Key pasteKey,
  required VoidCallback onPaste,
}) {
  final paste = S.of(context)!.invitePasteAction;
  final button = _pasteWidth(context, paste);
  // The room the start space may take: what is left of the field after
  // the button, the gaps either side of the code and the code itself. At
  // its least the space is the field's own inner padding, as with no
  // space at all.
  final room = width - button - 2 * _inputGap - _codeInViewWidth(context);
  // The button is never narrower than a touch target, so wider than the
  // inset.
  final start = room.clamp(_fieldInset, button).toDouble();
  return InputDecoration(
    labelText: label,
    labelStyle: codeLabelStyle,
    floatingLabelStyle: codeLabelStyle,
    floatingLabelBehavior: FloatingLabelBehavior.always,
    floatingLabelAlignment: FloatingLabelAlignment.center,
    errorText: error,
    errorMaxLines: 3,
    prefixIcon: SizedBox(width: start),
    prefixIconConstraints: const BoxConstraints(minHeight: 48),
    suffixIcon: TextButton(
      key: pasteKey,
      onPressed: onPaste,
      style: _pasteStyle,
      child: Text(paste),
    ),
  );
}

/// Material's gap between a field's text and the icons either side of it.
const double _inputGap = 4;

/// The theme's inner padding at a field's start, the least the start
/// space takes.
const double _fieldInset = AppDesign.space16;

/// The Paste button's side padding. Fixed, rather than Material's default
/// that shrinks as text grows, so [_pasteWidth] knows the button's width.
const double _pastePadding = 12;

/// The least width of the Paste button, a full touch target.
const double _pasteMinWidth = 48;

ButtonStyle get _pasteStyle => TextButton.styleFrom(
  padding: const EdgeInsets.symmetric(horizontal: _pastePadding, vertical: 8),
  minimumSize: const Size(_pasteMinWidth, 48),
  textStyle: AppDesign.textTheme.labelLarge,
);

/// How wide the Paste button is: its label in the button's text style at
/// the phone's text size, plus its side padding, and no less than a touch
/// target.
double _pasteWidth(BuildContext context, String label) {
  final width =
      _textWidth(context, label, AppDesign.textTheme.labelLarge) +
      2 * _pastePadding;
  return width < _pasteMinWidth ? _pasteMinWidth : width;
}

/// How wide an invite code at its longest is in the field, with the caret
/// after it. Every character of the monospace code is as wide as a zero.
double _codeInViewWidth(BuildContext context) =>
    _textWidth(context, '0' * InviteCode.maxTyped, codeFieldStyle) + _caret;

/// The caret's width, as TextField draws it.
const double _caret = 2;

double _textWidth(BuildContext context, String text, TextStyle? style) {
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

/// The spinner in a code dialog's Apply button while the code is sent:
/// white on the ember fill, the size of the speed test's busy button.
class CodeSendingSpinner extends StatelessWidget {
  const CodeSendingSpinner({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox.square(
    dimension: 18,
    child: CircularProgressIndicator(strokeWidth: 2, color: AppDesign.onBrand),
  );
}
