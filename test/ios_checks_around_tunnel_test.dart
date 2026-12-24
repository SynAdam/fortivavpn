// The iOS gates of design PR 13 and the memory line of PR 14: the stall
// watch and its download check run on iOS, the app's door checks count as
// reading the phone's network while connected only once the native side
// says they go around the tunnel, and the extension's memory readings stay
// on the phone.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/data/models/stall_watch_settings.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/door_sweep.dart';
import 'package:fortiva_vpn/services/stall_watch.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Reporter extends VpnEventReporter {
  final List<Map<String, dynamic>?> diags = [];

  @override
  Future<void> record(
    VpnEventType type, {
    String? serverHost,
    String? door,
    String? attemptId,
    Map<String, dynamic>? strategy,
    Duration? duration,
    String? error,
    Map<String, dynamic>? diag,
    int? bytesUp,
    int? bytesDown,
    DateTime? at,
  }) async {
    if (type == VpnEventType.heartbeat) diags.add(diag);
  }

  @override
  Future<void> flush() async {}
}

class _NoDiagnostics extends ConnectDiagnostics {
  _NoDiagnostics() : super(channel: null);

  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async => {};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const tunnel = MethodChannel('fortiva/tunnel');
  const statusChannel = EventChannel('fortiva/tunnel/status');
  late List<MethodCall> calls;
  late Map<String, Object? Function(MethodCall)> answers;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls = [];
    answers = {};
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tunnel, (call) async {
      calls.add(call);
      final answer = answers[call.method];
      if (answer != null) return answer(call);
      return call.method == 'getStatus' ? 'disconnected' : null;
    });
    messenger.setMockStreamHandler(
      statusChannel,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
  });

  tearDown(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tunnel, null);
    messenger.setMockStreamHandler(statusChannel, null);
    StallWatch.supportedOverride = null;
    StallWatch.platformForTest = null;
    DoorSweep.platformForTest = null;
    DoorSweep.checksAroundTunnel = false;
    VpnService.checksAroundOverride = null;
    StallWatchSettings.current = StallWatchSettings.builtIn;
  });

  int asked(String method) => calls.where((c) => c.method == method).length;

  group('the stall watch', () {
    test('runs on Android and iOS, and not on the desktop until its service '
        'says the checks go around the tunnel', () {
      for (final (platform, runs) in [
        (TargetPlatform.android, true),
        (TargetPlatform.iOS, true),
        (TargetPlatform.windows, false),
        (TargetPlatform.macOS, false),
        (TargetPlatform.linux, false),
      ]) {
        StallWatch.platformForTest = platform;
        expect(StallWatch.supported, runs, reason: '$platform');
      }
    });

    test('its download check runs wherever the watch runs', () async {
      StallWatch.supportedOverride = true;
      StallWatchSettings.current = const StallWatchSettings(
        probeBytes: 65536,
        probeTimeout: Duration(seconds: 2),
      );
      final service = VpnService(
        events: _Reporter(),
        diagnostics: _NoDiagnostics(),
      );
      addTearDown(service.dispose);

      answers['throughputSample'] = (_) => {
        'status': 200,
        'bytes': 65536,
        'ms': 700,
      };
      expect(await service.stallWatch.probe(), isTrue);
      final sent = calls.lastWhere((c) => c.method == 'throughputSample');
      expect(sent.arguments, {'bytes': 65536, 'capMs': 2000});

      // A trickle within the time fails the check, as a throttled tunnel
      // should.
      answers['throughputSample'] = (_) => {
        'status': 200,
        'bytes': 9000,
        'ms': 2000,
      };
      expect(await service.stallWatch.probe(), isFalse);
      expect(asked('testConnection'), 0);
    });
  });

  group('checks while connected', () {
    test('count as the phone\'s network on iOS only once the native '
        'side says they go around the tunnel', () {
      final sweep = DoorSweep(reporter: _Reporter());
      DoorSweep.platformForTest = TargetPlatform.iOS;
      expect(sweep.measuresRealNetwork(connected: false), isTrue);
      expect(sweep.measuresRealNetwork(connected: true), isFalse);
      DoorSweep.checksAroundTunnel = true;
      expect(sweep.measuresRealNetwork(connected: true), isTrue);

      // Android leaves its app out of its tunnel; Linux runs no client,
      // whatever the flag says. The desktop is in door_sweep_test.dart.
      DoorSweep.platformForTest = TargetPlatform.android;
      DoorSweep.checksAroundTunnel = false;
      expect(sweep.measuresRealNetwork(connected: true), isTrue);
      DoorSweep.platformForTest = TargetPlatform.linux;
      DoorSweep.checksAroundTunnel = true;
      expect(sweep.measuresRealNetwork(connected: true), isFalse);

      // A sweep a test builds with a fixed answer keeps it.
      DoorSweep.platformForTest = TargetPlatform.iOS;
      DoorSweep.checksAroundTunnel = true;
      final fixed = DoorSweep(appBypassesTunnel: false, reporter: _Reporter());
      expect(fixed.measuresRealNetwork(connected: true), isFalse);
    });

    test('the service asks once per verified tunnel and clears the answer '
        'when it goes', () async {
      VpnService.checksAroundOverride = true;
      answers['checksAroundTunnel'] = (_) => true;
      final service = VpnService(
        events: _Reporter(),
        diagnostics: _NoDiagnostics(),
      );
      addTearDown(service.dispose);
      await pumpEventQueue();
      expect(asked('checksAroundTunnel'), 0);

      service.applyNativeStatus('connected');
      await pumpEventQueue();
      expect(asked('checksAroundTunnel'), 1);
      expect(DoorSweep.checksAroundTunnel, isTrue);

      // Other changes of the same tunnel do not ask again.
      service.applyNativeStatus('connected');
      service.clearError();
      service.clearError();
      await pumpEventQueue();
      expect(asked('checksAroundTunnel'), 1);

      service.applyNativeStatus('disconnected');
      await pumpEventQueue();
      expect(DoorSweep.checksAroundTunnel, isFalse);

      // No answer, or a false one, keeps the gate shut.
      answers['checksAroundTunnel'] = (_) => throw PlatformException(code: 'x');
      service.applyNativeStatus('connected');
      await pumpEventQueue();
      expect(asked('checksAroundTunnel'), 2);
      expect(DoorSweep.checksAroundTunnel, isFalse);
    });

    test('a throttled tunnel on iOS is reported, and left to the step that '
        'checks doors only once the checks go around it', () async {
      const throttle = StallFinding(
        trigger: StallWatch.triggerThrottle,
        probes: 3,
        quietFor: Duration.zero,
        up: 20000,
        down: 20000,
      );
      VpnService.checksAroundOverride = true;
      answers['checksAroundTunnel'] = (_) => false;
      final reporter = _Reporter();
      final service = VpnService(
        events: reporter,
        diagnostics: _NoDiagnostics(),
      );
      addTearDown(service.dispose);
      final told = <StallFinding>[];
      service.onThrottle = told.add;
      service.applyNativeStatus('connected');
      await pumpEventQueue();
      expect(asked('checksAroundTunnel'), 1);
      expect(DoorSweep.checksAroundTunnel, isFalse);
      reporter.diags.clear();

      service.debugThrottle(throttle);
      await pumpEventQueue();
      expect(told, isEmpty);
      expect(reporter.diags.single, containsPair('stall_trigger', 'throttle'));
      expect(service.isConnected, isTrue);

      DoorSweep.checksAroundTunnel = true;
      service.debugThrottle(throttle);
      await pumpEventQueue();
      expect(told, [throttle]);
    });

    test('Android never asks', () async {
      VpnService.checksAroundOverride = false;
      final service = VpnService(
        events: _Reporter(),
        diagnostics: _NoDiagnostics(),
      );
      addTearDown(service.dispose);
      service.applyNativeStatus('connected');
      await pumpEventQueue();
      expect(asked('checksAroundTunnel'), 0);
    });
  });

  test('the extension\'s memory readings stay out of the heartbeat', () async {
    final reporter = _Reporter();
    answers['tunnelStats'] = (_) => {
      'bytes_up': 10,
      'bytes_down': 20,
      'network': 'wifi',
      'memory': {
        'footprint_mib': 21.5,
        'footprint_peak_mib': 24.0,
        'go_heap_mib': 6.1,
        'go_heap_peak_mib': 7.2,
        'goroutines': 140,
      },
    };
    final service = VpnService(events: reporter, diagnostics: _NoDiagnostics());
    addTearDown(service.dispose);
    service.applyNativeStatus('connected');
    await pumpEventQueue();
    reporter.diags.clear();

    final printed = <String>[];
    final saved = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) printed.add(message);
    };
    addTearDown(() => debugPrint = saved);
    await service.sendHeartbeat();
    debugPrint = saved;

    expect(reporter.diags, isNotEmpty);
    for (final diag in reporter.diags) {
      expect(diag?.containsKey('memory'), isNot(true));
      expect('$diag', isNot(contains('go_heap')));
      expect('$diag', isNot(contains('footprint')));
    }
    expect(
      printed,
      contains(
        'VpnService: tunnel memory: footprint 21.5 MiB, peak 24.0 MiB; '
        'Go heap 6.1 MiB, peak 7.2 MiB; goroutines 140',
      ),
    );
  });
}
