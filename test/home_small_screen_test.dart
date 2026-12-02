import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/app_config_state.dart';
import 'package:fortiva_vpn/core/state/connect_flow.dart';
import 'package:fortiva_vpn/core/state/dedicated_state.dart';
import 'package:fortiva_vpn/core/state/locale_state.dart';
import 'package:fortiva_vpn/core/state/server_state.dart';
import 'package:fortiva_vpn/core/state/support_state.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/home_screen.dart';
import 'package:fortiva_vpn/services/failure_verdict.dart';
import 'package:fortiva_vpn/services/path_finder.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/widgets/path_checklist.dart';
import 'package:fortiva_vpn/widgets/power_button.dart';
import 'package:fortiva_vpn/widgets/support_button.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/app_theme.dart';
import 'helpers/invite_home.dart';

/// The home screen on a small phone, such as an iPhone SE (375x667 points,
/// a 20 point status bar), at the usual text size and at 135%, while a
/// search runs and after it failed, with the support chat off and on.
///
/// Found 2026-12-02 on that iPhone: the area above the server card scrolled
/// on its own and was too short there, so the checklist ran under the
/// server card after its first line, the error bar covered the status line,
/// and at 135% text the power button too. The same layout is used on small
/// Android phones.
///
/// Now no part is drawn over another, the power button, the status line
/// and the first lines of the checklist are on screen before any scrolling,
/// and every line of text can be scrolled into view, where a tap on it
/// reaches it. Every name and address here is made up.

const _own = Server(
  id: 'dedicated-a',
  name: 'Fortiva FI',
  country: 'Finland',
  city: 'Helsinki',
  connectionUri: 'vless://u@203.0.113.226:443?type=tcp#FI',
  flagEmoji: '',
  isDedicated: true,
  door: 'tcp-reality',
  serverId: 13,
);

final _community1 = Server(
  id: '${Server.communityIdPrefix}1',
  name: 'Community 1',
  country: '',
  city: '',
  connectionUri: 'vless://c@198.51.100.11:443#c',
  flagEmoji: '',
);

final _community2 = Server(
  id: '${Server.communityIdPrefix}2',
  name: 'Community 2',
  country: '',
  city: '',
  connectionUri: 'vless://c@198.51.100.12:443#c',
  flagEmoji: '',
);

/// A tunnel that failed with a diagnosis that says the server was not
/// reached, so the error bar has its sentence, its action and its details.
class _Failed extends FakeVpn {
  _Failed() : super(VpnStatus.error);

  static const _unreached = {
    'control': 'ok',
    'dns': 'ok',
    'tcp': 'timeout',
    'tls': 'skipped',
  };

  @override
  String? get errorMessage => 'Server not working, try another';
  @override
  Map<String, dynamic>? get lastDiagnosis => _unreached;
  @override
  FailureVerdict? get failureVerdict =>
      verdictFor(diag: _unreached, error: 'Server not working');
}

/// A flow held where a test puts it.
class _Held extends ConnectFlow {
  _Held(
    VpnService vpn,
    this.fixed, {
    this.running,
    this.states = const {},
    this.rows = const [],
    this.progress,
  }) : super(vpn: vpn);

  final ConnectStage fixed;
  final RouteKind? running;
  final Map<RouteKind, StageState> states;
  final List<PathCheck> rows;
  final ({int number, int count})? progress;

  @override
  ConnectStage get stage => fixed;
  @override
  bool get isBusy => searchRunning || fixed == ConnectStage.waiting;
  @override
  bool get showStages => searchRunning || fixed == ConnectStage.nothingOpen;
  @override
  bool get showChecklist => rows.isNotEmpty;
  @override
  bool get checksAreThisTry => true;
  @override
  List<PathCheck> get checks => rows;
  @override
  bool? get internet => true;
  @override
  RouteKind? get route => running;
  @override
  StageState stageState(RouteKind kind) => states[kind] ?? StageState.pending;
  @override
  ({int number, int count})? get stageProgress => progress;
  @override
  DateTime? get searchStarted => searchRunning ? DateTime.now() : null;
}

/// The support chat, on.
class _ChatOn extends SupportState {
  _ChatOn() : super(deviceId: () async => 'DEV-1', register: () async {});

  @override
  bool get enabled => true;
  @override
  int get unseenReplies => 0;
}

enum _When { searching, failed }

/// A part of the screen by its private type.
Finder _named(String type) =>
    find.byWidgetPredicate((w) => w.runtimeType.toString() == type);

/// The view everything under the top bar scrolls in.
Finder get _area => find
    .ancestor(
      of: find.byType(PowerButton),
      matching: find.byType(SingleChildScrollView),
    )
    .first;

