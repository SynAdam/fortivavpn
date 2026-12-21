import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/account_service.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/device_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// On Android the VPN core's log of the last minutes is kept in a private
/// file, and it names the sites the phone opened. Once the backend has
/// deleted the account, the deletion asks Android to erase it
/// (eraseCoreLog). These pin when it asks, and that nothing it does can
/// turn a completed deletion into an error.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('fortiva/tunnel');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  AccountService account() => AccountService.instance;

  /// Every call the app made on the tunnel channel, in order.
  late List<String> calls;

  /// Whether a device could be registered at each eraseCoreLog call.
  late List<bool> deleting;

  void answerEraseWith(Future<Object?> Function() answer) {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method != 'eraseCoreLog') return null;
      deleting.add(DeviceService.deleting);
      return answer();
    });
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'vpn_connected_server_id': 'dedicated-1',
      'pref_locale': 'en',
    });
    calls = [];
    deleting = [];
    answerEraseWith(() async => null);
    account().backendDelete = () async {};
    AccountService.iosOverride = false;
    AccountService.androidOverride = true;
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    account().backendDelete = null;
    AccountService.iosOverride = null;
    AccountService.androidOverride = null;
    AccountService.eraseCoreLogTimeout = const Duration(seconds: 5);
  });

  Future<bool> accountKeysCleared() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('vpn_connected_server_id') == null &&
        prefs.getString('pref_locale') == 'en';
  }

  group('the deletion asks Android to erase the core log', () {
    test('once, after the backend deleted the account', () async {
      var backendDone = false;
      account().backendDelete = () async {
        expect(calls, isEmpty, reason: 'asked before the backend answered');
        backendDone = true;
      };
      await account().deleteAccount();
      expect(backendDone, isTrue);
      expect(calls, ['eraseCoreLog']);
      expect(deleting.single, isTrue);
      expect(DeviceService.deleting, isFalse);
      expect(await accountKeysCleared(), isTrue);
    });

    test('never on another platform', () async {
      AccountService.androidOverride = false;
      await account().deleteAccount();
      expect(calls, isEmpty);
      expect(await accountKeysCleared(), isTrue);
    });

    test('not when the backend refused', () async {
      account().backendDelete = () async {
        throw ApiException(statusCode: 503, message: 'busy');
      };
      await expectLater(
        account().deleteAccount(),
        throwsA(isA<ApiException>()),
      );
      expect(calls, isEmpty);
    });
  });

  group('a failure to erase does not fail the deletion', () {
    test('an error from the platform', () async {
      answerEraseWith(
        () async => throw PlatformException(code: 'EXCEPTION', message: 'io'),
      );
      await account().deleteAccount();
      expect(calls, ['eraseCoreLog']);
      expect(await accountKeysCleared(), isTrue);
      expect(DeviceService.deleting, isFalse);
    });

    test('a platform that never answers', () async {
      AccountService.eraseCoreLogTimeout = const Duration(milliseconds: 50);
      final never = Completer<Object?>();
      answerEraseWith(() => never.future);
      await account().deleteAccount();
      expect(calls, ['eraseCoreLog']);
      expect(await accountKeysCleared(), isTrue);
    });

    test('a build without the call', () async {
      messenger.setMockMethodCallHandler(channel, null);
      await account().deleteAccount();
      expect(await accountKeysCleared(), isTrue);
    });
  });
}
