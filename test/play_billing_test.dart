import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/services/play_billing.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';

/// GooglePlayBilling.isAvailable, run through the plugin's own Dart code
/// (InAppPurchaseAndroidPlatform and its BillingClientManager), with only
/// the plugin's Android side faked.
///
/// The plugin's own question never connects to Play again. It connects
/// when it starts, and again only after a call Play turned away. The app
/// asks isAvailable() before each such call, so on a phone where Play
/// could not be reached at that first connection, the app's question must
/// try a new connection itself, or it would say no until the app's process
/// ends.

/// The plugin's Android side, as it behaves on a phone: only
/// startConnection connects, and a connection that failed stays down.
class _Android extends Fake implements BillingClient {
  _Android({required this.reachable});

  /// Whether Play's billing service can be bound now.
  bool reachable;

  /// Whether the plugin's Android client is gone, as after the activity
  /// closed. isReady() then throws, as the plugin does.
  bool gone = false;

  bool _up = false;
  int connects = 0;
  int ends = 0;

  @override
  Future<BillingResultWrapper> startConnection({
    required OnBillingServiceDisconnected onBillingServiceDisconnected,
    BillingChoiceMode billingChoiceMode = BillingChoiceMode.playBillingOnly,
    Object? pendingPurchasesParams,
  }) async {
    connects++;
    gone = false;
    _up = reachable;
    return BillingResultWrapper(
      responseCode: reachable
          ? BillingResponse.ok
          : BillingResponse.billingUnavailable,
    );
  }

  @override
  Future<void> endConnection() async {
    ends++;
    _up = false;
    gone = true;
  }

  @override
  Future<bool> isReady() async {
    if (gone) {
      throw PlatformException(
        code: 'UNAVAILABLE',
        message: 'BillingClient is unset. Try reconnecting.',
      );
    }
    return _up;
  }
}

/// Puts the plugin on [android], as the app starts it on a phone, and
/// waits for its first connection.
Future<void> _start(_Android android) async {
  InAppPurchasePlatform.instance = InAppPurchaseAndroidPlatform(
    manager: BillingClientManager(billingClientFactory: (_, _) => android),
  );
  await pumpEventQueue();
}

void main() {
  setUpAll(() {
    // InAppPurchase.instance puts the real plugin in place on Android, and
    // that one would call into Android. Made once on another platform, it
    // uses whatever _start puts in place.
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    InAppPurchase.instance;
    debugDefaultTargetPlatformOverride = null;
  });

  group('GooglePlayBilling.isAvailable', () {
    test('sees Play once it is back, after the first connection '
        'failed', () async {
      final android = _Android(reachable: false);
      await _start(android);
      final play = GooglePlayBilling();
      expect(await play.isAvailable(), isFalse);

      android.reachable = true;
      // The plugin's own question does not connect again.
      expect(await InAppPurchase.instance.isAvailable(), isFalse);
      expect(await play.isAvailable(), isTrue);
    });

    test('tries one new connection for each question while Play cannot '
        'be reached, never more', () async {
      final android = _Android(reachable: false);
      await _start(android);
      final play = GooglePlayBilling();
      for (var i = 0; i < 3; i++) {
        expect(await play.isAvailable(), isFalse);
      }

      // The plugin's first connection, then one for each question.
      expect(android.connects, 4);
      expect(android.ends, 3);
    });

    test('makes no new connection while Play is connected', () async {
      final android = _Android(reachable: true);
      await _start(android);
      final play = GooglePlayBilling();
      expect(await play.isAvailable(), isTrue);
      expect(await play.isAvailable(), isTrue);

      expect(android.connects, 1);
      expect(android.ends, 0);
    });

    test('connects again once the plugin lost its connection with the '
        'activity', () async {
      final android = _Android(reachable: true);
      await _start(android);
      final play = GooglePlayBilling();
      expect(await play.isAvailable(), isTrue);

      android.gone = true;
      expect(await play.isAvailable(), isTrue);
      expect(android.connects, 2);
    });

    test('questions asked at the same time share one new '
        'connection', () async {
      final android = _Android(reachable: false);
      await _start(android);
      final play = GooglePlayBilling();
      final answers = await Future.wait([
        play.isAvailable(),
        play.isAvailable(),
      ]);

      expect(answers, [false, false]);
      expect(android.ends, 1);
      expect(android.connects, 2);
    });
  });
}