/// Whether a tap at the middle of [finder] reaches it, so nothing is drawn
/// over that point.
bool _reaches(WidgetTester tester, Finder finder) {
  final target = tester.renderObject(finder);
  final hit = tester.hitTestOnBinding(tester.getCenter(finder));
  for (final entry in hit.path) {
    RenderObject? at = entry.target is RenderObject
        ? entry.target as RenderObject
        : null;
    while (at != null) {
      if (identical(at, target)) return true;
      at = at.parent;
    }
  }
  return false;
}

Future<void> _pump(
  WidgetTester tester, {
  required Size size,
  required double topInset,
  required double scale,
  required VpnService vpn,
  required ConnectFlow flow,
  String locale = 'en',
  bool chat = false,
}) async {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  tester.view.padding = FakeViewPadding(top: topInset * 2);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final config = await inviteConfig();
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<DedicatedState>.value(value: FakeDedicated()),
        ChangeNotifierProvider<ServerState>.value(value: FakeServers()),
        ChangeNotifierProvider<VpnService>.value(value: vpn),
        ChangeNotifierProvider<ConnectFlow>.value(value: flow),
        ChangeNotifierProvider<LocaleState>(create: (_) => LocaleState()),
        ChangeNotifierProvider<AppConfigState>.value(value: config),
        if (chat)
          ChangeNotifierProvider<SupportState>(create: (_) => _ChatOn()),
      ],
      child: MaterialApp(
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        locale: Locale(locale),
        theme: appThemeFor(Locale(locale)),
        home: const HomeScreen(),
      ),
    ),
  );
  await tester.pump();
  // The checklist's rows and the chat button grow in.
  await tester.pump(const Duration(seconds: 1));
}

({VpnService vpn, ConnectFlow flow}) _state(_When when) {
  switch (when) {
    case _When.searching:
      // A tap's search on its second stage: this device's own servers did
      // not connect, and the community servers are being tried.
      final vpn = FakeVpn(VpnStatus.connecting);
      return (
        vpn: vpn,
        flow: _Held(
          vpn,
          ConnectStage.diagnosing,
          running: RouteKind.community,
          states: const {
            RouteKind.own: StageState.failed,
            RouteKind.community: StageState.running,
          },
          rows: [
            PathCheck(_own, state: PathCheckState.blocked),
            PathCheck(_community1, state: PathCheckState.running),
            PathCheck(_community2),
          ],
          progress: (number: 2, count: 2),
        ),
      );
    case _When.failed:
      // The search has ended, nothing connected, and the error bar shows
      // under the checklist.
      final vpn = _Failed();
      return (
        vpn: vpn,
        flow: _Held(
          vpn,
          ConnectStage.nothingOpen,
          states: const {
            RouteKind.own: StageState.failed,
            RouteKind.community: StageState.failed,
          },
          rows: [
            PathCheck(_own, state: PathCheckState.blocked),
            PathCheck(_community1, state: PathCheckState.blocked),
          ],
        ),
      );
  }
}

