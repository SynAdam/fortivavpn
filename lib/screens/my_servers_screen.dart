import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/design_system.dart';
import '../core/haptics.dart';
import '../core/page_transitions.dart';
import '../core/return_home.dart';
import '../core/state/app_config_state.dart';
import '../core/state/billing_state.dart';
import '../core/state/connect_flow.dart';
import '../core/state/dedicated_state.dart';
import '../core/state/dial_server.dart';
import '../core/state/referral_state.dart';
import '../core/state/server_state.dart';
import '../core/store_rules.dart';
import '../data/models/billing.dart';
import '../data/models/server.dart';
import '../data/models/server_location.dart';
import '../l10n/generated/app_localizations.dart';
import '../services/connect_trace.dart';
import '../services/vpn_service.dart';
import '../utils/places.dart';
import '../utils/vless_link.dart';
import '../widgets/premium_offers.dart';
import '../widgets/quota_card.dart';
import '../widgets/readable_width.dart';
import '../widgets/remote_refresh_button.dart';
import '../widgets/server_card.dart';
import '../widgets/server_title.dart';
import '../widgets/ui/app_card.dart';
import '../widgets/ui/pressable.dart';
import '../widgets/ui/signal_bars.dart';
import 'premium_screen.dart';
import 'server_list_screen.dart';

/// The servers that belong to this device.
///
/// Distinct from the public lists: these are provisioned for this install
/// alone, one per reachable server, and metered against a rolling 24h
/// allowance. Because they are not shared, they are far less likely to be
/// blocked than a link that has circulated publicly.
///
/// This is the app's server picker, not a reference screen. Choosing one
/// here is what the connect button on the home screen will use, and it
/// takes effect immediately when the tunnel is already up. A pick goes
/// straight back to the home screen.
class MyServersScreen extends StatefulWidget {
  const MyServersScreen({super.key});

  @override
  State<MyServersScreen> createState() => _MyServersScreenState();
}

class _MyServersScreenState extends State<MyServersScreen> {
  /// Space between the blocks of the screen, and between two rows.
  static const double _blockGap = AppDesign.space12;
  static const double _rowGap = AppDesign.space8;

