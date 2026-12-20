import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/services/network_types.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const tunnel = MethodChannel('fortiva/tunnel');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(tunnel, null);
    NetworkTypes.forgetChanges();
  });

  test('the names read as connectivity_plus reads them', () {
    expect(
      NetworkTypes.fromNames([
        'wifi',
        'mobile',
        'ethernet',
        'vpn',
        'bluetooth',
        'satellite',
        'other',
        'none',
      ]),
      [
        ConnectivityResult.wifi,
        ConnectivityResult.mobile,
        ConnectivityResult.ethernet,
        ConnectivityResult.vpn,
        ConnectivityResult.bluetooth,
        ConnectivityResult.satellite,
        ConnectivityResult.other,
        ConnectivityResult.none,
      ],
    );
    // A name the plugin does not know is none, as in the plugin.
    expect(NetworkTypes.fromNames(['lora']), [ConnectivityResult.none]);
    expect(NetworkTypes.fromNames([]), isEmpty);
  });

  test(
    'on Android the tunnel channel answers, not connectivity_plus',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(tunnel, (call) async {
        calls.add(call.method);
        return ['vpn', 'mobile'];
      });
      expect(await NetworkTypes.check(android: true), [
        ConnectivityResult.vpn,
        ConnectivityResult.mobile,
      ]);
      expect(calls, ['networkTypes']);
    },
  );

  test(
    'an engine without the tunnel channel (the keeper) asks connectivity_plus',
    () async {
      const plugin = MethodChannel('dev.fluttercommunity.plus/connectivity');
      final pluginCalls = <String>[];
      messenger.setMockMethodCallHandler(plugin, (call) async {
        pluginCalls.add(call.method);
        return ['wifi'];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(plugin, null));
      // No handler on the tunnel channel: MissingPluginException.
      expect(await NetworkTypes.check(android: true), [
        ConnectivityResult.wifi,
      ]);
      expect(pluginCalls, ['check']);
    },
  );

  test('a failed read throws, as checkConnectivity does', () async {
    messenger.setMockMethodCallHandler(tunnel, (call) async {
      throw PlatformException(code: 'error', message: 'binder');
    });
    await expectLater(
      NetworkTypes.check(android: true),
      throwsA(isA<PlatformException>()),
    );
  });

  test(
    'on Android the changes come from the app\'s own stream, not connectivity_plus',
    () async {
      const plugin = EventChannel(
        'dev.fluttercommunity.plus/connectivity_status',
      );
      var pluginListens = 0;
      messenger.setMockStreamHandler(
        plugin,
        MockStreamHandler.inline(onListen: (_, events) => pluginListens++),
      );
      addTearDown(() => messenger.setMockStreamHandler(plugin, null));
      messenger.setMockStreamHandler(
        NetworkTypes.changesChannel,
        MockStreamHandler.inline(
          onListen: (_, events) {
            // The network now, then a change, as the plugin sends them.
            events.success(['wifi']);
            events.success(['mobile', 'vpn']);
            events.endOfStream();
          },
        ),
      );
      addTearDown(
        () => messenger.setMockStreamHandler(NetworkTypes.changesChannel, null),
      );
      expect(await NetworkTypes.changes(android: true).toList(), [
        [ConnectivityResult.wifi],
        [ConnectivityResult.mobile, ConnectivityResult.vpn],
      ]);
      expect(pluginListens, 0);
    },
  );

  // The reports listen for as long as the app runs, and a tap that waits to
  // try again listens beside them and then stops. Flutter keeps one listener
  // for each channel name, so a stream of its own for each would leave the
  // reports deaf after the first such tap.
  test('one listener that stops leaves the others listening', () async {
    MockStreamHandlerEventSink? sink;
    var listens = 0, cancels = 0;
    messenger.setMockStreamHandler(
      NetworkTypes.changesChannel,
      MockStreamHandler.inline(
        onListen: (_, events) {
          listens++;
          sink = events;
        },
        onCancel: (_) => cancels++,
      ),
    );
    addTearDown(
      () => messenger.setMockStreamHandler(NetworkTypes.changesChannel, null),
    );
    final reports = <List<ConnectivityResult>>[];
    final tap = <List<ConnectivityResult>>[];
    final first = NetworkTypes.changes(android: true).listen(reports.add);
    await pumpEventQueue();
    final second = NetworkTypes.changes(android: true).listen(tap.add);
    await pumpEventQueue();
    sink!.success(['wifi']);
    await pumpEventQueue();
    await second.cancel();
    await pumpEventQueue();
    sink!.success(['mobile']);
    await pumpEventQueue();
    expect(tap, [
      [ConnectivityResult.wifi],
    ]);
    expect(reports, [
      [ConnectivityResult.wifi],
      [ConnectivityResult.mobile],
    ]);
    expect((listens, cancels), (1, 0));
    await first.cancel();
    await pumpEventQueue();
    expect((listens, cancels), (1, 1));
  });

  test('the changes stream reads names it does not know as none', () async {
    messenger.setMockStreamHandler(
      NetworkTypes.changesChannel,
      MockStreamHandler.inline(
        onListen: (_, events) {
          events.success(['lora']);
          events.endOfStream();
        },
      ),
    );
    addTearDown(
      () => messenger.setMockStreamHandler(NetworkTypes.changesChannel, null),
    );
    expect(await NetworkTypes.changes(android: true).toList(), [
      [ConnectivityResult.none],
    ]);
  });
}
