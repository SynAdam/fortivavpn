import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/design_system.dart';
import '../core/desktop_core.dart';
import '../core/form_factor.dart';
import '../core/store_rules.dart';
import '../l10n/generated/app_localizations.dart';
import '../utils/site_links.dart';
import '../widgets/outside_link.dart';
import '../widgets/tappable.dart';

/// Whether this install still has to see what the app collects, kept in the
/// app's preferences.
///
/// A new install sees the screen once, after the language list, and never
/// again once Continue was pressed. An install that finished its first run
/// before the screen existed does not see it.
abstract final class DataNotice {
  /// Where the state is kept: [_due] from the first run until Continue,
  /// then [_seen]. Unset on an install whose first run ended before this
  /// screen existed, and on a new install until its first run starts.
  static const String prefKey = 'first_run_data_notice';

  static const String _due = 'due';
  static const String _seen = 'seen';

  /// Whether to show the screen on this launch. [firstRun] says the
  /// language list shows on this launch, which only a new install does.
  ///
  /// The first run marks the screen as due, so a person who closes the app
  /// before Continue sees it again on the next launch. Never throws: when
  /// the preferences cannot be read, the screen shows on a first run and
  /// on no other launch.
  static Future<bool> due({required bool firstRun}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final state = prefs.getString(prefKey);
      if (state == _seen) return false;
      if (state == _due) return true;
      if (!firstRun) return false;
      // Not awaited: the screen shows whether or not this is saved.
      unawaited(
        prefs
            .setString(prefKey, _due)
            .then<void>(
              (_) {},
              onError: (Object e) => debugPrint('DataNotice: not kept ($e)'),
            ),
      );
      return true;
    } catch (e) {
      debugPrint('DataNotice: could not read the preferences ($e)');
      return firstRun;
    }
  }

  /// Keep that Continue was pressed. Never throws.
  static Future<void> markSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, _seen);
    } catch (e) {
      debugPrint('DataNotice: Continue not kept ($e)');
    }
  }

  /// What "Share connection diagnostics" sends on this platform, as the
  /// first-run screen and Settings say it. Android, on phones and TVs,
  /// keeps the text Google Play reads. iOS names no Android, Google Play or
  /// carrier. Windows and macOS send no device model, system version,
  /// carrier, install source or rating asks.
  static String diagnosticsText(S l10n) {
    if (!StoreRules.namesAndroid) return l10n.shareDiagnosticsBodyIos;
    if (DesktopCore.active) return l10n.shareDiagnosticsBodyDesktop;
    return l10n.shareDiagnosticsBody;
  }

  /// What the app always collects on this platform, one line each. Only
  /// Android, on phones and TVs, sells Premium in the app, so only there
  /// does the list name purchases. Windows and macOS take a code, which
  /// the last common line covers, and iOS sells nothing.
  static List<String> collected(S l10n) => [
    l10n.firstRunDataDevice,
    l10n.firstRunDataPlace,
    l10n.firstRunDataUsage,
    l10n.firstRunDataTyped,
    if (StoreRules.sellsPremium && !DesktopCore.active)
      l10n.firstRunDataPurchases,
  ];
}

/// What the app collects, in plain words, with a link to the privacy policy,
/// a line that says continuing agrees to the terms, with a link to them,
/// and one Continue button. Shown once on a new install, right after the
/// language list and before the home screen, on every platform.
///
/// It makes no network call of its own. The privacy policy and the terms
/// open outside the app, as the policy does from Settings.
class DataNoticeScreen extends StatefulWidget {
  const DataNoticeScreen({
    super.key,
    required this.onContinue,
    this.openLink = openOutside,
  });

  /// Called when Continue is pressed.
  final VoidCallback onContinue;

  /// Opens the privacy policy and the terms. Tests pass their own.
  final Future<bool> Function(Uri url) openLink;

