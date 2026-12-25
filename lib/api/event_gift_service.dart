import 'api_client.dart';
import 'config_service.dart';

/// How a tap on the gift card's button ended.
enum GiftClaimOutcome {
  /// The gift is added. The answer carries the new allowance.
  added,

  /// This device took this gift before. It is added already.
  already,

  /// The event has ended, or was taken back. The card goes away.
  ended,

  /// This device cannot have this gift. The card goes away until an
  /// answer to a later call for the servers names the event again.
  notEligible,

  /// Gifts are off on the backend, or it does not know this device. The
  /// card goes away until an answer to a later call for the servers names
  /// the event again.
  off,

  /// No answer, or one that says to try later. The button stays.
  failed,
}

/// The end of one claim: its [outcome], and with [GiftClaimOutcome.added]
/// the allowance with the gift in it ([quota]) and when the gift ends
/// ([until]). [until] can also come with [GiftClaimOutcome.already].
class GiftClaim {
  const GiftClaim(this.outcome, {this.quota, this.until});

  final GiftClaimOutcome outcome;
  final QuotaStatus? quota;
  final DateTime? until;
}

/// The two calls behind the gift card. Both go through [ApiClient] with its
/// fallback routes, and both are under the device's own path, which every
/// route passes on.
class EventGiftService {
  EventGiftService({ApiClient? client}) : _client = client ?? ApiClient();

  final ApiClient _client;

  /// POST /api/v1/devices/{device_id}/event-gift/claim
  ///
  /// Never throws: every failure is an outcome.
  Future<GiftClaim> claim(String deviceId, int eventId) async {
    try {
      final answer = await _client.post(
        '/api/v1/devices/${Uri.encodeComponent(deviceId)}/event-gift/claim',
        body: {'event_id': eventId},
      );
      if (answer is! Map || answer['claimed'] != true) {
        return const GiftClaim(GiftClaimOutcome.failed);
      }
      final quota = answer['quota'];
      return GiftClaim(
        GiftClaimOutcome.added,
        quota: quota is Map
            ? QuotaStatus.fromJson(quota.cast<String, dynamic>())
            : null,
        until: _time(answer['until']),
      );
    } on ApiException catch (e) {
      return refusal(e);
    } catch (_) {
      return const GiftClaim(GiftClaimOutcome.failed);
    }
  }

  /// POST /api/v1/devices/{device_id}/event-gift/seen
  ///
  /// That the card was on screen, for the team's count. Throws
  /// [ApiException] when it fails.
  Future<void> seen(String deviceId, int eventId) async {
    await _client.post(
      '/api/v1/devices/${Uri.encodeComponent(deviceId)}/event-gift/seen',
      body: {'event_id': eventId},
    );
  }

  /// The outcome of a refusal [e]. The backend sends
  /// `{"detail": {"reason": ...}}`; a plain detail, as on a 429 or an
  /// unknown device, goes by the status alone.
  static GiftClaim refusal(ApiException e) {
    final body = e.body;
    final detail = body is Map ? body['detail'] : null;
    final reason = detail is Map ? detail['reason'] : null;
    switch (reason) {
      case 'already_claimed':
        return GiftClaim(
          GiftClaimOutcome.already,
          until: _time(detail is Map ? detail['until'] : null),
        );
      case 'ended':
        return const GiftClaim(GiftClaimOutcome.ended);
      case 'not_eligible':
        return const GiftClaim(GiftClaimOutcome.notEligible);
      case 'off':
        return const GiftClaim(GiftClaimOutcome.off);
    }
    final status = e.statusCode;
    if (status == 409) return const GiftClaim(GiftClaimOutcome.already);
    // Not found: the backend lost the device. The register that every
    // launch makes mends it, and the next answer brings the card back.
    if (status == 404) return const GiftClaim(GiftClaimOutcome.off);
    // A refusal this build cannot read. Asking again would get it again.
    if (status == 422) return const GiftClaim(GiftClaimOutcome.notEligible);
    return const GiftClaim(GiftClaimOutcome.failed);
  }

  static DateTime? _time(Object? value) =>
      value is String ? DateTime.tryParse(value)?.toUtc() : null;
}
