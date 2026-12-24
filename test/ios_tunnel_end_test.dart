// How an iOS drop is reported (clients #524): the extension's record of the
// tunnel goes with the drop, as numbers and the state word only, and a
// tunnel iOS ended while the app was closed is filed once at the next
// launch. The native side is TunnelEnds in ios/Runner/TunnelManager.swift.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoDiagnostics extends ConnectDiagnostics {
  _NoDiagnostics() : super(channel: null);

  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async => {'control': 'ok'};
}

/// What the extension's record gives for a tunnel iOS ended near its
/// memory limit, with keys that must never reach a report mixed in.
const _answer = {
  'record_state': 'running',
  'ran_s': 199.4,
  'alive_age_s': 1.2,
  'footprint_age_s': 1.2,
  'footprint_every_s': 1,
  'footprint_mib': 48.6,
  'footprint_peak_mib': 48.6,
  'go_heap_mib': 39.3,
  'go_heap_peak_mib': 39.3,
  'go_mib': 44.1,
  'goroutines': 366,
  'ne_error_code': 12,
  // Not facts: an id, an address, a link and a nested map.
  'start_id': 'not-a-number',
  'server': '192.0.2.10',
  'link': 'vless://00000000-0000-4000-8000-000000000000@192.0.2.10:443',
  'memory': {'footprint_mib': 1},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const tunnel = MethodChannel('fortiva/tunnel');
  const statusChannel = EventChannel('fortiva/tunnel/status');

  late List<String> asked;
  late Map<String, Object?> answers;
  late List<Map<String, dynamic>> sent;
  late VpnEventReporter reporter;

  /// The ends the native side gives at this launch, as TunnelEnds does:
  /// one at a time, the next only once Dart has filed the one before. Each
  /// launch ([service]) starts again from `answers['tunnelEndAtLaunch']`,
  /// one end or a list of them.
  var launchEnds = <Object?>[];
  var launchGiven = false;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    asked = [];
    answers = {};
    sent = [];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tunnel, (call) async {
      asked.add(call.method);
      if (call.method == 'getStatus') return 'disconnected';
      if (call.method == 'tunnelEndAtLaunch') {
        if (launchGiven || launchEnds.isEmpty) return null;
        launchGiven = true;
        return launchEnds.first;
      }
      if (call.method == 'tunnelEndAtLaunchFiled') {
        if (launchGiven) launchEnds.removeAt(0);
        launchGiven = false;
        return null;
      }
      return answers[call.method];
    });
    messenger.setMockStreamHandler(
      statusChannel,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    reporter = VpnEventReporter(
      send: (_, events, _) async => sent.addAll(events),
      deviceId: () async => 'DEV-1',
      appVersion: () async => '2.4.3',
      platform: 'ios',
      osVersion: '27.2',
      networkType: () async => 'wifi',
      queues: const [],
    );
  });

  tearDown(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tunnel, null);
    messenger.setMockStreamHandler(statusChannel, null);
    VpnService.tunnelEndsOverride = null;
  });

  VpnService service({required bool ios}) {
    final ends = answers['tunnelEndAtLaunch'];
    launchEnds = ends is List ? [...ends] : [?ends];
    launchGiven = false;
    VpnService.tunnelEndsOverride = ios;
    final vpn = VpnService(events: reporter, diagnostics: _NoDiagnostics());
    addTearDown(vpn.dispose);
    return vpn;
  }

  /// Waits for the reporter to send what the service queued.
  Future<void> settle() async {
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      if (sent.isNotEmpty && await reporter.pending() == 0) return;
    }
  }

  group('the facts of an ended tunnel', () {
    test('only the numbers and the state word pass', () {
      final facts = tunnelEndFacts(_answer);
      expect(facts.keys.toSet(), {
        'record_state',
        'ran_s',
        'alive_age_s',
        'footprint_age_s',
        'footprint_every_s',
        'footprint_mib',
        'footprint_peak_mib',
        'go_heap_mib',
        'go_heap_peak_mib',
        'go_mib',
        'goroutines',
        'ne_error_code',
      });
      expect(facts['record_state'], 'running');
      expect(facts['footprint_mib'], 48.6);
      for (final entry in facts.entries) {
        if (entry.key == 'record_state') continue;
        expect(entry.value, isA<num>(), reason: entry.key);
      }
    });

    test('a stop code goes with them, and anything else is dropped', () {
      expect(
        tunnelEndFacts({
          'record_state': 'stopped',
          'stop_code': 15,
          'ran_s': double.nan,
          'alive_age_s': '3',
        }),
        {'record_state': 'stopped', 'stop_code': 15},
      );
      expect(tunnelEndFacts({'record_state': 'Running at 192.0.2.1'}), {});
      expect(tunnelEndFacts(null), {});
      expect(tunnelEndFacts('running'), {});
    });

    test('without a record, only a word for why passes (#524)', () {
      for (final word in ['not_up', 'stopping', 'unreadable']) {
        expect(
          tunnelEndFacts({'no_record': word, 'on_demand': 1, 'other': 'x'}),
          {'no_record': word, 'on_demand': 1},
        );
      }
      for (final word in [
        'killed',
        'Not_up',
        'not_up ',
        'unreadable at 192.0.2.10',
        'state.json',
        '',
        1,
        null,
        ['not_up'],
      ]) {
        expect(tunnelEndFacts({'no_record': word}), isEmpty, reason: '$word');
      }
    });

    test('the trims of the extension pass as numbers', () {
      expect(
        tunnelEndFacts({
          'record_state': 'running',
          'trims': 3,
          'trim_closed': 56,
          'trim_last': 'now',
        }),
        {'record_state': 'running', 'trims': 3, 'trim_closed': 56},
      );
    });

    test('the counts of the tunnel\'s connections pass as numbers', () {
      expect(
        tunnelEndFacts({
          'record_state': 'running',
          'tcp_open': 224,
          'syn_refused': 31,
          'limit_closed': 48,
          'syn_refused_at': '192.0.2.10',
        }),
        {
          'record_state': 'running',
          'tcp_open': 224,
          'syn_refused': 31,
          'limit_closed': 48,
        },
      );
    });

    test('what the app knows of Connect On Demand passes as numbers', () {
      expect(
        tunnelEndFacts({
          'record_state': 'stopped',
          'stop_code': 17,
          'on_demand': 0,
          'on_demand_wish': 1,
          'on_demand_save_error': 5,
          'restarted': 1,
          'on_demand_rules': 'connect',
          'restarted_at': '00:37',
        }),
        {
          'record_state': 'stopped',
          'stop_code': 17,
          'on_demand': 0,
          'on_demand_wish': 1,
          'on_demand_save_error': 5,
          'restarted': 1,
        },
      );
    });
  });

  group('a drop while the app runs', () {
    test('on iOS it carries the record and keeps its own reason', () async {
      final vpn = service(ios: true);
      answers['tunnelEnd'] = _answer;
      await vpn.reportDrop(
        '192.0.2.10',
        null,
        const Duration(minutes: 3),
        dropReasonKilled,
      );
      await settle();

      final row = sent.singleWhere((e) => e['type'] == 'dropped');
      final diag = row['diag'] as Map<String, dynamic>;
      expect(diag['drop_reason'], dropReasonKilled);
      expect(diag['record_state'], 'running');
      expect(diag['footprint_mib'], 48.6);
      expect(diag['footprint_every_s'], 1);
      expect(diag['go_mib'], 44.1);
      expect(diag['ne_error_code'], 12);
      expect(diag['control'], 'ok', reason: 'the diagnosis stays');
      for (final key in ['start_id', 'server', 'link', 'memory']) {
        expect(diag.containsKey(key), isFalse, reason: key);
      }
      expect(row['duration_seconds'], 180);
      expect(asked.where((m) => m == 'tunnelEnd'), hasLength(1));
    });

    test('a record that cannot say its reason does not change it', () async {
      final vpn = service(ios: true);
      answers['tunnelEnd'] = {
        'record_state': 'stopped',
        'stop_code': 1,
        'drop_reason': 'revoked',
      };
      await vpn.reportDrop('192.0.2.10', null, null, dropReasonUnknown);
      await settle();
      final diag = sent.single['diag'] as Map<String, dynamic>;
      expect(diag['drop_reason'], dropReasonUnknown);
      expect(diag['stop_code'], 1);
    });

    test('without a record, the word for why reaches the drop', () async {
      for (final word in ['not_up', 'stopping', 'unreadable']) {
        sent.clear();
        final vpn = service(ios: true);
        answers['tunnelEnd'] = {
          'no_record': word,
          'ne_error_code': 0,
          'on_demand': 1,
          'on_demand_wish': 1,
        };
        await vpn.reportDrop('192.0.2.10', null, null, dropReasonUnknown);
        await settle();
        final diag = sent.single['diag'] as Map<String, dynamic>;
        expect(diag, {
          'control': 'ok',
          'no_record': word,
          'ne_error_code': 0,
          'on_demand': 1,
          'on_demand_wish': 1,
          'drop_reason': dropReasonUnknown,
        });
      }
    });

    test('a word that is not one of the three does not reach it', () async {
      final vpn = service(ios: true);
      answers['tunnelEnd'] = {'no_record': 'tracker down at 192.0.2.10'};
      await vpn.reportDrop('192.0.2.10', null, null, dropReasonUnknown);
      await settle();
      final diag = sent.single['diag'] as Map<String, dynamic>;
      expect(diag, {'control': 'ok', 'drop_reason': dropReasonUnknown});
    });

    test('without an answer the drop is filed as before', () async {
      final vpn = service(ios: true);
      await vpn.reportDrop('192.0.2.10', null, null, dropReasonKilled);
      await settle();
      final diag = sent.single['diag'] as Map<String, dynamic>;
      expect(diag, {'control': 'ok', 'drop_reason': dropReasonKilled});
    });

    test('the reason of the launch line is not lent to a later drop', () async {
      // The launch found a tunnel iOS ended while the app was closed, and
      // said so in its first line while nothing was up here. The person
      // then turns the VPN on and off in Settings, which the app cannot
      // explain.
      final vpn = service(ios: true);
      vpn.applyNativeStatus('disconnected:$dropReasonKilled');
      vpn.applyNativeStatus('connected');
      vpn.applyNativeStatus('disconnected');
      await settle();
      final row = sent.singleWhere((e) => e['type'] == 'dropped');
      expect(row['error'], dropReasonUnknown);
      expect(
        (row['diag'] as Map<String, dynamic>)['drop_reason'],
        dropReasonUnknown,
      );
    });

    test('a reason the platform gives with the drop itself is kept', () async {
      final vpn = service(ios: true);
      vpn.applyNativeStatus('connected');
      vpn.applyNativeStatus('disconnected:$dropReasonKilled');
      await settle();
      final row = sent.singleWhere((e) => e['type'] == 'dropped');
      expect(row['error'], dropReasonKilled);
    });

    test('elsewhere the native side is not asked', () async {
      final vpn = service(ios: false);
      answers['tunnelEnd'] = _answer;
      await vpn.reportDrop('192.0.2.10', null, null, 'network_lost');
      await settle();
      expect(asked, isNot(contains('tunnelEnd')));
      expect(asked, isNot(contains('tunnelEndAtLaunch')));
      final diag = sent.single['diag'] as Map<String, dynamic>;
      expect(diag.containsKey('footprint_mib'), isFalse);
    });
  });

  group('a drop found at launch', () {
    /// When the tunnel ended, as the native side gives it (`ended_ms`).
    final ended = DateTime.utc(2026, 12, 1, 22, 15, 30, 123);
    final atLaunch = {..._answer, 'ended_ms': ended.millisecondsSinceEpoch};

    test('is filed once, as killed, at when it ended', () async {
      answers['tunnelEndAtLaunch'] = atLaunch;
      service(ios: true);
      await settle();

      // Asked once more after the filed end: the native side has no other.
      expect(asked.where((m) => m == 'tunnelEndAtLaunch'), hasLength(2));
      final row = sent.single;
      expect(row['type'], 'dropped');
      expect(row['error'], dropReasonKilled);
      expect(row['platform'], 'ios');
      expect(row['duration_seconds'], 199);
      final diag = row['diag'] as Map<String, dynamic>;
      expect(diag['drop_reason'], dropReasonKilled);
      expect(diag['found_at_launch'], isTrue);
      expect(diag['footprint_mib'], 48.6);
      expect(diag['go_heap_mib'], 39.3);
      expect(diag['ran_s'], 199.4);
      expect(diag['alive_age_s'], 1.2);
      // Stamped with the native side's own end time to the millisecond, so
      // the same end filed again has the same client_ts.
      expect(row['client_ts'], '2026-12-01T22:15:30.123Z');
      expect(diag.containsKey('ended_ms'), isFalse);
      // Nothing of this launch: no server, door, attempt or network.
      for (final key in [
        'server_host',
        'door',
        'attempt_id',
        'strategy',
        'network_type',
        'carrier',
      ]) {
        expect(row.containsKey(key), isFalse, reason: key);
      }
      for (final key in ['start_id', 'server', 'link', 'memory']) {
        expect(diag.containsKey(key), isFalse, reason: key);
      }
    });

    test(
      'the native side hears once the row is queued, and only then',
      () async {
        answers['tunnelEndAtLaunch'] = atLaunch;
        service(ios: true);
        await settle();
        expect(
          asked,
          containsAllInOrder(['tunnelEndAtLaunch', 'tunnelEndAtLaunchFiled']),
        );
        expect(asked.where((m) => m == 'tunnelEndAtLaunchFiled'), hasLength(1));
        expect(sent, hasLength(1));
      },
    );

    test('given again at the next launch, it carries the same time', () async {
      answers['tunnelEndAtLaunch'] = atLaunch;
      service(ios: true);
      await settle();
      service(ios: true);
      for (var i = 0; i < 50 && sent.length < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(sent, hasLength(2));
      expect(sent[0]['client_ts'], sent[1]['client_ts']);
    });

    test('each end iOS kept while the app was away is filed once, oldest '
        'first', () async {
      // Connect On Demand started the tunnel again after each end, and the
      // extension kept the end each new start replaced.
      final first = DateTime.utc(2026, 12, 1, 20);
      final second = DateTime.utc(2026, 12, 1, 21);
      answers['tunnelEndAtLaunch'] = [
        {..._answer, 'ended_ms': first.millisecondsSinceEpoch},
        {..._answer, 'ended_ms': second.millisecondsSinceEpoch},
        atLaunch,
      ];
      service(ios: true);
      for (var i = 0; i < 100 && sent.length < 3; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await settle();

      expect(sent.map((e) => e['client_ts']), [
        '2026-12-01T20:00:00.000Z',
        '2026-12-01T21:00:00.000Z',
        '2026-12-01T22:15:30.123Z',
      ]);
      for (final row in sent) {
        expect(row['error'], dropReasonKilled);
        expect((row['diag'] as Map)['found_at_launch'], isTrue);
      }
      expect(asked.where((m) => m == 'tunnelEndAtLaunchFiled'), hasLength(3));
      expect(launchEnds, isEmpty);
    });

    test('a launch asks for no more ends than the extension keeps', () async {
      answers['tunnelEndAtLaunch'] = [
        for (var i = 0; i < VpnService.endsAtLaunch + 3; i++)
          {..._answer, 'ended_ms': 1764600000000 + i * 1000},
      ];
      service(ios: true);
      for (var i = 0; i < 200 && sent.length < VpnService.endsAtLaunch; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await settle();
      expect(sent, hasLength(VpnService.endsAtLaunch));
      expect(
        asked.where((m) => m == 'tunnelEndAtLaunch'),
        hasLength(VpnService.endsAtLaunch),
      );
    });

    test('nothing is filed when the native side has none', () async {
      service(ios: true);
      await settle();
      expect(asked, contains('tunnelEndAtLaunch'));
      expect(asked, isNot(contains('tunnelEndAtLaunchFiled')));
      expect(sent, isEmpty);
      expect(await reporter.pending(), 0);
    });

    test('nothing is sent while the person has sharing off, and it is '
        'not given again', () async {
      SharedPreferences.setMockInitialValues({
        VpnEventReporter.sharePrefKey: false,
      });
      answers['tunnelEndAtLaunch'] = atLaunch;
      service(ios: true);
      await settle();
      expect(asked, contains('tunnelEndAtLaunch'));
      expect(asked, contains('tunnelEndAtLaunchFiled'));
      expect(sent, isEmpty);
    });

    test('elsewhere the launch does not ask', () async {
      answers['tunnelEndAtLaunch'] = _answer;
      service(ios: false);
      await settle();
      expect(asked, isNot(contains('tunnelEndAtLaunch')));
      expect(sent, isEmpty);
    });
  });
}
