import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/failure_verdict.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/invite_home.dart';

/// When the device could not make the VPN interface for the second time in
/// a tap, the screen says the device did not let the app start a VPN
/// connection, and to restart it.
///
/// Some TV boxes throw from Android's VpnService.Builder.establish() on
/// every dial ("failed:interface:establish_error"). Up to now each failure
/// read as an ordinary failed start, and the screen said "Try another
/// server". The connect flow says whether a dial of the same tap failed
/// that way already (VpnService.interfaceFailedInTap), and only the second
/// such failure has the new verdict.
///
/// Only the screen changes. The row filed for the failure keeps its error
/// text and its diag, so counts by error do not move.

const _filedError = 'The tunnel did not start. Try another location.';

class _Row {
  _Row(this.type, this.error, this.diag);
  final VpnEventType type;
  final String? error;
  final Map<String, dynamic>? diag;
}

class _Reporter extends VpnEventReporter {
  _Reporter() : super(send: (_, _, _) async {}, queues: const []);

  final rows = <_Row>[];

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
    rows.add(_Row(type, error, diag));
  }
}

/// What every diagnosis finds: [found].
class _Diagnostics extends ConnectDiagnostics {
  _Diagnostics(this.found);

  final Map<String, dynamic> found;

  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async => found;

  @override
  Future<Map<String, dynamic>> platformReport() async => const {};
}

/// A failed start on screen, with the verdict the service gives a tap's
/// second failure to make the VPN interface.
class _NoInterface extends FakeVpn {
  _NoInterface() : super(VpnStatus.error) {
    errorForTest = _filedError;
  }

  @override
  FailureVerdict? get failureVerdict => FailureVerdict.noInterface;

