import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/core/state/referral_state.dart';
import 'package:fortiva_vpn/core/state/server_state.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/direct_country_screen.dart';
import 'package:fortiva_vpn/screens/dns_settings_screen.dart';
import 'package:fortiva_vpn/screens/server_list_screen.dart';
import 'package:fortiva_vpn/widgets/arrows_leave_field.dart';
import 'package:fortiva_vpn/widgets/invite_code_dialog.dart';
import 'package:fortiva_vpn/widgets/redeem_code_dialog.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/app_theme.dart';

/// A TV remote's Up and Down leave the app's text fields of one line.
///
/// Flutter gives the arrow keys to the caret, so on a TV the focus stayed
/// in "Enter a code" and the remote could not reach its buttons.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final android = TargetPlatformVariant.only(TargetPlatform.android);

  Future<void> page(WidgetTester tester, Widget home) async {
    // A TV's size in dp.
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ReferralState>(create: (_) => ReferralState()),
          ChangeNotifierProvider<ServerState>(create: (_) => _Servers()),
        ],
        child: MaterialApp(
          theme: appThemeFor(null),
          localizationsDelegates: S.localizationsDelegates,
          supportedLocales: S.supportedLocales,
          locale: const Locale('en'),
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> dialog(
    WidgetTester tester,
    Future<void> Function(BuildContext) open,
  ) async {
    await page(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => open(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  /// Whether the focus is on [finder] or on something inside it.
  bool on(Finder finder) {
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null) return false;
    final target = finder.evaluate().single;
    var found = focused == target;
    focused.visitAncestorElements((element) {
      found = found || element == target;
      return !found;
    });
    return found;
  }

  Finder field([int index = 0]) => find.byType(EditableText).at(index);

  final dialogs = <String, (Future<void> Function(BuildContext), String)>{
    'Enter a code': (showRedeemCodeDialog, 'Cancel'),
    'Have an invite code?': (showInviteCodeDialog, 'Not now'),
  };

  dialogs.forEach((name, dialogOf) {
    final (open, close) = dialogOf;
    final apply = find.widgetWithText(FilledButton, 'Apply');
    final cancel = find.widgetWithText(TextButton, close);

    testWidgets('$name: with no code, Down goes to $close and Up comes back', (
      tester,
    ) async {
      await dialog(tester, open);
      expect(on(field()), isTrue, reason: 'the field starts with the focus');

      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(on(cancel), isTrue);

      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(on(find.byType(TextField)), isTrue);
    }, variant: android);

    testWidgets('$name: with a code, Down goes to Apply', (tester) async {
      await dialog(tester, open);
      await tester.enterText(find.byType(TextField), 'ABCD2345');
      await tester.pumpAndSettle();

      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(on(apply), isTrue);

      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(on(cancel), isTrue);
    }, variant: android);

    testWidgets('$name: Left still moves the caret', (tester) async {
      await dialog(tester, open);
      await tester.enterText(find.byType(TextField), 'ABCD');
      await tester.pumpAndSettle();
      final text = tester.widget<EditableText>(field()).controller;
      expect(text.selection.baseOffset, 4);

      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(on(field()), isTrue);
      expect(text.selection.baseOffset, 3);
    }, variant: android);
  });

  testWidgets('on the other platforms the arrows stay in the field', (
    tester,
  ) async {
    await page(
      tester,
      Scaffold(
        body: Column(
          children: [
            const ArrowsLeaveField(child: TextField(autofocus: true)),
            TextButton(onPressed: () {}, child: const Text('under it')),
          ],
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'ABCD');
    await tester.pumpAndSettle();

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(on(field()), isTrue);
  }, variant: TargetPlatformVariant.all(excluding: {TargetPlatform.android}));

  testWidgets('the DNS fields: Down goes through both and on to Save', (
    tester,
  ) async {
    await page(tester, const DnsSettingsScreen());
    await tester.tap(field());
    await tester.pumpAndSettle();
    expect(on(field()), isTrue);

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(on(field(1)), isTrue);

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(on(find.widgetWithText(FilledButton, 'Save')), isTrue);

    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(on(field(1)), isTrue);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(on(field()), isTrue);
  }, variant: android);

  testWidgets('the community list: Down goes from the search to a server', (
    tester,
  ) async {
    await page(tester, const ServerListScreen());
    await tester.tap(field());
    await tester.pumpAndSettle();
    expect(on(field()), isTrue);

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(on(field()), isFalse);
    expect(on(find.byType(ListView)), isTrue);
  }, variant: android);

  testWidgets('the country list: Down goes from the search to a country', (
    tester,
  ) async {
    await page(
      tester,
      DirectCountryScreen(selected: null, deviceCountry: () async => null),
    );
    await tester.tap(field());
    await tester.pumpAndSettle();
    expect(on(field()), isTrue);

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(on(field()), isFalse);
    expect(on(find.byType(Scrollable).last), isTrue);
  }, variant: android);
}

class _Servers extends ServerState {
  static final _list = [
    for (final (n, country) in ['Austria', 'Belgium', 'Canada'].indexed)
      Server(
        id: '${Server.communityIdPrefix}$n',
        name: country,
        country: country,
        city: '',
        connectionUri: 'vless://u$n@203.0.113.$n:443?security=reality#$country',
        flagEmoji: '',
      ),
  ];

  @override
  List<Server> get communityServers => _list;

  @override
  bool get isLoading => false;

  @override
  bool get isLoadingCommunity => false;

  @override
  bool get communityLoadFailed => false;

  @override
  Future<void> loadServers({bool forceRefresh = false}) async {}

  @override
  Future<void> refreshServers() async {}

  @override
  int? getPingResult(String serverId) => null;
}