  /// Whether this screen showed in this run of the app, with or without
  /// the language list before it. Like LanguageSetupScreen.shownThisRun,
  /// that run is for the first connect, so the home screen keeps the
  /// introduction to the invite tree for a later run.
  static bool get shownThisRun => _shownThisRun;
  static bool _shownThisRun = false;

  @visibleForTesting
  static set shownThisRunForTest(bool value) => _shownThisRun = value;

  @override
  State<DataNoticeScreen> createState() => _DataNoticeScreenState();
}

class _DataNoticeScreenState extends State<DataNoticeScreen> {
  final _scroll = ScrollController();

  /// The text, which a TV remote can focus to scroll it. Only on a TV: a
  /// phone scrolls it by touch, and a computer by its mouse or touchpad.
  final _textFocus = FocusNode(debugLabel: 'data notice text');
  final _policyFocus = FocusNode(debugLabel: 'data notice policy');
  final _termsFocus = FocusNode(debugLabel: 'data notice terms');
  final _continueFocus = FocusNode(debugLabel: 'data notice continue');

  @override
  void initState() {
    super.initState();
    DataNoticeScreen._shownThisRun = true;
    if (FormFactor.isTv) {
      // On a TV the remote starts on the text when there is more of it
      // than fits, so the arrows read it first, and on Continue when all
      // of it is on screen. After the first frame, when the text's height
      // is known.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final more = _scroll.hasClients && _scroll.position.maxScrollExtent > 0;
        (more ? _textFocus : _continueFocus).requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _textFocus.dispose();
    _policyFocus.dispose();
    _termsFocus.dispose();
    _continueFocus.dispose();
    super.dispose();
  }

  /// Up and down scroll the focused text while it can move that way. At
  /// either end the key goes on, and the remote moves to the control there.
  KeyEventResult _scrollByKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final down = key == LogicalKeyboardKey.arrowDown;
    if (!down && key != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    if (!_scroll.hasClients) return KeyEventResult.ignored;
    final position = _scroll.position;
    final step = position.viewportDimension * 0.6;
    final target = (position.pixels + (down ? step : -step)).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target == position.pixels) return KeyEventResult.ignored;
    if (AppMotion.reduced(context)) {
      _scroll.jumpTo(target);
    } else {
      unawaited(
        _scroll.animateTo(
          target,
          duration: AppMotion.fast,
          curve: AppMotion.standard,
        ),
      );
    }
    return KeyEventResult.handled;
  }

  void _openPolicy() {
    final language = Localizations.localeOf(context).languageCode;
    unawaited(widget.openLink(sitePage('/privacy', language)));
  }

