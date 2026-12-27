import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/design_system.dart';
import '../core/form_factor.dart';
import '../core/state/billing_state.dart';
import '../core/store_rules.dart';
import '../data/models/billing.dart';
import '../l10n/generated/app_localizations.dart';
import '../services/play_billing.dart';
import '../utils/app_date.dart';
import '../utils/number_localizer.dart';
import '../utils/places.dart';
import '../utils/site_links.dart';
import '../widgets/readable_width.dart';
import '../widgets/outside_link.dart';
import '../widgets/redeem_code_dialog.dart';
import '../widgets/remote_refresh_button.dart';
import '../widgets/server_title.dart' show appLanguage;
import 'premium_picker.dart';
import 'premium_terms.dart';

export '../data/models/billing.dart' show PremiumSource;

/// Premium: whether this device has it and until when, its key, and the
/// ways to buy it that the backend allows.
///
/// Reached from the Premium card at the top of Settings
/// (SettingsPremiumCard), the quota card and the spent-allowance notice, as
/// BillingState.tile and offersAllowed allow, from the offers
/// the backend turns on (BillingState.upsellOn), and from the Premium pill
/// of a Premium device. Every price, length, percent and billing period on
/// it comes from the backend or from Google Play: the app names none of
/// its own. What is on sale follows the backend's answer alone, the same
/// in every country.
///
/// The headline follows what the user tapped ([source]): "No daily limit"
/// from anything about the daily limit, "Unlock Helsinki with Premium"
/// from a locked location in Helsinki. Under the plans it says the free
/// plan keeps working without Premium, as Google Play asks.
///
/// On Android, phones and TVs, Google Play's plans are one chip each, in
/// order of length, and one panel under them says what the selected plan
/// costs today, for how long, and what it costs after that. One Buy button
/// pinned under the page buys the selected plan, and the line under it
/// says what Play charges after the first period and that the user can
/// cancel in Google Play, as Google Play's subscriptions policy asks.
/// Restore purchases and the link to manage or cancel the subscription
/// follow, and they stay while sales are off, as long as the backend lets
/// the phone restore. A percent off and a struck-through price show only
/// while the backend's savings switch is on (BillingState.showSavings).
/// The percent is worked out from Play's prices. "Enter a code" is in the
/// app bar, or first under it when it does not fit there.
///
/// The Play parts need a copy that can use Google Play Billing
/// (BillingState.playSupported), which only the copy Google Play signed
/// can. Any other copy, such as the APK posted in the Telegram channel,
/// shows "Enter a code" and one line saying that buying through Google
/// Play needs the Google Play version. No Android copy shows, names or
/// links any other way to pay, as Google Play's payments policy asks.
///
/// The Windows and Mac apps buy on the website (StoreRules.buysOnWebsite,
/// since 2026-12-17) and keep the page they had: under "Enter a code" they
/// show "Buy on the website", which opens the website's Premium page in
/// the app's language, and a line saying that the page gives a key to
/// enter here. They come from our website, not from a store, and show no
/// line about Google Play.
class PremiumScreen extends StatefulWidget {
  const PremiumScreen({
    super.key,
    this.source = PremiumSource.settings,
    this.place,
  });

  /// Where the screen was opened from. A purchase made here carries it.
  final PremiumSource source;

  /// The city of the locked location it was opened from, in English as
  /// the backend sends it, or null. The headline shows it in the app's
  /// language.
  final String? place;

  /// "Enter a code": in the app bar, or the first button under it.
  static const codeButtonKey = Key('premium-enter-code');

  /// "Buy on the website", on the Windows and Mac apps.
  static const websiteButtonKey = Key('premium-buy-on-website');

  /// "Restore purchases".
  static const restoreButtonKey = Key('premium-restore');

  /// "Manage or cancel subscription".
  static const manageButtonKey = Key('premium-manage');

  /// The plan a Google Play subscriber is on, in place of the chips.
  static const currentPlanKey = Key('premium-current-plan');

  /// Open the screen from [source]. Does nothing where this platform may
  /// not sell Premium (StoreRules.sellsPremium). Every way in is hidden
  /// there already, and this keeps a new one from opening it by mistake.
  ///
  /// A TV gets the whole width, for its two columns.
  static Future<void> open(
    BuildContext context, {
    PremiumSource source = PremiumSource.settings,
    String? place,
  }) async {
    if (!StoreRules.sellsPremium) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => FormFactor.isTv
            ? PremiumScreen(source: source, place: place)
            : ReadableWidth(
                child: PremiumScreen(source: source, place: place),
              ),
      ),
    );
  }

  @override
  State<PremiumScreen> createState() => _PremiumScreenState();
}

/// What the Google Play part of the screen shows.
class _Play {
  const _Play({
    this.sell = false,
    this.restore = false,
    this.manage = false,
    this.subscribed = false,
    this.fromPlay = false,
    this.current,
    this.terms = const [],
    this.selected,
    this.loading = false,
    this.unavailable = false,
    this.expected = 0,
    this.longOpening = false,
  });

  /// Whether Google Play sells here and this copy can use it.
  final bool sell;
  final bool restore;
  final bool manage;

  /// Whether Premium is on through Google Play, or the Google account
  /// already subscribes: the current plan in place of the chips. The
  /// chips then hold only the plans the backend offers as a change from
  /// it (BillingState.playChangePlans), and none when it offers none.
  final bool subscribed;

  /// Whether this device's Premium comes from Google Play: the plan it is
  /// on shows as the current plan.
  final bool fromPlay;

  /// The plan this device's Premium comes from, when it is known.
  final Plan? current;

  /// The plans Play prices here, shortest first.
  final List<PremiumTerms> terms;
  final PremiumTerms? selected;

  /// Play's prices are on their way: chips and a panel of their final size.
  final bool loading;

  /// Play priced no plan, or is not there.
  final bool unavailable;

  /// How many plans the backend sent for Play, for the skeleton.
  final int expected;

  /// Whether the plan the page will open on is longer than a month, by
  /// the backend's days: the skeleton keeps room for its price per month.
  final bool longOpening;

  /// Whether the chips, the panel and Buy show.
  bool get picking => selected != null;
}

class _PremiumScreenState extends State<PremiumScreen> {
  /// Restore and Manage in a quiet tone, so the crest's color stays on the
  /// button that buys.
  static final ButtonStyle _quiet = TextButton.styleFrom(
    foregroundColor: AppDesign.textSecondary,
    minimumSize: const Size(64, 48),
  );

  late final BillingState _billing;

  /// The plan the user picked, by code. Until they pick one the screen
  /// shows the backend's choice (premiumOpeningPlan).
  String? _chosen;

