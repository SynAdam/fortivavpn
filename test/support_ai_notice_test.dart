import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/support_service.dart';
import 'package:fortiva_vpn/core/design_system.dart';
import 'package:fortiva_vpn/core/form_factor.dart';
import 'package:fortiva_vpn/core/page_transitions.dart';
import 'package:fortiva_vpn/core/state/support_state.dart';
import 'package:fortiva_vpn/data/models/support_chat.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/screens/support_screen.dart';
import 'package:fortiva_vpn/widgets/support_ai_notice.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/app_theme.dart';

/// The notice the support chat shows before the first question goes to the
/// assistant (App Store guideline 5.1.2(i), on every platform).
///
/// What must hold: nothing reaches the assistant before Agree; Not now
/// sends the message to our team only (to team_only), which the assistant
/// never reads; the answer is kept for the install and asked again after
/// the account is deleted; a person who chose Not now can choose the
/// assistant later from the line at the top of the chat, and a person who
/// agreed can go back to our team only from the same line, with one tap;
/// a person who used the chat before this build is asked once, before
/// their next question, and a question an earlier build left waiting goes
/// nowhere until then. The notice says AI and names no AI service, in any
/// language. The same on every platform and on a TV, in every language.

final _t0 = DateTime.utc(2026, 12, 3, 12);

Map<String, dynamic> _quota({int remaining = 7}) => {
  'limit': 10,
  'remaining': remaining,
  'resets_at': _t0.add(const Duration(hours: 8)).toIso8601String(),
  'paused_until': null,
  'server_time': _t0.toIso8601String(),
};

class _Backend implements SupportService {
  _Backend({
    this.mode = 'ai',
    this.ticket = 'none',
    this.remaining = 7,
    this.enabled = true,
  });

  String mode;
  bool enabled;
  String ticket;
  int remaining;

  /// Thrown by the next sends instead of storing them, while set.
  Object? refuse;

  final sent = <Map<String, dynamic>>[];

  Map<String, dynamic> get _thread => {'id': 1, 'ticket': ticket};

  @override
  Future<SupportStatus> status(String deviceId) async =>
      SupportStatus.fromJson({
        'enabled': enabled,
        'mode': mode,
        'quota': _quota(remaining: remaining),
        'thread': _thread,
        'pending': false,
        'server_time': _t0.toIso8601String(),
      });

  @override
  Future<SupportPage> fetch(String deviceId, int after, String lang) async =>
      SupportPage.fromJson({
        'mode': mode,
        'quota': _quota(remaining: remaining),
        'thread': _thread,
        'pending': false,
        'server_time': _t0.toIso8601String(),
        'messages': [],
      });

  @override
  Future<SupportReply> send(String deviceId, Map<String, dynamic> body) async {
    final error = refuse;
    if (error != null) throw error;
    sent.add(body);
    return SupportReply.fromJson({
      'message': {
        'id': 100 + sent.length,
        'client_id': body['client_id'],
        'role': 'user',
        // An answered question, so the next one is not held back.
        'status': body['to'] == 'assistant' ? 'handled' : 'to_staff',
        'code': null,
        'redacted': false,
        'text': body['text'],
        'rating': null,
        'created_at': _t0.toIso8601String(),
      },
      'quota': _quota(remaining: remaining),
      'thread': _thread,
      'mode': mode,
      'server_time': _t0.toIso8601String(),
    });
  }

  @override
  Future<void> rate(String deviceId, int messageId, String value) async {}

  @override
  Future<SupportReply> startNew(String deviceId) async =>
      SupportReply.fromJson({'quota': _quota(remaining: remaining)});

  List<String> get recipients => [for (final b in sent) b['to'] as String];
}

var _ids = 0;

SupportState _chat(_Backend backend) => SupportState(
  service: backend,
  deviceId: () async => 'DEV-1',
  register: () async {},
  sharing: () async => false,
  connected: () => false,
  language: () => 'en',
  clock: () => _t0,
  foreground: () => true,
  newClientId: () => 'client-${_ids++}',
);

Future<SupportState> _ready(_Backend backend) async {
  final s = _chat(backend);
  await s.checkStatus(force: true);
  return s;
}

/// A message an earlier build saved on the phone and could not send.
Map<String, Object> _waitingFromEarlierBuild(String to) => {
  SupportState.outboxKey: jsonEncode([
    {
      'client_id': 'earlier-1',
      'text': 'It does not connect',
      'to': to,
      'lang': 'en',
      'created_at': _t0.subtract(const Duration(minutes: 5)).toIso8601String(),
    },
  ]),
};

ApiException _refusal(int status, Object detail) => ApiException(
  statusCode: status,
  message: 'refused',
  body: {'detail': detail},
);

/// How each language writes "AI" in the notice and the line at the top.
const _ai = {
  'en': 'AI',
  'fa': 'هوش مصنوعی',
  'ar': 'الذكاء الاصطناعي',
  'bn': 'AI',
  'de': 'KI',
  'es': 'IA',
  'fr': 'IA',
  'hi': 'एआई',
  'id': 'AI',
  'ja': 'AI',
  'ko': 'AI',
  'pt': 'IA',
  'ru': 'ИИ',
  'tr': 'yapay zekâ',
  'uk': 'ШІ',
  'ur': 'اے آئی',
  'uz': 'AI',
  'vi': 'AI',
  'zh': 'AI',
};

/// How the notice's body writes "AI" where it differs from [_ai]. The
/// body's first sentence is the privacy policy's own (section 1.5), and in
/// these languages the policy writes AI another way.
const _policyAi = {
  'ar': 'ذكاء اصطناعي',
  'hi': 'AI',
  'ru': 'искусственного интеллекта',
  'uk': 'штучного інтелекту',
  'ur': 'AI',
  'uz': 'sunʼiy intellekt',
};

/// The languages the app writes from right to left.
const _rightToLeft = {'fa', 'ar', 'ur'};

