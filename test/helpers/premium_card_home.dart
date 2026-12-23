import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/form_factor.dart';
import 'package:fortiva_vpn/core/state/billing_state.dart';
import 'package:fortiva_vpn/core/state/invite_prompt.dart';
import 'package:fortiva_vpn/core/state/notice_permission_prompt.dart';
import 'package:fortiva_vpn/data/models/billing.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/home_screen.dart';
import 'package:fortiva_vpn/screens/invite_screen.dart';
import 'package:fortiva_vpn/services/notice_channel.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:fortiva_vpn/widgets/corner_button_layout.dart';
import 'package:fortiva_vpn/widgets/gives_way.dart';
import 'package:fortiva_vpn/widgets/message_dialog.dart';
import 'package:fortiva_vpn/widgets/power_button.dart';
import 'package:fortiva_vpn/widgets/premium_offers.dart';
import 'package:fortiva_vpn/widgets/settings_premium_card.dart';
import 'package:fortiva_vpn/widgets/support_button.dart';
import 'package:fortiva_vpn/widgets/update_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'invite_home.dart';

/// The home screen with the Premium card, on a 360x640 phone, with the
/// shipped fonts (the owner, 2026-12-22).
///
/// Everything fits with no scroll: the power button gives the card its
/// room by drawing itself smaller, and nothing else moves out of the way.
/// No two parts overlap, and nothing is cut off. Without the card the
/// screen is as it was: the button is drawn at its full size. The pill at
/// the top start of the bar stays where it was.
///
/// The invite card shows beside the Premium card wherever both fit. Where
/// they do not, the invite card gives way and the Premium card stays (the
/// owner, 2026-12-22): the invite card is not counted and not tried again
/// in that run, so it is still due and shows in a later run where it fits.
///
/// "Have an invite code?" stays under the server card wherever it fits
/// with the Premium card and the shortcuts, and the power button at no
/// less than its least size. Where it does not, as at 360x640 in every
/// language here, it gives way and nothing scrolls. Invite friends opens
/// the invite screen, which has "Have an invite code?" too. It comes back
/// where it fits again.
///
/// A real phone gives the screen less: its status bar and navigation bar
/// take some of it. Where the footer still does not fit, the server card's
/// note gives way next, and then the Premium card's line goes to one line
/// with an ellipsis (the owner, 2026-12-22). Each gives way only where the
/// footer does not fit with it, and in that order. The tests check them at
/// 360x640 and 360x720 with the bars emulator-5612 reports and with the
/// bars of a phone that has three buttons. Nothing changes on a TV.
///
/// The room kept above the power button for its glow is [_glowRoom] at the
/// button's full size and smaller in step with a button drawn smaller, as
/// its glow is (the owner, 2026-12-22). Where the column fits, the top of
/// the glow is in view.
///
/// Where every part has given way and the column still does not fit, the
/// button is drawn smaller again, down to [_lastButton] (the owner,
/// 2026-12-22), and only then. So at 360x640 nothing scrolls and the top
/// of the glow is in view in every language here, with every one of the
/// bars, Russian and Ukrainian with a three-button bar included.
///
/// On a spent day the data card takes the server card's place (the owner,
/// 2026-12-22). It never gives way, and the same grid runs with it: nothing
/// scrolls and the top of the glow is in view on a spent day too.
///
/// The grid runs with the support chat off and on, as it is on phones, so
/// the chatbot button is in the corner over the server card's place. On a
/// spent day the status line can be too wide for the button beside it on a
/// 360 wide phone, as the Russian line is, and the button can push
/// the column up into the glow's room. There the line is drawn a little
/// smaller, never under 85%, and the button moves closer to the side (the
/// owner, 2026-12-22). Other days are laid out as before.

const _plan = Plan(
  code: 'unlimited_30d',
  google: PlayProductRef(productId: 'premium', basePlanId: 'p30'),
);

/// The card offers Premium. Only the code box would be on offer in the
/// top bar, so the key pill shows there with the card and without it.
const premiumCardOffer = BillingInfo(
  enabled: true,
  plans: [_plan],
  rails: Rails(googlePlay: true, codes: true),
  upsell: Upsell(),
);

/// No offer block: no card, and the same key pill.
const premiumCardNone = BillingInfo(
  enabled: true,
  plans: [_plan],
  rails: Rails(googlePlay: true, codes: true),
);

/// The card says Premium is on.
const premiumCardOn = BillingInfo(
  enabled: true,
  premium: Premium(active: true, source: 'google_play', autoRenewing: true),
  plans: [_plan],
  rails: Rails(googlePlay: true),
);

const _screen = Size(360, 640);

/// A phone's system bars: the status bar above the screen, the navigation
/// bar under it, in logical pixels.
typedef _Bars = ({String name, double top, double bottom});

/// No bars, as the older tests here have it.
const _Bars _noBars = (name: 'no bars', top: 0, bottom: 0);

/// What emulator-5612 reports at 720x1280 and density 320: a status bar of
/// 73 pixels and a gesture bar of 48, at 2 pixels to the point.
const _Bars _emulatorBars = (name: 'emulator bars', top: 36.5, bottom: 24);

/// A status bar and a gesture bar of 24 each.
const _Bars _gestureBars = (name: 'gesture bars', top: 24, bottom: 24);

/// A status bar of 24 and a navigation bar with three buttons, 48 tall.
const _Bars _buttonBars = (name: 'button bars', top: 24, bottom: 48);

/// Puts the test's view at [screen] with [bars].
void _phone(WidgetTester tester, Size screen, _Bars bars) {
  tester.view.physicalSize = screen;
  tester.view.devicePixelRatio = 1;
  final padding = FakeViewPadding(top: bars.top, bottom: bars.bottom);
  tester.view.padding = padding;
  tester.view.viewPadding = padding;
  addTearDown(tester.view.reset);
}

/// The full size the power button is drawn at without the card.
const double _fullButton = 220;

/// The smallest the button may be drawn to give the card its room while
/// a part of the footer can still give way.
const double _leastButton = 164;

/// The smallest the button may be drawn once every part has given way
/// (the owner, 2026-12-22).
const double _lastButton = 149;

/// The room kept above the button for its glow, at the button's full
/// size. A button drawn smaller keeps less, in step with its size.
const double _glowRoom = 20;