  @override
  void initState() {
    super.initState();
    // Provisioning happens server-side on first call, so this is what
    // actually creates the device's clients. Idempotent thereafter.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<DedicatedState>().refresh();
    });
  }

  Future<void> _copy(Server server) async {
    await Clipboard.setData(ClipboardData(text: server.connectionUri));
    if (!mounted) return;
    _toast(S.of(context)!.linkCopied);
  }

  /// Move this device onto another of its servers.
  ///
  /// A live tunnel is rebuilt on the new server rather than left running
  /// on the old one, because a picker that silently defers until the next
  /// connection is indistinguishable from one that does nothing.
  ///
  /// Any shared server the user had picked is given up here, since this
  /// is the only way back off one.
  ///
  /// The screen then goes back to the home screen (see [returnHome]), and
  /// the toast is shown there.
  void _select(Server server) {
    _use(server, _App.of(context));
    returnHome(context);
  }

  /// A tap on the server that is picked and in use: it is not the pick any
  /// more, and the next tap on Connect starts where the backend's order
  /// does. Nothing else changes, so the screen stays.
  void _unpick(DedicatedState state) {
    AppHaptics.selection();
    state.clearPick();
  }

  /// Ask for the link of [place] and move onto its server. The tile shows
  /// that it is on its way, or that it could not be loaded.
  ///
  /// The tunnel and the selection stay as they are until the link is here.
  /// It can take a while, so the user may have left this screen by then. The
  /// pick still counts, unless they have picked something else.
  Future<void> _pickPlace(ServerLocation place) async {
    final app = _App.of(context);
    final server = await _load(place, app);
    if (server == null) return;
    _use(server, app);
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) {
      returnHome(context);
    }
  }

  /// The server of [place] once its link is here. Null when it did not come,
  /// or when the user picked something else meanwhile.
  ///
  /// The tile says when a link did not come, and asks again on a tap. A
  /// message does both where no tile can: once this screen is closed, and
  /// for a place that is not on the list any more.
  Future<Server?> _load(ServerLocation place, _App app) async {
    final before = app.sharedPick;
    final pick = await app.dedicated.pickLocation(place);
    // A shared link picked meanwhile is the newer pick. One that was given up
    // meanwhile, because a search landed on one of our servers, is none.
    final shared = app.sharedPick;
    final replaced = shared != null && shared != before;
    if (pick.replaced || replaced) return null;
    if (pick.server case final server?) return server;
    if (mounted && app.dedicated.couldNotLoad(place)) return null;
    if (!app.messenger.mounted) return null;
    app.messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(app.l10n.communityLoadFailed),
          duration: const Duration(seconds: 6),
          // A snack bar with an action stays until it is used, unless told
          // otherwise.
          persist: false,
          action: pick.refused
              ? null
              : SnackBarAction(
                  label: app.l10n.myServersRetry,
                  onPressed: () async {
                    final server = await _load(place, app);
                    if (server != null) _use(server, app);
                  },
                ),
        ),
      );
    return null;
  }

  /// Make [server] the pick, and move a live tunnel onto it.
  static void _use(Server server, _App app) {
    app.servers.clearChoice();
    // A pick: its doors go first on later taps too, until a tap lands on
    // another server (DedicatedState.selectedByUser).
    app.dedicated.select(server);
    // A live tunnel, or a connect checklist still running, moves onto the new
    // server through the flow, so the move gets this server's other doors and
    // the fallback the connect button has. See dialServer.
    if (app.vpn.isConnected || app.vpn.isConnecting || app.flow.isBusy) {
      unawaited(_moveOnto(server, app));
    } else {
      _nowUsing(server, app);
    }
  }

  /// Say which server is in use now. The messenger sits under the app's
  /// localizations, so its context names the server in the phone's language
  /// whether or not this screen is still there.
  static void _nowUsing(Server server, _App app) {
    if (!app.messenger.mounted) return;
    _showToast(
      app.messenger,
      app.l10n.myServersMoved(serverTitle(app.messenger.context, server)),
    );
  }

  /// Move onto [picked] through the flow, then name the server that actually
  /// carried the tunnel. The flow lands on another of our servers, or on a
  /// shared link, when none of [picked]'s doors work, so the toast must not
  /// promise the pick when it fell back to a different one.
  ///
  /// This screen has closed by the time the move ends, so the toast goes
  /// through the app's messenger, which sits above every route, and shows on
  /// the home screen. It is left out when the tunnel is neither up nor coming
  /// up: the move failed and the home screen's error bar says why, or the
  /// user stopped it there.
  static Future<void> _moveOnto(Server picked, _App app) async {
    final vpn = app.vpn;
    final servers = app.servers;
    await dialServer(
      picked,
      vpn: vpn,
      flow: app.flow,
      dedicated: app.dedicated,
      servers: servers,
      trigger: TraceTrigger.pick,
    );
    if (!vpn.isConnected && !vpn.isConnecting) return;
    // The backup network carried it when nothing else would. It never
    // moves the selection, so the selection would name the pick. Or a
    // shared link carried it when none of our own doors would, and the
    // selection followed it there.
    final landed = vpn.onPsiphon
        ? Server.psiphon
        : servers.isChosen
        ? servers.selectedServer
        : app.dedicated.selectedServer;
    _nowUsing(landed ?? picked, app);
  }

  /// Whether invites can add no more daily data on this device: the config
  /// has arrived and invites are off, or this device has already earned
  /// the most that invites give (ReferralStatus.maxBonusBytes). Anything
  /// not known counts as no. The invite status is loaded by the invite
  /// screen, so before the user has opened it, invites still count as a
  /// free way to more data, and they come before Premium.
  bool _invitesSpent(BuildContext context) {
    final config = context.watch<AppConfigState?>();
    if (config?.config == null) return false;
    if (!config!.referralsEnabled) return true;
    return context.watch<ReferralState?>()?.dataBonusSpent ?? false;
  }

  void _toast(String message) =>
      _showToast(ScaffoldMessenger.of(context), message);

  static void _showToast(ScaffoldMessengerState messenger, String message) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;

    return Scaffold(
      backgroundColor: AppDesign.canvas,
      appBar: FullWidthBar(
        AppBar(
          title: Text(l10n.myServersTitle),
          centerTitle: true,
          backgroundColor: AppDesign.appBarColor,
          // With Test all's own end padding, the pill ends on the 16dp line
          // the cards and the back arrow sit on, in both directions.
          actionsPadding: const EdgeInsetsDirectional.only(
            end: AppDesign.space8,
          ),
          actions: [
            RemoteRefreshButton(
              onRefresh: () => context.read<DedicatedState>().refresh(),
            ),
            Consumer<DedicatedState>(
              builder: (context, state, _) {
                if (!state.hasServers) return const SizedBox.shrink();
                return TestAllButton(
                  label: l10n.pingAll,
                  busy: state.isPingingAll,
                  busyLabel: l10n.pinging,
                  onTest: () {
                    AppHaptics.light();
                    state.pingAll();
                  },
                );
              },
            ),
          ],
        ),
      ),
      body: Consumer<DedicatedState>(
        builder: (context, state, _) {
          if (state.isLoading && !state.hasServers) {
            return const Center(
              child: CircularProgressIndicator(color: AppDesign.steelLight),
            );
          }

          // The server the home card names, so "In use" is never on ours
          // while a community link or the backup network carries the
          // tunnel (serverInUse). Without the VPN or the shared lists (a
          // test of this screen alone), this device's own selection.
          final servers = context.watch<ServerState?>();
          final selectedId = context.select<VpnService?, String?>(
            (vpn) => vpn == null || servers == null
                ? state.selectedServer?.id
                : serverInUse(vpn, state, servers)?.id,
          );
          // "Get unlimited" shows only when this copy can buy something
          // here (BillingState.canBuy), this device is not Premium and the
          // backend sent an upsell block (BillingState.offersAllowed). With
          // sales on and only the code box offered, or in a copy that
          // cannot buy through Google Play, it stays hidden, because
          // nothing can be bought.
          // Read as optional, so a screen built without payments (an older
          // test, a build that never made the state) simply has no action.
          final billing = context.watch<BillingState?>();
          final upsell = billing?.offersAllowed ?? false;
          VoidCallback? from(PremiumSource source) =>
              upsell ? () => PremiumScreen.open(context, source: source) : null;
          // Premium is the next step once invites can add no more data
          // (_invitesSpent), when the backend turns the card on. The card
          // says the user already has the most free data, which is not
          // true while invites can still add some.
          final nextStep =
              _invitesSpent(context) &&
              (billing?.upsellOn(UpsellSurface.myServersCard) ?? false);
          final locked =
              billing != null && billing.upsellOn(UpsellSurface.lockedServers)
              ? billing.upsell?.lockedServers ?? const <LockedServer>[]
              : const <LockedServer>[];

          return RefreshIndicator(
            onRefresh: state.refresh,
            color: AppDesign.steelLight,
            backgroundColor: AppDesign.surfaceHigh,
            child: ListView(
              padding: AppDesign.clearOfNavBar(
                context,
                const EdgeInsets.all(16),
              ),
              children: [
                const _Explainer(),
                const SizedBox(height: _blockGap),
                if (state.quota != null)
                  QuotaCard(
                    quota: state.quota!,
                    onGetUnlimited: from(PremiumSource.quotaCard),
                  ),
                if (state.quota != null) const SizedBox(height: _blockGap),
                if (nextStep) ...[
                  UpsellShown(
                    surface: UpsellSurface.myServersCard,
                    child: PremiumOfferCard(
                      title: l10n.premiumNextStepTitle,
                      body: l10n.premiumNextStepBody,
                      onGetUnlimited: () {
                        billing!.logUpsell(
                          UpsellSurface.myServersCard,
                          UpsellAction.tapped,
                        );
                        PremiumScreen.open(
                          context,
                          source: PremiumSource.myServersCard,
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: _blockGap),
                ],
                if (state.errorMessage != null) ...[
                  _ErrorBanner(message: state.errorMessage!),
                  const SizedBox(height: _blockGap),
                ],
                if (state.isBlocked)
                  _BlockedNotice(
                    onGetUnlimited: from(PremiumSource.spentNotice),
                  )
                else if (!state.hasServers)
                  _EmptyNotice(onRetry: state.refresh)
                else ...[
                  ...state.shownServers.map(
                    // Keyed on the outer widget, the one the list keys
                    // its children by, so a row that moves keeps its
                    // element and a TV remote's focus.
                    (server) => Padding(
                      key: ValueKey(server.id),
                      padding: const EdgeInsets.only(bottom: _rowGap),
                      child: _ServerTile(
                        server: server,
                        isSelected: server.id == selectedId,
                        latencyMs: state.pingFor(server.id),
                        isPinging: state.isPinging(server.id),
                        isPicked: state.isPicked(server),
                        onSelect: () =>
                            server.id == selectedId && state.isPicked(server)
                            ? _unpick(state)
                            : _select(server),
                        onCopy: () => _copy(server),
                      ),
                    ),
                  ),
                  // Premium locations, locked. Each sits apart from this
                  // device's own servers and carries no address.
                  if (locked.isNotEmpty)
                    UpsellShown(
                      surface: UpsellSurface.lockedServers,
                      child: Column(
                        children: [
                          for (final server in locked)
                            Padding(
                              padding: const EdgeInsets.only(bottom: _rowGap),
                              child: LockedServerTile(server: server),
                            ),
                        ],
                      ),
                    ),
                ],
                // The other places this device may pick. The link of one
                // comes once it is picked (_pickPlace).
                if (!state.isBlocked)
                  for (final place in state.locations)
                    Padding(
                      key: ValueKey('place-${place.serverId}'),
                      padding: const EdgeInsets.only(bottom: _rowGap),
                      child: _LocationTile(
                        place: place,
                        isLoading: state.isAskingFor(place),
                        failed: state.couldNotLoad(place),
                        onSelect: () => unawaited(_pickPlace(place)),
                      ),
                    ),
                // Set apart from the rows above it, so the way out does
                // not read as one more server to pick. Not where the app
                // uses no community links (StoreRules.usesCommunityLinks).
                if (StoreRules.usesCommunityLinks) ...[
                  const SizedBox(height: AppDesign.space16),
                  const _SharedServersLink(),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// What a pick acts on. Read while the screen is there, because a pick that
/// waits for a link can end after the screen has closed.
class _App {
  _App.of(BuildContext context)
    : l10n = S.of(context)!,
      messenger = ScaffoldMessenger.of(context),
      dedicated = context.read<DedicatedState>(),
      servers = context.read<ServerState>(),
      vpn = context.read<VpnService>(),
      flow = context.read<ConnectFlow>();

  final S l10n;
  final ScaffoldMessengerState messenger;
  final DedicatedState dedicated;
  final ServerState servers;
  final VpnService vpn;
  final ConnectFlow flow;

  /// The shared link the user picked by hand, by its id. Null without one.
  String? get sharedPick => servers.isChosen && !servers.chosenByFallback
      ? servers.selectedServer?.id
      : null;
}

/// Says what makes this list different from the public one.
///
/// Without it the screen is just another location picker: the servers are
/// the same protocol in the same cities, and nothing on a tile shows that
/// the credentials behind them were issued to this device alone. It is a
/// calm note rather than a box, because it is read once and the rows below
/// are what the screen is for.
class _Explainer extends StatelessWidget {
  const _Explainer();

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: AppDesign.space4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            // Centers the icon on the first line of text.
            padding: EdgeInsets.only(top: 3),
            child: Icon(
              Icons.info_outline_rounded,
              color: AppDesign.textTertiary,
              size: 14,
            ),
          ),
          const SizedBox(width: AppDesign.space8),
          Expanded(
            child: Text(
              l10n.myServersExplainer,
              style: AppDesign.textTheme.bodySmall?.copyWith(
                color: AppDesign.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// An icon in a tinted disc, at the head of a notice.
class _NoticeMark extends StatelessWidget {
  const _NoticeMark({
    required this.icon,
    required this.color,
    required this.fill,
  });

  final IconData icon;
  final Color color;
  final Color fill;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
      child: Icon(icon, color: color, size: 24),
    );
  }
}

/// The way out to the shared lists.
///
/// The home card opens this screen rather than the shared one as soon as
/// the device has servers of its own, and the Settings entry for the
/// shared list is gone, so without a link here the "Our servers" and
/// "Community" tabs are unreachable for the whole life of the install.
/// They are the fallback when a dedicated server is blocked or the daily
/// allowance is spent, which is exactly when nobody can afford to go
/// looking for them.
///
/// It is drawn as an outlined row on the canvas, not a filled one like the
/// server rows, because a tap here leaves for another list and does not
/// pick a server.
class _SharedServersLink extends StatelessWidget {
  const _SharedServersLink();

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final text = AppDesign.textTheme;
    return Pressable(
      onTap: () => Navigator.push(
        context,
        SlideUpFadeTransition(page: const ServerListScreen()),
      ),
      color: AppDesign.canvas,
      border: const BorderSide(color: AppDesign.outlineVariant),
      // The chevron sits in a 48dp box with 4dp after it, so its center
      // lines up with the Copy link buttons on the rows above.
      padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 4, 12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: const BoxDecoration(
                color: AppDesign.surfaceHigh,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.public_rounded,
                color: AppDesign.steelLight,
                size: 20,
              ),
            ),
            const SizedBox(width: AppDesign.space12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(l10n.sharedServersTitle, style: text.titleMedium),
                  const SizedBox(height: AppDesign.space2),
                  Text(
                    l10n.sharedServersSubtitle,
                    style: text.bodySmall?.copyWith(
                      color: AppDesign.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppDesign.space8),
            const SizedBox(
              width: 48,
              child: Center(
                child: Icon(
                  Icons.chevron_right_rounded,
                  color: AppDesign.textTertiary,
                  size: 20,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One of this device's servers, shown by place rather than by raw URI.
class _ServerTile extends StatelessWidget {
  final Server server;
  final bool isSelected;
  final int? latencyMs;
  final bool isPinging;

  /// Marked with a pin ([DedicatedState.isPicked]).
  final bool isPicked;
  final VoidCallback onSelect;
  final VoidCallback onCopy;

  const _ServerTile({
    required this.server,
    required this.isSelected,
    required this.latencyMs,
    required this.isPinging,
    required this.isPicked,
    required this.onSelect,
    required this.onCopy,
  });

  String get _endpoint => VlessLink.host(server.connectionUri);

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final ms = latencyMs;
    // Protected green on the chosen row only while the tunnel is up. Read
    // as optional, so a screen built without the VPN (a test) keeps the
    // protected look.
    final live = context.select<VpnService?, bool>(
      (vpn) => vpn?.isConnected ?? true,
    );
    // Not on iOS, which never puts this device's link on the clipboard
    // (StoreRules.exportsLinks).
    final copies = StoreRules.exportsLinks;
    return ServerRow(
      flag: server.flagEmoji,
      title: serverTitle(context, server),
      subtitle: _endpoint,
      isSelected: isSelected,
      live: live,
      onTap: onSelect,
      badge: isSelected
          ? InUseBadge(label: l10n.myServersInUse, live: live)
          : null,
      // The Copy link button carries its own space at the end. Without it
      // the row keeps ServerRow's own end space.
      endPadding: copies ? AppDesign.space4 : AppDesign.space12,
      trailing: [
        if (isPicked) ...[
          const Icon(
            Icons.push_pin_rounded,
            color: AppDesign.textSecondary,
            size: 16,
          ),
          const SizedBox(width: AppDesign.space8),
        ],
        if (isPinging)
          const _RowProgress()
        else if (ms != null)
          LatencyChip(ms: ms, timeoutLabel: l10n.timeout),
        if (copies)
          IconButton(
            onPressed: onCopy,
            icon: const Icon(
              Icons.copy_rounded,
              color: AppDesign.textSecondary,
              size: 18,
            ),
            tooltip: l10n.copyLink,
          ),
      ],
    );
  }
}

/// That something a row asked for is on its way, at the row's end.
class _RowProgress extends StatelessWidget {
  const _RowProgress();

  @override
  Widget build(BuildContext context) => const SizedBox.square(
    dimension: 16,
    child: CircularProgressIndicator(
      strokeWidth: 2,
      color: AppDesign.steelLight,
    ),
  );
}

/// A place this device may pick whose link the phone does not have yet. The
/// same row as this device's own servers, with the country where they show
/// their address.
///
/// The tap stays on while the link loads, because a row that takes none
/// loses a TV remote's focus.
class _LocationTile extends StatelessWidget {
  const _LocationTile({
    required this.place,
    required this.isLoading,
    required this.failed,
    required this.onSelect,
  });

  final ServerLocation place;
  final bool isLoading;

  /// The place is the user's pick and its link did not come. A tap asks
  /// again.
  final bool failed;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final language = appLanguage(context);
    final city = PlaceNames.cityIn(place.city, language);
    final country = Server.countryName(place.countryCode, language: language);
    return ServerRow(
      flag: Server.flagFor(place.countryCode),
      title: city,
      // A city that only repeats the country is not said twice.
      subtitle: failed
          ? l10n.communityLoadFailed
          : country == city
          ? null
          : country,
      // Under the name and as long as it needs: beside it, a 360dp phone
      // cut the message in ten languages.
      subtitleLines: failed ? null : 1,
      below: failed
          ? Text(
              l10n.myServersRetry,
              style: AppDesign.textTheme.labelLarge?.copyWith(
                color: AppDesign.steelLight,
              ),
            )
          : null,
      onTap: onSelect,
      trailing: [if (isLoading) const _RowProgress()],
    );
  }
}

class _BlockedNotice extends StatelessWidget {
  /// Opens the Premium screen, or null when it is not offered.
  final VoidCallback? onGetUnlimited;

  const _BlockedNotice({this.onGetUnlimited});

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    final text = AppDesign.textTheme;
    return AppCard(
      child: Column(
        children: [
          const _NoticeMark(
            icon: Icons.hourglass_empty_rounded,
            color: AppDesign.warning,
            fill: AppDesign.warningContainer,
          ),
          const SizedBox(height: AppDesign.space12),
          Text(
            l10n.myServersBlockedTitle,
            textAlign: TextAlign.center,
            style: text.titleSmall?.copyWith(color: AppDesign.textPrimary),
          ),
          const SizedBox(height: AppDesign.space6),
          Text(
            l10n.myServersBlockedWait,
            textAlign: TextAlign.center,
            style: text.bodyMedium,
          ),
          if (onGetUnlimited != null) ...[
            const SizedBox(height: AppDesign.space16),
            FilledButton.icon(
              onPressed: onGetUnlimited,
              icon: const Icon(Icons.all_inclusive_rounded, size: 18),
              label: Text(l10n.premiumGetUnlimited),
            ),
          ],
        ],
      ),
    );
  }
}

class _EmptyNotice extends StatelessWidget {
  final Future<void> Function() onRetry;

  const _EmptyNotice({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final l10n = S.of(context)!;
    return AppCard(
      child: Column(
        children: [
          const _NoticeMark(
            icon: Icons.cloud_off_rounded,
            color: AppDesign.steelMid,
            fill: AppDesign.surfaceHigh,
          ),
          const SizedBox(height: AppDesign.space12),
          Text(
            l10n.myServersEmpty,
            textAlign: TextAlign.center,
            style: AppDesign.textTheme.titleSmall?.copyWith(
              color: AppDesign.textPrimary,
            ),
          ),
          const SizedBox(height: AppDesign.space8),
          TextButton(onPressed: onRetry, child: Text(l10n.myServersRetry)),
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  final String message;

  const _ErrorBanner({required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 16, 12),
      decoration: BoxDecoration(
        color: AppDesign.errorContainer,
        borderRadius: AppDesign.borderRadiusMedium,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: AppDesign.error,
            size: 20,
          ),
          const SizedBox(width: AppDesign.space12),
          Expanded(
            child: Text(
              message,
              style: AppDesign.textTheme.bodyMedium?.copyWith(
                color: AppDesign.onErrorContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
