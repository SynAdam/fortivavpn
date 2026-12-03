import 'dart:async';

import 'package:flutter/material.dart';

import '../core/state/locale_state.dart';
import '../widgets/readable_width.dart';
import 'data_notice_screen.dart';
import 'language_setup_screen.dart';

/// What the first run still has to show on this launch, worked out while
/// the splash is up.
class FirstRunSteps {
  const FirstRunSteps({
    required this.askLanguage,
    required this.showNotice,
    this.suggested = 'en',
  });

  /// Whether to ask for the language: no language was ever chosen.
  final bool askLanguage;

  /// Whether to show what the app collects (DataNotice).
  final bool showNotice;

  /// The language to start the list on, from
  /// [LocaleState.suggestedLanguage]. Only read when [askLanguage].
  final String suggested;

  /// Whether there is anything to show before the home screen.
  bool get any => askLanguage || showNotice;

  /// The steps for this launch. An install that finished its first run
  /// gets none. A new install gets the language list, then what the app
  /// collects. A person who closed the app on the second screen gets it
  /// again.
  ///
  /// The suggested language is looked up only when the list will show,
  /// because that lookup can reach the network.
  static Future<FirstRunSteps> resolve(LocaleState locale) async {
    final askLanguage = !locale.hasChosen;
    final showNotice = await DataNotice.due(firstRun: askLanguage);
    final suggested = askLanguage ? await locale.suggestedLanguage() : 'en';
    return FirstRunSteps(
      askLanguage: askLanguage,
      showNotice: showNotice,
      suggested: suggested,
    );
  }
}

/// What shows once the splash is gone: the first run while it has steps
/// left, then [home]. The home screen, and with it every way to connect,
/// shows only after the first run. An install with no steps left goes
/// straight to [home].
class FirstRunGate extends StatefulWidget {
  const FirstRunGate({
    super.key,
    required this.steps,
    required this.localeState,
    required this.home,
    this.openLink,
  });

  final FirstRunSteps steps;
  final LocaleState localeState;
  final Widget home;

  /// Opens the privacy policy. Tests pass their own.
  final Future<bool> Function(Uri url)? openLink;

  @override
  State<FirstRunGate> createState() => _FirstRunGateState();
}

class _FirstRunGateState extends State<FirstRunGate> {
  late bool _done = !widget.steps.any;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 450),
      child: _done
          ? KeyedSubtree(key: const ValueKey('home'), child: widget.home)
          : FirstRun(
              key: const ValueKey('first-run'),
              steps: widget.steps,
              localeState: widget.localeState,
              openLink: widget.openLink,
              onDone: () {
                if (mounted) setState(() => _done = true);
              },
            ),
    );
  }
}

/// The first run's screens, in order: the language list, then what the app
/// collects. [onDone] is called once both are behind the person.
class FirstRun extends StatefulWidget {
  const FirstRun({
    super.key,
    required this.steps,
    required this.localeState,
    required this.onDone,
    this.openLink,
  });

  final FirstRunSteps steps;
  final LocaleState localeState;
  final VoidCallback onDone;

  /// Opens the privacy policy. Tests pass their own; the app opens it
  /// outside, as Settings does.
  final Future<bool> Function(Uri url)? openLink;

  @override
  State<FirstRun> createState() => _FirstRunState();
}

class _FirstRunState extends State<FirstRun> {
  late bool _language = widget.steps.askLanguage;
  bool _finished = false;

  void _languageDone() {
    if (!mounted) return;
    if (widget.steps.showNotice) {
      setState(() => _language = false);
    } else {
      _finish();
    }
  }

  void _noticeDone() {
    if (_finished) return;
    // Not awaited, so Continue always moves on, even when the preferences
    // cannot be written. The screen then shows once more next launch.
    unawaited(DataNotice.markSeen());
    _finish();
  }

  void _finish() {
    if (_finished) return;
    _finished = true;
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final open = widget.openLink;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 450),
      child: _language
          ? ReadableWidth(
              key: const ValueKey('language'),
              child: LanguageSetupScreen(
                localeState: widget.localeState,
                suggested: widget.steps.suggested,
                onDone: _languageDone,
              ),
            )
          : ReadableWidth(
              key: const ValueKey('data-notice'),
              child: open == null
                  ? DataNoticeScreen(onContinue: _noticeDone)
                  : DataNoticeScreen(onContinue: _noticeDone, openLink: open),
            ),
    );
  }
}
