import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Result of a speed test measurement
class SpeedTestResult {
  final double downloadMbps;

  /// -1 when the upload failed or timed out, as [pingMs] is -1 when the
  /// ping did. The screen shows "timeout" for it: a 0.0 read as a
  /// measurement of a dead connection.
  final double uploadMbps;

  /// -1 when the ping failed or timed out.
  final int pingMs;
  final DateTime timestamp;

  const SpeedTestResult({
    required this.downloadMbps,
    required this.uploadMbps,
    required this.pingMs,
    required this.timestamp,
  });
}

/// Lightweight download speed test service
/// Measures throughput by downloading a known file and timing it
class SpeedTestService extends ChangeNotifier {
  /// [client] is for tests. Without it each run makes its own client and
  /// closes it at the end.
  SpeedTestService({http.Client? client}) : _client = client;

  final http.Client? _client;
  bool _isRunning = false;
  double _progress = 0.0;
  SpeedTestResult? _lastResult;
  String _phase = '';

  bool get isRunning => _isRunning;
  double get progress => _progress;
  SpeedTestResult? get lastResult => _lastResult;
  String get phase => _phase;

  // Use Cloudflare's speed test endpoints (reliable, global CDN)
  static const _downloadUrls = [
    'https://speed.cloudflare.com/__down?bytes=5000000', // 5MB
    'https://speed.cloudflare.com/__down?bytes=10000000', // 10MB
  ];

  /// Run a speed test measuring download speed and ping
  Future<void> runTest() async {
    if (_isRunning) return;
    _isRunning = true;
    _progress = 0.0;
    _phase = 'Measuring ping...';
    _lastResult = null;
    notifyListeners();

    final client = _client ?? http.Client();
    try {
      // Phase 1: Ping measurement
      final pingMs = await _measurePing(client);
      _progress = 0.2;
      _phase = 'Testing download speed...';
      notifyListeners();

      // Phase 2: Download speed. When no download finished there is no
      // speed to show, so the run ends without a result and the screen
      // says the test could not finish.
      final downloadMbps = await _measureDownload(client);
      if (downloadMbps == null) {
        throw StateError('no download finished');
      }
      _progress = 0.8;
      _phase = 'Testing upload speed...';
      notifyListeners();

      // Phase 3: Upload speed (simplified — small payload)
      final uploadMbps = await _measureUpload(client);
      _progress = 1.0;
      _phase = 'Complete';

      _lastResult = SpeedTestResult(
        downloadMbps: downloadMbps,
        uploadMbps: uploadMbps,
        pingMs: pingMs,
        timestamp: DateTime.now(),
      );
    } catch (e) {
      debugPrint('[SpeedTest] Error: $e');
      _phase = 'Error';
    } finally {
      if (_client == null) client.close();
      _isRunning = false;
      notifyListeners();
    }
  }

  /// Megabits per second for [bytes] in [elapsed]. A reply faster than a
  /// microsecond counts as one, so the result is never infinite.
  static double _mbps(int bytes, Duration elapsed) =>
      (bytes * 8) / math.max(elapsed.inMicroseconds, 1);

  Future<int> _measurePing(http.Client client) async {
    try {
      final stopwatch = Stopwatch()..start();
      await client
          .head(Uri.parse('https://speed.cloudflare.com/__down?bytes=0'))
          .timeout(const Duration(seconds: 5));
      stopwatch.stop();
      return stopwatch.elapsedMilliseconds;
    } catch (_) {
      return -1;
    }
  }

  /// The average download speed, or null when no download finished.
  Future<double?> _measureDownload(http.Client client) async {
    double totalMbps = 0;
    int validTests = 0;

    for (int i = 0; i < _downloadUrls.length; i++) {
      try {
        final url = _downloadUrls[i];
        final stopwatch = Stopwatch()..start();

        final response = await client
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 15));
        stopwatch.stop();

        if (response.statusCode == 200) {
          totalMbps += _mbps(response.bodyBytes.length, stopwatch.elapsed);
          validTests++;
        }

        _progress = 0.2 + (0.6 * (i + 1) / _downloadUrls.length);
        notifyListeners();
      } catch (e) {
        debugPrint('[SpeedTest] Download test $i failed: $e');
      }
    }

    return validTests > 0 ? totalMbps / validTests : null;
  }

  /// How many times the upload is tried before the result is -1.
  ///
  /// Cloudflare's upload endpoint drops some uploads on a network that
  /// works: a reset, a TLS error, or no reply for the whole 10 seconds.
  /// On 2026-12-05, 5 of 40 uploads of this request in a row from one Mac
  /// failed that way, and curl failed 2 of 30. Cloudflare also limits an
  /// address that runs many tests (it answered 429 to downloads later that
  /// day), and everyone on one of our servers shares its address. A second
  /// try makes a failed result rare. It does not use the connection that
  /// failed: dart:io closes a connection after an error, and an upload
  /// that ran out of time is cancelled first.
  static const _uploadTries = 2;
  static const _uploadTimeout = Duration(seconds: 10);

  /// The upload speed, or -1 when every try failed, timed out or got an
  /// error reply. A quick error reply is not a fast upload.
  Future<double> _measureUpload(http.Client client) async {
    // 1 MB of data
    final data = Uint8List.fromList(List.generate(1000000, (i) => i % 256));
    for (var i = 0; i < _uploadTries; i++) {
      final mbps = await _uploadOnce(client, data);
      if (mbps >= 0) return mbps;
    }
    return -1;
  }

  /// One upload of [data], or -1. An upload that runs out of time is
  /// cancelled, so it does not slow the next try down by still sending.
  Future<double> _uploadOnce(http.Client client, Uint8List data) async {
    final cancel = Completer<void>();
    try {
      final request = http.AbortableRequest(
        'POST',
        Uri.parse('https://speed.cloudflare.com/__up'),
        abortTrigger: cancel.future,
      )..bodyBytes = data;

      final stopwatch = Stopwatch()..start();
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(_uploadTimeout);
      stopwatch.stop();

      if (response.statusCode != 200) {
        debugPrint('[SpeedTest] Upload test got ${response.statusCode}');
        return -1;
      }
      return _mbps(data.length, stopwatch.elapsed);
    } on TimeoutException {
      cancel.complete();
      debugPrint('[SpeedTest] Upload test ran out of time');
      return -1;
    } catch (e) {
      debugPrint('[SpeedTest] Upload test failed: $e');
      return -1;
    }
  }
}
