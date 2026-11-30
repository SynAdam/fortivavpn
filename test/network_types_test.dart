import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/services/network_types.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const tunnel = MethodChannel('com.vpn.fortivavpn/tunnel');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(tunnel, null));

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
}
