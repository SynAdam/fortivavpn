import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/data/models/checklist_settings.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/door_sweep.dart';

/// The control fetch on iOS and the desktop while our tunnel is up and the
/// app's door checks go around it (DoorSweep.checksAroundTunnel): the
/// tunnel core makes it through the channel's `reach`, so it reads the
/// device's own network, as Android's app reads it outside its tunnel.
/// Otherwise, and when the core gives no answer, the app makes it itself,
/// as before.
///
/// No Flutter binding here: with one, every request answers 400 without
/// leaving the test. The channel's answers come from a messenger of the
/// test's own, and the app's own fetch reaches a server on this machine.
class _Messenger implements BinaryMessenger {
  _Messenger(this.answer);

  /// What the native side answers to a call. A thrown PlatformException
  /// is an error answer; MissingPluginException is no answer at all.
  Future<Object?> Function(MethodCall call) answer;
  final calls = <MethodCall>[];
  static const _codec = StandardMethodCodec();

  @override
  Future<ByteData?>? send(String channel, ByteData? message) async {
    final call = _codec.decodeMethodCall(message);
    calls.add(call);
    try {
      return _codec.encodeSuccessEnvelope(await answer(call));
    } on PlatformException catch (e) {
      return _codec.encodeErrorEnvelope(code: e.code, message: e.message);
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    PlatformMessageResponseCallback? callback,
  ) async {}

  @override
  void setMessageHandler(String channel, MessageHandler? handler) {}
}

void main() {
  late HttpServer server;
  late String site;
  late int hits;
  late _Messenger messenger;
  late ConnectDiagnostics diagnostics;

  setUp(() async {
    ChecklistSettings.current = null;
    DoorSweep.checksAroundTunnel = false;
    hits = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      hits++;
      request.response
        ..statusCode = HttpStatus.noContent
        ..close();
    });
    site = 'http://127.0.0.1:${server.port}/generate_204';
    messenger = _Messenger((_) async => null);
    diagnostics = ConnectDiagnostics(
      channel: MethodChannel(
        'fortiva/tunnel',
        const StandardMethodCodec(),
        messenger,
      ),
    );
  });

  tearDown(() async {
    DoorSweep.checksAroundTunnel = false;
    ChecklistSettings.current = null;
    await server.close(force: true);
  });

  List<MethodCall> reaches() =>
      messenger.calls.where((c) => c.method == 'reach').toList();

  group('the control fetch', () {
    test('is the app\'s own while the checks do not go around the tunnel, as '
        'on Android and a desktop without its service\'s yes', () async {
      messenger.answer = (_) async => {'ok': true, 'ms': 5, 'url': site};
      final out = await diagnostics.controlCheck(urls: [site]);
      expect(out['control'], 'ok');
      expect(out['control_url'], site);
      expect(hits, 1);
      expect(reaches(), isEmpty);
    });

    test('goes to the core while they do, with the addresses, the wait and '
        'what counts', () async {
      DoorSweep.checksAroundTunnel = true;
      const other = 'http://192.0.2.7/generate_204';
      messenger.answer = (_) async => {'ok': true, 'ms': 12, 'url': other};

      final out = await diagnostics.controlCheck(urls: [site, other]);
      expect(out['control'], 'ok');
      expect(out['control_url'], other);
      expect(out['control_ms'], isA<int>());
      expect(hits, 0, reason: 'the app did not fetch through the tunnel');
      expect(reaches().single.arguments, {
        'urls': [site, other],
        'timeoutMs': ConnectDiagnostics.controlTimeout.inMilliseconds,
        'answer': 'ok',
      });

      await diagnostics.controlCheck(urls: [site], only204: true);
      expect((reaches().last.arguments as Map)['answer'], '204');
      expect(hits, 0);
    });

    test('that reached nothing through the core fails, and the app does not '
        'fetch through the tunnel after it', () async {
      DoorSweep.checksAroundTunnel = true;
      messenger.answer = (_) async => {'ok': false, 'ms': 4000};
      final out = await diagnostics.controlCheck(urls: [site]);
      expect(out, {'control': 'fail'});
      expect(hits, 0);
    });

    test('is the app\'s own when the core gives no answer', () async {
      DoorSweep.checksAroundTunnel = true;
      for (final answer in <Future<Object?> Function(MethodCall)>[
        // The tunnel went down, or the checks are not bound around it.
        (_) async => null,
        (_) async => throw PlatformException(code: 'EXCEPTION'),
        (_) async => throw MissingPluginException(),
      ]) {
        messenger.answer = answer;
        final before = hits;
        final out = await diagnostics.controlCheck(urls: [site]);
        expect(out['control'], 'ok');
        expect(hits, before + 1);
      }
      expect(reaches(), hasLength(3));
    });

    test('is the app\'s own without a channel', () async {
      DoorSweep.checksAroundTunnel = true;
      final out = await ConnectDiagnostics().controlCheck(urls: [site]);
      expect(out['control'], 'ok');
      expect(hits, 1);
    });

    test('takes the backend\'s addresses to the core too', () async {
      DoorSweep.checksAroundTunnel = true;
      ChecklistSettings.current = ChecklistSettings.fromJson({
        'control_urls': [site],
      });
      messenger.answer = (_) async => {'ok': true, 'ms': 3, 'url': site};
      await diagnostics.controlCheck();
      expect((reaches().single.arguments as Map)['urls'], [site]);
      expect(hits, 0);
    });
  });

  group('the check of a site inside the country', () {
    // The iOS app makes none (StoreRules.asksSitesInIran). The desktop
    // makes it, and its tunnel service makes the fetch while the checks
    // go around the tunnel, as it makes the control fetch.
    test('is the app\'s own fetch while the checks do not go around the '
        'tunnel', () async {
      messenger.answer = (_) async => {'ok': true, 'ms': 30, 'url': site};
      final out = await diagnostics.homeCheck(urls: [site]);
      expect(out['control_home'], 'ok');
      expect(out['control_home_url'], site);
      expect(out['control_home_ms'], isA<int>());
      expect(hits, 1);
      expect(reaches(), isEmpty);
    });

    test('goes to the core while they do, with any answer counting', () async {
      DoorSweep.checksAroundTunnel = true;
      const other = 'https://192.0.2.9/';
      messenger.answer = (_) async => {'ok': true, 'ms': 30, 'url': other};
      final out = await diagnostics.homeCheck(urls: [site, other]);
      expect(out['control_home'], 'ok');
      expect(out['control_home_url'], other);
      expect(out['control_home_ms'], isA<int>());
      expect(hits, 0, reason: 'the app did not fetch through the tunnel');
      expect(reaches().single.arguments, {
        'urls': [site, other],
        'timeoutMs': ConnectDiagnostics.homeTimeout.inMilliseconds * 2,
        'answer': 'any',
      });

      messenger.answer = (_) async => {'ok': false, 'ms': 8000};
      final none = await diagnostics.homeCheck(urls: [site]);
      expect(none['control_home'], 'fail');
      expect(none['control_home_ms'], isA<int>());
      expect(hits, 0);

      // No answer from the core: the app makes the fetch itself.
      messenger.answer = (_) async => null;
      expect((await diagnostics.homeCheck(urls: [site]))['control_home'], 'ok');
      expect(hits, 1);
    });

    test(
      'is not made on iOS: neither the core nor the site is asked',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        DoorSweep.checksAroundTunnel = true;
        messenger.answer = (_) async => {'ok': true, 'ms': 30, 'url': site};
        expect(await diagnostics.homeCheck(urls: [site]), {
          'control_home': 'fail',
        });
        ChecklistSettings.current = ChecklistSettings.fromJson({
          'home_control_urls': ['https://a.example/'],
        });
        expect(await diagnostics.homeCheck(), {'control_home': 'fail'});
        expect(hits, 0);
        expect(reaches(), isEmpty);
      },
    );
  });
}
