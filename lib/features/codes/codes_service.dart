import '../../api/api_client.dart';
import '../../api/billing_service.dart';
import 'code_models.dart';

/// The calls behind creators' codes.
///
/// All of them sit under /api/v1/devices/{device_id}/codes, because the
/// relays forward only that path. While the backend has codes switched
/// off, each answers 404, which reads as [BillingException.notFound].
///
/// Every method throws [BillingException] for a refusal or a failed call,
/// as BillingService does, with the backend's reason (such as ended,
/// paused or one_code_only) in [BillingException.reason].
class CodesService {
  CodesService({ApiClient? client}) : _client = client ?? ApiClient();

  final ApiClient _client;

  /// Where a code came from: typed in the code box, or carried by the
  /// install link.
  static const typed = 'typed';
  static const link = 'link';

  String _base(String deviceId) => '/api/v1/devices/$deviceId/codes';

  /// GET /api/v1/devices/{device_id}/codes/{code}/preview
  ///
  /// The terms this device would get. Writes nothing.
  Future<CodePreview> preview(String deviceId, String code) => _call(
    () =>
        _client.get('${_base(deviceId)}/${Uri.encodeComponent(code)}/preview'),
    CodePreview.fromJson,
  );

  /// POST /api/v1/devices/{device_id}/codes/redeem
  ///
  /// Safe to send again: the same code answers what it gave the first
  /// time, with `again`.
  Future<CreatorRedeem> redeem(
    String deviceId,
    String code, {
    String source = typed,
  }) => _call(
    () => _client.post(
      '${_base(deviceId)}/redeem',
      body: {'code': code, 'source': source},
    ),
    CreatorRedeem.fromJson,
  );

  /// GET /api/v1/devices/{device_id}/codes
  Future<CodeList> list(String deviceId) =>
      _call(() => _client.get(_base(deviceId)), CodeList.fromJson);

  Future<T> _call<T>(
    Future<dynamic> Function() send,
    T Function(Object? json) parse,
  ) async {
    final Object? response;
    try {
      response = await send();
    } on ApiException catch (e) {
      throw BillingException.from(e);
    } on Exception {
      throw BillingException(BillingException.network);
    }
    try {
      return parse(response);
    } on FormatException {
      throw BillingException(BillingException.badAnswer, statusCode: 200);
    }
  }
}