/// How much smaller the button is drawn for each point a part under it
/// takes: the rest comes from the glow's room, which shrinks with it.
const double _perPoint = _fullButton / (_fullButton + _glowRoom);

Finder _named(String type) =>
    find.byWidgetPredicate((w) => w.runtimeType.toString() == type);

Future<void> _pump(
  WidgetTester tester,
  String locale,
  BillingInfo info,
  VpnStatus status, {
  Size screen = _screen,
  _Bars bars = _noBars,
  BillingState? billing,
  bool spent = false,
  bool chat = false,
  void Function(int frame)? eachFrame,
}) async {
  _phone(tester, screen, bars);
  SharedPreferences.setMockInitialValues({});
  await pumpInviteHome(
    tester,
    vpn: FakeVpn(status),
    config: await inviteConfig(),
    billing: billing ?? FixedBilling(info),
    dedicated: spent ? FakeDedicated(inviteQuota(blocked: true)) : null,
    locale: locale,
    chat: chat,
  );
  await _firstSecond(tester, eachFrame);
  expect(tester.takeException(), isNull);
}

/// The first second after the screen is built. With [eachFrame], frame by
/// frame, and [eachFrame] runs after each one.
Future<void> _firstSecond(
  WidgetTester tester,
  void Function(int frame)? eachFrame,
) async {
  if (eachFrame == null) {
    await tester.pump(const Duration(seconds: 1));
    return;
  }
  eachFrame(0);
  for (var i = 1; i <= 63; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    eachFrame(i);
  }
}

/// "Have an invite code?" under the server card.
final _codeRow = find.byKey(const Key('home-have-code'));

/// Whether the code row is drawn and takes taps. A row that gave way is
/// still built, so the finder alone finds it.
bool _codeRowDrawn(WidgetTester tester) =>
    _codeRow.hitTestable().evaluate().isNotEmpty;

/// The home screen at [screen] after a good day, with the claim window
/// open, so the invite code row is due, and with [billing]. Whether the
/// row is drawn is the layout's to decide. With [eachFrame], the first
/// second goes frame by frame, and [eachFrame] runs after each one.
Future<void> _pumpWithCodeRow(
  WidgetTester tester,
  String locale,
  Size screen,
  BillingState billing,
  VpnStatus status, {
  _Bars bars = _noBars,
  bool spent = false,
  bool chat = false,
  void Function(int frame)? eachFrame,
}) async {
  _phone(tester, screen, bars);
  SharedPreferences.setMockInitialValues({...inviteRecord()});
  await pumpInviteHome(
    tester,
    vpn: FakeVpn(status),
    invite: InvitePrompt(),
    events: keptEvents(),
    device: await registeredDevice(
      inviteDevice(
        claimOpenUntil: DateTime.now().add(const Duration(hours: 5)),
      ),
    ),
    config: await inviteConfig(),
    billing: billing,
    referrals: CountingReferral(answer: shareStatus),
    dedicated: spent ? FakeDedicated(inviteQuota(blocked: true)) : null,
    locale: locale,
    chat: chat,
  );
  await _firstSecond(tester, eachFrame);
  expect(tester.takeException(), isNull);
  expect(_codeRow, findsOneWidget, reason: 'the code row is due');
}

/// Whether the code row is out of the focus order.
bool _codeRowUnfocusable(WidgetTester tester) => tester
    .widgetList<ExcludeFocus>(
      find.ancestor(of: _codeRow, matching: find.byType(ExcludeFocus)),
    )
    .any((w) => w.excluding);

/// The server card's note under the place, as "Run by Fortiva, with
/// credentials for this device alone". A note that gave way is still laid
/// out, so the finder alone finds it, at its full height.
final _note = find.byKey(const Key('server-note'));

/// Whether the server card's note is drawn.
bool _noteDrawn(WidgetTester tester) =>
    _note.hitTestable().evaluate().isNotEmpty;

/// The Premium card's line under its title, at its full length and cut to
/// one line. Both are laid out; the screen draws one of them.
Finder _line({required bool short}) => find.descendant(
  of: find.descendant(
    of: find.byKey(const Key('home-premium-card')),
    matching: find.byType(GivesWay),
  ),
  matching: find.byWidgetPredicate(
    (w) => w is Text && (w.maxLines == 1) == short,
  ),
);

/// Whether the Premium card's line is drawn cut to one line.
bool _lineShort(WidgetTester tester) =>
    _line(short: true).hitTestable().evaluate().isNotEmpty;

/// The parts of the footer give way in their turn, and each only where the
/// footer does not fit with it: the code row first, then the server note,
/// then the Premium card's line goes to one line. With a part back, and the
/// parts after it back too, the power button would be drawn under its
/// least size, counted with the glow's room at the size it is drawn at
/// ([_perPoint]). The no scroll check in [_expectFits] is the other half:
/// each gives way where the footer does not fit without that.
void _expectGivesWayInTurn(
  WidgetTester tester,
  String why, {
  required bool codeRowDue,
}) {
  final drawn = tester.getRect(find.byType(PowerButton)).height;
  final rowAway = codeRowDue && !_codeRowDrawn(tester);
  // A spent home has no note: the data card is in the server card's place.
  final noteThere = _note.evaluate().isNotEmpty;
  final noteAway = noteThere && !_noteDrawn(tester);
  final lineShort = _lineShort(tester);
  final lineSaves = lineShort
      ? (tester.getSize(_line(short: false)).height -
                tester.getSize(_line(short: true)).height) *
            _perPoint
      : 0.0;
  final noteSaves = noteAway ? tester.getSize(_note).height * _perPoint : 0.0;
  if (lineShort) {
    expect(
      _noteDrawn(tester),
      isFalse,
      reason: '$why: the note goes before the line',
    );
    expect(
      drawn - lineSaves,
      lessThan(_leastButton),
      reason: '$why: the line is cut only where it must be',
    );
  }
  if (noteAway) {
    expect(
      _codeRowDrawn(tester),
      isFalse,
      reason: '$why: the code row goes before the note',
    );
    expect(
      drawn - noteSaves - lineSaves,
      lessThan(_leastButton),
      reason: '$why: the note goes only where it must',
    );
  }
  if (rowAway) {
    expect(
      drawn -
          tester.getSize(_named('_HaveCodeRow')).height * _perPoint -
          noteSaves -
          lineSaves,
      lessThan(_leastButton),
      reason: '$why: the code row goes only where it must',
    );
  }
}