  @override
  Map<String, dynamic>? get lastDiagnosis => const {'control': 'ok'};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the service', () {
    const channel = MethodChannel('fortiva/tunnel');
    const door = Server(
      id: 'dedicated-0',
      name: 'Fortiva DE',
      country: 'Germany',
      city: 'Nuremberg',
      connectionUri: 'vless://u@198.51.100.20:443?security=reality#DE',
      flagEmoji: '',
      isDedicated: true,
      door: 'xhttp-reality',
    );
    const establish = 'failed:interface:establish_error';
    late _Reporter reporter;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => null);
      reporter = _Reporter();
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    VpnService service({
      Map<String, dynamic> found = const {'control': 'ok'},
      bool android = true,
    }) {
      final s = VpnService(
        events: reporter,
        diagnostics: _Diagnostics(found),
        android: android,
      );
      addTearDown(s.dispose);
      return s;
    }

    Iterable<_Row> failures() =>
        reporter.rows.where((r) => r.type == VpnEventType.connectFailed);

    test('the first one in a tap reads as it did, and the flow can count '
        'it', () async {
      final vpn = service();
      await vpn.connect(door, attemptId: 'a' * 32);
      vpn.applyNativeStatus(establish);

      expect(vpn.failedOnInterface, isTrue);
      expect(vpn.failureVerdict, isNull);
      await pumpEventQueue();
      expect(await vpn.failureSettled(), FailureVerdict.unknown);
      expect(vpn.failureVerdict, FailureVerdict.unknown);
      expect(vpn.errorMessage, _filedError);
    });

    test('the second one is its own verdict from the moment it fails, and '
        'its row is filed as before', () async {
      final vpn = service();
      vpn.interfaceFailedInTap = true;
      await vpn.connect(door, attemptId: 'a' * 32);
      // The connect takes the word, so a dial no tap started reads alone.
      expect(vpn.interfaceFailedInTap, isFalse);
      vpn.applyNativeStatus(establish);

      // Before the diagnosis is in: the platform's words are enough.
      expect(vpn.status, VpnStatus.error);
      expect(vpn.failedOnInterface, isTrue);
      expect(vpn.failureVerdict, FailureVerdict.noInterface);
      expect(vpn.errorMessage, _filedError);

      await pumpEventQueue();
      expect(await vpn.failureSettled(), FailureVerdict.noInterface);
      expect(vpn.failureVerdict, FailureVerdict.noInterface);
      // The row is what it was: the same error and the same diag, nothing
      // added.
      final row = failures().single;
      expect(row.error, _filedError);
      expect(row.diag, {
        'control': 'ok',
        'native_step': 'interface',
        'native_reason': 'establish_error',
      });
    });

    test(
      'the second one outranks a diagnosis that found no internet',
      () async {
        final vpn = service(found: const {'control': 'fail'});
        vpn.interfaceFailedInTap = true;
        await vpn.connect(door, attemptId: 'a' * 32);
        vpn.applyNativeStatus(establish);
        await pumpEventQueue();

        expect(await vpn.failureSettled(), FailureVerdict.noInterface);
        expect(vpn.failureVerdict, FailureVerdict.noInterface);
      },
    );

    test('another failed start after one reads as it did', () async {
      for (final raw in [
        'failed:core:startup_failed',
        'failed:tun2socks:process_error',
        'failed',
      ]) {
        final vpn = service();
        vpn.interfaceFailedInTap = true;
        await vpn.connect(door, attemptId: 'a' * 32);
        vpn.applyNativeStatus(raw);
        expect(vpn.failedOnInterface, isFalse, reason: raw);
        expect(vpn.failureVerdict, isNull, reason: raw);

        await pumpEventQueue();
        expect(vpn.failureVerdict, FailureVerdict.unknown, reason: raw);
      }
    });

    test('kept until the next connect, which takes its own word', () async {
      final vpn = service();
      vpn.interfaceFailedInTap = true;
      await vpn.connect(door, attemptId: 'a' * 32);
      vpn.applyNativeStatus(establish);
      vpn.clearError();
      // Cleared off the screen, still known to the flow.
      expect(vpn.failureVerdict, isNull);
      expect(vpn.failedOnInterface, isTrue);

      await vpn.connect(door, attemptId: 'b' * 32);
      expect(vpn.failedOnInterface, isFalse);
      vpn.applyNativeStatus(establish);
      // Nobody said a dial of this tap failed that way before.
      expect(vpn.failureVerdict, isNull);
    });

    test('a start nobody tapped for is never the second one, and files '
        'nothing', () async {
      final vpn = service();
      vpn.interfaceFailedInTap = true;
      await vpn.connect(door, attemptId: 'a' * 32);
      vpn.applyNativeStatus(establish);
      await pumpEventQueue();
      vpn.clearError();

      // The quick settings tile, say, started the tunnel and it failed.
      vpn.applyNativeStatus(establish);
      await pumpEventQueue();
      expect(failures(), hasLength(1));
      expect(vpn.failureVerdict, isNull);
    });

    test('only on Android', () async {
      final vpn = service(android: false);
      vpn.interfaceFailedInTap = true;
      await vpn.connect(door, attemptId: 'a' * 32);
      vpn.applyNativeStatus(establish);

      expect(vpn.failedOnInterface, isFalse);
      expect(vpn.failureVerdict, isNull);
      await pumpEventQueue();
      expect(vpn.failureVerdict, FailureVerdict.unknown);
    });
  });

  group('the screen', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      mockTunnel([]);
    });
    tearDown(unmockTunnel);

    for (final locale in ['en', 'fa']) {
      testWidgets('[$locale] says the device did not let the app start a VPN '
          'connection, and offers no other server', (tester) async {
        final s = lookupS(Locale(locale));
        await pumpInviteHome(tester, vpn: _NoInterface(), locale: locale);

        expect(find.text(s.diagVerdictNoInterface), findsOneWidget);
        expect(find.text(_filedError), findsNothing);
        expect(find.text(s.vpnPermissionUnavailable), findsNothing);
        expect(find.text(s.diagTryAnotherServer), findsNothing);
        expect(find.textContaining(s.diagTryServer('')), findsNothing);
        expect(find.text(s.openVpnSettings), findsNothing);
        expect(find.text(s.vpnPermissionTryAgain), findsNothing);
        await inviteHomeDone(tester);
      });
    }

    test('every language has its own sentence', () {
      final en = lookupS(const Locale('en')).diagVerdictNoInterface;
      for (final locale in S.supportedLocales) {
        final text = lookupS(locale).diagVerdictNoInterface;
        expect(text, isNotEmpty, reason: locale.languageCode);
        if (locale.languageCode != 'en') {
          expect(text, isNot(en), reason: locale.languageCode);
        }
        expect(text, isNot(contains('\u2014')), reason: locale.languageCode);
        expect(text, isNot(contains('\u2013')), reason: locale.languageCode);
      }
      // Iranian Persian letters, not the Arabic ones.
      final fa = lookupS(const Locale('fa')).diagVerdictNoInterface;
      expect(fa, isNot(contains('\u064a')));
      expect(fa, isNot(contains('\u0643')));
    });
  });
}
