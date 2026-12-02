import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/data/models/connection_data.dart';
import 'package:fortiva_vpn/data/models/psiphon_settings.dart';
import 'package:fortiva_vpn/data/models/server.dart';
import 'package:fortiva_vpn/l10n/generated/app_localizations.dart';
import 'package:fortiva_vpn/services/connect_diagnostics.dart';
import 'package:fortiva_vpn/services/failure_verdict.dart';
import 'package:fortiva_vpn/services/permission_failure.dart';
import 'package:fortiva_vpn/services/vpn_event_reporter.dart';
import 'package:fortiva_vpn/services/vpn_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A connect that Android stops at its VPN permission is said in the
/// user's language, from the platform's own code, with the one thing that
/// helps: another try when Android only needed an OK, and VPN settings
/// when another app holds always-on VPN.
///
/// Until 2026-11-26 the service built English sentences, so a user in
/// any of the other 17 languages read them in English. In the 7 days
/// through 2026-11-26, 152 taps stopped at the permission and 64 more
/// ended without an OK.
const _owner = 'NPV Tunnel';

const _link = Server(
  id: 'official-1',
  name: 'DE',
  country: 'Germany',
  city: 'Falkenstein',
  connectionUri: 'vless://u@198.51.100.10:443?type=tcp#de',
  flagEmoji: '',
);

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

class _Diagnostics extends ConnectDiagnostics {
  @override
  Future<Map<String, dynamic>> collect({
    String? host,
    int port = 443,
    String? sni,
  }) async => const {'control': 'ok'};

  @override
  Future<Map<String, dynamic>> platformReport() async => const {};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final en = lookupS(const Locale('en'));

  group('the platform code', () {
    test('names the stop', () {
      expect(
        PermissionFailure.fromPlatform('PERMISSION_DENIED', null)!.kind,
        PermissionFailureKind.denied,
      );
      expect(
        PermissionFailure.fromPlatform('PERMISSION_BLOCKED', null)!.kind,
        PermissionFailureKind.blocked,
      );
      expect(
        PermissionFailure.fromPlatform('PERMISSION_UNAVAILABLE', null)!.kind,
        PermissionFailureKind.unavailable,
      );
      expect(
        PermissionFailure.fromPlatform(
          'PERMISSION_GRANTED_NO_LINK',
          null,
        )!.kind,
        PermissionFailureKind.grantedNoLink,
      );
    });

    test('is no permission stop when it is any other code', () {
      // A request a newer one replaced belongs to no attempt on screen.
      expect(
        PermissionFailure.fromPlatform('PERMISSION_SUPERSEDED', null),
        isNull,
      );
      expect(PermissionFailure.fromPlatform('START_FAILED', _owner), isNull);
    });

    test('carries the always-on app only for a blocked request', () {
      expect(
        PermissionFailure.fromPlatform('PERMISSION_BLOCKED', _owner)!.owner,
        _owner,
      );
      expect(
        PermissionFailure.fromPlatform(
          'PERMISSION_BLOCKED',
          ' $_owner ',
        )!.owner,
        _owner,
      );
      // Android could not read the app, or gave no label.
      expect(
        PermissionFailure.fromPlatform('PERMISSION_BLOCKED', '  ')!.owner,
        isNull,
      );
      expect(
        PermissionFailure.fromPlatform('PERMISSION_BLOCKED', 42)!.owner,
        isNull,
      );
      expect(
        PermissionFailure.fromPlatform('PERMISSION_DENIED', _owner)!.owner,
        isNull,
      );
    });
  });

  group('the bar', () {
    PermissionFailure of(PermissionFailureKind kind, {String? owner}) =>
        PermissionFailure(kind, owner: owner);

    test('says what happened and what to do, for each stop', () {
      expect(
        of(PermissionFailureKind.denied).sentence(en),
        en.vpnPermissionDenied,
      );
      expect(
        of(PermissionFailureKind.blocked, owner: _owner).sentence(en),
        en.vpnPermissionBlockedBy(_owner),
      );
      expect(
        of(PermissionFailureKind.blocked, owner: _owner).sentence(en),
        startsWith('$_owner is set as always-on VPN'),
      );
      expect(
        of(PermissionFailureKind.blocked).sentence(en),
        en.vpnPermissionBlocked,
      );
      expect(
        of(PermissionFailureKind.unavailable).sentence(en),
        en.vpnPermissionUnavailable,
      );
      expect(
        of(PermissionFailureKind.grantedNoLink).sentence(en),
        en.vpnPermissionGrantedNoLink,
      );
    });

    test('offers another try where Android only needed an OK, and VPN '
        'settings where always-on VPN is turned off', () {
      expect(of(PermissionFailureKind.denied).action, FailureAction.tryAgain);
      expect(
        of(PermissionFailureKind.grantedNoLink).action,
        FailureAction.tryAgain,
      );
      expect(
        of(PermissionFailureKind.blocked, owner: _owner).action,
        FailureAction.openVpnSettings,
      );
      expect(
        of(PermissionFailureKind.blocked).action,
        FailureAction.openVpnSettings,
      );
      expect(
        of(PermissionFailureKind.unavailable).action,
        FailureAction.openVpnSettings,
      );
    });

    test('speaks every language of the app, and names the always-on app '
        'in each', () {
      final stops = [
        for (final kind in PermissionFailureKind.values) of(kind),
        of(PermissionFailureKind.blocked, owner: _owner),
      ];
      expect(S.supportedLocales, hasLength(18));
      for (final locale in S.supportedLocales) {
        final l10n = lookupS(locale);
        final code = locale.languageCode;
        for (final stop in stops) {
          final said = stop.sentence(l10n);
          expect(said.trim(), isNotEmpty, reason: '$code ${stop.kind}');
          expect(
            said,
            isNot(matches(RegExp(r'[\u2013\u2014]'))),
            reason: '$code ${stop.kind}',
          );
          if (code != 'en') {
            expect(
              said,
              isNot(stop.sentence(en)),
              reason: '$code ${stop.kind} is still in English',
            );
          }
        }
        expect(
          of(PermissionFailureKind.blocked, owner: _owner).sentence(l10n),
          contains(_owner),
          reason: code,
        );
        expect(l10n.vpnPermissionTryAgain.trim(), isNotEmpty, reason: code);
      }
    });
  });

