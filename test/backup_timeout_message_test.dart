import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/data/models/psiphon_settings.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/failure_verdict.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/invite_home.dart';

/// When the backup network does not come up in time, the screen says that
/// no way through was found on this network, and to try again later or on
/// another network.
///
/// Up to now it said "The tunnel did not start. Try another location.",
/// and once the diagnosis was in, "Try another server". Both point at the
/// phone or the server. In the 7 days to 2026-11-27 about 15 new phones
/// that never connected failed only this way, on lines where almost every
/// door check failed too: the network blocks the way out.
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

/// Diagnoses that each wait for their own gate, in the order they start,
/// and then find the control fetch passing.
class _Slow extends ConnectDiagnostics {
  final gates = <Completer<void>>[];

  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async {
    final gate = Completer<void>();
    gates.add(gate);
    await gate.future;
    return const {'control': 'ok'};
  }

  @override
  Future<Map<String, dynamic>> platformReport() async => const {};
}

/// The backup network's settings. Every value is made up.
const _backup = PsiphonSettings(
  network: {
    'PropagationChannelId': '0123456789ABCDEF',
    'SponsorId': '0123456789ABCDEF',
  },
  enabled: true,
);

/// A failed start on screen, with the verdict the service gives the
/// backup network running out of time.
class _NoWayThrough extends FakeVpn {
  _NoWayThrough() : super(VpnStatus.error) {
    errorForTest = _filedError;
  }

  @override
  FailureVerdict? get failureVerdict => FailureVerdict.noWayThrough;