void main() {
  setUpAll(() => loadShippedFonts(rtl: false));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    mockTunnel([]);
  });
  tearDown(unmockTunnel);

  const se = Size(375, 667);

  for (final locale in ['en', 'de']) {
    for (final scale in [1.0, 1.35]) {
      for (final when in _When.values) {
        for (final chat in [false, true]) {
          final name =
              '[$locale] at ${(scale * 100).round()}% text, ${when.name}'
              '${chat ? ', chat on' : ''}';
          testWidgets('$name: nothing covers anything, and every part can '
              'be scrolled into view', (tester) async {
            final (:vpn, :flow) = _state(when);
            await _pump(
              tester,
              size: se,
              topInset: 20,
              scale: scale,
              vpn: vpn,
              flow: flow,
              locale: locale,
              chat: chat,
            );
            // A RenderFlex overflow is reported as an exception.
            expect(tester.takeException(), isNull);
            final l10n = S.of(tester.element(find.byType(HomeScreen)))!;

            final checklist = find.byType(PathChecklist);
            final errorBar = _named('_ErrorBar');
            expect(checklist, findsOneWidget);
            expect(
              errorBar,
              when == _When.failed ? findsOneWidget : findsNothing,
            );
            final chatButton = find.descendant(
              of: find.byType(ChatbotButton),
              matching: find.byType(GestureDetector),
            );
            expect(chatButton, chat ? findsOneWidget : findsNothing);

            final parts = <String, Finder>{
              'top bar': _named('_TopBar'),
              'power button': find.byType(PowerButton),
              'status line': _named('_StatusLine'),
              'checklist': checklist,
              if (chat) 'chat button': chatButton,
              if (when == _When.failed) 'error bar': errorBar,
              'server card': _named('_ServerCard'),
              'data line': find.byKey(const Key('quota-line')),
              'shortcuts': _named('_Shortcuts'),
            };
            final rects = {
              for (final p in parts.entries) p.key: tester.getRect(p.value),
            };
            // No two parts share any point.
            final names = rects.keys.toList();
            for (var i = 0; i < names.length; i++) {
              for (var j = i + 1; j < names.length; j++) {
                final both = rects[names[i]]!.intersect(rects[names[j]]!);
                expect(
                  both.width <= 0.5 || both.height <= 0.5,
                  isTrue,
                  reason: '${names[i]} and ${names[j]} overlap: $both',
                );
              }
            }

            final area = tester.getRect(_area);
            expect(area.top, rects['top bar']!.bottom);
            expect(area.bottom, se.height);
            bool onScreen(Rect r) =>
                r.top >= area.top - 0.5 && r.bottom <= area.bottom + 0.5;

            // Before any scrolling: the power button, the status line, and
            // the checklist's line and stage names.
            final first = <String, Finder>{
              'power button': parts['power button']!,
              'status line': parts['status line']!,
              if (when == _When.searching)
                'stage line': find.text(l10n.stageProgress(2, 2)),
              for (final kind in [RouteKind.own, RouteKind.community])
                kind.name: find.descendant(
                  of: checklist,
                  matching: find.text(PathChecklist.stageName(l10n, kind)),
                ),
            };
            for (final f in first.entries) {
              expect(f.value, findsOneWidget, reason: f.key);
              final at = tester.getRect(f.value);
              expect(
                onScreen(at),
                isTrue,
                reason: '${f.key} at $at is not on the screen ($area)',
              );
            }
            expect(_reaches(tester, parts['power button']!), isTrue);

            // Every line of text under the top bar, and the chat button,
            // can be scrolled into view, and a tap there reaches it.
            final lines = find.descendant(
              of: _area,
              matching: find.byWidgetPredicate(
                (w) => w is Text || w is RichText,
              ),
            );
            final count = lines.evaluate().length;
            expect(count, greaterThan(10));
            for (var i = 0; i < count; i++) {
              final line = lines.at(i);
              if (tester.getSize(line).isEmpty) continue;
              await tester.ensureVisible(line);
              await tester.pump();
              final at = tester.getRect(line);
              final what = tester.widget(line).toStringShort();
              expect(onScreen(at), isTrue, reason: '$what at $at');
              expect(_reaches(tester, line), isTrue, reason: '$what at $at');
            }
            if (chat) {
              await tester.ensureVisible(chatButton);
              await tester.pump();
              final at = tester.getRect(chatButton);
              expect(onScreen(at), isTrue, reason: 'chat button at $at');
              expect(_reaches(tester, chatButton), isTrue);
            }
            await inviteHomeDone(tester);
          });
        }
      }
    }
  }

  group('where everything fits, nothing scrolls and the server card stays at '
      'the bottom', () {
    Future<void> expectFits(WidgetTester tester, Size size) async {
      expect(tester.takeException(), isNull);
      final scroll = tester.state<ScrollableState>(
        find.descendant(of: _area, matching: find.byType(Scrollable)).first,
      );
      expect(scroll.position.maxScrollExtent, 0);
      // The shortcuts end 16 above the bottom of the screen, as before.
      expect(tester.getRect(_named('_Shortcuts')).bottom, size.height - 16);
      // The power button keeps its room for the glow above it.
      expect(
        tester.getRect(find.byType(PowerButton)).top,
        greaterThanOrEqualTo(tester.getRect(_area).top + 20),
      );
    }

    testWidgets('a small phone with nothing under way', (tester) async {
      final vpn = FakeVpn(VpnStatus.disconnected);
      await _pump(
        tester,
        size: se,
        topInset: 20,
        scale: 1.0,
        vpn: vpn,
        flow: ConnectFlow(vpn: vpn),
      );
      expect(find.byType(PathChecklist), findsNothing);
      await expectFits(tester, se);
      await inviteHomeDone(tester);
    });

    testWidgets('a tall phone during a search', (tester) async {
      const tall = Size(412, 915);
      final (:vpn, :flow) = _state(_When.searching);
      await _pump(
        tester,
        size: tall,
        topInset: 24,
        scale: 1.0,
        vpn: vpn,
        flow: flow,
      );
      expect(find.byType(PathChecklist), findsOneWidget);
      await expectFits(tester, tall);
      await inviteHomeDone(tester);
    });
  });
}