/// Nothing scrolls, and top to bottom nothing overlaps: the button, the
/// status line, the server card, the code row when it is drawn, the data
/// line, the Premium card, and Speed test with Invite friends, all wholly
/// on [screen] between its [bars]. The button is no smaller than its least
/// size, or than its last size once every part has given way, and the
/// card's words are all there. The one part that may be cut is the line
/// under the card's title, to one line, and only with an ellipsis.
void _expectFits(
  WidgetTester tester,
  Size screen,
  String why, {
  _Bars bars = _noBars,
}) {
  expect(_scrolls(tester), 0, reason: '$why: the column does not scroll');
  final button = tester.getRect(find.byType(PowerButton));
  expect(button.height, lessThanOrEqualTo(_fullButton + 0.5), reason: why);
  expect(button.height, greaterThanOrEqualTo(_lastButton - 0.5), reason: why);
  if (button.height < _leastButton - 0.5) {
    final gone = '$why: under the least size only once every part gave way';
    expect(_codeRowDrawn(tester), isFalse, reason: gone);
    expect(_noteDrawn(tester), isFalse, reason: gone);
    // A line that is one line already has nothing to give.
    final lineSaves =
        tester.getSize(_line(short: false)).height -
        tester.getSize(_line(short: true)).height;
    expect(_lineShort(tester) || lineSaves <= 0.5, isTrue, reason: gone);
  }
  expectPowerButtonOnScreen(tester, screen, why, line: true);

  final card = find.byKey(const Key('home-premium-card'));
  expect(card, findsOneWidget, reason: why);
  final shortcuts = _named('_Shortcut');
  expect(shortcuts, findsNWidgets(2), reason: '$why: Speed test, Invite');
  final parts = [
    ('button', button),
    ('status', tester.getRect(_named('_StatusLine'))),
    ('server', tester.getRect(_named('_ServerCard'))),
    if (_codeRowDrawn(tester)) ('code row', tester.getRect(_codeRow)),
    if (_dataCard.evaluate().isEmpty)
      ('data', tester.getRect(find.byKey(const Key('quota-line')))),
    ('card', tester.getRect(card)),
    ('shortcuts', tester.getRect(_named('_Shortcuts'))),
  ];
  for (var i = 1; i < parts.length; i++) {
    expect(
      parts[i].$2.top,
      greaterThanOrEqualTo(parts[i - 1].$2.bottom - 0.5),
      reason: '$why: ${parts[i].$1} under ${parts[i - 1].$1}',
    );
  }
  for (final (name, rect) in [
    ...parts,
    for (var i = 0; i < 2; i++)
      ('shortcut $i', tester.getRect(shortcuts.at(i))),
  ]) {
    final where = '$why: $name';
    expect(rect.top, greaterThanOrEqualTo(bars.top - 0.5), reason: where);
    expect(
      rect.bottom,
      lessThanOrEqualTo(screen.height - bars.bottom + 0.5),
      reason: where,
    );
    expect(rect.left, greaterThanOrEqualTo(-0.5), reason: where);
    expect(rect.right, lessThanOrEqualTo(screen.width + 0.5), reason: where);
  }
  final texts = find.descendant(of: card, matching: find.byType(Text));
  var drawnTexts = 0;
  for (final element in texts.evaluate()) {
    final drawn = find
        .byElementPredicate((e) => e == element)
        .hitTestable()
        .evaluate()
        .isNotEmpty;
    if (!drawn) continue;
    drawnTexts++;
    final text = element.widget as Text;
    if (text.maxLines == null) continue;
    final where = '$why: ${text.data}';
    expect(text.maxLines, 1, reason: where);
    expect(text.overflow, TextOverflow.ellipsis, reason: where);
    expect(_line(short: true), findsOneWidget, reason: where);
  }
  // The title and the line, and "Get unlimited" where it is drawn.
  expect(
    drawnTexts,
    greaterThanOrEqualTo(2),
    reason: '$why: the card\'s words',
  );
}

/// The data card in the server card's place on a spent day.
final _dataCard = find.byKey(HomeScreen.dataCardKey);

/// On a spent day the data card is whole and drawn: it never gives way.
/// Its heading, its reset time, its bar and its amount are all there and
/// on [screen] between its [bars], and nothing round it gives way.
void _expectDataCardWhole(
  WidgetTester tester,
  String locale,
  Size screen,
  String why, {
  _Bars bars = _noBars,
}) {
  final l10n = lookupS(Locale(locale));
  expect(_dataCard, findsOneWidget, reason: why);
  expect(
    find.ancestor(of: _dataCard, matching: find.byType(GivesWay)),
    findsNothing,
    reason: '$why: the data card never gives way',
  );
  final card = tester.getRect(_dataCard);
  expect(card.top, greaterThanOrEqualTo(bars.top - 0.5), reason: why);
  expect(
    card.bottom,
    lessThanOrEqualTo(screen.height - bars.bottom + 0.5),
    reason: why,
  );
  expect(
    find.descendant(of: _dataCard, matching: find.text(l10n.quotaLimitReached)),
    findsOneWidget,
    reason: why,
  );
  expect(
    find.descendant(
      of: _dataCard,
      matching: find.byType(LinearProgressIndicator),
    ),
    findsOneWidget,
    reason: why,
  );
  // The heading, the reset time and the amount, each drawn whole.
  final texts = find.descendant(of: _dataCard, matching: find.byType(Text));
  expect(texts, findsNWidgets(3), reason: why);
  for (final element in texts.evaluate()) {
    final text = element.widget as Text;
    final where = '$why: ${text.data}';
    expect(text.maxLines, isNull, reason: where);
    expect(
      find.byElementPredicate((e) => e == element).hitTestable(),
      findsOneWidget,
      reason: where,
    );
  }
}

/// The chatbot button, while the support chat is on.
final _chat = find.byType(ChatbotButton);

