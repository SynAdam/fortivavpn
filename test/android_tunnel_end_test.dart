// How Android's tunnel ends are filed. A stop from the notification, the
// quick settings tile or the widget is the person's own disconnect, not a
// drop (clients #581). A tunnel that ended while the app's process was gone
// is filed once at the next launch (clients #580). The native side is
// TunnelEnds.kt and V2RayVpnService.REASON_USER_STOP.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/tunnel_ends.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Counts the drop probes, which a stop the person made must not run.
class _CountingDiagnostics extends ConnectDiagnostics {
  _CountingDiagnostics() : super(channel: null);

  int runs = 0;

  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async {
    runs++;
    return {'control': 'ok'};
  }
}

/// The platform's kept ends, in memory.
class _Store implements TunnelEndStore {
  List<TunnelEnd> ends = [];
  final List<String> filedIds = [];
  bool answers = true;
  int asked = 0;

  @override
  Future<List<TunnelEnd>?> unfiled() async {
    asked++;
    if (!answers) return null;
    return ends.where((e) => !filedIds.contains(e.id)).toList()
      ..sort((a, b) => a.endedAt.compareTo(b.endedAt));
  }

  @override
  Future<bool> filed(List<String> ids) async {
    filedIds.addAll(ids);
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const tunnel = MethodChannel('fortiva/tunnel');
  const statusChannel = EventChannel('fortiva/tunnel/status');

  late List<Map<String, dynamic>> sent;
  late VpnEventReporter reporter;
  late _CountingDiagnostics diagnostics;
  late _Store store;
  late List<String> asked;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    sent = [];
    asked = [];
    diagnostics = _CountingDiagnostics();
    store = _Store();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tunnel, (call) async {
      asked.add(call.method);
      if (call.method == 'getStatus') return 'disconnected';
      return null;
    });
    messenger.setMockStreamHandler(
      statusChannel,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    reporter = VpnEventReporter(
      send: (_, events, _) async => sent.addAll(events),
      deviceId: () async => 'DEV-1',
      appVersion: () async => '2.9.0',
      platform: 'android',
      osVersion: '16',
      networkType: () async => 'wifi',
      queues: const [],
    );
  });

  tearDown(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tunnel, null);
    messenger.setMockStreamHandler(statusChannel, null);
  });

  VpnService service() {
    final vpn = VpnService(
      events: reporter,
      diagnostics: diagnostics,
      android: true,
      ios: false,
      tunnelEnds: store,
    );
    addTearDown(vpn.dispose);
    return vpn;
  }

  /// Waits until [done] holds, or about two seconds.
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// Waits for the reporter to send what the service queued.
  Future<void> settle() async {
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      if (sent.isNotEmpty && await reporter.pending() == 0) return;
    }
  }

  group('a stop the person made outside the app', () {
    test('is filed as disconnected, with no drop and no probes', () async {
      final vpn = service();
      vpn.applyNativeStatus('connected');
      await until(() => vpn.status == VpnStatus.connected);
      vpn.applyNativeStatus('disconnected:$stopReasonUser');
      await settle();

      expect(vpn.status, VpnStatus.disconnected);
      expect(sent.map((e) => e['type']), ['disconnected']);
      expect(diagnostics.runs, 0);
    });

    test('any other end is still a drop, with its probes', () async {
      final vpn = service();
      vpn.applyNativeStatus('connected');
      await until(() => vpn.status == VpnStatus.connected);
      vpn.applyNativeStatus('disconnected:network_lost');
      await settle();

      final row = sent.single;
      expect(row['type'], 'dropped');
      expect(row['error'], 'network_lost');
      expect(diagnostics.runs, 1);
    });
  });

  group('an end found at launch', () {
    final now = DateTime.now().toUtc();
    final stopped = TunnelEnd(
      id: '1',
      endedAt: DateTime.utc(2026, 12, 20, 18, 0, 5, 250),
      ran: const Duration(minutes: 42, seconds: 7),
      reason: stopReasonUser,
    );
    final revoked = TunnelEnd(
      id: '2',
      endedAt: DateTime.utc(2026, 12, 20, 19),
      ran: const Duration(seconds: 90),
      reason: dropReasonRevoked,
    );
    final unexplained = TunnelEnd(
      id: '3',
      endedAt: DateTime.utc(2026, 12, 20, 20),
      reason: '',
    );

    test('a stop the person made is filed as disconnected, at when it '
        'ended', () async {
      store.ends = [stopped];
      service();
      await until(() => store.filedIds.isNotEmpty);
      await settle();

      final row = sent.single;
      expect(row['type'], 'disconnected');
      expect(row['platform'], 'android');
      expect(row['duration_seconds'], 2527);
      expect(row['client_ts'], '2026-12-20T18:00:05.250Z');
      expect(row['diag'], {'found_at_launch': true});
      expect(row.containsKey('error'), isFalse);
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
      expect(store.filedIds, ['1']);
      expect(diagnostics.runs, 0);
    });

    test('any other end is a drop for its reason, or unknown', () async {
      store.ends = [unexplained, revoked];
      service();
      await until(() => store.filedIds.length == 2);
      await settle();

      expect(sent.map((e) => e['client_ts']), [
        '2026-12-20T19:00:00.000Z',
        '2026-12-20T20:00:00.000Z',
      ]);
      expect(sent.map((e) => e['type']), ['dropped', 'dropped']);
      expect(sent.map((e) => e['error']), [dropReasonRevoked, 'unknown']);
      expect(sent[0]['duration_seconds'], 90);
      expect(sent[1].containsKey('duration_seconds'), isFalse);
      expect(sent[0]['diag'], {
        'drop_reason': dropReasonRevoked,
        'found_at_launch': true,
      });
      expect(store.filedIds, ['2', '3']);
      expect(diagnostics.runs, 0);
    });

    test('a restart of the phone and an update of the app are filed as '
        'disconnected, because no failure ended them', () async {
      store.ends = [
        TunnelEnd(
          id: '4',
          endedAt: DateTime.utc(2026, 12, 20, 21),
          ran: const Duration(hours: 3),
          reason: endReasonRestart,
        ),
        TunnelEnd(
          id: '5',
          endedAt: DateTime.utc(2026, 12, 20, 23),
          ran: const Duration(minutes: 50),
          reason: endReasonUpdate,
        ),
      ];
      service();
      await until(() => store.filedIds.length == 2);
      await settle();

      expect(sent.map((e) => e['type']), ['disconnected', 'disconnected']);
      expect(sent.map((e) => e['duration_seconds']), [10800, 3000]);
      expect(sent.map((e) => e['client_ts']), [
        '2026-12-20T21:00:00.000Z',
        '2026-12-20T23:00:00.000Z',
      ]);
      for (final row in sent) {
        expect(row.containsKey('error'), isFalse);
        expect(row['diag'], {'found_at_launch': true});
      }
      expect(store.filedIds, ['4', '5']);
      expect(diagnostics.runs, 0);
    });

    test('is filed once: the next launch finds it marked', () async {
      store.ends = [stopped, revoked];
      service();
      await until(() => store.filedIds.length == 2);
      await settle();
      service();
      await until(() => store.asked >= 2);
      await settle();
      expect(sent, hasLength(2));
    });

    test('a launch that did not mark it files it again at the same time, '
        'which the backend keeps once', () async {
      store.ends = [stopped];
      store.filedIds.clear();
      final first = _ForgetfulStore(store);
      final vpn = VpnService(
        events: reporter,
        diagnostics: diagnostics,
        android: true,
        ios: false,
        tunnelEnds: first,
      );
      addTearDown(vpn.dispose);
      await until(() => first.tried > 0);
      await settle();
      service();
      await until(() => sent.length >= 2);
      expect(sent, hasLength(2));
      expect(sent[0]['type'], sent[1]['type']);
      expect(sent[0]['client_ts'], sent[1]['client_ts']);
    });

    test('nothing is sent while the person has sharing off, and it is '
        'marked so it is not given again', () async {
      SharedPreferences.setMockInitialValues({
        VpnEventReporter.sharePrefKey: false,
      });
      store.ends = [stopped];
      service();
      await until(() => store.filedIds.isNotEmpty);
      await settle();
      expect(store.filedIds, ['1']);
      expect(sent, isEmpty);
    });

    test('nothing is filed when the platform does not answer', () async {
      store.answers = false;
      service();
      await until(() => store.asked > 0);
      await settle();
      expect(sent, isEmpty);
      expect(store.filedIds, isEmpty);
    });

    test('an end after the launch is left for the status that reports '
        'it', () async {
      final vpn = service();
      vpn.applyNativeStatus('connected');
      await until(() => vpn.status == VpnStatus.connected);
      // The tunnel process keeps the end before the app hears the stop.
      store.ends = [
        TunnelEnd(
          id: '9',
          endedAt: now.add(const Duration(days: 1)),
          reason: stopReasonUser,
        ),
      ];
      vpn.applyNativeStatus('disconnected:$stopReasonUser');
      await until(() => store.filedIds.isNotEmpty);
      await settle();
      // One row, from the status, and the end marked as seen.
      expect(sent.map((e) => e['type']), ['disconnected']);
      expect((sent.single['diag'] as Map?)?['found_at_launch'], isNull);
      expect(store.filedIds, ['9']);
    });

    test(
      'a status this run hears does not mark an end from before it',
      () async {
        store.answers = false;
        final vpn = service();
        await until(() => store.asked > 0);
        store
          ..answers = true
          ..ends = [stopped];
        vpn.applyNativeStatus('disconnected');
        await until(() => store.asked > 1);
        await settle();
        expect(store.filedIds, isEmpty);
      },
    );

    test('on Android the platform is asked, elsewhere it is not', () async {
      final android = VpnService(
        events: reporter,
        diagnostics: diagnostics,
        android: true,
        ios: false,
      );
      addTearDown(android.dispose);
      await until(() => asked.contains('tunnelEnds'));
      expect(asked, contains('tunnelEnds'));

      asked.clear();
      final other = VpnService(
        events: reporter,
        diagnostics: diagnostics,
        android: false,
        ios: false,
      );
      addTearDown(other.dispose);
      other.applyNativeStatus('disconnected');
      await settle();
      expect(asked, isNot(contains('tunnelEnds')));
      expect(sent, isEmpty);
    });
  });

  group('the platform channel', () {
    late List<MethodCall> calls;
    late Object? answer;

    setUp(() {
      calls = [];
      answer = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(tunnel, (call) async {
            calls.add(call);
            return call.method == 'tunnelEnds' ? answer : null;
          });
    });

    test('gives the ends oldest first, and drops what is not one', () async {
      answer = [
        {'id': '20', 'ended_ms': 2000, 'ran_s': 12, 'reason': 'killed'},
        {'id': '10', 'ended_ms': 1000, 'ran_s': 1.5, 'reason': 'user_stop'},
        {'id': '30', 'ended_ms': 3000, 'reason': 'Stopped at 192.0.2.1'},
        {'id': 'not an id', 'ended_ms': 4000, 'reason': 'killed'},
        {'id': '50', 'reason': 'killed'},
        'not a map',
      ];
      final ends = await ChannelTunnelEndStore(tunnel).unfiled();
      expect(ends, [
        TunnelEnd(
          id: '10',
          endedAt: DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true),
          ran: const Duration(milliseconds: 1500),
          reason: 'user_stop',
        ),
        TunnelEnd(
          id: '20',
          endedAt: DateTime.fromMillisecondsSinceEpoch(2000, isUtc: true),
          ran: const Duration(seconds: 12),
          reason: 'killed',
        ),
        TunnelEnd(
          id: '30',
          endedAt: DateTime.fromMillisecondsSinceEpoch(3000, isUtc: true),
          reason: '',
        ),
      ]);
      expect(calls.single.method, 'tunnelEnds');
    });

    test('marks the ends it is given, and asks nothing for none', () async {
      final channel = ChannelTunnelEndStore(tunnel);
      expect(await channel.filed(['10', '20']), isTrue);
      expect(await channel.filed([]), isTrue);
      expect(calls.single.method, 'tunnelEndsFiled');
      expect(calls.single.arguments, {
        'ids': ['10', '20'],
      });
    });

    test('a platform that does not answer gives null', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(tunnel, (call) async {
            throw PlatformException(code: 'error');
          });
      expect(await ChannelTunnelEndStore(tunnel).unfiled(), isNull);
      expect(await ChannelTunnelEndStore(tunnel).filed(['1']), isFalse);
    });
  });
}

/// A store whose marks never reach the platform: the launch ended before
/// it marked the end.
class _ForgetfulStore implements TunnelEndStore {
  _ForgetfulStore(this.inner);

  final _Store inner;
  int tried = 0;

  @override
  Future<List<TunnelEnd>?> unfiled() => inner.unfiled();

  @override
  Future<bool> filed(List<String> ids) async {
    tried++;
    return false;
  }
}
