import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/services/speed_test_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A network for the speed test: each kind of request answers with the
/// status the test gives it, or throws when the status is null. [uploads]
/// answers the first upload, then the second, and so on. [posts] counts
/// the uploads.
MockClient _network({
  int? head = 200,
  List<int?> downloads = const [200, 200],
  List<int?> uploads = const [200],
  List<int>? posts,
}) {
  var download = 0;
  var upload = 0;
  return MockClient((request) async {
    int? status;
    if (request.method == 'HEAD') {
      status = head;
    } else if (request.method == 'GET') {
      status = downloads[download++];
    } else if (request.method == 'POST') {
      expect(request.bodyBytes.length, 1000000);
      posts?.add(upload);
      status = uploads[upload++];
    }
    if (status == null) throw http.ClientException('no route');
    return http.Response.bytes(
      request.method == 'GET' && status == 200 ? List.filled(5000, 0) : [],
      status,
    );
  });
}

void main() {
  test('a run that finishes gives every reading', () async {
    final service = SpeedTestService(client: _network());
    await service.runTest();
    final result = service.lastResult!;
    expect(result.downloadMbps, greaterThan(0));
    expect(result.downloadMbps.isFinite, isTrue);
    expect(result.uploadMbps, greaterThan(0));
    expect(result.uploadMbps.isFinite, isTrue);
    expect(result.pingMs, greaterThanOrEqualTo(0));
    expect(service.isRunning, isFalse);
  });

  test('an upload with an error reply is -1, not a speed', () async {
    final service = SpeedTestService(client: _network(uploads: [500, 500]));
    await service.runTest();
    expect(service.lastResult!.uploadMbps, -1);
    expect(service.lastResult!.downloadMbps, greaterThan(0));
  });

  test('an upload that fails is -1, not 0.0', () async {
    final posts = <int>[];
    final service = SpeedTestService(
      client: _network(uploads: [null, null], posts: posts),
    );
    await service.runTest();
    expect(service.lastResult!.uploadMbps, -1);
    expect(posts, hasLength(2));
  });

  test('an upload that fails once is tried again', () async {
    final posts = <int>[];
    final service = SpeedTestService(
      client: _network(uploads: [null, 200], posts: posts),
    );
    await service.runTest();
    expect(service.lastResult!.uploadMbps, greaterThan(0));
    expect(posts, hasLength(2));
  });

  test('an error reply is tried again too', () async {
    final service = SpeedTestService(client: _network(uploads: [503, 200]));
    await service.runTest();
    expect(service.lastResult!.uploadMbps, greaterThan(0));
  });

  test('an upload that works the first time is sent once', () async {
    final posts = <int>[];
    final service = SpeedTestService(client: _network(posts: posts));
    await service.runTest();
    expect(posts, hasLength(1));
  });

  test('an upload that gets no reply is cancelled and tried again', () {
    fakeAsync((time) {
      var posts = 0;
      final firstCancelled = Completer<void>();
      final client = MockClient.streaming((request, body) async {
        if (request.method == 'HEAD') {
          return http.StreamedResponse(const Stream.empty(), 200);
        }
        if (request.method == 'GET') {
          return http.StreamedResponse(Stream.value(List.filled(5000, 0)), 200);
        }
        posts++;
        if (posts == 1) {
          // No reply until the service cancels the upload.
          await (request as http.Abortable).abortTrigger;
          firstCancelled.complete();
          throw http.RequestAbortedException(request.url);
        }
        return http.StreamedResponse(const Stream.empty(), 200);
      });
      final service = SpeedTestService(client: client);
      service.runTest();
      time.elapse(const Duration(seconds: 9));
      expect(posts, 1);
      expect(firstCancelled.isCompleted, isFalse);
      time.elapse(const Duration(seconds: 2));
      expect(firstCancelled.isCompleted, isTrue);
      expect(posts, 2);
      expect(service.isRunning, isFalse);
      expect(service.lastResult!.uploadMbps, greaterThan(0));
    });
  });

  test('a failed ping is -1 and the rest still runs', () async {
    final service = SpeedTestService(client: _network(head: null));
    await service.runTest();
    expect(service.lastResult!.pingMs, -1);
    expect(service.lastResult!.uploadMbps, greaterThan(0));
  });

  test('one download that fails leaves the other', () async {
    final service = SpeedTestService(client: _network(downloads: [null, 200]));
    await service.runTest();
    expect(service.lastResult!.downloadMbps, greaterThan(0));
  });

  test('no download that finishes ends the run without a result', () async {
    final service = SpeedTestService(client: _network(downloads: [500, null]));
    await service.runTest();
    expect(service.lastResult, isNull);
    expect(service.phase, 'Error');
    expect(service.isRunning, isFalse);
  });
}