/// With [chat], the chatbot button is wholly on [screen] between its
/// [bars], and draws over neither the power button nor the status line.
/// Without it there is none.
///
/// The status line is drawn smaller only on a [spent] day, only with the
/// chatbot button, and never under _StatusLine.leastScale: where it is
/// too wide for the button beside it on a narrow phone, as in Russian at
/// 360 wide, it is drawn smaller to sit beside it, and the button moves
/// closer to the side before the column goes into the glow's room (the
/// owner, 2026-12-22). On other days the home lays out as it always did:
/// the layout is not asked to do either.
void _expectChat(
  WidgetTester tester,
  Size screen,
  String why, {
  required _Bars bars,
  required bool chat,
  required bool spent,
}) {
  final layout = tester.widget<CornerButtonLayout>(
    find.ancestor(
      of: find.byType(PowerButton),
      matching: find.byType(CornerButtonLayout),
    ),
  );
  expect(layout.keepTopRoom, spent, reason: '$why: keeps the glow');
  expect(
    layout.leastScale == null,
    !spent,
    reason: '$why: the column is laid out narrower only on a spent day',
  );
  final status = _named('_StatusLine');
  final shrinks = find.descendant(of: status, matching: find.byType(FittedBox));
  if (!spent) {
    expect(shrinks, findsNothing, reason: '$why: the status line as it was');
  } else {
    expect(shrinks, findsOneWidget, reason: why);
    final words = find.descendant(of: shrinks, matching: find.byType(Text));
    final scale = tester.getSize(shrinks).width / tester.getSize(words).width;
    expect(
      scale,
      greaterThanOrEqualTo(0.85 - 0.001),
      reason: '$why: the status line stays easy to read',
    );
    if (!chat) {
      expect(scale, closeTo(1, 0.001), reason: '$why: no chat, no smaller');
    }
  }
  final fab = find.descendant(
    of: _chat,
    matching: find.byKey(const ValueKey('chatbot-button')),
  );
  if (!chat) {
    expect(fab, findsNothing, reason: '$why: the chat is off');
    return;
  }
  expect(fab, findsOneWidget, reason: '$why: the chatbot button');
  final button = tester.getRect(fab);
  final where = '$why: the chatbot button';
  expect(button.top, greaterThanOrEqualTo(bars.top - 0.5), reason: where);
  expect(
    button.bottom,
    lessThanOrEqualTo(screen.height - bars.bottom + 0.5),
    reason: where,
  );
  expect(button.left, greaterThanOrEqualTo(-0.5), reason: where);
  expect(button.right, lessThanOrEqualTo(screen.width + 0.5), reason: where);
  for (final (name, part) in [
    ('the power button', tester.getRect(find.byType(PowerButton))),
    ('the status line', tester.getRect(status)),
  ]) {
    final both = button.intersect(part);
    expect(
      both.width <= 0.5 || both.height <= 0.5,
      isTrue,
      reason: '$where draws over $name',
    );
  }
}

