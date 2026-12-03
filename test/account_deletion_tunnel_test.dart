import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/account_service.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/device_service.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// On iOS the VPN configuration iOS keeps holds the last connect's link,
/// and a start from Settings dials it. Once the backend has deleted the
/// account, the deletion asks the platform to stop the tunnel and take the
/// link out (forgetLink). These pin when it asks, and that nothing it does
/// can turn a completed deletion into an error.

class _CapturingReporter extends VpnEventReporter {
  _CapturingReporter() : super(send: (_, _, _) async {});

  final types = <VpnEventType>[];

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
    types.add(type);
  }
}

class _FakeDiagnostics extends ConnectDiagnostics {
  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async => const {'network': 'wifi', 'tcp': 'ok'};

  @override
  Future<Map<String, dynamic>> platformReport() async => const {
    'network': 'wifi',
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('fortiva/tunnel');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  // Read inside the tests: the service makes an HTTP client.
  AccountService account() => AccountService.instance;

  /// Every call the app made on the tunnel channel, in order.
  late List<String> calls;

  /// What each forgetLink call saw of the deletion around it.
  late List<({bool deleting, bool stopsTunnel})> seen;

  /// The arguments of each forgetLink call.
  late List<Object?> forgetArguments;

  void answerForgetWith(Future<Object?> Function() answer) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method != 'forgetLink') return null;
      forgetArguments.add(call.arguments);
      seen.add((
        deleting: DeviceService.deleting,
        stopsTunnel: AccountService.stopsTunnel,
      ));
      return answer();
    });
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'vpn_connected_server_id': 'dedicated-1',
      'vpn_connected_attempt': '{"door":"ws-tls"}',
      'pref_locale': 'en',
    });
    calls = [];
    seen = [];
    forgetArguments = [];
    answerForgetWith(() async => null);
    account().backendDelete = () async {};
    AccountService.iosOverride = true;
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    account().backendDelete = null;
    AccountService.iosOverride = null;
    AccountService.forgetLinkTimeout = const Duration(seconds: 15);
  });

  Future<bool> accountKeysCleared() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('vpn_connected_server_id') == null &&
        prefs.getString('vpn_connected_attempt') == null &&
        prefs.getString('pref_locale') == 'en';
  }

  group('the deletion asks iOS to forget the link', () {
    test('once, after the backend deleted the account, while no device '
        'can be registered', () async {
      var backendDone = false;
      account().backendDelete = () async {
        expect(calls, isEmpty, reason: 'asked before the backend answered');
        backendDone = true;
      };
      await account().deleteAccount();
      expect(backendDone, isTrue);
      expect(calls, ['forgetLink']);
      // On iOS the stop turns Connect On Demand off, for this reason.
      expect(forgetArguments.single, {'reason': 'account_deleted'});
      expect(seen.single.deleting, isTrue);
      expect(seen.single.stopsTunnel, isTrue);
      expect(AccountService.stopsTunnel, isFalse);
      expect(DeviceService.deleting, isFalse);
      expect(await accountKeysCleared(), isTrue);
    });

    test('never on another platform', () async {
      AccountService.iosOverride = false;
      await account().deleteAccount();
      expect(calls, isEmpty);
      expect(await accountKeysCleared(), isTrue);
    });

    test(
      'not when the backend refused: the tunnel and its link stay',
      () async {
        account().backendDelete = () async {
          throw ApiException(statusCode: 503, message: 'busy');
        };
        await expectLater(
          account().deleteAccount(),
          throwsA(isA<ApiException>()),
        );
        expect(calls, isEmpty);
        expect(AccountService.stopsTunnel, isFalse);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('vpn_connected_server_id'), 'dedicated-1');
      },
    );
  });

  group('a failure to forget does not fail the deletion', () {
    test('an error from the platform', () async {
      answerForgetWith(
        () async => throw PlatformException(
          code: 'EXCEPTION',
          message: '[NEVPNErrorDomain] code=5',
        ),
      );
      await account().deleteAccount();
      expect(calls, ['forgetLink']);
      expect(await accountKeysCleared(), isTrue);
      expect(AccountService.stopsTunnel, isFalse);
      expect(DeviceService.deleting, isFalse);
    });

    test('a platform that never answers', () async {
      AccountService.forgetLinkTimeout = const Duration(milliseconds: 50);
      final never = Completer<Object?>();
      answerForgetWith(() => never.future);
      await account().deleteAccount();
      expect(calls, ['forgetLink']);
      expect(await accountKeysCleared(), isTrue);
      expect(AccountService.stopsTunnel, isFalse);
    });

    test('a build without the call', () async {
      messenger.setMockMethodCallHandler(channel, null);
      await account().deleteAccount();
      expect(await accountKeysCleared(), isTrue);
      expect(AccountService.stopsTunnel, isFalse);
    });
  });

  group('the tunnel the deletion stops', () {
    late _CapturingReporter reporter;
    late VpnService service;
    late List<VpnEventType> outcomes;

    final server = Server(
      id: 'dedicated-1',
      name: 'edge.example',
      country: 'Germany',
      city: 'Nuremberg',
      connectionUri:
          'vless://00000000-0000-4000-8000-000000000001@192.0.2.1:443'
          '?security=tls&sni=edge.example#edge',
      flagEmoji: '',
      isDedicated: true,
      door: 'ws-tls',
    );

    setUp(() async {
      reporter = _CapturingReporter();
      service = VpnService(events: reporter, diagnostics: _FakeDiagnostics());
      outcomes = [];
      service.onOutcome = outcomes.add;
      // The platform's lines for the stop arrive before its answer, as
      // TunnelManager.forgetPayload sends them.
      answerForgetWith(() async {
        service.applyNativeStatus('disconnecting');
        service.applyNativeStatus('disconnected');
        return null;
      });
      await service.connect(server, attemptId: 'a' * 32);
      service.applyNativeStatus('connected');
      service.debugVerifying = false;
      outcomes.clear();
      reporter.types.clear();
    });

    tearDown(() => service.dispose());

    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    test('is no drop and no end of a session', () async {
      expect(service.status, VpnStatus.connected);
      await account().deleteAccount();
      await settle();
      expect(service.status, VpnStatus.disconnected);
      expect(reporter.types, isEmpty);
      expect(outcomes, isEmpty);
    });

    test('while the same lines outside a deletion are a drop', () async {
      service.applyNativeStatus('disconnecting');
      service.applyNativeStatus('disconnected');
      await settle();
      expect(service.status, VpnStatus.disconnected);
      expect(reporter.types, [VpnEventType.dropped]);
      expect(outcomes, [VpnEventType.dropped]);
    });
  });
}
