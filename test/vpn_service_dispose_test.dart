import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A disposed VpnService does nothing more. The service starts a check 2
/// seconds after it is made and listens to the platform's status updates,
/// and a stop arms a check 4 seconds out. When a test disposed the service
/// first, those woke up later, during another test, and failed it with "A
/// VpnService was used after being disposed" (clients #684). Seen only on
/// a loaded machine, where a test file runs longer than 2 seconds.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const tunnel = MethodChannel('fortiva/tunnel');
  const statusChannel = EventChannel('fortiva/tunnel/status');
  late MockStreamHandlerEventSink? sink;
  late VpnService service;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    sink = null;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      tunnel,
      (call) async => call.method == 'getStatus' ? 'disconnected' : null,
    );
    messenger.setMockStreamHandler(
      statusChannel,
      MockStreamHandler.inline(onListen: (_, events) => sink = events),
    );
    service = VpnService(events: VpnEventReporter(send: (_, _, _) async {}));
  });

  tearDown(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(tunnel, null);
    messenger.setMockStreamHandler(statusChannel, null);
  });

  test('the check 2 seconds after start does nothing once the service '
      'is disposed', () async {
    // Connected with no connection kept: the check would restore it and
    // tell the listeners.
    service.applyNativeStatus('connected');
    service.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 2500));
  });

  test('a status update after dispose reaches nothing', () async {
    await pumpEventQueue();
    expect(sink, isNotNull, reason: 'the service listens to the platform');
    service.dispose();
    await pumpEventQueue();
    sink!.success('connecting');
    await pumpEventQueue();
  });

  test('the check 4 seconds after a stop does nothing once the service '
      'is disposed', () async {
    service.applyNativeStatus('connected');
    await pumpEventQueue();
    // The platform never says "disconnected", so the check would end the
    // stop itself.
    unawaited(service.disconnect());
    expect(service.status, VpnStatus.disconnecting);
    service.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 4500));
  });
}