/// How far the home column scrolls.
double _scrolls(WidgetTester tester) => tester
    .state<ScrollableState>(
      find
          .ancestor(
            of: find.byType(PowerButton),
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position
    .maxScrollExtent;

/// Lets a part that started to glide out or in finish, and the power
/// button take its size after it.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 16));
}

/// The top of the power button's glow is in view, so the view it scrolls
/// in does not cut it. Where the button is drawn smaller to give the
/// Premium card its room, the room kept above it is the glow's room at
/// the size it is drawn at: [_glowRoom] at its full size, and less in step
/// with it.
void _expectGlowInView(WidgetTester tester, String why) {
  final area = tester.getRect(
    find
        .ancestor(
          of: find.byType(PowerButton),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  final button = tester.getRect(find.byType(PowerButton));
  final above = button.top - area.top;
  expect(
    above,
    greaterThanOrEqualTo(PowerButton.haloReach(button.height) - 0.5),
    reason: '$why: the top of the glow',
  );
  final between =
      (button.height > _leastButton + 0.5 &&
          button.height < _fullButton - 0.5) ||
      (button.height > _lastButton + 0.5 && button.height < _leastButton - 0.5);
  if (between) {
    expect(
      above,
      closeTo(_glowRoom * button.height / _fullButton, 0.5),
      reason: '$why: the glow\'s room at the size the button is drawn at',
    );
  }
}

/// How many times the invite card has been counted as shown.
Future<int> _inviteShows() async {
  final saved = (await SharedPreferences.getInstance()).getString(
    InvitePrompt.inviteStateKey,
  );
  return (jsonDecode(saved!) as Map<String, Object?>)['shows']! as int;
}

/// The home screen right after the user stopped a good session, when the
/// invite card is due, with [info]. Whether the invite card is up. With
/// [keepRecord], the invite record is the one the last run left, as in a
/// later run of the app.
Future<bool> _inviteAfterStop(
  WidgetTester tester,
  String locale,
  Size screen,
  BillingInfo info, {
  FakeVpn? vpn,
  bool keepRecord = false,
}) async {
  tester.view.physicalSize = screen;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  if (!keepRecord) SharedPreferences.setMockInitialValues({...inviteRecord()});
  await pumpInviteHome(
    tester,
    vpn: vpn ?? FakeVpn(VpnStatus.connected),
    invite: InvitePrompt(),
    events: keptEvents(),
    device: await registeredDevice(
      inviteDevice(
        rules: const {...inviteRulesJson, 'after_disconnect': true},
        claimOpenUntil: DateTime.now().add(const Duration(hours: 5)),
      ),
    ),
    config: await inviteConfig(),
    billing: FixedBilling(info),
    referrals: CountingReferral(answer: shareStatus),
    locale: locale,
  );
  await tester.pump(const Duration(seconds: 1));
  await tester.tap(find.byType(PowerButton));
  await tester.pump();
  await waitSeconds(tester, 3);
  expect(tester.takeException(), isNull);
  return find.byKey(const Key('invite-card')).evaluate().isNotEmpty;
}

void premiumCardLayoutTests(List<String> locales) {
  late NoticePermissionPrompt originalNotice;

  setUp(() {
    mockTunnel([]);
    UpdateDialog.resetForTest();
    MessageDialog.resetForTest();
    originalNotice = NoticePermissionPrompt.instance;
    // Already allowed, so the question never takes the invite card's turn.
    NoticePermissionPrompt.instance = NoticePermissionPrompt(
      permission: () async => NoticePermission.granted,
      isTv: () => false,
    );
  });
  tearDown(() {
    NoticePermissionPrompt.instance = originalNotice;
    unmockTunnel();
  });

  for (final locale in locales) {
    // 360x760 is between the heights where both cards fit and where even
    // the invite card alone does not; 412x915 has room for both.
    for (final screen in [const Size(360, 760), const Size(412, 915)]) {
      final tall = screen.height > 800;
      testWidgets('[$locale ${screen.width.toInt()}x${screen.height.toInt()}] '
          'the invite card shows beside the Premium card where both fit, '
          'and gives way where they do not', (tester) async {
        final without = await _inviteAfterStop(
          tester,
          locale,
          screen,
          const BillingInfo(enabled: false),
        );
        await inviteHomeDone(tester);

        final up = await _inviteAfterStop(
          tester,
          locale,
          screen,
          premiumCardOffer,
        );
        // The Premium card always stays.
        final premium = find.byKey(const Key('home-premium-card'));
        expect(premium, findsOneWidget);
        if (tall) expect(up, isTrue, reason: 'room for both');
        if (!tall && locale == 'en') {
          expect(without, isTrue, reason: 'room for the invite card alone');
          expect(up, isFalse, reason: 'no room for both');
        }
        if (up) {
          expect(without, isTrue);
          expectPowerButtonOnScreen(
            tester,
            screen,
            'invite card up',
            line: true,
          );
          expect(
            tester.getRect(premium).top,
            greaterThanOrEqualTo(
              tester.getRect(find.byKey(const Key('invite-card'))).bottom - 0.5,
            ),
          );
        } else {
          // Not counted, so it is still due.
          expect(await _inviteShows(), 0);
          expectPowerButtonOnScreen(tester, screen, 'gave way', line: true);
        }

        // The invite card goes when the user taps connect, and the Premium
        // card stays in its place.
        await tester.tap(find.byType(PowerButton));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.byKey(const Key('invite-card')), findsNothing);
        expect(premium, findsOneWidget);
        expect(tester.takeException(), isNull);
        await inviteHomeDone(tester);
      });
    }
  }

  // In English, where 360x760 has room for the invite card alone and not
  // beside the Premium card.
  if (locales.contains('en')) {
    testWidgets('[en] after a run where the invite card gave way, it is '
        'still due, and shows in a later run where it fits', (tester) async {
      final first = await _inviteAfterStop(
        tester,
        'en',
        const Size(360, 760),
        premiumCardOffer,
      );
      expect(first, isFalse, reason: 'no room for both');
      expect(find.byKey(const Key('home-premium-card')), findsOneWidget);
      expect(await _inviteShows(), 0);
      await inviteHomeDone(tester);

      final later = await _inviteAfterStop(
        tester,
        'en',
        const Size(412, 915),
        premiumCardOffer,
        keepRecord: true,
      );
      expect(later, isTrue, reason: 'still due, and room for both');
      expect(find.byKey(const Key('home-premium-card')), findsOneWidget);
      expect(await _inviteShows(), 1);
      await inviteHomeDone(tester);
    });

    testWidgets('[en] in a run where the invite card gave way, it is not '
        'tried again', (tester) async {
      final vpn = FakeVpn(VpnStatus.connected);
      final first = await _inviteAfterStop(
        tester,
        'en',
        const Size(360, 760),
        premiumCardOffer,
        vpn: vpn,
      );
      expect(first, isFalse, reason: 'no room for both');
      // The same run on a screen with room for both, after another good
      // session the user ends with the power button.
      tester.view.physicalSize = const Size(412, 915);
      vpn.become(VpnStatus.connected);
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byType(PowerButton));
      await tester.pump();
      await waitSeconds(tester, 3);
      expect(tester.takeException(), isNull);
      expect(vpn.status, VpnStatus.disconnected);
      expect(find.byKey(const Key('invite-card')), findsNothing);
      expect(find.byKey(const Key('home-premium-card')), findsOneWidget);
      expect(await _inviteShows(), 0);
      await inviteHomeDone(tester);
    });
  }

  for (final locale in locales) {
    for (final status in [VpnStatus.disconnected, VpnStatus.connected]) {
      final tunnel = status.name;
      testWidgets('[$locale $tunnel] without the card the power button keeps '
          'its full size', (tester) async {
        await _pump(tester, locale, premiumCardNone, status);
        expect(find.byType(SettingsPremiumCard), findsNothing);
        expect(
          tester.getSize(find.byType(PowerButton)).height,
          closeTo(_fullButton, 0.5),
        );
        await inviteHomeDone(tester);
      });

      for (final (state, info) in [
        ('the offer', premiumCardOffer),
        ('Premium is on', premiumCardOn),
      ]) {
        testWidgets('[$locale $tunnel] $state fits 360x640 with no scroll', (
          tester,
        ) async {
          final l10n = lookupS(Locale(locale));
          await _pump(tester, locale, info, status);
          final card = find.byKey(const Key('home-premium-card'));
          expect(card, findsOneWidget);
          expect(
            find.descendant(
              of: card,
              matching: find.text(
                info.premium.active
                    ? l10n.premiumTileActive
                    : l10n.premiumTitle,
              ),
            ),
            findsOneWidget,
          );
          // The button gives the card its room, and no more than it may,
          // and nothing scrolls, overlaps or is cut.
          _expectFits(tester, _screen, state);
          await inviteHomeDone(tester);
        });
      }

      testWidgets('[$locale $tunnel] the top bar pill stays where it was', (
        tester,
      ) async {
        await _pump(tester, locale, premiumCardNone, status);
        final pill = find.byKey(PremiumTopChip.keyPillKey);
        expect(pill, findsOneWidget);
        final without = tester.getRect(pill);
        await inviteHomeDone(tester);

        await _pump(tester, locale, premiumCardOffer, status);
        expect(find.byType(SettingsPremiumCard), findsOneWidget);
        expect(tester.getRect(pill), without);
        await inviteHomeDone(tester);
      });
    }
  }

  testWidgets('[${locales.first}] where the code row gave way, Invite friends '
      'still leads to the code box', (tester) async {
    final locale = locales.first;
    final l10n = lookupS(Locale(locale));
    await _pumpWithCodeRow(
      tester,
      locale,
      _screen,
      FixedBilling(premiumCardOffer),
      VpnStatus.disconnected,
    );
    expect(_codeRowDrawn(tester), isFalse, reason: 'the row gave way');
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.tap(
      find.descendant(
        of: _named('_Shortcuts'),
        matching: find.text(l10n.inviteTitle),
      ),
    );
    await settle();
    final invite = find.byType(InviteScreen);
    expect(invite, findsOneWidget);
    final tile = find.descendant(
      of: invite,
      matching: find.text(l10n.inviteHaveCodeTitle),
    );
    await tester.scrollUntilVisible(
      tile,
      200,
      scrollable: find
          .descendant(of: invite, matching: find.byType(Scrollable))
          .first,
    );
    await tester.tap(tile);
    await settle();
    expect(find.byKey(const Key('invite-code-field')), findsOneWidget);
    await inviteHomeDone(tester);
  });

  for (final locale in locales) {
    for (final status in [VpnStatus.disconnected, VpnStatus.connected]) {
      testWidgets('[$locale ${status.name}] with the invite code row due, the '
          'offer fits 360x640 with no scroll', (tester) async {
        await _pumpWithCodeRow(
          tester,
          locale,
          _screen,
          FixedBilling(premiumCardOffer),
          status,
        );
        _expectFits(tester, _screen, 'code row due');
        // With the row, the power button would have to be drawn under its
        // least size here, in every one of these languages.
        expect(_codeRowDrawn(tester), isFalse, reason: 'the row gave way');
        await inviteHomeDone(tester);
      });
    }

    testWidgets('[$locale] the invite code row comes back where it fits', (
      tester,
    ) async {
      await _pumpWithCodeRow(
        tester,
        locale,
        _screen,
        FixedBilling(premiumCardOffer),
        VpnStatus.connected,
      );
      final semantics = tester.ensureSemantics();
      await tester.pump();
      final title = lookupS(Locale(locale)).inviteHaveCodeTitle;
      // What a screen reader goes through.
      bool read() => tester.semantics.simulatedAccessibilityTraversal().any(
        (node) => node.label.contains(title),
      );
      _expectFits(tester, _screen, '360x640');
      // A row that gave way takes no taps, and a screen reader and the
      // focus order skip it.
      expect(_codeRowDrawn(tester), isFalse);
      expect(read(), isFalse);
      expect(_codeRowUnfocusable(tester), isTrue);

      const tall = Size(412, 915);
      tester.view.physicalSize = tall;
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(_codeRowDrawn(tester), isTrue, reason: 'room for it at 412x915');
      expect(read(), isTrue);
      expect(_codeRowUnfocusable(tester), isFalse);
      _expectFits(tester, tall, '412x915');

      tester.view.physicalSize = _screen;
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      _expectFits(tester, _screen, 'back at 360x640');
      expect(_codeRowDrawn(tester), isFalse);
      expect(read(), isFalse);
      expect(_codeRowUnfocusable(tester), isTrue);
      semantics.dispose();
      await inviteHomeDone(tester);
    });

    testWidgets('[$locale] a code row that does not fit is never drawn, not '
        'even for one frame', (tester) async {
      // The row comes once the saved record has loaded, after the first
      // frame, as in the app.
      await _pumpWithCodeRow(
        tester,
        locale,
        _screen,
        FixedBilling(premiumCardOffer),
        VpnStatus.disconnected,
        eachFrame: (frame) {
          expect(_codeRowDrawn(tester), isFalse, reason: 'frame $frame');
          expect(_scrolls(tester), 0, reason: 'frame $frame');
        },
      );
      _expectFits(tester, _screen, 'after a second');
      await inviteHomeDone(tester);
    });

    testWidgets('[$locale] the invite code row shrinks out as a late Premium '
        'card grows in', (tester) async {
      // The payments answer comes some seconds after the screen is built.
      final billing = FixedBilling(premiumCardNone);
      await _pumpWithCodeRow(
        tester,
        locale,
        _screen,
        billing,
        VpnStatus.connected,
      );
      // Without the card the screen is as it was, the row included.
      expect(find.byKey(const Key('home-premium-card')), findsNothing);
      expect(_codeRowDrawn(tester), isTrue);
      expect(_scrolls(tester), 0);

      billing.adoptForTest(premiumCardOffer);
      final server = _named('_ServerCard');
      var at = tester.getRect(server).top;
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final now = tester.getRect(server).top;
        // The row shrinks out as the card grows in. Gone in one frame, it
        // moved the server card 56 down at once.
        expect((now - at).abs(), lessThan(24), reason: 'frame $i');
        at = now;
      }
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      _expectFits(tester, _screen, 'the card came late');
      expect(_codeRowDrawn(tester), isFalse);
      await inviteHomeDone(tester);
    });
  }

  // Narrower than 360, the room beside the chatbot button is narrower
  // than the power button and would take the spent day's line under 85%
  // of its size, so the line keeps its size there and the button goes
  // under it, as before.
  if (locales.contains('ru')) {
    testWidgets('[ru 340x640 emulator bars spent, chat on] the status line is '
        'never drawn under 85% of its size', (tester) async {
      await _pump(
        tester,
        'ru',
        premiumCardOffer,
        VpnStatus.disconnected,
        screen: const Size(340, 640),
        bars: _emulatorBars,
        spent: true,
        chat: true,
      );
      await _settle(tester);
      final shrinks = find.descendant(
        of: _named('_StatusLine'),
        matching: find.byType(FittedBox),
      );
      final words = find.descendant(of: shrinks, matching: find.byType(Text));
      expect(
        tester.getSize(shrinks).width / tester.getSize(words).width,
        greaterThanOrEqualTo(0.85 - 0.001),
      );
      await inviteHomeDone(tester);
    });
  }

  // Real phones: the status bar and the navigation bar take some of the
  // screen. With the code row due and without it, connected, not
  // connected, and with the daily data used up, once the payments, the
  // device and the config have answered and every part that glides has
  // settled. On a spent day the data card takes the server card's place
  // (the owner, 2026-12-22), and it never gives way. Each with the support
  // chat off and on.
  for (final locale in locales) {
    for (final screen in [
      _screen,
      const Size(360, 720),
      const Size(360, 760),
      const Size(412, 915),
    ]) {
      for (final bars in [_emulatorBars, _gestureBars, _buttonBars]) {
        for (final (state, status, spent) in [
          ('disconnected', VpnStatus.disconnected, false),
          ('connected', VpnStatus.connected, false),
          ('spent', VpnStatus.disconnected, true),
        ]) {
          for (final (codeRowDue, chat) in [
            (true, false),
            (false, false),
            (true, true),
            (false, true),
          ]) {
            final size = '${screen.width.toInt()}x${screen.height.toInt()}';
            final row = codeRowDue ? ', code row due' : '';
            final chatOn = chat ? ', chat on' : '';
            final name = '$locale $size ${bars.name} $state$row$chatOn';
            Future<void> pump(WidgetTester tester) async {
              if (codeRowDue) {
                await _pumpWithCodeRow(
                  tester,
                  locale,
                  screen,
                  FixedBilling(premiumCardOffer),
                  status,
                  bars: bars,
                  spent: spent,
                  chat: chat,
                );
              } else {
                await _pump(
                  tester,
                  locale,
                  premiumCardOffer,
                  status,
                  screen: screen,
                  bars: bars,
                  spent: spent,
                  chat: chat,
                );
              }
              await _settle(tester);
              expect(tester.takeException(), isNull);
            }

            testWidgets('[$name] the offer fits with no scroll', (
              tester,
            ) async {
              await pump(tester);
              _expectFits(tester, screen, name, bars: bars);
              _expectChat(
                tester,
                screen,
                name,
                bars: bars,
                chat: chat,
                spent: spent,
              );
              _expectGivesWayInTurn(tester, name, codeRowDue: codeRowDue);
              if (spent) {
                _expectDataCardWhole(tester, locale, screen, name, bars: bars);
              } else {
                expect(_dataCard, findsNothing, reason: name);
              }
              await inviteHomeDone(tester);
            });
            testWidgets('[$name] the top of the glow is in view', (
              tester,
            ) async {
              await pump(tester);
              _expectGlowInView(tester, name);
              await inviteHomeDone(tester);
            });
          }
        }
      }
    }
  }

  // Under the least size only once every part has given way, frame by
  // frame, as a late Premium card grows in: the payments answer some
  // seconds after the screen is built. The button holds at its least size
  // while a part is still there, and then goes down to where it settles
  // with no dip under it. Russian on the emulator settles at about 160,
  // Russian with three buttons at the last size, Persian with three
  // buttons at about 153.
  for (final (locale, bars, codeRowDue) in [
    ('ru', _emulatorBars, true),
    ('ru', _buttonBars, false),
    ('fa', _buttonBars, true),
  ]) {
    if (!locales.contains(locale)) continue;
    final row = codeRowDue ? ', code row due' : '';
    final name = '$locale 360x640 ${bars.name}$row';
    testWidgets('[$name] the power button goes under its least size only '
        'once every part has given way', (tester) async {
      final billing = FixedBilling(premiumCardNone);
      if (codeRowDue) {
        await _pumpWithCodeRow(
          tester,
          locale,
          _screen,
          billing,
          VpnStatus.disconnected,
          bars: bars,
        );
        expect(_codeRowDrawn(tester), isTrue, reason: 'before the card');
      } else {
        await _pump(
          tester,
          locale,
          premiumCardNone,
          VpnStatus.disconnected,
          bars: bars,
          billing: billing,
        );
      }
      expect(_noteDrawn(tester), isTrue, reason: 'before the card');
      double button() => tester.getRect(find.byType(PowerButton)).height;
      billing.adoptForTest(premiumCardOffer);
      final heights = <double>[];
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        heights.add(button());
        if (button() >= _leastButton - 0.5) continue;
        final why = '$name frame $i: under the least size';
        expect(_codeRowDrawn(tester), isFalse, reason: why);
        expect(_noteDrawn(tester), isFalse, reason: why);
        // The card takes no taps yet as it grows in, so the line is read
        // from the room it takes: the short line's, or the same whole.
        final room = tester.getSize(
          find.ancestor(
            of: _line(short: true),
            matching: find.byType(GivesWay),
          ),
        );
        expect(
          room.height,
          lessThanOrEqualTo(tester.getSize(_line(short: true)).height + 0.5),
          reason: why,
        );
      }
      await _settle(tester);
      expect(tester.takeException(), isNull);
      final settled = button();
      expect(settled, lessThan(_leastButton - 0.5), reason: name);
      expect(settled, greaterThanOrEqualTo(_lastButton - 0.5), reason: name);
      for (var i = 0; i < heights.length; i++) {
        expect(
          heights[i],
          greaterThanOrEqualTo(settled - 0.5),
          reason: '$name frame $i: no dip under where it settles',
        );
      }
      _expectFits(tester, _screen, name, bars: bars);
      _expectGlowInView(tester, name);
      await inviteHomeDone(tester);
    });
  }

  // With the glow's room at the button's size, these parts stay where
  // a room of 20 at any size made them give way.
  final keeps =
      <
        ({
          String locale,
          Size screen,
          _Bars bars,
          VpnStatus status,
          bool codeRowDue,
          String part,
        })
      >[
        for (final locale in ['de', 'ru', 'uk'])
          for (final status in [VpnStatus.disconnected, VpnStatus.connected])
            if (locale == 'de' || status == VpnStatus.connected)
              (
                locale: locale,
                screen: _screen,
                bars: _emulatorBars,
                status: status,
                codeRowDue: false,
                part: 'line',
              ),
        (
          locale: 'ru',
          screen: const Size(360, 720),
          bars: _buttonBars,
          status: VpnStatus.disconnected,
          codeRowDue: false,
          part: 'note',
        ),
        for (final status in [VpnStatus.disconnected, VpnStatus.connected])
          (
            locale: 'en',
            screen: const Size(360, 720),
            bars: _emulatorBars,
            status: status,
            codeRowDue: true,
            part: 'code row',
          ),
      ];
  for (final k in keeps.where((k) => locales.contains(k.locale))) {
    final size = '${k.screen.width.toInt()}x${k.screen.height.toInt()}';
    final name = '${k.locale} $size ${k.bars.name} ${k.status.name}';
    testWidgets('[$name] the ${k.part} stays with the glow\'s room at the '
        'button\'s size', (tester) async {
      if (k.codeRowDue) {
        await _pumpWithCodeRow(
          tester,
          k.locale,
          k.screen,
          FixedBilling(premiumCardOffer),
          k.status,
          bars: k.bars,
        );
      } else {
        await _pump(
          tester,
          k.locale,
          premiumCardOffer,
          k.status,
          screen: k.screen,
          bars: k.bars,
        );
      }
      await _settle(tester);
      _expectFits(tester, k.screen, name, bars: k.bars);
      switch (k.part) {
        case 'line':
          expect(_lineShort(tester), isFalse, reason: name);
        case 'note':
          expect(_noteDrawn(tester), isTrue, reason: name);
        default:
          expect(_codeRowDrawn(tester), isTrue, reason: name);
      }
      _expectGlowInView(tester, name);
      await inviteHomeDone(tester);
    });
  }

  for (final locale in locales) {
    testWidgets('[$locale] the server note gives way on the emulator\'s '
        '360x640, and comes back at 412x915', (tester) async {
      await _pump(
        tester,
        locale,
        premiumCardOffer,
        VpnStatus.disconnected,
        bars: _emulatorBars,
      );
      final semantics = tester.ensureSemantics();
      await tester.pump();
      final note = tester.widget<Text>(
        find.descendant(of: _note, matching: find.byType(Text)),
      );
      // What a screen reader goes through.
      bool read() => tester.semantics.simulatedAccessibilityTraversal().any(
        (node) => node.label.contains(note.data!),
      );
      _expectFits(tester, _screen, '360x640', bars: _emulatorBars);
      // A note that gave way is not drawn, and a screen reader skips it.
      expect(_noteDrawn(tester), isFalse, reason: 'it does not fit here');
      expect(read(), isFalse);

      const tall = Size(412, 915);
      tester.view.physicalSize = tall;
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(_noteDrawn(tester), isTrue, reason: 'room for it at 412x915');
      expect(read(), isTrue);
      expect(_lineShort(tester), isFalse);
      _expectFits(tester, tall, '412x915', bars: _emulatorBars);

      tester.view.physicalSize = _screen;
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      _expectFits(tester, _screen, 'back at 360x640', bars: _emulatorBars);
      expect(_noteDrawn(tester), isFalse);
      expect(read(), isFalse);
      semantics.dispose();
      await inviteHomeDone(tester);
    });

    testWidgets('[$locale] a server note that does not fit is never drawn, '
        'not even for one frame', (tester) async {
      await _pump(
        tester,
        locale,
        premiumCardOffer,
        VpnStatus.disconnected,
        bars: _emulatorBars,
        eachFrame: (frame) {
          expect(_noteDrawn(tester), isFalse, reason: 'frame $frame');
          expect(_scrolls(tester), 0, reason: 'frame $frame');
        },
      );
      _expectFits(tester, _screen, 'after a second', bars: _emulatorBars);
      await inviteHomeDone(tester);
    });

    testWidgets('[$locale] the server note glides out as a late Premium card '
        'grows in', (tester) async {
      // The payments answer comes some seconds after the screen is built.
      final billing = FixedBilling(premiumCardNone);
      await _pump(
        tester,
        locale,
        premiumCardNone,
        VpnStatus.disconnected,
        bars: _emulatorBars,
        billing: billing,
      );
      // Without the card the screen is as it was, the note included.
      expect(find.byKey(const Key('home-premium-card')), findsNothing);
      expect(_noteDrawn(tester), isTrue);

      billing.adoptForTest(premiumCardOffer);
      // The room the note takes, and the card's place.
      final noteRoom = find.ancestor(
        of: _note,
        matching: find.byType(GivesWay),
      );
      final slot = _named('_HomePremiumSlot');
      var room = tester.getSize(noteRoom).height;
      var tall = tester.getSize(slot).height;
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final nowRoom = tester.getSize(noteRoom).height;
        final height = tester.getSize(slot).height;
        // Gone in one frame, the note gave up its 40 to 60 at once. A card
        // whose line went to one line as it grew in jumped to its full
        // height in one frame, about 100.
        expect((nowRoom - room).abs(), lessThan(24), reason: 'frame $i');
        expect((height - tall).abs(), lessThan(24), reason: 'frame $i');
        room = nowRoom;
        tall = height;
      }
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      _expectFits(tester, _screen, 'the card came late', bars: _emulatorBars);
      _expectGivesWayInTurn(tester, 'the card came late', codeRowDue: false);
      expect(_noteDrawn(tester), isFalse);
      await inviteHomeDone(tester);
    });

    testWidgets('[$locale] without the Premium card the server note stays', (
      tester,
    ) async {
      await _pump(
        tester,
        locale,
        premiumCardNone,
        VpnStatus.disconnected,
        bars: _buttonBars,
      );
      expect(find.byType(SettingsPremiumCard), findsNothing);
      expect(_noteDrawn(tester), isTrue);
      await inviteHomeDone(tester);
    });

    testWidgets('[$locale] the TV home keeps the server note', (tester) async {
      FormFactor.isTvForTest = true;
      addTearDown(() => FormFactor.isTvForTest = false);
      await _pump(
        tester,
        locale,
        premiumCardOffer,
        VpnStatus.disconnected,
        screen: const Size(960, 540),
      );
      expect(_noteDrawn(tester), isTrue);
      await inviteHomeDone(tester);
    });
  }

  // The second step, where the note alone is not enough: the long
  // languages, whose card line takes two lines here.
  for (final locale in locales.where((l) => l == 'ru' || l == 'uk')) {
    testWidgets('[$locale] on the emulator\'s 360x640 the Premium card\'s '
        'line goes to one line, and a screen reader reads all of it', (
      tester,
    ) async {
      await _pump(
        tester,
        locale,
        premiumCardOffer,
        VpnStatus.disconnected,
        bars: _emulatorBars,
      );
      final semantics = tester.ensureSemantics();
      await tester.pump();
      _expectFits(tester, _screen, '360x640', bars: _emulatorBars);
      expect(_noteDrawn(tester), isFalse);
      expect(_lineShort(tester), isTrue, reason: 'the note was not enough');
      final line = tester.widget<Text>(_line(short: true));
      expect(line.overflow, TextOverflow.ellipsis);
      expect(
        tester.semantics.simulatedAccessibilityTraversal().any(
          (node) => node.label.contains(line.data!),
        ),
        isTrue,
      );

      // The line is whole again where it fits.
      tester.view.physicalSize = const Size(412, 915);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(_lineShort(tester), isFalse);
      expect(_noteDrawn(tester), isTrue);
      semantics.dispose();
      await inviteHomeDone(tester);
    });
  }
}