  @override
  Map<String, dynamic>? get lastDiagnosis => const {'control': 'ok'};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the service', () {
    const channel = MethodChannel('com.vpn.fortivavpn/tunnel');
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
      ConnectDiagnostics? diagnostics,
    }) {
      final s = VpnService(
        events: reporter,
        diagnostics: diagnostics ?? _Diagnostics(found),
        psiphon: () => _backup,
        psiphonEntries: (_) async => null,
      );
      addTearDown(s.dispose);
      return s;
    }

    Iterable<_Row> failures() =>
        reporter.rows.where((r) => r.type == VpnEventType.connectFailed);

    for (final reason in ['timeout', 'establish_timeout']) {
      test('psiphon:$reason reads as no way through from the moment it '
          'fails, and its row is filed as before', () async {
        final vpn = service();
        await vpn.connect(Server.psiphon, attemptId: 'a' * 32);
        expect(vpn.status, VpnStatus.connecting);

        vpn.applyNativeStatus('failed:psiphon:$reason');
        // Before the diagnosis is in: the platform's words are enough.
        expect(vpn.status, VpnStatus.error);
        expect(vpn.failureVerdict, FailureVerdict.noWayThrough);
        expect(vpn.errorMessage, _filedError);

        await pumpEventQueue();
        expect(await vpn.failureSettled(), FailureVerdict.noWayThrough);
        expect(vpn.failureVerdict, FailureVerdict.noWayThrough);
        // The row is what it was: the same error and the same diag,
        // nothing added.
        final row = failures().single;
        expect(row.error, _filedError);
        expect(row.diag, {
          'control': 'ok',
          'native_step': 'psiphon',
          'native_reason': reason,
        });
      });
    }

    test('a phone with no internet is still told so', () async {
      final vpn = service(found: const {'control': 'fail'});
      await vpn.connect(Server.psiphon, attemptId: 'a' * 32);
      vpn.applyNativeStatus('failed:psiphon:timeout');
      await pumpEventQueue();

      expect(await vpn.failureSettled(), FailureVerdict.noInternet);
      expect(vpn.failureVerdict, FailureVerdict.noInternet);
    });

    test('other failed starts read as they did', () async {
      for (final raw in [
        'failed:core:port_in_use',
        'failed:psiphon:start_error',
        'failed',
      ]) {
        final vpn = service();
        await vpn.connect(Server.psiphon, attemptId: 'a' * 32);
        vpn.applyNativeStatus(raw);
        expect(vpn.failureVerdict, isNull, reason: raw);
        expect(vpn.errorMessage, _filedError, reason: raw);

        await pumpEventQueue();
        expect(vpn.failureVerdict, FailureVerdict.unknown, reason: raw);
      }
    });

    test('a start nobody tapped for shows it too, and files nothing', () async {
      // The quick settings tile or Android started the backup network, and
      // it ran out of time. No diagnosis runs for such a start.
      final vpn = service();
      vpn.applyNativeStatus('failed:psiphon:establish_timeout');
      await pumpEventQueue();

      expect(failures(), isEmpty);
      expect(vpn.status, VpnStatus.error);
      expect(vpn.errorMessage, _filedError);
      expect(vpn.failureVerdict, FailureVerdict.noWayThrough);
    });

    test('it goes with the error: on a clear, a new dial or another '
        'failure', () async {
      final vpn = service();
      vpn.applyNativeStatus('failed:psiphon:timeout');
      expect(vpn.failureVerdict, FailureVerdict.noWayThrough);
      vpn.clearError();
      expect(vpn.failureVerdict, isNull);

      vpn.applyNativeStatus('failed:psiphon:timeout');
      expect(vpn.failureVerdict, FailureVerdict.noWayThrough);
      vpn.applyNativeStatus('failed:core:startup_failed');
      expect(vpn.failureVerdict, isNull);

      vpn.applyNativeStatus('failed:psiphon:timeout');
      expect(vpn.failureVerdict, FailureVerdict.noWayThrough);
      await vpn.connect(door, attemptId: 'b' * 32);
      expect(vpn.status, VpnStatus.connecting);
      expect(vpn.errorMessage, isNull);
      expect(vpn.failureVerdict, isNull);
    });

    test('a diagnosis that lands after its error was cleared is not kept, '
        'so a later failure does not show it', () async {
      final slow = _Slow();
      final vpn = service(diagnostics: slow);
      await vpn.connect(Server.psiphon, attemptId: 'a' * 32);
      vpn.applyNativeStatus('failed:psiphon:timeout');
      // The connect flow clears it at once (ConnectFlow._backupNetwork).
      vpn.clearError();
      slow.gates.single.complete();
      await pumpEventQueue();

      // The flow still hears the verdict, and the row is filed as before.
      expect(await vpn.failureSettled(), FailureVerdict.noWayThrough);
      expect(failures().single.diag, {
        'control': 'ok',
        'native_step': 'psiphon',
        'native_reason': 'timeout',
      });
      // Nothing is on screen, and nothing is kept for it.
      expect(vpn.errorMessage, isNull);
      expect(vpn.failureVerdict, isNull);
      expect(vpn.lastDiagnosis, isNull);

      // The quick settings tile starts it again, and the start fails for a
      // reason on the phone. That says nothing about the network.
      vpn.applyNativeStatus('failed:session:orphan_profile');
      expect(vpn.status, VpnStatus.error);
      expect(vpn.errorMessage, _filedError);
      expect(vpn.failureVerdict, isNull);
      expect(vpn.lastDiagnosis, isNull);
      expect(failures(), hasLength(1));
    });

    test('a diagnosis of an earlier dial does not stand for the next '
        "dial's failure", () async {
      final slow = _Slow();
      final vpn = service(diagnostics: slow);
      await vpn.connect(Server.psiphon, attemptId: 'a' * 32);
      vpn.applyNativeStatus('failed:psiphon:timeout');
      await vpn.connect(door, attemptId: 'b' * 32);
      vpn.applyNativeStatus('failed:core:port_in_use');
      expect(slow.gates, hasLength(2));

      // The backup network's diagnosis lands while the door's failure is
      // on screen.
      slow.gates.first.complete();
      await pumpEventQueue();
      expect(vpn.errorMessage, _filedError);
      expect(vpn.failureVerdict, isNull);
      expect(vpn.lastDiagnosis, isNull);

      // Then the door's own.
      slow.gates.last.complete();
      await pumpEventQueue();
      expect(vpn.failureVerdict, FailureVerdict.unknown);
      expect(vpn.lastDiagnosis, {'control': 'ok'});
      expect(failures(), hasLength(2));
    });

    test('a second "failed" for the start on screen keeps its '
        'diagnosis', () async {
      final slow = _Slow();
      final vpn = service(diagnostics: slow);
      await vpn.connect(Server.psiphon, attemptId: 'a' * 32);
      vpn.applyNativeStatus('failed:psiphon:timeout');
      vpn.applyNativeStatus('failed');
      slow.gates.single.complete();
      await pumpEventQueue();

      expect(vpn.errorMessage, _filedError);
      expect(vpn.failureVerdict, FailureVerdict.noWayThrough);
      expect(vpn.lastDiagnosis, {'control': 'ok'});
      expect(failures(), hasLength(1));
    });
  });

  group('the screen', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      mockTunnel([]);
    });
    tearDown(unmockTunnel);

    for (final locale in ['en', 'fa']) {
      testWidgets('[$locale] says no way through was found, and offers no '
          'other server', (tester) async {
        final s = lookupS(Locale(locale));
        await pumpInviteHome(tester, vpn: _NoWayThrough(), locale: locale);

        expect(find.text(s.diagVerdictNoWayThrough), findsOneWidget);
        expect(find.text(_filedError), findsNothing);
        expect(find.text(s.diagTryAnotherServer), findsNothing);
        expect(find.textContaining(s.diagTryServer('')), findsNothing);
        expect(find.text(s.diagCheckInternet), findsNothing);
        expect(find.text(s.openVpnSettings), findsNothing);
        await inviteHomeDone(tester);
      });
    }

    test('every language has its own sentence', () {
      final en = lookupS(const Locale('en')).diagVerdictNoWayThrough;
      for (final locale in S.supportedLocales) {
        final text = lookupS(locale).diagVerdictNoWayThrough;
        expect(text, isNotEmpty, reason: locale.languageCode);
        if (locale.languageCode != 'en') {
          expect(text, isNot(en), reason: locale.languageCode);
        }
        expect(text, isNot(contains('\u2014')), reason: locale.languageCode);
        expect(text, isNot(contains('\u2013')), reason: locale.languageCode);
      }
    });
  });
}
