/// A connect that Android stopped at its VPN permission, and what the
/// error bar says about it.
///
/// The platform names the stop in the error code of the call that starts
/// the tunnel (MainActivity.kt). The service keeps the code and the name of
/// the app that holds always-on VPN, and the screen builds the sentence,
/// because only the screen knows the user's language. Until 2026-11-26
/// the service built English sentences, and every user read them in
/// English.
library;

import '../core/store_rules.dart';
import '../l10n/generated/app_localizations.dart';
import 'failure_verdict.dart';

/// Which permission stop the platform reported.
enum PermissionFailureKind {
  /// PERMISSION_DENIED: Android's request ended without an OK. The user
  /// chose Cancel, or the phone closed the request after it had been on
  /// screen for a while. Another tap usually connects.
  denied,

  /// PERMISSION_BLOCKED: Android would not ask, or closed the request by
  /// itself twice. Most often another app is set as always-on VPN.
  blocked,

  /// PERMISSION_UNAVAILABLE: the device has no VPN permission request, or
  /// the request failed to open. Some TV boxes do this on every tap, and
  /// some phones only once.
  unavailable,

  /// PERMISSION_GRANTED_NO_LINK: Android gave the permission, and the
  /// start it was for was lost on the way. Another tap connects.
  grantedNoLink,
}

class PermissionFailure {
  const PermissionFailure(this.kind, {this.owner});

  final PermissionFailureKind kind;

  /// The app set as always-on VPN, by the name Android shows for it. Only
  /// for [PermissionFailureKind.blocked], and only when the platform could
  /// read it. For the screen alone: no report or log carries it.
  final String? owner;

  /// The failure behind a platform error, or null when [code] is not a
  /// permission stop. [details] is the error's details, which carry the
  /// always-on app's name for PERMISSION_BLOCKED.
  static PermissionFailure? fromPlatform(String code, Object? details) {
    switch (code) {
      case 'PERMISSION_DENIED':
        return const PermissionFailure(PermissionFailureKind.denied);
      case 'PERMISSION_BLOCKED':
        final name = details is String ? details.trim() : '';
        return PermissionFailure(
          PermissionFailureKind.blocked,
          owner: name.isEmpty ? null : name,
        );
      case 'PERMISSION_UNAVAILABLE':
        return const PermissionFailure(PermissionFailureKind.unavailable);
      case 'PERMISSION_GRANTED_NO_LINK':
        return const PermissionFailure(PermissionFailureKind.grantedNoLink);
      default:
        return null;
    }
  }

  /// What the error bar says, in the user's language.
  ///
  /// Every sentence below names Android or its always-on VPN. iOS sends
  /// PERMISSION_DENIED when the person refuses the Add VPN Configurations
  /// alert and PERMISSION_BLOCKED when a profile forbids VPN
  /// (ios/Runner/TunnelManager.swift), and there the bar says the iOS
  /// sentence with Try again, as the diagnosis does (StoreRules.namesAndroid).
  String sentence(S l10n) => !StoreRules.namesAndroid
      ? l10n.diagVerdictNeedsPermissionIos
      : switch (kind) {
          PermissionFailureKind.denied => l10n.vpnPermissionDenied,
          PermissionFailureKind.blocked =>
            owner == null
                ? l10n.vpnPermissionBlocked
                : l10n.vpnPermissionBlockedBy(owner!),
          PermissionFailureKind.unavailable => l10n.vpnPermissionUnavailable,
          PermissionFailureKind.grantedNoLink =>
            l10n.vpnPermissionGrantedNoLink,
        };

  /// What the error bar offers. Android's VPN settings cannot give the
  /// permission, so a request that only needs an OK gets another try. The
  /// settings are where always-on VPN is turned off.
  FailureAction get action => switch (kind) {
    PermissionFailureKind.denied => FailureAction.tryAgain,
    PermissionFailureKind.grantedNoLink => FailureAction.tryAgain,
    PermissionFailureKind.blocked => FailureAction.openVpnSettings,
    PermissionFailureKind.unavailable => FailureAction.openVpnSettings,
  };
}