  void _openTerms() {
    final language = Localizations.localeOf(context).languageCode;
    unawaited(widget.openLink(sitePage('/terms', language)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final text = AppDesign.textTheme;
    final secondary = text.bodyMedium?.copyWith(color: AppDesign.textSecondary);

    final content = SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(
        AppDesign.space24,
        AppDesign.space32,
        AppDesign.space24,
        AppDesign.space16,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ExcludeSemantics(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: AppDesign.surfaceLow,
                shape: BoxShape.circle,
                border: Border.fromBorderSide(
                  BorderSide(color: AppDesign.hairline),
                ),
              ),
              child: SizedBox.square(
                dimension: 56,
                child: Icon(
                  Icons.privacy_tip_outlined,
                  size: 26,
                  color: AppDesign.steelLight,
                ),
              ),
            ),
          ),
          const SizedBox(height: AppDesign.space16),
          Semantics(
            header: true,
            child: Text(l10n.firstRunDataTitle, style: text.headlineSmall),
          ),
          const SizedBox(height: AppDesign.space12),
          Text(
            l10n.firstRunDataIntro,
            style: text.bodyLarge?.copyWith(color: AppDesign.textSecondary),
          ),
          const SizedBox(height: AppDesign.space8),
          for (final point in DataNotice.collected(l10n)) _Point(point),
          const SizedBox(height: AppDesign.space24),
          Text(l10n.shareDiagnosticsTitle, style: text.titleMedium),
          const SizedBox(height: AppDesign.space4),
          Text(l10n.firstRunDataDiagnosticsOn, style: secondary),
          const SizedBox(height: AppDesign.space8),
          Text(DataNotice.diagnosticsText(l10n), style: secondary),
        ],
      ),
    );

    return Scaffold(
      // The language list's color, which this screen follows.
      backgroundColor: AppDesign.canvas,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            children: [
              Expanded(
                child: Focus(
                  focusNode: _textFocus,
                  canRequestFocus: FormFactor.isTv,
                  skipTraversal: !FormFactor.isTv,
                  onKeyEvent: _scrollByKey,
                  child: content,
                ),
              ),
              // The two links take at most a third of the height. On a
              // small phone with large text they would leave the text no
              // room to be read, so past that they scroll on their own.
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: constraints.maxHeight / 3,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppDesign.space16,
                          AppDesign.space8,
                          AppDesign.space16,
                          0,
                        ),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton.icon(
                            focusNode: _policyFocus,
                            onPressed: _openPolicy,
                            icon: const Icon(
                              Icons.open_in_new_rounded,
                              size: 18,
                            ),
                            label: Text(l10n.privacyPolicy),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppDesign.space16,
                        ),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: _TermsLine(
                            focusNode: _termsFocus,
                            onOpen: _openTerms,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppDesign.space16,
                  AppDesign.space8,
                  AppDesign.space16,
                  AppDesign.space20,
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    focusNode: _continueFocus,
                    onPressed: widget.onContinue,
                    child: Text(l10n.firstRunDataContinue),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Where the linked words go in the terms line, filled once the sentence
/// is built.
const String _slot = '\uE000';

/// The line above Continue: continuing agrees to the terms. The words that
/// name them look like a link, and the whole line opens them, so a finger
/// has a target the size of the line. A TV remote or a keyboard stops on it
/// once, between the privacy policy and Continue, and a screen reader reads
/// it as one link.
class _TermsLine extends StatelessWidget {
  const _TermsLine({required this.focusNode, required this.onOpen});

  final FocusNode focusNode;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    // Each language puts the linked words where its word order needs them.
    final parts = l10n.firstRunDataTerms(_slot).split(_slot);
    return Semantics(
      container: true,
      link: true,
      child: Tappable(
        focusNode: focusNode,
        onTap: onOpen,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            // The words start where the privacy policy's icon does.
            padding: const EdgeInsets.symmetric(
              horizontal: AppDesign.space12,
              vertical: AppDesign.space4,
            ),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: 1,
              child: Text.rich(
                TextSpan(
                  children: [
                    for (var i = 0; i < parts.length; i++) ...[
                      if (i > 0)
                        TextSpan(
                          text: l10n.firstRunDataTermsLink,
                          mouseCursor: SystemMouseCursors.click,
                          // The colour of the privacy policy link above.
                          style: const TextStyle(
                            color: AppDesign.brandBright,
                            decoration: TextDecoration.underline,
                            decorationColor: AppDesign.brandBright,
                          ),
                        ),
                      TextSpan(text: parts[i]),
                    ],
                  ],
                ),
                style: AppDesign.textTheme.bodyMedium?.copyWith(
                  color: AppDesign.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One line of what the app collects, after a dot at the height of its
/// first line.
class _Point extends StatelessWidget {
  const _Point(this.text);

  final String text;

  static const double _dot = 6;

  @override
  Widget build(BuildContext context) {
    final style = AppDesign.textTheme.bodyLarge;
    final line =
        MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 16) *
        (style?.height ?? 1.5);
    return Padding(
      padding: const EdgeInsets.only(top: AppDesign.space6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(top: (line - _dot) / 2),
            child: const ExcludeSemantics(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AppDesign.steelMid,
                  shape: BoxShape.circle,
                ),
                child: SizedBox.square(dimension: _dot),
              ),
            ),
          ),
          const SizedBox(width: AppDesign.space12),
          Expanded(child: Text(text, style: style)),
        ],
      ),
    );
  }
}