  final _chipNodes = <String, FocusNode>{};
  final _buyNode = FocusNode(debugLabel: 'premium-buy');
  final _restoreNode = FocusNode(debugLabel: 'premium-restore');
  final _manageNode = FocusNode(debugLabel: 'premium-manage');
  final _codeNode = FocusNode(debugLabel: 'premium-code');

  /// Whether the TV's focus has been put on the selected chip once.
  bool _tvFocused = false;

  @override
  void initState() {
    super.initState();
    _billing = context.read<BillingState>()..premiumScreenOpened(widget.source);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _billing.refresh();
    });
  }

  @override
  void dispose() {
    _billing.premiumScreenClosed(widget.source);
    for (final node in _chipNodes.values) {
      node.dispose();
    }
    _buyNode.dispose();
    _restoreNode.dispose();
    _manageNode.dispose();
    _codeNode.dispose();
    super.dispose();
  }

  FocusNode _chipNode(String code) =>
      _chipNodes.putIfAbsent(code, () => FocusNode(debugLabel: 'plan $code'));

  String _headline(S l10n) {
    final city = widget.place;
    if (widget.source == PremiumSource.lockedServer && city != null) {
      return l10n.premiumHeadlineLocked(
        PlaceNames.cityIn(city, appLanguage(context)),
      );
    }
    if (widget.source.aboutTheLimit) return l10n.premiumHeadlineLimit;
    return l10n.premiumHeadline;
  }

  _Play _play(BillingState billing) {
    if (!billing.hasLoaded || !billing.playSupported) return const _Play();
    final sell = billing.enabled && billing.rails.googlePlay;
    final restore = sell || billing.rails.playRestore;
    final premium = billing.premium;
    final fromPlay = premium.active && premium.source == 'google_play';
    final manage = restore || premium.source == 'google_play';
    if (!sell) return _Play(restore: restore, manage: manage);
    final plans = billing.playPlans;
    // Play holds one base plan of a product per account. A subscriber
    // manages it in Google Play, and changes plans here only to one the
    // backend offers a price for.
    if (fromPlay || plans.any(billing.playSubscribedTo)) {
      final change = premiumTerms(
        plans: billing.playChangePlans,
        productFor: billing.playProductFor,
        showSavings: billing.showSavings,
      );
      final chosen = change.where((t) => t.plan.code == _chosen).firstOrNull;
      // The backend names the plan of this device's Premium. Only when it
      // names none is the plan guessed from the product the account owns.
      // A plan this phone does not know, such as one off sale whose
      // discount is gone, shows no plan, never another one of its product.
      final current = !fromPlay
          ? null
          : premium.plan == null
          ? plans.where(billing.playSubscribedTo).firstOrNull
          : billing.currentPlayPlan;
      return _Play(
        sell: true,
        restore: restore,
        manage: true,
        subscribed: true,
        fromPlay: fromPlay,
        current: current,
        terms: change,
        selected: chosen ?? premiumOpeningPlan(change),
      );
    }
    final terms = premiumTerms(
      plans: plans,
      productFor: billing.playProductFor,
      showSavings: billing.showSavings,
    );
    final chosen = terms.where((t) => t.plan.code == _chosen).firstOrNull;
    final sold = billing.plans.where((p) => p.google != null).toList();
    final shortest = [...sold]
      ..sort((a, b) => (a.days ?? 0).compareTo(b.days ?? 0));
    final opening =
        sold.where((p) => p.highlight).firstOrNull ?? shortest.firstOrNull;
    return _Play(
      sell: true,
      restore: restore,
      manage: manage,
      terms: terms,
      selected: chosen ?? premiumOpeningPlan(terms),
      loading: terms.isEmpty && billing.playLoading,
      unavailable: terms.isEmpty && !billing.playLoading,
      expected: sold.length,
      longOpening: (opening?.days ?? 0) > 31,
    );
  }

  void _select(BillingState billing, PremiumTerms terms) {
    // The plan being bought stays selected until Play's flow ends.
    if (billing.playBusy) return;
    if (_chosen == terms.plan.code) return;
    setState(() => _chosen = terms.plan.code);
  }

  void _buy(BillingState billing, PremiumTerms terms) {
    // Not disabled while a purchase runs: a disabled button loses a TV
    // remote's focus. BillingState ignores a second purchase anyway.
    if (billing.playBusy) return;
    billing.buyOnPlay(terms.plan);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final billing = context.watch<BillingState>();
    if (StoreRules.buysOnWebsite) return _computerPage(context, l10n, billing);
    final play = _play(billing);
    final tv = FormFactor.isTv;
    if (tv && play.picking) _focusSelectedOnce(play);
    return LayoutBuilder(
      builder: (context, box) {
        final codes =
            billing.hasLoaded && billing.enabled && billing.rails.codes;
        final pill = !tv && codes && _pillFits(context, l10n, box.maxWidth);
        return Scaffold(
          backgroundColor: AppDesign.canvas,
          extendBody: true,
          appBar: AppBar(
            title: Text(
              l10n.premiumTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _titleStyle,
            ),
            centerTitle: false,
            backgroundColor: AppDesign.canvas,
            actions: [
              if (pill)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 12),
                  child: Center(child: _codePill(context, l10n)),
                ),
              RemoteRefreshButton(onRefresh: billing.refresh),
            ],
          ),
          bottomNavigationBar: !tv && (play.picking || play.loading)
              ? _buyBar(context, l10n, billing, play)
              : null,
          body: tv && (play.picking || play.loading)
              ? _tvPage(context, l10n, billing, play, codes: codes)
              : _phonePage(
                  context,
                  l10n,
                  billing,
                  play,
                  codeInBody: codes && !pill,
                  tv: tv,
                ),
        );
      },
    );
  }

  static TextStyle? get _titleStyle => AppDesign.textTheme.titleLarge?.copyWith(
    fontSize: 20,
    fontWeight: FontWeight.w600,
  );

  static TextStyle? get _pillStyle => AppDesign.textTheme.labelMedium?.copyWith(
    fontSize: 13,
    fontWeight: FontWeight.w600,
  );

  /// Whether "Enter a code" fits in the app bar next to the title, with
  /// its words. When it does not, it is a full-width button under the app
  /// bar instead: never a key icon alone.
  bool _pillFits(BuildContext context, S l10n, double width) {
    double measure(String text, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final w = painter.width;
      painter.dispose();
      return w;
    }

    final back = (ModalRoute.of(context)?.impliesAppBarDismissal ?? false)
        ? kToolbarHeight
        : 0.0;
    final icon = MediaQuery.textScalerOf(context).scale(18);
    final pill =
        12 + icon + 8 + measure(l10n.premiumEnterCode, _pillStyle) + 14;
    final title = measure(l10n.premiumTitle, _titleStyle);
    return back + 16 + title + 24 + pill + 12 <= width;
  }

  Widget _codePill(BuildContext context, S l10n) => OutlinedButton.icon(
    key: PremiumScreen.codeButtonKey,
    onPressed: () => showRedeemCodeDialog(context),
    icon: const Icon(Icons.vpn_key_outlined, size: 18),
    label: Text(l10n.premiumEnterCode, maxLines: 1, softWrap: false),
    style: OutlinedButton.styleFrom(
      foregroundColor: AppDesign.textPrimary,
      minimumSize: const Size(0, 36),
      tapTargetSize: MaterialTapTargetSize.padded,
      padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 14, 0),
      shape: const StadiumBorder(),
      side: const BorderSide(color: AppDesign.outline),
      textStyle: _pillStyle,
    ),
  );

  Widget _codeButton(BuildContext context, S l10n, {double height = 52}) =>
      OutlinedButton.icon(
        key: PremiumScreen.codeButtonKey,
        focusNode: _codeNode,
        onPressed: () => showRedeemCodeDialog(context),
        icon: const Icon(Icons.vpn_key_outlined, size: 18),
        label: Text(l10n.premiumEnterCode),
        style: OutlinedButton.styleFrom(minimumSize: Size.fromHeight(height)),
      );

  /// Whether this screen is short or its text large: the hero is one row
  /// and the chips and panel are tighter, so the panel and Buy fit on a
  /// small phone.
  static bool _compact(BuildContext context) {
    final media = MediaQuery.of(context);
    final usable = media.size.height - media.padding.top - media.padding.bottom;
    return usable < 700 || media.textScaler.scale(14) / 14 >= 1.3;
  }

  /// The top of the page: the status of a device with Premium, else the
  /// offer's headline; when Premium ended lately, when it did; and the
  /// key, when there is one.
  List<Widget> _top(
    BuildContext context,
    S l10n,
    BillingState billing,
    _HeroMode mode,
  ) {
    final premium = billing.premium;
    final code = premium.code;
    final endedAt = premium.active ? null : billing.renewal?.endedAt;
    return [
      if (premium.active)
        _StatusCard(premium: premium)
      else ...[
        _PremiumHero(
          title: _headline(l10n),
          body: mode == _HeroMode.compact ? null : l10n.premiumPitch,
          mode: mode,
        ),
        if (endedAt != null) ...[
          SizedBox(height: mode == _HeroMode.legacy ? 20 : 16),
          _StatusCard(premium: premium, endedAt: endedAt),
        ],
      ],
      if (code != null) ...[
        const SizedBox(height: 12),
        PremiumKeyCard(
          code: code,
          devices: premium.devices,
          moveLimit: billing.moveLimit,
          moveWindowDays: billing.moveWindowDays,
        ),
      ],
    ];
  }

  Widget _phonePage(
    BuildContext context,
    S l10n,
    BillingState billing,
    _Play play, {
    required bool codeInBody,
    required bool tv,
  }) {
    final compact = _compact(context);
    final mode = tv
        ? _HeroMode.tv
        : (compact ? _HeroMode.compact : _HeroMode.tall);
    final list = RefreshIndicator(
      onRefresh: billing.refresh,
      color: AppDesign.brandBright,
      backgroundColor: AppDesign.surfaceHigh,
      // Inside the Scaffold, so the padding under the list is the Buy
      // bar's measured height (Scaffold.extendBody).
      child: Builder(
        builder: (context) => ListView(
          padding: AppDesign.clearOfNavBar(
            context,
            EdgeInsets.fromLTRB(16, compact ? 0 : 8, 16, 24),
          ),
          children: [
            // "Enter a code" first, before anything to buy. Until
            // 2026-12-08 it sat under the plans, and most people who had a
            // key never scrolled down to it.
            if (codeInBody) ...[
              _codeButton(context, l10n),
              SizedBox(height: compact ? 12 : 20),
            ],
            ..._top(context, l10n, billing, mode),
            SizedBox(height: compact ? 8 : 22),
            ..._body(context, l10n, billing, play, compact: compact),
          ],
        ),
      ),
    );
    if (!tv) return list;
    // A TV shows the other states in one readable column.
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: ReadableWidth.maxWidth),
        child: list,
      ),
    );
  }

  List<Widget> _body(
    BuildContext context,
    S l10n,
    BillingState billing,
    _Play play, {
    required bool compact,
  }) {
    if (!billing.hasLoaded) {
      // Before the first load has even started, as well as during it.
      if (billing.isLoading || !billing.loadFailed) {
        return const [Center(child: CircularProgressIndicator())];
      }
      return [
        PremiumNote(
          text: l10n.premiumLoadFailed,
          tone: PremiumNoteTone.problem,
        ),
        const SizedBox(height: 8),
        Center(
          child: TextButton(
            onPressed: billing.refresh,
            child: Text(l10n.premiumRetry),
          ),
        ),
      ];
    }
    if (!billing.enabled) {
      // Nothing is on sale, and a copy that can use Google Play may still
      // restore what the Google account already pays for.
      return [
        if (!billing.premium.active) PremiumNote(text: l10n.premiumOff),
        ..._restoreManage(context, l10n, billing, play, flowLine: true),
      ];
    }
    final free = !billing.premium.active;
    return [
      if (play.sell)
        ..._sell(context, l10n, billing, play, compact: compact)
      else if (billing.playSupported)
        ..._restoreManage(context, l10n, billing, play, flowLine: true)
      else if (billing.rails.googlePlay) ...[
        // Google Play sells here, but not in this copy. The line names no
        // other way to pay.
        PremiumNote(text: l10n.premiumNeedsPlayVersion),
        const SizedBox(height: 8),
      ],
      if (free) _freeStays(l10n),
    ];
  }

  /// What Google Play sells on a phone: the chips and the panel (Buy is in
  /// the bar), or what stands in their place.
  List<Widget> _sell(
    BuildContext context,
    S l10n,
    BillingState billing,
    _Play play, {
    required bool compact,
  }) {
    if (play.subscribed) {
      final selected = play.selected;
      return [
        // The Google account may own the subscription while this device's
        // Premium comes from elsewhere: then no plan is this one's.
        if (play.fromPlay) ...[
          _currentPlan(context, l10n, billing, play.current),
          const SizedBox(height: 12),
        ],
        if (selected != null) ...[
          // The plans the backend offers as a change, with Buy in the bar.
          SizedBox(height: compact ? 4 : 8),
          PremiumSectionTitle(text: l10n.premiumChangeTitle),
          _chips(billing, play, compact: compact),
          SizedBox(height: compact ? 8 : 16),
          _panel(context, billing, selected, compact: compact),
          const SizedBox(height: 16),
          PremiumNote(text: l10n.premiumChangeNote),
          const SizedBox(height: 8),
          if (play.terms.any((t) => t.product.renews)) _cancelNote(l10n),
        ] else ...[
          ?_flowLine(l10n, billing.playFlow),
          // After a restart, or once the line above is gone, a change that
          // waits for the renewal still says so.
          if (billing.playChangeWaiting != null &&
              billing.playFlow != PlayFlow.changeLater)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: PremiumNote(
                text: l10n.premiumPlayChangeWaiting,
                tone: PremiumNoteTone.success,
              ),
            ),
          PremiumNote(text: l10n.premiumPlaySubscribed),
          const SizedBox(height: 4),
        ],
        ..._restoreManage(context, l10n, billing, play),
      ];
    }
    if (play.loading) {
      // As the loaded page, so nothing under it moves when prices arrive.
      return [
        _skeleton(billing, play, compact: compact),
        const SizedBox(height: 16),
        _cancelNote(l10n),
        ..._restoreManage(context, l10n, billing, play),
      ];
    }
    final selected = play.selected;
    if (selected == null) {
      return [
        PremiumNote(text: l10n.premiumPlayUnavailable),
        Center(
          child: TextButton(
            onPressed: billing.refresh,
            child: Text(l10n.premiumRetry),
          ),
        ),
        ?_flowLine(l10n, billing.playFlow),
        ..._restoreManage(context, l10n, billing, play),
      ];
    }
    return [
      _chips(billing, play, compact: compact),
      SizedBox(height: compact ? 8 : 16),
      _panel(context, billing, selected, compact: compact),
      const SizedBox(height: 16),
      if (play.terms.any((t) => t.product.renews)) _cancelNote(l10n),
      ..._restoreManage(context, l10n, billing, play),
    ];
  }

  /// Chips and a panel of their final size while Play's prices load.
  Widget _skeleton(
    BillingState billing,
    _Play play, {
    required bool compact,
    bool tv = false,
    bool chips = true,
    bool panel = true,
  }) => PremiumPickerSkeleton(
    count: play.expected,
    compact: compact,
    tv: tv,
    chips: chips,
    panel: panel,
    tabs: billing.showSavings,
    ends: billing.showSavings && billing.campaignEndsAt != null,
    perMonth: play.longOpening,
  );

  Widget _chips(
    BillingState billing,
    _Play play, {
    required bool compact,
    bool tv = false,
  }) => PremiumTermChips(
    terms: play.terms,
    selected: play.selected?.plan.code,
    onSelect: (t) => _select(billing, t),
    focusNodeFor: _chipNode,
    compact: compact,
    tv: tv,
    onToBuy: tv ? _buyNode.requestFocus : null,
  );

  /// The selected plan's panel. It cross-fades when the selection changes,
  /// and changes at once when the system asks for less motion.
  Widget _panel(
    BuildContext context,
    BillingState billing,
    PremiumTerms selected, {
    required bool compact,
    bool tv = false,
  }) {
    final l10n = S.of(context)!;
    final ends = billing.offerEndsAt(selected.plan);
    return AnimatedSwitcher(
      duration: AppMotion.reduced(context)
          ? Duration.zero
          : const Duration(milliseconds: 150),
      layoutBuilder: (current, previous) => Stack(
        alignment: AlignmentDirectional.topStart,
        children: [...previous, ?current],
      ),
      child: PremiumPricePanel(
        key: ValueKey(selected.plan.code),
        terms: selected,
        compact: compact,
        tv: tv,
        endsOn: ends == null
            ? null
            : l10n.premiumOfferEnds(premiumDate(context, ends)),
      ),
    );
  }

  Widget _cancelNote(S l10n) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(4, 0, 4, 8),
    child: Text(
      l10n.premiumPlayCancelNote,
      style: AppDesign.textTheme.bodySmall?.copyWith(
        color: AppDesign.textSecondary,
      ),
    ),
  );

  Widget _freeStays(S l10n) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(4, 12, 4, 0),
    child: Text(
      l10n.premiumFreeStays,
      textAlign: TextAlign.center,
      style: AppDesign.textTheme.bodySmall?.copyWith(
        color: AppDesign.textTertiary,
      ),
    ),
  );

  /// The plan a Google Play subscriber is on: its length and how often it
  /// renews, with no price and nothing to buy.
  Widget _currentPlan(
    BuildContext context,
    S l10n,
    BillingState billing,
    Plan? plan,
  ) {
    final product = plan == null ? null : billing.playProductFor(plan);
    final months = product != null && product.renews
        ? PlayPeriod.parse(product.billingPeriod)?.months
        : null;
    final title = months != null
        ? '${premiumCount(context, months)} ${l10n.premiumTermMonths(months)}'
        : (plan == null
              ? l10n.premiumPlanNoDays
              : premiumPlanTitle(context, plan));
    final billed = product == null ? null : premiumBilledLine(context, product);
    return Container(
      key: PremiumScreen.currentPlanKey,
      padding: const EdgeInsets.all(AppDesign.space16),
      decoration: BoxDecoration(
        color: AppDesign.surfaceLow,
        borderRadius: AppDesign.borderRadiusLarge,
        border: Border.all(color: AppDesign.outline),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.check_circle_rounded,
            color: AppDesign.protected,
            size: 24,
          ),
          const SizedBox(width: AppDesign.space12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppDesign.textTheme.titleMedium),
                if (billed != null) ...[
                  const SizedBox(height: AppDesign.space2),
                  Text(
                    billed,
                    style: AppDesign.textTheme.bodySmall?.copyWith(
                      color: AppDesign.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: AppDesign.space8),
          PremiumBadge(
            text: l10n.premiumCurrentPlan,
            icon: Icons.check_rounded,
          ),
        ],
      ),
    );
  }

  /// Restore purchases and the link to manage or cancel the subscription,
  /// as [play] allows them, and the purchase's state when it is not in the
  /// Buy bar ([flowLine]).
  List<Widget> _restoreManage(
    BuildContext context,
    S l10n,
    BillingState billing,
    _Play play, {
    bool flowLine = false,
  }) {
    if (!play.restore && !play.manage) return const [];
    final restoring = billing.isRestoring;
    return [
      if (flowLine) ...[
        const SizedBox(height: 8),
        ?_flowLine(l10n, billing.playFlow),
      ],
      const SizedBox(height: 4),
      if (play.restore)
        Center(
          // Not disabled while it runs: a disabled button loses a TV
          // remote's focus. A second tap is ignored instead.
          child: TextButton.icon(
            key: PremiumScreen.restoreButtonKey,
            focusNode: _restoreNode,
            onPressed: () {
              if (billing.isRestoring) return;
              _restore(billing);
            },
            icon: restoring
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.restore_rounded, size: 18),
            label: Text(l10n.premiumRestore),
            style: _quiet,
          ),
        ),
      if (play.manage)
        Center(
          child: TextButton.icon(
            key: PremiumScreen.manageButtonKey,
            focusNode: _manageNode,
            onPressed: () => _manage(billing),
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: Text(l10n.premiumManageSubscription),
            style: _quiet,
          ),
        ),
    ];
  }

  /// The one Buy button for the selected plan, or "Loading prices" while
  /// Play's prices are on their way.
  Widget _buyButton(
    BuildContext context,
    S l10n,
    BillingState billing,
    _Play play, {
    double height = 56,
  }) {
    final selected = play.selected;
    final button = selected == null
        ? PremiumBuyButton(
            label: l10n.premiumLoadingPrices,
            busy: true,
            focusNode: _buyNode,
            height: height,
            // Keeps focus, and does nothing until there is a price.
            onPressed: () {},
          )
        : PremiumBuyButton(
            label: premiumBuyLabel(context, selected),
            busy: billing.playBusy,
            focusNode: _buyNode,
            height: height,
            onPressed: () => _buy(billing, selected),
          );
    if (!FormFactor.isTv) return button;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) => _buyKey(context, play, event),
      child: button,
    );
  }

  /// A TV remote on Buy: Up, or the arrow back toward the chips, returns
  /// to the selected chip; Down goes to Restore. A held OK does not buy
  /// again and again.
  KeyEventResult _buyKey(BuildContext context, _Play play, KeyEvent event) {
    final key = event.logicalKey;
    if (event is KeyRepeatEvent && premiumIsActivation(key)) {
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final towardChips = rtl
        ? LogicalKeyboardKey.arrowRight
        : LogicalKeyboardKey.arrowLeft;
    final selected = play.selected;
    if ((key == LogicalKeyboardKey.arrowUp || key == towardChips) &&
        selected != null) {
      _chipNode(selected.plan.code).requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown && play.restore) {
      _restoreNode.requestFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// The line under Buy: the purchase's state while there is one, else
  /// what Play charges after the first period and that the user can
  /// cancel in Google Play.
  Widget? _buyLine(
    BuildContext context,
    S l10n,
    BillingState billing,
    _Play play,
  ) {
    final flow = _flowText(l10n, billing.playFlow);
    if (flow != null) return _BarFlowLine(text: flow.$1, tone: flow.$2);
    final selected = play.selected;
    if (selected == null) return null;
    final line = premiumBarLine(context, selected);
    if (line == null) return null;
    return Text(
      line,
      textAlign: TextAlign.center,
      style: PremiumBuyBar.lineStyle,
    );
  }

  Widget _buyBar(
    BuildContext context,
    S l10n,
    BillingState billing,
    _Play play,
  ) => PremiumBuyBar(
    compact: _compact(context),
    button: _buyButton(context, l10n, billing, play),
    line: _buyLine(context, l10n, billing, play),
    reserve: [for (final t in play.terms) ?premiumBarLine(context, t)],
  );

  /// A TV's page while Play sells: the headline, "Enter a code" and the
  /// chips in the start column; the panel, Buy, Restore and Manage in the
  /// end column. Each column scrolls on its own when a long language makes
  /// it taller than the screen.
  Widget _tvPage(
    BuildContext context,
    S l10n,
    BillingState billing,
    _Play play, {
    required bool codes,
  }) {
    final selected = play.selected;
    final start = <Widget>[
      ..._top(context, l10n, billing, _HeroMode.tv),
      if (play.subscribed && play.fromPlay) ...[
        const SizedBox(height: 16),
        _currentPlan(context, l10n, billing, play.current),
      ],
      if (codes) ...[
        const SizedBox(height: 16),
        _codeButton(context, l10n, height: 48),
      ],
      const SizedBox(height: 20),
      if (play.subscribed && selected != null)
        PremiumSectionTitle(text: l10n.premiumChangeTitle),
      if (selected == null)
        _skeleton(billing, play, compact: true, tv: true, panel: false)
      else
        _chips(billing, play, compact: true, tv: true),
      if (!billing.premium.active) _freeStays(l10n),
    ];
    final end = <Widget>[
      if (selected == null)
        _skeleton(billing, play, compact: true, tv: true, chips: false)
      else
        _panel(context, billing, selected, compact: true, tv: true),
      const SizedBox(height: 12),
      _buyButton(context, l10n, billing, play, height: 52),
      const SizedBox(height: 6),
      // Whole, never cut short: it holds the price after the offer, that
      // the plan renews automatically, and how to cancel.
      ?_buyLine(context, l10n, billing, play),
      const SizedBox(height: 6),
      ..._restoreManage(context, l10n, billing, play),
      const SizedBox(height: 4),
      if (play.subscribed) PremiumNote(text: l10n.premiumChangeNote),
      _cancelNote(l10n),
    ];
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(48, 8, 48, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 392,
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(top: 12, bottom: 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: start,
                ),
              ),
            ),
            const SizedBox(width: 40),
            Expanded(
              flex: 432,
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(top: 12, bottom: 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: end,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// On a TV, focus starts on the selected chip rather than the back
  /// button, once, unless the remote already moved somewhere on the page.
  void _focusSelectedOnce(_Play play) {
    if (_tvFocused) return;
    final selected = play.selected;
    if (selected == null) return;
    _tvFocused = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final now = FocusManager.instance.primaryFocus;
      final ours = {
        ..._chipNodes.values,
        _buyNode,
        _restoreNode,
        _manageNode,
        _codeNode,
      };
      if (ours.contains(now)) return;
      _chipNode(selected.plan.code).requestFocus();
    });
  }

  /// The Windows and Mac page, as it was before the chips: "Enter a
  /// code", "Buy on the website" and the line about the key.
  Widget _computerPage(BuildContext context, S l10n, BillingState billing) {
    return Scaffold(
      backgroundColor: AppDesign.canvas,
      appBar: AppBar(
        title: Text(l10n.premiumTitle),
        backgroundColor: AppDesign.canvas,
        actions: [RemoteRefreshButton(onRefresh: billing.refresh)],
      ),
      body: RefreshIndicator(
        onRefresh: billing.refresh,
        color: AppDesign.brandBright,
        backgroundColor: AppDesign.surfaceHigh,
        child: ListView(
          padding: AppDesign.clearOfNavBar(
            context,
            const EdgeInsets.fromLTRB(16, 8, 16, 24),
          ),
          children: [
            ..._top(context, l10n, billing, _HeroMode.legacy),
            const SizedBox(height: 24),
            ..._computerBody(context, l10n, billing),
          ],
        ),
      ),
    );
  }

  List<Widget> _computerBody(
    BuildContext context,
    S l10n,
    BillingState billing,
  ) {
    if (!billing.hasLoaded) {
      if (billing.isLoading || !billing.loadFailed) {
        return const [Center(child: CircularProgressIndicator())];
      }
      return [
        PremiumNote(
          text: l10n.premiumLoadFailed,
          tone: PremiumNoteTone.problem,
        ),
        const SizedBox(height: 8),
        Center(
          child: TextButton(
            onPressed: billing.refresh,
            child: Text(l10n.premiumRetry),
          ),
        ),
      ];
    }
    if (!billing.enabled) {
      return [if (!billing.premium.active) PremiumNote(text: l10n.premiumOff)];
    }
    return [
      if (billing.rails.codes) ...[
        _codeButton(context, l10n),
        const SizedBox(height: 24),
      ],
      if (billing.buysOnWebsite) ...[
        // The Windows and Mac apps: the website sells a key for this box.
        FilledButton.icon(
          key: PremiumScreen.websiteButtonKey,
          onPressed: () => openOutside(
            premiumPage(appLanguage(context), token: billing.websiteToken),
          ),
          icon: const Icon(Icons.open_in_new_rounded, size: 18),
          label: Text(l10n.premiumBuyOnWebsite),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        ),
        const SizedBox(height: 12),
        PremiumNote(text: l10n.premiumBuyOnWebsiteHint),
        const SizedBox(height: 8),
      ] else if (billing.rails.googlePlay) ...[
        // Google Play sells here, but not in this copy. The line names no
        // other way to pay.
        PremiumNote(text: l10n.premiumNeedsPlayVersion),
        const SizedBox(height: 8),
      ],
      if (!billing.premium.active) _freeStays(l10n),
    ];
  }

  Future<void> _manage(BillingState billing) async {
    final l10n = S.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    var opened = false;
    try {
      opened = await openOutside(billing.playManageUrl);
    } catch (e) {
      debugPrint('Premium: could not open Google Play ($e)');
    }
    if (!opened) showPremiumToast(messenger, l10n.premiumPlayUnavailable);
  }

  /// What the purchase's state says, and in what tone, or null while there
  /// is nothing to say.
  (String, PremiumNoteTone)? _flowText(S l10n, PlayFlow flow) => switch (flow) {
    PlayFlow.idle || PlayFlow.buying => null,
    PlayFlow.pending => (l10n.premiumPlayPending, PremiumNoteTone.waiting),
    PlayFlow.confirming => (
      l10n.premiumPlayConfirming,
      PremiumNoteTone.waiting,
    ),
    PlayFlow.done => (l10n.premiumNowOn, PremiumNoteTone.success),
    PlayFlow.retrying => (l10n.premiumPlayRetrying, PremiumNoteTone.waiting),
    PlayFlow.refused => (l10n.premiumPlayRefused, PremiumNoteTone.problem),
    PlayFlow.notAvailable => (
      l10n.premiumPlayNotAvailable,
      PremiumNoteTone.problem,
    ),
    PlayFlow.failed => (l10n.premiumPlayFailed, PremiumNoteTone.problem),
    PlayFlow.changeLater => (
      l10n.premiumPlayChangeLater,
      PremiumNoteTone.success,
    ),
  };

  /// The purchase's state as a note in the page, for when there is no Buy
  /// bar to carry it.
  Widget? _flowLine(S l10n, PlayFlow flow) {
    final said = _flowText(l10n, flow);
    if (said == null) return null;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: PremiumNote(text: said.$1, tone: said.$2),
    );
  }

  Future<void> _restore(BillingState billing) async {
    final l10n = S.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    final outcome = await billing.restorePlay();
    final text = switch (outcome) {
      RestoreOutcome.restored => l10n.premiumRestoreDone,
      RestoreOutcome.nothing => l10n.premiumRestoreNone,
      RestoreOutcome.unavailable => l10n.premiumPlayUnavailable,
      RestoreOutcome.notAvailable => l10n.premiumNotAvailable,
      RestoreOutcome.devicesFull => l10n.premiumRestoreDevicesFull,
      RestoreOutcome.failed => l10n.premiumRestoreFailed,
    };
    showPremiumToast(messenger, text);
  }
}

/// The purchase's state in the line under Buy: an icon for its tone, so it
/// never relies on color alone, and the words. A screen reader says it
/// when it changes.
class _BarFlowLine extends StatelessWidget {
  const _BarFlowLine({required this.text, required this.tone});

  final String text;
  final PremiumNoteTone tone;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (tone) {
      PremiumNoteTone.neutral => (
        Icons.info_outline_rounded,
        AppDesign.textSecondary,
      ),
      PremiumNoteTone.waiting => (
        Icons.schedule_rounded,
        AppDesign.textSecondary,
      ),
      PremiumNoteTone.success => (
        Icons.check_circle_rounded,
        AppDesign.protected,
      ),
      PremiumNoteTone.problem => (Icons.error_outline_rounded, AppDesign.error),
    };
    return Semantics(
      liveRegion: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              style: AppDesign.textTheme.bodySmall?.copyWith(
                color: tone == PremiumNoteTone.problem
                    ? AppDesign.textPrimary
                    : AppDesign.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// How the hero is laid out.
enum _HeroMode {
  /// The Windows and Mac page, as it was: the mark over the headline.
  legacy,

  /// A phone with room: a larger mark over the headline and the pitch.
  tall,

  /// A short phone or large text: the mark and the headline in one row,
  /// with no pitch.
  compact,

  /// A TV: the mark beside the headline and the pitch.
  tv,
}

/// "30 days of unlimited data", with the plan's own length, or text that
/// names no length when the backend sent none.
String premiumPlanTitle(BuildContext context, Plan plan) {
  final l10n = S.of(context)!;
  final days = plan.days;
  if (days == null) return l10n.premiumPlanNoDays;
  return NumberLocalizer.localize(l10n.premiumPlanDays(days), context);
}

/// A date in the app's language, on the phone's calendar day. Persian
/// shows it on the Jalali calendar (see appDate).
String premiumDate(BuildContext context, DateTime when) =>
    appDate(context, when);

/// A floating message at the bottom of the screen, in the app's style.
/// Its colors come from the theme's snackbar, so the text is light on the
/// bar.
void showPremiumToast(ScaffoldMessengerState messenger, String text) {
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
      ),
    );
}

/// The top of the Premium screen: the shield over a soft glow of the
/// crest's color, the headline, and the line under it. On a short phone
/// the shield and the headline share one row, and on a TV the shield sits
/// beside the headline and the line.
class _PremiumHero extends StatelessWidget {
  const _PremiumHero({
    required this.title,
    this.body,
    this.mode = _HeroMode.legacy,
  });

  final String title;
  final String? body;
  final _HeroMode mode;

  Widget _mark(BuildContext context, double size) {
    final pixels = MediaQuery.devicePixelRatioOf(context);
    return Image.asset(
      'assets/icon/fortiva_mark.png',
      width: size,
      height: size,
      cacheWidth: (size * pixels).round(),
      // The app bar already says where this is.
      excludeFromSemantics: true,
      errorBuilder: (context, error, stack) => SizedBox.square(dimension: size),
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = this.body;
    switch (mode) {
      case _HeroMode.compact:
        // A small mark and title, so the chips, the whole panel and Buy
        // fit on the first screen of a 360 x 640 phone.
        return Row(
          children: [
            _mark(context, 28),
            const SizedBox(width: AppDesign.space12),
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  style: AppDesign.textTheme.titleLarge?.copyWith(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        );
      case _HeroMode.tv:
        return Row(
          children: [
            _mark(context, 56),
            const SizedBox(width: AppDesign.space16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: AppDesign.textTheme.headlineSmall?.copyWith(
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (body != null) ...[
                    const SizedBox(height: AppDesign.space4),
                    Text(
                      body,
                      style: AppDesign.textTheme.bodySmall?.copyWith(
                        fontSize: 13,
                        color: AppDesign.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      case _HeroMode.legacy:
      case _HeroMode.tall:
        final tall = mode == _HeroMode.tall;
        // The glow is wider than the mark's own box and paints past it, so
        // it takes no height of its own.
        final markSize = tall ? 64.0 : 56.0;
        final glowSize = tall ? 110.0 : 96.0;
        return Column(
          children: [
            // Room for the glow above the mark, inside the list.
            const SizedBox(height: AppDesign.space12),
            SizedBox(
              height: markSize,
              width: double.infinity,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  OverflowBox(
                    maxWidth: glowSize,
                    maxHeight: glowSize,
                    child: SizedBox.square(
                      dimension: glowSize,
                      // A static gradient, not a blur: the glow costs one
                      // paint. It fades to the crest's color at no alpha
                      // rather than to transparent black, which would grey
                      // the edge.
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            radius: 0.5,
                            colors: [
                              AppDesign.brand.withValues(alpha: 0.10),
                              AppDesign.brand.withValues(alpha: 0.10),
                              AppDesign.brand.withValues(alpha: 0),
                            ],
                            stops: const [0, 0.55, 1],
                          ),
                        ),
                      ),
                    ),
                  ),
                  _mark(context, markSize),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Semantics(
              header: true,
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: tall
                    ? AppDesign.textTheme.headlineMedium?.copyWith(
                        fontSize: 26,
                        fontWeight: FontWeight.w600,
                      )
                    : AppDesign.textTheme.headlineSmall,
              ),
            ),
            if (body != null) ...[
              const SizedBox(height: AppDesign.space8),
              Text(
                body,
                textAlign: TextAlign.center,
                style: AppDesign.textTheme.bodyMedium?.copyWith(
                  color: AppDesign.textSecondary,
                ),
              ),
            ],
          ],
        );
    }
  }
}

/// Whether this device has Premium, until when, and how it was paid; or,
/// after Premium ended, when it did.
class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.premium, this.endedAt});

  final Premium premium;

  /// When Premium ended, for a device without it now.
  final DateTime? endedAt;

  /// How it was paid. Premium paid outside Google Play reaches the app
  /// only as a key someone typed in, and no copy names a way to pay outside
  /// Play, so all of it says a key. card is a key paid for in toman in the
  /// payment bot (the backend's billing_card.py).
  String? _source(S l10n) => switch (premium.source) {
    'voucher' || 'crypto' || 'stars' || 'card' => l10n.premiumSourceKey,
    'google_play' => l10n.premiumSourceGooglePlay,
    'manual' => l10n.premiumSourceManual,
    'referral' => l10n.premiumSourceInvite,
    'event_gift' => l10n.premiumSourceEvent,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final active = premium.active;
    final until = premium.until;
    final ended = endedAt;
    final String? title;
    final List<String> lines;
    if (active) {
      title = l10n.premiumActiveTitle;
      lines = [
        until == null
            ? l10n.premiumActiveNoDate
            : l10n.premiumActiveUntil(premiumDate(context, until)),
        ?_source(l10n),
        if (premium.autoRenewing == true) l10n.premiumRenews,
        // A Google Play purchase has no key: it is on the buyer's other
        // devices that use the same Google Play, once the app is opened
        // there. The line names Google Play and no account, as every text
        // of the app does (test/no_google_account_test.dart).
        if (premium.source == 'google_play') l10n.premiumPlayOtherDevices,
      ];
    } else {
      title = null;
      lines = [
        if (ended != null) l10n.premiumEndedOn(premiumDate(context, ended)),
      ];
    }
    // Premium on is the protected tone, as the pill on home is. After the
    // end it is the plain card: a fact, not an alarm.
    return Container(
      padding: const EdgeInsets.all(AppDesign.space16),
      decoration: BoxDecoration(
        color: active ? AppDesign.protectedContainer : AppDesign.surfaceLow,
        borderRadius: AppDesign.borderRadiusLarge,
        border: active ? null : Border.all(color: AppDesign.hairline),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            active ? Icons.all_inclusive_rounded : Icons.event_busy_outlined,
            color: active ? AppDesign.protected : AppDesign.textTertiary,
            size: active ? 28 : 22,
          ),
          const SizedBox(width: AppDesign.space12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null) ...[
                  Semantics(
                    header: true,
                    child: Text(title, style: AppDesign.textTheme.titleLarge),
                  ),
                  const SizedBox(height: AppDesign.space4),
                ],
                for (final (i, line) in lines.indexed) ...[
                  if (i > 0) const SizedBox(height: AppDesign.space2),
                  Text(
                    line,
                    style: i == 0
                        ? AppDesign.textTheme.bodyMedium?.copyWith(
                            color: active
                                ? AppDesign.textPrimary
                                : AppDesign.textSecondary,
                          )
                        : AppDesign.textTheme.bodySmall?.copyWith(
                            color: AppDesign.textSecondary,
                          ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The access key with a Copy button, and what it is for.
///
/// The key is shown exactly as the backend sends it, left to right in
/// every language and with Latin digits, because it is typed into another
/// device.
class PremiumKeyCard extends StatelessWidget {
  const PremiumKeyCard({
    super.key,
    required this.code,
    this.devices,
    this.moveLimit,
    this.moveWindowDays,
  });

  final String code;

  /// How many devices the key works on at once, as the backend sends it.
  /// Above 1 the hint says to enter it on each of them; null or 1 keeps
  /// the hint for a key on one device, which moves Premium when entered
  /// elsewhere.
  final int? devices;
  final int? moveLimit;
  final int? moveWindowDays;

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final moves = moveLimit;
    final days = moveWindowDays;
    final seats = devices;
    return Container(
      padding: const EdgeInsets.all(AppDesign.space16),
      decoration: BoxDecoration(
        color: AppDesign.surfaceLow,
        borderRadius: AppDesign.borderRadiusLarge,
        border: Border.all(color: AppDesign.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PremiumSectionTitle(
            text: l10n.premiumYourKey,
            start: 0,
            bottom: AppDesign.space12,
          ),
          PremiumCopyRow(value: code, large: true),
          const SizedBox(height: AppDesign.space12),
          Text(
            seats != null && seats > 1
                ? NumberLocalizer.localize(
                    l10n.premiumKeyHintDevices(seats),
                    context,
                  )
                : l10n.premiumKeyHint,
            style: AppDesign.textTheme.bodySmall?.copyWith(
              color: AppDesign.textSecondary,
            ),
          ),
          // Only a key on one device moves. A key on several devices stays
          // on the devices it was first entered on, so the move limit says
          // nothing about it.
          if (seats == null || seats <= 1) ...[
            const SizedBox(height: AppDesign.space4),
            Text(
              moves == null || days == null
                  ? l10n.premiumKeyMovesNoNumber
                  : NumberLocalizer.localize(
                      l10n.premiumKeyMoves(moves, days),
                      context,
                    ),
              style: AppDesign.textTheme.bodySmall?.copyWith(
                color: AppDesign.textTertiary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A value to type elsewhere, such as a key, on a recessed strip with a
/// Copy button. Always left to right, never with localized digits.
class PremiumCopyRow extends StatelessWidget {
  const PremiumCopyRow({
    super.key,
    required this.value,
    this.copyText,
    this.large = false,
  });

  final String value;

  /// What Copy puts on the clipboard, when it is not [value] itself.
  final String? copyText;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 4, 4),
      decoration: BoxDecoration(
        color: AppDesign.canvasDeep,
        borderRadius: AppDesign.borderRadiusMedium,
      ),
      child: Row(
        children: [
          Expanded(
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: SelectableText(
                value,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: large ? 17 : 14,
                  letterSpacing: AppDesign.ls(large ? 1.5 : 0.3),
                  color: AppDesign.textPrimary,
                  fontWeight: FontWeight.w600,
                  height: 1.3,
                ),
              ),
            ),
          ),
          TextButton.icon(
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              await Clipboard.setData(ClipboardData(text: copyText ?? value));
              showPremiumToast(messenger, l10n.premiumCopied);
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: Text(l10n.premiumCopy),
          ),
        ],
      ),
    );
  }
}

/// A small heading over a group on the Premium screens.
class PremiumSectionTitle extends StatelessWidget {
  const PremiumSectionTitle({
    super.key,
    required this.text,
    this.start = AppDesign.space4,
    this.bottom = AppDesign.space12,
  });

  final String text;

  /// The inset at the start: a little on the canvas, so the title lines up
  /// with the text inside the cards under it, and none inside a card.
  final double start;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsetsDirectional.only(start: start, bottom: bottom),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: AppDesign.textTheme.titleSmall?.copyWith(
            color: AppDesign.textPrimary,
          ),
        ),
      ),
    );
  }
}

/// A short label in place of a button, such as "Current plan".
class PremiumBadge extends StatelessWidget {
  const PremiumBadge({super.key, required this.text, this.icon});

  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(8, 4, 10, 4),
      decoration: const BoxDecoration(
        color: AppDesign.protectedContainer,
        borderRadius: BorderRadius.all(Radius.circular(AppDesign.radiusFull)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: AppDesign.protected),
            const SizedBox(width: AppDesign.space4),
          ],
          Flexible(
            child: Text(
              text,
              style: AppDesign.textTheme.labelMedium?.copyWith(
                color: AppDesign.protected,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// What a [PremiumNote] says about the state it describes.
enum PremiumNoteTone {
  /// A fact to know, such as what this copy cannot do.
  neutral,

  /// Something under way, such as a payment Play is still confirming.
  waiting,

  /// Done, such as Premium turning on.
  success,

  /// Something went wrong.
  problem,
}

/// A line of explanation on a tinted strip, with an icon for its tone so
/// it never relies on color alone.
class PremiumNote extends StatelessWidget {
  const PremiumNote({
    super.key,
    required this.text,
    this.tone = PremiumNoteTone.neutral,
  });

  final String text;
  final PremiumNoteTone tone;

  @override
  Widget build(BuildContext context) {
    final (fill, icon, iconColor) = switch (tone) {
      PremiumNoteTone.neutral => (
        AppDesign.surfaceLow,
        Icons.info_outline_rounded,
        AppDesign.textTertiary,
      ),
      PremiumNoteTone.waiting => (
        AppDesign.surfaceLow,
        Icons.schedule_rounded,
        AppDesign.steelLight,
      ),
      PremiumNoteTone.success => (
        AppDesign.protectedContainer,
        Icons.check_circle_rounded,
        AppDesign.protected,
      ),
      PremiumNoteTone.problem => (
        AppDesign.errorContainer,
        Icons.error_outline_rounded,
        AppDesign.error,
      ),
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 16, 12),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: AppDesign.borderRadiusMedium,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: iconColor),
          const SizedBox(width: AppDesign.space12),
          Expanded(
            child: Text(
              text,
              style: AppDesign.textTheme.bodyMedium?.copyWith(
                color: tone == PremiumNoteTone.problem
                    ? AppDesign.onErrorContainer
                    : AppDesign.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