  // iOS sends PERMISSION_DENIED when the person refuses the Add VPN
  // Configurations alert, and PERMISSION_BLOCKED when a profile forbids VPN
  // (ios/Runner/TunnelManager.swift). App Store guideline 2.3.10 keeps
  // Android out of the iPhone app, so there every stop says the iOS
  // sentence, and the home screen turns Open VPN settings into Try again.
  group('the bar on iOS', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('says the iOS sentence for every stop, in every language', () {
      final stops = [
        for (final kind in PermissionFailureKind.values)
          PermissionFailure(kind),
        const PermissionFailure(PermissionFailureKind.blocked, owner: _owner),
      ];
      for (final locale in S.supportedLocales) {
        final l10n = lookupS(locale);
        for (final stop in stops) {
          expect(
            stop.sentence(l10n),
            l10n.diagVerdictNeedsPermissionIos,
            reason: '${locale.languageCode} ${stop.kind}',
          );
        }
      }
      final denied = const PermissionFailure(
        PermissionFailureKind.denied,
      ).sentence(en);
      expect(denied, isNot(contains('Android')));
      expect(denied, isNot(contains('always-on')));
    });

    test('keeps another try for a refused alert', () {
      expect(
        const PermissionFailure(PermissionFailureKind.denied).action,
        FailureAction.tryAgain,
      );
    });
  });

  group('the service', () {
    const channel = MethodChannel('fortiva/tunnel');
    late PlatformException refusal;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      PsiphonSettings.current = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'connect') throw refusal;
            return call.method == 'getStatus' ? 'disconnected' : null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      ConnectionData.current = ConnectionData.off;
    });

    VpnService service(_Reporter reporter) {
      final s = VpnService(
        events: reporter,
        diagnostics: _Diagnostics(),
        psiphon: () => null,
      );
      addTearDown(s.dispose);
      return s;
    }

    test('keeps the stop and the always-on app for the screen, and '
        'reports neither the name nor anything new', () async {
      refusal = PlatformException(
        code: 'PERMISSION_BLOCKED',
        message: 'Always-on VPN is held by another app',
        details: _owner,
      );
      final reporter = _Reporter();
      final vpn = service(reporter);

      await vpn.connect(_link);
      await vpn.failureSettled();

      expect(vpn.status, VpnStatus.error);
      expect(vpn.errorMessage, isNotNull);
      expect(vpn.permissionFailure!.kind, PermissionFailureKind.blocked);
      expect(vpn.permissionFailure!.owner, _owner);
      expect(vpn.errorNeedsVpnSettings, isTrue);
      expect(vpn.failedOnPermission, isTrue);
      // The verdict, and so the support chat's category, is as before.
      expect(vpn.failureVerdict, FailureVerdict.needsPermission);

      final failed = reporter.rows.where(
        (r) => r.type == VpnEventType.connectFailed,
      );
      expect(failed, hasLength(1));
      expect(failed.single.error, 'PERMISSION_BLOCKED');
      for (final row in reporter.rows) {
        expect('${row.error} ${row.diag}', isNot(contains(_owner)));
      }
    });

    for (final (code, kind) in [
      ('PERMISSION_DENIED', PermissionFailureKind.denied),
      ('PERMISSION_UNAVAILABLE', PermissionFailureKind.unavailable),
      ('PERMISSION_GRANTED_NO_LINK', PermissionFailureKind.grantedNoLink),
    ]) {
      test('keeps $code for the screen', () async {
        refusal = PlatformException(code: code, message: 'from the platform');
        final vpn = service(_Reporter());

        await vpn.connect(_link);

        expect(vpn.permissionFailure!.kind, kind);
        expect(vpn.permissionFailure!.owner, isNull);
      });
    }

    test('forgets the stop with the error, and keeps failedOnPermission for '
        'the connect flow', () async {
      refusal = PlatformException(code: 'PERMISSION_DENIED');
      final vpn = service(_Reporter());

      await vpn.connect(_link);
      expect(vpn.permissionFailure, isNotNull);

      vpn.clearError();

      expect(vpn.permissionFailure, isNull);
      expect(vpn.failedOnPermission, isTrue);
    });

    test(
      'has no stop for a failure that is not about the permission',
      () async {
        refusal = PlatformException(code: 'START_FAILED', message: 'no tunnel');
        final vpn = service(_Reporter());

        await expectLater(
          vpn.connect(_link),
          throwsA(isA<PlatformException>()),
        );

        expect(vpn.errorMessage, 'no tunnel');
        expect(vpn.permissionFailure, isNull);
      },
    );
  });
}
