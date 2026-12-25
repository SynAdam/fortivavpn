import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../api/billing_service.dart';
import '../../api/config_service.dart';
import '../../api/device_service.dart';
import '../../services/install_referrer.dart';
import 'code_models.dart';
import 'codes_service.dart';

/// Creators' codes on this device: whether the backend takes them, the
/// codes this device uses, and a code the install link carried that waits
/// for the person's answer.
///
/// The rest of the app reads only what this gives. The code box asks it
/// for a code's terms before it applies the code, the Settings card shows
/// [codes], and the home screen shows [linkPreview] once.
///
/// While the backend has codes switched off, its routes answer 404:
/// [available] stays false, and the app looks and behaves as it did
/// before codes existed.
class CodesState extends ChangeNotifier {
  CodesState({
    CodesService? service,
    Future<String> Function()? deviceId,
    void Function(QuotaStatus quota)? adoptQuota,
    Future<void> Function()? billingChanged,
    Future<String?> Function()? linkCode,
    Future<void> Function()? linkAnswered,
    DateTime Function()? now,
  }) : _service = service ?? CodesService(),
       _deviceId = deviceId ?? DeviceService().getDeviceId,
       _adoptQuota = adoptQuota,
       _billingChanged = billingChanged,
       _linkCode = linkCode ?? InstallReferrer.creatorCode,
       _linkAnswered = linkAnswered ?? InstallReferrer.creatorCodeAnswered,
       _now = now ?? DateTime.now;

  final CodesService _service;
  final Future<String> Function() _deviceId;
  final void Function(QuotaStatus quota)? _adoptQuota;
  final Future<void> Function()? _billingChanged;
  final Future<String?> Function() _linkCode;
  final Future<void> Function() _linkAnswered;
  final DateTime Function() _now;

  /// How long the list is trusted before a return to the app loads it
  /// again.
  static const refreshAfter = Duration(minutes: 10);

  bool _available = false;
  bool _live = false;
  List<MyCode> _codes = const [];
  DateTime? _loadedAt;
  Future<void>? _refreshing;
  CodePreview? _linkPreview;
  bool _checkingLink = false;
  bool _disposed = false;

  /// Whether the backend takes creators' codes for this device: its list
  /// answered. False until then, and while the backend has codes off.
  bool get available => _available;

  /// Whether the backend gives what codes promise, as its list said
  /// ([codesGive]). While it does not (shadow), the code box still takes a
  /// code but shows no gift and no discount, [codes] is empty, and the
  /// install link's code waits for the person until it does.
  bool get live => _live;

  /// The codes this device uses, newest first as the backend lists them.
  List<MyCode> get codes => _codes;

  /// The code the install link carried, with its terms, while it waits
  /// for the person to say yes or no. Null at every other time.
  CodePreview? get linkPreview => _linkPreview;

  DateTime now() => _now();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// GET .../codes, then the install link's code. Never throws. A call
  /// made while one is running waits for that one.
  Future<void> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    try {
      final id = await _deviceId();
      final list = await _service.list(id);
      _codes = list.codes;
      _live = list.live;
      _available = true;
      _loadedAt = _now();
    } on BillingException catch (e) {
      // 404: codes are off, or this device is not known yet. Anything else
      // keeps what the last answer said.
      if (e.reason == BillingException.notFound) {
        _available = false;
        _live = false;
        _codes = const [];
      }
      // Any answer from the backend, 404 included, counts as loaded, so a
      // return to the app asks again only after [refreshAfter]. With codes
      // off, 404 is the usual answer. A call that got no answer is tried
      // again on the next return.
      if (e.statusCode != 0) _loadedAt = _now();
      debugPrint('CodesState: list not loaded ($e)');
    } catch (e) {
      debugPrint('CodesState: list not loaded ($e)');
    }
    _notify();
    await checkLinkCode();
  }

  /// The app is back in front: load the list again when it is old.
  void resumed() {
    final at = _loadedAt;
    if (at == null || _now().difference(at) >= refreshAfter) {
      unawaited(refresh());
    }
  }

  /// GET .../codes/{code}/preview. Throws [BillingException].
  Future<CodePreview> preview(String code) async {
    final id = await _deviceId();
    return _service.preview(id, code);
  }

  /// POST .../codes/redeem, after the person has seen the terms and said
  /// yes. The allowance with the gift shows at once, and the Premium
  /// answer is loaded again, because a discount may change what it sells.
  /// Throws [BillingException].
  Future<CreatorRedeem> redeem(
    String code, {
    String source = CodesService.typed,
  }) async {
    final id = await _deviceId();
    final result = await _service.redeem(id, code, source: source);
    applied(result);
    return result;
  }

  /// A creator's code was applied, here or through the code box's
  /// POST .../billing/redeem.
  void applied(CreatorRedeem result) {
    final quota = result.quota;
    if (quota != null) _adoptQuota?.call(quota);
    final billing = _billingChanged;
    if (billing != null) unawaited(billing());
    unawaited(refresh());
  }

  /// The reasons a preview gives that will not change for this device, so
  /// the install link's code is dropped. Any other, such as paused or
  /// not_started, keeps it for the next check.
  static const finalRefusals = {
    'ended',
    'already_used',
    'one_code_only',
    'not_eligible',
  };

  /// Read the install link's code once codes are [available] and [live],
  /// and ask for its terms. The code waits in [linkPreview] for the home screen,
  /// which shows the terms; nothing is applied until the person says yes
  /// ([linkAnswered] after [redeem] with [CodesService.link]). A code the
  /// backend does not know, or that is refused for good ([finalRefusals]),
  /// is dropped without a word. A paused code, one that has not started,
  /// and a failed call keep the code for the next check, and so does a
  /// preview from a backend that gives nothing yet. Never throws.
  Future<void> checkLinkCode() async {
    if (!_available || !_live || _linkPreview != null || _checkingLink) {
      return;
    }
    _checkingLink = true;
    try {
      final code = await _linkCode();
      if (code == null) return;
      final CodePreview preview;
      try {
        preview = await this.preview(code);
      } on BillingException catch (e) {
        if (!e.isRetryable) await _linkAnswered();
        debugPrint('CodesState: link code not read ($e)');
        return;
      }
      // The backend records a use and gives nothing (shadow): the code
      // waits, so the person sees its terms once it gives.
      if (!preview.live) return;
      if (!preview.canUse) {
        // A paused code, or one that has not started, may be usable at
        // the next check, so it waits. Only a final refusal drops it.
        if (finalRefusals.contains(preview.reason ?? preview.state.wire)) {
          await _linkAnswered();
        }
        return;
      }
      _linkPreview = preview;
      _notify();
    } catch (e) {
      debugPrint('CodesState: link code not read ($e)');
    } finally {
      _checkingLink = false;
    }
  }

  /// The person answered the link code's terms, yes or no. It is never
  /// shown again.
  Future<void> linkAnswered() async {
    _linkPreview = null;
    _notify();
    try {
      await _linkAnswered();
    } catch (e) {
      debugPrint('CodesState: link answer not kept ($e)');
    }
  }

  /// Forget this device's codes: the account was deleted.
  void reset() {
    _available = false;
    _live = false;
    _codes = const [];
    _loadedAt = null;
    _linkPreview = null;
    _notify();
  }

  /// What a load would leave behind, for tests.
  @visibleForTesting
  void adoptForTest({
    bool available = true,
    bool live = true,
    List<MyCode> codes = const [],
  }) {
    _available = available;
    _live = live;
    _codes = codes;
    _loadedAt = _now();
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