/// Names the app never shows: the AI service and its maker, because the
/// service may change. Also as the app's languages write them in their own
/// letters.
final _providerNames = RegExp(
  'claude|anthropic|کلود|كلود|کلاڈ|клод|антропик|антропік|クロード|'
  'アンソロピック|アンスロピック|클로드|앤트로픽|克劳德|क्लॉड|एंथ्रोपिक|ক্লড|অ্যানথ্রপিক',
  caseSensitive: false,
);

const _languages = [
  'en',
  'fa',
  'ar',
  'bn',
  'de',
  'es',
  'fr',
  'hi',
  'id',
  'ja',
  'ko',
  'pt',
  'ru',
  'tr',
  'uk',
  'ur',
  'uz',
  'vi',
  'zh',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    _ids = 0;
  });

  group('before the notice is answered', () {
    test('no question reaches the backend', () async {
      final backend = _Backend();
      final s = await _ready(backend);
      expect(s.aiChoice, isNull);
      expect(s.needsAiChoice, isTrue);
      final result = await s.send('It does not connect');
      expect(result.outcome, SupportSendOutcome.refused);
      expect(result.code, SupportState.aiChoiceNeeded);
      expect(result.accepted, isFalse);
      await s.flushOutbox();
      expect(backend.sent, isEmpty);
      expect(s.outbox, isEmpty);
      // Not an error line: the chat shows the notice instead.
      expect(s.notice, isNull);
      s.dispose();
    });

    test('with automatic answers off for everyone, a message goes to our '
        'team only, with no notice', () async {
      final backend = _Backend(mode: 'staff');
      final s = await _ready(backend);
      expect(s.needsAiChoice, isFalse);
      await s.send('Please help');
      // Never staff: the backend can take that as a question again once
      // answers are back on.
      expect(backend.recipients, [SupportState.toTeamOnly]);
      expect(s.aiChoice, isNull);
      s.dispose();
    });

    test('on a conversation our team has, after the day is used up, a '
        'message goes to our team only', () async {
      final backend = _Backend(ticket: 'open', remaining: 0);
      final s = await _ready(backend);
      expect(s.writesToTeam, isTrue);
      expect(s.needsAiChoice, isFalse);
      await s.send('Thanks, it works now');
      expect(backend.recipients, [SupportState.toTeamOnly]);
      s.dispose();
    });
  });

  group('Agree', () {
    test('questions go to the assistant, and the answer is kept for the '
        'install', () async {
      final backend = _Backend();
      final s = await _ready(backend);
      await s.chooseAssistant(agree: true);
      expect(s.needsAiChoice, isFalse);
      await s.send('It does not connect');
      expect(backend.recipients, ['assistant']);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(SupportState.aiChoiceKey), isTrue);
      s.dispose();

      final next = await _ready(backend);
      expect(next.aiChoice, isTrue);
      expect(next.needsAiChoice, isFalse);
      await next.send('Still slow');
      expect(backend.recipients, ['assistant', 'assistant']);
      next.dispose();
    });

    test('the person can go back to our team only, and every later message '
        'goes there', () async {
      final backend = _Backend();
      final s = await _ready(backend);
      await s.chooseAssistant(agree: true);
      await s.send('It does not connect');
      await s.chooseAssistant(agree: false);
      expect(s.assistantDeclined, isTrue);
      expect(s.writesToTeam, isTrue);
      expect(s.needsAiChoice, isFalse);
      await s.send('Please, only a person');
      await s.send('I am on mobile data');
      expect(backend.recipients, [
        'assistant',
        SupportState.toTeamOnly,
        SupportState.toTeamOnly,
      ]);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(SupportState.aiChoiceKey), isFalse);
      s.dispose();

      // Kept for the install.
      final next = await _ready(backend);
      expect(next.aiChoice, isFalse);
      await next.send('Any news?');
      expect(backend.recipients.last, SupportState.toTeamOnly);
      next.dispose();
    });

    test('a question still on the phone when the person goes back goes to '
        'our team only', () async {
      final backend = _Backend();
      final s = await _ready(backend);
      await s.chooseAssistant(agree: true);
      backend.refuse = const SocketExceptionStandIn();
      final result = await s.send('It does not connect');
      expect(result.outcome, SupportSendOutcome.waiting);
      backend.refuse = null;
      await s.chooseAssistant(agree: false);
      // The answer starts the waiting message on its way.
      await pumpEventQueue();
      expect(backend.recipients, [SupportState.toTeamOnly]);
      expect(backend.sent.single['text'], 'It does not connect');
      s.dispose();
    });

    test('going back to our team only on a used-up day is no way around '
        'it', () async {
      final backend = _Backend(remaining: 0);
      final s = await _ready(backend);
      await s.chooseAssistant(agree: true);
      expect(s.limit?.code, SupportState.quotaDay);
      await s.chooseAssistant(agree: false);
      expect(s.writesToTeam, isTrue);
      // With no ticket open a message to our team uses one of the day's
      // questions, as the backend counts it.
      expect(s.teamLimit?.code, SupportState.quotaDay);
      s.dispose();
    });

    test(
      'the assistant, then our team only, then the assistant again',
      () async {
        final backend = _Backend();
        final s = await _ready(backend);
        await s.chooseAssistant(agree: true);
        await s.send('It does not connect');
        await s.chooseAssistant(agree: false);
        await s.send('This is for a person');
        await s.chooseAssistant(agree: true);
        await s.send('How much data do I have today?');
        expect(backend.recipients, [
          'assistant',
          SupportState.toTeamOnly,
          'assistant',
        ]);
        s.dispose();
      },
    );

    test('deleting the account forgets it, so the next account is asked '
        'again', () async {
      final s = await _ready(_Backend());
      await s.chooseAssistant(agree: true);
      await s.reset();
      expect(s.aiChoice, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(SupportState.aiChoiceKey), isFalse);
      s.dispose();
    });
  });

  group('Not now', () {
    test(
      'every message goes to our team only, and the answer is kept',
      () async {
        final backend = _Backend();
        final s = await _ready(backend);
        await s.chooseAssistant(agree: false);
        expect(s.assistantDeclined, isTrue);
        expect(s.writesToTeam, isTrue);
        expect(s.needsAiChoice, isFalse);
        await s.send('It does not connect');
        await s.send('I am on mobile data');
        expect(backend.recipients, [
          SupportState.toTeamOnly,
          SupportState.toTeamOnly,
        ]);
        expect(s.pending, isFalse);
        s.dispose();

        final next = await _ready(backend);
        expect(next.aiChoice, isFalse);
        await next.send('Any news?');
        expect(backend.recipients.last, SupportState.toTeamOnly);
        next.dispose();
      },
    );

    test('the assistant can be chosen later', () async {
      final backend = _Backend();
      final s = await _ready(backend);
      await s.chooseAssistant(agree: false);
      await s.send('It does not connect');
      await s.chooseAssistant(agree: true);
      expect(s.writesToTeam, isFalse);
      await s.send('How much data do I have today?');
      expect(backend.recipients, [SupportState.toTeamOnly, 'assistant']);
      s.dispose();
    });

    test('a message written after Not now stays with our team when the '
        'person agrees before it went out', () async {
      final backend = _Backend();
      final s = await _ready(backend);
      await s.chooseAssistant(agree: false);
      backend.refuse = const SocketExceptionStandIn();
      final result = await s.send('This is for a person');
      expect(result.outcome, SupportSendOutcome.waiting);
      backend.refuse = null;
      await s.chooseAssistant(agree: true);
      // The answer starts the waiting message on its way.
      await pumpEventQueue();
      expect(backend.recipients, [SupportState.toTeamOnly]);
      expect(backend.sent.single['text'], 'This is for a person');
      s.dispose();
    });

    test('with no ticket open the day\'s questions hold messages to our '
        'team, as the backend counts them', () async {
      final backend = _Backend(remaining: 0);
      final s = await _ready(backend);
      await s.chooseAssistant(agree: false);
      expect(s.teamLimit?.code, SupportState.quotaDay);
      backend.ticket = 'open';
      await s.checkStatus(force: true);
      expect(s.teamLimit, isNull);
      s.dispose();
    });

    test('the cap on messages to our team holds them too', () async {
      final backend = _Backend(ticket: 'open');
      final s = await _ready(backend);
      await s.chooseAssistant(agree: false);
      backend.refuse = _refusal(429, {
        'code': 'slow_down',
        'retry_at': _t0.add(const Duration(hours: 8)).toIso8601String(),
      });
      expect((await s.send('One more')).code, 'slow_down');
      expect(s.teamLimit?.code, 'slow_down');
      expect(s.limit, isNull);
      s.dispose();
    });

    test('a backend before team_only refuses it, so it reaches no one and '
        'the text goes back to the box', () async {
      final backend = _Backend();
      final s = await _ready(backend);
      await s.chooseAssistant(agree: false);
      // The framework's own answer to a value its schema does not take.
      backend.refuse = ApiException(
        statusCode: 422,
        message: 'unprocessable',
        body: {
          'detail': [
            {
              'type': 'literal_error',
              'loc': ['body', 'to'],
            },
          ],
        },
      );
      final result = await s.send('This is for a person');
      expect(result.outcome, SupportSendOutcome.refused);
      expect(result.accepted, isFalse);
      expect(backend.sent, isEmpty);
      expect(s.outbox, isEmpty);
      s.dispose();
    });
  });

  group('people who used the chat before this build', () {
    test('are asked once, before their next question', () async {
      // An earlier build kept nothing about the notice.
      SharedPreferences.setMockInitialValues({
        SupportState.messagesKey: jsonEncode({
          'last_id': 3,
          'messages': [
            {
              'id': 3,
              'role': 'assistant',
              'status': 'sent',
              'text': 'Try mobile data.',
              'created_at': _t0.toIso8601String(),
            },
          ],
        }),
      });
      final backend = _Backend();
      final s = await _ready(backend);
      expect(s.messages, hasLength(1));
      expect(s.needsAiChoice, isTrue);
      expect((await s.send('Still nothing')).code, SupportState.aiChoiceNeeded);
      expect(backend.sent, isEmpty);
      s.dispose();
    });

    for (final agree in [false, true]) {
      test(
        'a question an earlier build left waiting goes nowhere until '
        'the answer, then ${agree ? 'to the assistant' : 'to our team only'}',
        () async {
          SharedPreferences.setMockInitialValues(
            _waitingFromEarlierBuild('assistant'),
          );
          final backend = _Backend();
          final s = await _ready(backend);
          expect(s.outbox, hasLength(1));
          expect(s.waitsForAiChoice, isTrue);
          await s.flushOutbox();
          s.connectVerified();
          s.resumed();
          await s.flushOutbox();
          expect(backend.sent, isEmpty);

          await s.chooseAssistant(agree: agree);
          // The answer starts the waiting message on its way.
          await pumpEventQueue();
          expect(backend.recipients, [
            agree ? 'assistant' : SupportState.toTeamOnly,
          ]);
          expect(backend.sent.single['client_id'], 'earlier-1');
          expect(s.waitsForAiChoice, isFalse);
          s.dispose();
        },
      );
    }

    test('a message for our team an earlier build left waiting goes to our '
        'team only', () async {
      SharedPreferences.setMockInitialValues(_waitingFromEarlierBuild('staff'));
      final backend = _Backend();
      final s = await _ready(backend);
      expect(s.waitsForAiChoice, isFalse);
      await s.flushOutbox();
      expect(backend.recipients, [SupportState.toTeamOnly]);
      s.dispose();
    });
  });

  group('the chat screen', () {
    Future<SupportState> pumpChat(
      WidgetTester tester,
      _Backend backend, {
      Locale locale = const Locale('en'),
      Future<void> Function(Uri url)? open,
    }) async {
      final state = await _ready(backend);
      await tester.pumpWidget(
        ChangeNotifierProvider<SupportState>(
          key: UniqueKey(),
          create: (_) => state,
          child: MaterialApp(
            locale: locale,
            theme: appThemeFor(locale),
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            home: SupportScreen(open: open),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      return state;
    }

    Finder sendButton() => find.widgetWithIcon(IconButton, Icons.send_rounded);

    Future<void> write(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
      await tester.tap(sendButton());
      await tester.pumpAndSettle();
    }

    S l10nOf(WidgetTester tester) =>
        S.of(tester.element(find.byType(SupportScreen)))!;

    /// The line at the top while the AI answers, after Agree: the way back
    /// to our team only, and under it, in the quieter color, that the
    /// answers are written automatically and can be wrong. Both inside the
    /// one line a tap works on.
    void expectAgreedLines(WidgetTester tester, S l10n) {
      final line = find.byKey(const ValueKey('support-ai-line'));
      Finder inLine(String text) =>
          find.descendant(of: line, matching: find.text(text));
      expect(inLine(l10n.supportAiAgreedLine), findsOneWidget);
      expect(inLine(l10n.supportAutomaticNotice), findsOneWidget);
      expect(
        tester.getTopLeft(inLine(l10n.supportAutomaticNotice)).dy,
        greaterThan(tester.getBottomLeft(inLine(l10n.supportAiAgreedLine)).dy),
      );
      Color? color(String text) =>
          tester.widget<Text>(inLine(text)).style?.color;
      expect(color(l10n.supportAiAgreedLine), AppDesign.textSecondary);
      expect(color(l10n.supportAutomaticNotice), AppDesign.textTertiary);
    }

    testWidgets(
      'the notice comes before the first question, and Not now sends it to '
      'our team only',
      (tester) async {
        final backend = _Backend();
        final state = await pumpChat(tester, backend);
        final l10n = l10nOf(tester);
        await write(tester, 'It does not connect');
        expect(find.byType(SupportAiNotice), findsOneWidget);
        expect(find.text(l10n.supportAiNoticeTitle), findsOneWidget);
        expect(find.text(l10n.supportAiNoticeBody), findsOneWidget);
        expect(find.text(l10n.supportAiNoticeTeam), findsOneWidget);
        expect(backend.sent, isEmpty);

        await tester.tap(find.byKey(SupportAiNotice.notNowKey));
        await tester.pumpAndSettle();
        expect(backend.recipients, [SupportState.toTeamOnly]);
        expect(state.aiChoice, isFalse);
        // Where messages go now, and the way back to the assistant.
        expect(find.text(l10n.supportAiTeamOnlyLine), findsOneWidget);
        expect(find.text(l10n.supportAutomaticNotice), findsNothing);
        expect(find.text(l10n.supportInputHintTeam), findsOneWidget);

        // Asked once: the next message goes without the notice.
        await write(tester, 'I am on mobile data');
        expect(find.byType(SupportAiNotice), findsNothing);
        expect(backend.recipients, [
          SupportState.toTeamOnly,
          SupportState.toTeamOnly,
        ]);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.all(),
    );

    testWidgets(
      'Agree sends the question to the assistant and is not asked again',
      (tester) async {
        final backend = _Backend();
        final state = await pumpChat(tester, backend);
        final l10n = l10nOf(tester);
        await write(tester, 'It does not connect');
        await tester.tap(find.byKey(SupportAiNotice.agreeKey));
        await tester.pumpAndSettle();
        expect(backend.recipients, ['assistant']);
        expect(state.aiChoice, isTrue);
        expect(find.text(l10n.supportAiTeamOnlyLine), findsNothing);
        // The line now says the AI answers, and is the way back. Under it,
        // quieter, that the answers can be wrong.
        expectAgreedLines(tester, l10n);
        await write(tester, 'Still slow');
        expect(find.byType(SupportAiNotice), findsNothing);
        expect(backend.recipients, ['assistant', 'assistant']);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.all(),
    );

    testWidgets('closing the notice without an answer sends nothing and '
        'keeps the text', (tester) async {
      final backend = _Backend();
      final state = await pumpChat(tester, backend);
      await write(tester, 'It does not connect');
      expect(find.byType(SupportAiNotice), findsOneWidget);
      // The back button.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(SupportAiNotice), findsNothing);
      expect(backend.sent, isEmpty);
      expect(state.aiChoice, isNull);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        'It does not connect',
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    // The page Settings, About, Privacy Policy opens, in the app's language.
    // The site names Arabic by region, ar-ae. site_links_test checks every
    // language.
    for (final (language, page) in [
      ('en', 'https://fortivavpn.com/privacy'),
      ('fa', 'https://fortivavpn.com/fa/privacy'),
      ('ar', 'https://fortivavpn.com/ar-ae/privacy'),
    ]) {
      testWidgets(
        '[$language] the notice links the privacy policy, and stays open '
        'until the answer',
        (tester) async {
          final opened = <Uri>[];
          final backend = _Backend();
          final state = await pumpChat(
            tester,
            backend,
            locale: Locale(language),
            open: (url) async => opened.add(url),
          );
          final l10n = l10nOf(tester);
          await write(tester, 'It does not connect');
          expect(find.text(l10n.supportAiNoticeBody), findsOneWidget);
          final policy = find.byKey(SupportAiNotice.policyKey);
          expect(
            find.descendant(
              of: policy,
              matching: find.text(l10n.privacyPolicy),
            ),
            findsOneWidget,
          );

          await tester.tap(policy);
          await tester.pumpAndSettle();
          expect(opened, [Uri.parse(page)]);
          // Nothing is answered or sent by reading the policy.
          expect(find.byType(SupportAiNotice), findsOneWidget);
          expect(backend.sent, isEmpty);
          expect(state.aiChoice, isNull);

          await tester.tap(find.byKey(SupportAiNotice.agreeKey));
          await tester.pumpAndSettle();
          expect(backend.recipients, ['assistant']);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        variant: TargetPlatformVariant.all(),
      );
    }

    testWidgets('without a link opener the policy opens outside the app, '
        'as from Settings', (tester) async {
      final launched = <String>[];
      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(launcher, (call) async {
        if (call.method == 'launch') {
          launched.add((call.arguments as Map)['url'] as String);
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
      final backend = _Backend();
      await pumpChat(tester, backend);
      await write(tester, 'It does not connect');
      await tester.tap(find.byKey(SupportAiNotice.policyKey));
      await tester.pumpAndSettle();
      expect(launched, ['https://fortivavpn.com/privacy']);
      expect(find.byType(SupportAiNotice), findsOneWidget);
      expect(backend.sent, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    // A small phone, 320 points wide, and larger text: the notice scrolls,
    // and the link and both answers can still be pressed.
    for (final language in _languages) {
      testWidgets('[$language] the notice with its link fits a small phone '
          'at large text', (tester) async {
        tester.view.physicalSize = const Size(320, 568) * 2;
        tester.view.devicePixelRatio = 2;
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final opened = <Uri>[];
        final backend = _Backend();
        await pumpChat(
          tester,
          backend,
          locale: Locale(language),
          open: (url) async => opened.add(url),
        );
        await write(tester, 'It does not connect');
        expect(tester.takeException(), isNull);
        final policy = find.byKey(SupportAiNotice.policyKey);
        await tester.ensureVisible(policy);
        await tester.pumpAndSettle();
        final screen = Offset.zero & const Size(320, 568);
        final dialog = tester.getRect(
          find
              .descendant(
                of: find.byType(Dialog),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(screen.contains(dialog.topLeft), isTrue);
        expect(
          screen.contains(dialog.bottomRight - const Offset(1, 1)),
          isTrue,
        );
        final rect = tester.getRect(policy);
        expect(rect.left, greaterThanOrEqualTo(dialog.left));
        expect(rect.right, lessThanOrEqualTo(dialog.right));
        await tester.tap(policy);
        await tester.pumpAndSettle();
        expect(opened, hasLength(1));
        for (final key in [
          SupportAiNotice.notNowKey,
          SupportAiNotice.agreeKey,
        ]) {
          final button = tester.getRect(find.byKey(key));
          expect(screen.contains(button.center), isTrue, reason: '$key');
        }
        await tester.tap(find.byKey(SupportAiNotice.notNowKey));
        await tester.pumpAndSettle();
        expect(backend.recipients, [SupportState.toTeamOnly]);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    /// The chat opened the way the app opens it, in a window [width]
    /// points wide.
    Future<SupportState> pumpChatInWindow(
      WidgetTester tester,
      _Backend backend,
      double width,
    ) async {
      tester.view.physicalSize = Size(width, 1024);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = await _ready(backend);
      await tester.pumpWidget(
        ChangeNotifierProvider<SupportState>(
          key: UniqueKey(),
          create: (_) => state,
          child: MaterialApp(
            theme: appThemeFor(const Locale('en')),
            localizationsDelegates: S.localizationsDelegates,
            supportedLocales: S.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => Navigator.push(
                      context,
                      SlideUpFadeTransition(page: const SupportScreen()),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return state;
    }

    Future<void> resize(WidgetTester tester, double width) async {
      tester.view.physicalSize = Size(width, 1024);
      await tester.pumpAndSettle();
    }

    // Split View at two thirds and at half of a 12.9 inch iPad on its
    // side, either side of the 720 point column. A computer's window can be
    // resized across it too.
    const twoThirds = 981.0;
    const half = 678.0;

    testWidgets(
      'a window resized across the column width keeps the draft and its '
      'focus',
      (tester) async {
        await pumpChatInWindow(tester, _Backend(), twoThirds);
        final chat = tester.state(find.byType(SupportScreen));
        await tester.enterText(find.byType(TextField), 'It does not connect');
        await tester.pump();
        for (final width in [half, twoThirds, half]) {
          await resize(tester, width);
          expect(tester.state(find.byType(SupportScreen)), same(chat));
          final field = tester.widget<TextField>(find.byType(TextField));
          expect(field.controller?.text, 'It does not connect');
          expect(field.focusNode?.hasFocus, isTrue);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.all(),
    );

    for (final (from, to) in [(twoThirds, half), (half, twoThirds)]) {
      testWidgets(
        'a window resized from ${from.round()} to ${to.round()} while the '
        'notice is open still sends the question on Agree',
        (tester) async {
          final backend = _Backend();
          final state = await pumpChatInWindow(tester, backend, from);
          await write(tester, 'It does not connect');
          expect(find.byType(SupportAiNotice), findsOneWidget);
          await resize(tester, to);
          expect(find.byType(SupportAiNotice), findsOneWidget);
          await tester.tap(find.byKey(SupportAiNotice.agreeKey));
          await tester.pumpAndSettle();
          expect(state.aiChoice, isTrue);
          expect(backend.recipients, ['assistant']);
          expect(backend.sent.single['text'], 'It does not connect');
          expect(
            tester.widget<TextField>(find.byType(TextField)).controller?.text,
            isEmpty,
          );
          await tester.pumpWidget(const SizedBox.shrink());
        },
        variant: TargetPlatformVariant.all(),
      );
    }

    testWidgets('a suggested question asks for the notice first', (
      tester,
    ) async {
      final backend = _Backend();
      await pumpChat(tester, backend);
      final l10n = l10nOf(tester);
      await tester.tap(find.text(l10n.supportSuggestConnect));
      await tester.pumpAndSettle();
      expect(find.byType(SupportAiNotice), findsOneWidget);
      expect(backend.sent, isEmpty);
      await tester.tap(find.byKey(SupportAiNotice.agreeKey));
      await tester.pumpAndSettle();
      expect(backend.sent.single['text'], l10n.supportSuggestConnect);
      expect(backend.recipients, ['assistant']);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
      'after Not now the line at the top offers the assistant again, and '
      'the suggested questions are gone',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          SupportState.aiChoiceKey: false,
        });
        final backend = _Backend();
        final state = await pumpChat(tester, backend);
        final l10n = l10nOf(tester);
        expect(find.text(l10n.supportSuggestConnect), findsNothing);
        expect(find.text(l10n.supportWithTeam), findsNothing);
        final line = find.text(l10n.supportAiTeamOnlyLine);
        expect(line, findsOneWidget);
        expect(
          tester.getSize(find.byKey(const ValueKey('support-ai-line'))).height,
          greaterThanOrEqualTo(48),
        );

        // Not now again changes nothing.
        await tester.tap(line);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(SupportAiNotice.notNowKey));
        await tester.pumpAndSettle();
        expect(state.aiChoice, isFalse);
        expect(backend.sent, isEmpty);

        await tester.tap(line);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(SupportAiNotice.agreeKey));
        await tester.pumpAndSettle();
        expect(state.aiChoice, isTrue);
        expect(find.text(l10n.supportAiTeamOnlyLine), findsNothing);
        expectAgreedLines(tester, l10n);
        expect(find.text(l10n.supportSuggestConnect), findsOneWidget);
        await write(tester, 'It does not connect');
        expect(backend.recipients, ['assistant']);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.all(),
    );

    testWidgets(
      'after Agree one tap on the line at the top sends the next messages '
      'to our team only, and the assistant can be chosen again',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          SupportState.aiChoiceKey: true,
        });
        final backend = _Backend();
        final state = await pumpChat(tester, backend);
        final l10n = l10nOf(tester);
        await write(tester, 'It does not connect');
        expect(backend.recipients, ['assistant']);
        final agreedLine = find.text(l10n.supportAiAgreedLine);
        expect(agreedLine, findsOneWidget);
        expect(
          tester.getSize(find.byKey(const ValueKey('support-ai-line'))).height,
          greaterThanOrEqualTo(48),
        );

        // One tap, no notice: this way nothing more reaches the assistant.
        await tester.tap(agreedLine);
        await tester.pumpAndSettle();
        expect(find.byType(SupportAiNotice), findsNothing);
        expect(state.aiChoice, isFalse);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool(SupportState.aiChoiceKey), isFalse);
        expect(find.text(l10n.supportAiAgreedLine), findsNothing);
        expect(find.text(l10n.supportAutomaticNotice), findsNothing);
        expect(find.text(l10n.supportAiTeamOnlyLine), findsOneWidget);
        expect(find.text(l10n.supportInputHintTeam), findsOneWidget);
        await write(tester, 'This is for a person');
        await write(tester, 'I am on mobile data');
        expect(backend.recipients, [
          'assistant',
          SupportState.toTeamOnly,
          SupportState.toTeamOnly,
        ]);

        // Back to the assistant only through the notice.
        await tester.tap(find.text(l10n.supportAiTeamOnlyLine));
        await tester.pumpAndSettle();
        expect(find.byType(SupportAiNotice), findsOneWidget);
        await tester.tap(find.byKey(SupportAiNotice.agreeKey));
        await tester.pumpAndSettle();
        expect(state.aiChoice, isTrue);
        expect(find.text(l10n.supportAiAgreedLine), findsOneWidget);
        await write(tester, 'How much data do I have today?');
        expect(backend.recipients, [
          'assistant',
          SupportState.toTeamOnly,
          SupportState.toTeamOnly,
          'assistant',
        ]);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.all(),
    );

    testWidgets('a screen reader hears the line after a switch, and not when '
        'the chat opens', (tester) async {
      SharedPreferences.setMockInitialValues({SupportState.aiChoiceKey: true});
      final handle = tester.ensureSemantics();
      final backend = _Backend();
      final state = await pumpChat(tester, backend);
      final l10n = l10nOf(tester);
      bool live(String text) =>
          tester.getSemantics(find.text(text)).flagsCollection.isLiveRegion;
      expect(live(l10n.supportAiAgreedLine), isFalse);
      await tester.tap(find.text(l10n.supportAiAgreedLine));
      await tester.pump();
      await tester.pump();
      expect(live(l10n.supportAiTeamOnlyLine), isTrue);
      // Once only: the next rebuild does not read it out again.
      await state.poll();
      await tester.pump();
      expect(live(l10n.supportAiTeamOnlyLine), isFalse);
      handle.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('with automatic answers off for everyone the line says so '
        'and nothing asks, after Not now', (tester) async {
      SharedPreferences.setMockInitialValues({SupportState.aiChoiceKey: false});
      final backend = _Backend(mode: 'staff');
      await pumpChat(tester, backend);
      final l10n = l10nOf(tester);
      expect(find.text(l10n.supportStaffNotice), findsOneWidget);
      expect(find.text(l10n.supportAiTeamOnlyLine), findsNothing);
      expect(find.text(l10n.supportAiToTeamLine), findsNothing);
      expect(find.byKey(const ValueKey('support-ai-line')), findsNothing);
      await write(tester, 'Please help');
      expect(find.byType(SupportAiNotice), findsNothing);
      // Never staff, which the backend can take as a question again once
      // answers are back on.
      expect(backend.recipients, [SupportState.toTeamOnly]);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
      'with automatic answers off for everyone, after Agree the line says so '
      'and still leads to our team only',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          SupportState.aiChoiceKey: true,
        });
        final handle = tester.ensureSemantics();
        final backend = _Backend(mode: 'staff');
        final state = await pumpChat(tester, backend);
        final l10n = l10nOf(tester);
        // It does not say the AI answers, because nothing does now.
        expect(find.text(l10n.supportStaffNotice), findsOneWidget);
        expect(find.text(l10n.supportAiAgreedLine), findsNothing);
        expect(find.text(l10n.supportAutomaticNotice), findsNothing);
        final toTeam = find.text(l10n.supportAiToTeamLine);
        expect(toTeam, findsOneWidget);
        expect(
          tester.getSize(find.byKey(const ValueKey('support-ai-line'))).height,
          greaterThanOrEqualTo(48),
        );
        // What the person wrote now goes to our team, and the assistant
        // may read it once answers are back on.
        await write(tester, 'Please help');
        expect(backend.recipients, ['staff']);

        await tester.tap(toTeam);
        await tester.pump();
        await tester.pump();
        expect(find.byType(SupportAiNotice), findsNothing);
        expect(state.aiChoice, isFalse);
        expect(find.text(l10n.supportAiToTeamLine), findsNothing);
        expect(find.byKey(const ValueKey('support-ai-line')), findsNothing);
        expect(
          tester
              .getSemantics(find.text(l10n.supportStaffNotice))
              .flagsCollection
              .isLiveRegion,
          isTrue,
        );
        await tester.pumpAndSettle();
        await write(tester, 'This is for a person');
        expect(backend.recipients, ['staff', SupportState.toTeamOnly]);

        // Once answers are back on, the line offers the AI again.
        backend.mode = 'ai';
        await state.checkStatus(force: true);
        await tester.pumpAndSettle();
        expect(find.text(l10n.supportAiTeamOnlyLine), findsOneWidget);
        handle.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.all(),
    );

    testWidgets(
      'after Agree, while messages go to our team on a used-up day, the '
      'line does not say the AI answers and still leads to our team only',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          SupportState.aiChoiceKey: true,
        });
        final backend = _Backend(ticket: 'open', remaining: 0);
        final state = await pumpChat(tester, backend);
        final l10n = l10nOf(tester);
        expect(state.writesToTeam, isTrue);
        expect(find.text(l10n.supportAiAgreedLine), findsNothing);
        expect(find.text(l10n.supportStaffNotice), findsNothing);
        expect(find.text(l10n.supportAutomaticNotice), findsNothing);
        final toTeam = find.text(l10n.supportAiToTeamLine);
        expect(toTeam, findsOneWidget);
        await write(tester, 'Thanks, it works now');
        expect(backend.recipients, ['staff']);
        await tester.tap(toTeam);
        await tester.pumpAndSettle();
        expect(state.aiChoice, isFalse);
        expect(find.text(l10n.supportAiTeamOnlyLine), findsOneWidget);
        await write(tester, 'One more thing');
        expect(backend.recipients, ['staff', SupportState.toTeamOnly]);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.all(),
    );

    for (final agreed in [false, true]) {
      testWidgets('while the chat is off for this phone the line offers no '
          'switch, after ${agreed ? 'Agree' : 'Not now'}', (tester) async {
        SharedPreferences.setMockInitialValues({
          SupportState.aiChoiceKey: agreed,
        });
        final backend = _Backend(mode: 'off', enabled: false);
        final state = await pumpChat(tester, backend);
        final l10n = l10nOf(tester);
        expect(state.enabled, isFalse);
        expect(find.text(l10n.supportAutomaticNotice), findsOneWidget);
        expect(find.text(l10n.supportAiAgreedLine), findsNothing);
        expect(find.text(l10n.supportAiTeamOnlyLine), findsNothing);
        expect(find.text(l10n.supportAiToTeamLine), findsNothing);
        expect(find.byKey(const ValueKey('support-ai-line')), findsNothing);
        await tester.tap(find.text(l10n.supportAutomaticNotice));
        await tester.pumpAndSettle();
        expect(find.byType(SupportAiNotice), findsNothing);
        expect(state.aiChoice, agreed);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets('a question an earlier build left waiting brings the notice '
        'up when the chat opens', (tester) async {
      SharedPreferences.setMockInitialValues(
        _waitingFromEarlierBuild('assistant'),
      );
      final backend = _Backend();
      await pumpChat(tester, backend);
      await tester.pumpAndSettle();
      expect(find.byType(SupportAiNotice), findsOneWidget);
      expect(backend.sent, isEmpty);
      await tester.tap(find.byKey(SupportAiNotice.notNowKey));
      await tester.pumpAndSettle();
      expect(backend.recipients, [SupportState.toTeamOnly]);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final agree in [false, true]) {
      testWidgets('on a TV the remote starts on Not now and can reach '
          '${agree ? 'Agree' : 'it'}', (tester) async {
        FormFactor.isTvForTest = true;
        addTearDown(() => FormFactor.isTvForTest = false);
        final backend = _Backend();
        await pumpChat(tester, backend);
        await write(tester, 'It does not connect');
        final notNow = find.byKey(SupportAiNotice.notNowKey);
        expect(
          Focus.of(
            tester.element(
              find.descendant(of: notNow, matching: find.byType(Text)),
            ),
          ).hasFocus,
          isTrue,
        );
        if (agree) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump();
        }
        // The remote's centre button.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(backend.recipients, [
          agree ? 'assistant' : SupportState.toTeamOnly,
        ]);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets('on a TV the remote switches with the line and keeps its '
        'focus on it', (tester) async {
      FormFactor.isTvForTest = true;
      addTearDown(() => FormFactor.isTvForTest = false);
      SharedPreferences.setMockInitialValues({SupportState.aiChoiceKey: true});
      final backend = _Backend();
      final state = await pumpChat(tester, backend);
      final l10n = l10nOf(tester);
      FocusNode lineFocus() => Focus.of(
        tester.element(
          find
              .descendant(
                of: find.byKey(const ValueKey('support-ai-line')),
                matching: find.byType(Text),
              )
              .first,
        ),
      );
      lineFocus().requestFocus();
      await tester.pump();
      expect(lineFocus().hasFocus, isTrue);
      // The remote's centre button.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(state.aiChoice, isFalse);
      expect(find.text(l10n.supportAiTeamOnlyLine), findsOneWidget);
      expect(lineFocus().hasFocus, isTrue);
      // A second press shows the notice, which starts on Not now.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(SupportAiNotice), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(state.aiChoice, isFalse);
      expect(backend.sent, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    test('no text of the app names the AI service or its maker, in any '
        'language', () {
      final files = Directory('lib/l10n')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.arb'))
          .toList();
      expect(files, hasLength(_languages.length));
      for (final file in files) {
        expect(
          _providerNames.hasMatch(file.readAsStringSync()),
          isFalse,
          reason: file.path,
        );
      }
      for (final path in [
        'lib/screens/support_screen.dart',
        'lib/widgets/support_ai_notice.dart',
      ]) {
        expect(
          _providerNames.hasMatch(File(path).readAsStringSync()),
          isFalse,
          reason: path,
        );
      }
    });

    for (final language in _languages) {
      testWidgets('the notice and the lines read in $language', (tester) async {
        SharedPreferences.setMockInitialValues({
          SupportState.aiChoiceKey: false,
        });
        tester.view.physicalSize = const Size(360, 640) * 3;
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);
        final backend = _Backend();
        final state = await pumpChat(tester, backend, locale: Locale(language));
        final l10n = l10nOf(tester);
        expect(find.text(l10n.supportAiTeamOnlyLine), findsOneWidget);
        await tester.tap(find.text(l10n.supportAiTeamOnlyLine));
        await tester.pumpAndSettle();
        expect(find.text(l10n.supportAiNoticeBody), findsOneWidget);
        expect(find.text(l10n.supportAiNoticeAgree), findsOneWidget);
        expect(find.text(l10n.supportAiNoticeNotNow), findsOneWidget);
        // The second paragraph names the button by its own label.
        expect(l10n.supportAiNoticeTeam, contains(l10n.supportAiNoticeNotNow));
        // It says AI, and never which AI.
        final ai = _ai[language]!;
        // At the start of a sentence too, as in Turkish.
        final sentenceStart = ai[0].toUpperCase() + ai.substring(1);
        final shown = [
          l10n.supportAiNoticeTitle,
          l10n.supportAiNoticeBody,
          l10n.supportAiNoticeTeam,
          l10n.supportAiTeamOnlyLine,
          l10n.supportAiAgreedLine,
          l10n.supportAiToTeamLine,
        ];
        for (final text in shown) {
          expect(_providerNames.hasMatch(text), isFalse, reason: text);
        }
        for (final text in [
          l10n.supportAiNoticeTitle,
          l10n.supportAiTeamOnlyLine,
          l10n.supportAiAgreedLine,
        ]) {
          expect(
            text.contains(ai) || text.contains(sentenceStart),
            isTrue,
            reason: text,
          );
        }
        expect(
          l10n.supportAiNoticeBody,
          contains(_policyAi[language] ?? ai),
          reason: language,
        );
        // The link to the privacy policy, under the body, at the start of
        // the line: on the right in a right-to-left language.
        final policy = find.byKey(SupportAiNotice.policyKey);
        expect(
          find.descendant(of: policy, matching: find.text(l10n.privacyPolicy)),
          findsOneWidget,
        );
        final bodyRect = tester.getRect(find.text(l10n.supportAiNoticeBody));
        final policyRect = tester.getRect(policy);
        expect(policyRect.top, greaterThanOrEqualTo(bodyRect.bottom));
        if (_rightToLeft.contains(language)) {
          expect(policyRect.right, closeTo(bodyRect.right, 1), reason: 'rtl');
        } else {
          expect(policyRect.left, closeTo(bodyRect.left, 1));
        }
        if (language == 'en') {
          expect(l10n.supportAiNoticeTitle, 'AI answers here');
          expect(
            l10n.supportAiNoticeBody,
            'Answers are written by an AI service that works on our behalf. '
            'It gets your question, this chat and facts about your device '
            'and connection.',
          );
          expect(l10n.privacyPolicy, 'Privacy Policy');
          expect(
            l10n.supportAiNoticeTeam,
            'Tap "Not now" to send your messages only to our team.',
          );
          expect(
            l10n.supportAiTeamOnlyLine,
            'Only our team reads your messages. Tap here to ask the AI.',
          );
          expect(
            l10n.supportAiAgreedLine,
            'The AI answers your messages. Tap here to send them only to our '
            'team.',
          );
          expect(
            l10n.supportAiToTeamLine,
            'Tap here to send your messages only to our team.',
          );
        }
        expect(tester.takeException(), isNull);

        // Agree, and the line that leads back to our team only, with the
        // quieter line under it.
        await tester.tap(find.byKey(SupportAiNotice.agreeKey));
        await tester.pumpAndSettle();
        expectAgreedLines(tester, l10n);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text(l10n.supportAiAgreedLine));
        await tester.pumpAndSettle();
        expect(find.text(l10n.supportAiTeamOnlyLine), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Agree again, then automatic answers off for everyone: the note
        // and the way to our team only, in one line.
        await tester.tap(find.text(l10n.supportAiTeamOnlyLine));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(SupportAiNotice.agreeKey));
        await tester.pumpAndSettle();
        backend.mode = 'staff';
        await state.checkStatus(force: true);
        await tester.pumpAndSettle();
        expect(find.text(l10n.supportStaffNotice), findsOneWidget);
        expect(find.text(l10n.supportAiToTeamLine), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  });
}

/// A failure no route got past, as a cut network gives: the message waits
/// on the phone.
class SocketExceptionStandIn implements Exception {
  const SocketExceptionStandIn();
}
