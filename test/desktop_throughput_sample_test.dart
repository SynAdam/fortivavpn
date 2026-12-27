import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/services/desktop_tunnel.dart';
import 'package:fortiva_vpn/services/stall_watch.dart';

// The download behind the stall watch's check and the heartbeat's speed on
// the desktop (DesktopTunnel.downloadSample), against a page on this
// machine. Its answer must read the way Android's does in
// StallWatch.downloadPassed. No Flutter binding here, so the request
// reaches the page.
void main() {
  const want = 65536;
  late HttpServer page;
  late Future<void> Function(HttpResponse response) answer;
  late Completer<void> release;

  setUp(() async {
    release = Completer<void>();
    page = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    page.listen((request) => answer(request.response));
  });

  tearDown(() async {
    if (!release.isCompleted) release.complete();
    await page.close(force: true);
  });

  Uri url() => Uri.http('127.0.0.1:${page.port}', '/__down');

  // The page's bytes in [count] pieces, [gap] apart.
  Future<void> send(HttpResponse response, int count, Duration gap) async {
    // Unbuffered, so each piece leaves when it is flushed and the gaps are
    // the ones a test asks for.
    response.bufferOutput = false;
    response.contentLength = want;
    for (var i = 0; i < count; i++) {
      if (i > 0) await Future<void>.delayed(gap);
      response.add(List<int>.filled(want ~/ count, 0));
      await response.flush();
    }
    await response.close();
  }

  test('a page that brings every byte passes', () async {
    answer = (response) => send(response, 1, Duration.zero);
    final sample = await DesktopTunnel.downloadSample(url(), 2000);
    expect(sample['bytes'], want);
    expect(sample['ms'], greaterThanOrEqualTo(1));
    expect(sample.containsKey('status'), isFalse);
    expect(StallWatch.downloadPassed(sample, want), isTrue);
  });

  test('a page that refuses gives its status, so the older check '
      'decides', () async {
    for (final status in [403, 429, 503]) {
      answer = (response) async {
        response.statusCode = status;
        response.write('refused');
        await response.close();
      };
      final sample = await DesktopTunnel.downloadSample(url(), 2000);
      expect(sample['status'], status);
      expect(sample['bytes'], 0);
      expect(StallWatch.downloadPassed(sample, want), isNull);
    }
  });

  test('the bytes get capMs from the headers, so a slow first round trip '
      'does not fail the check', () async {
    // The headers come 1 s after the request, then the bytes in 0.7 s.
    // Timed from the request, they would run past the 1.5 s limit.
    answer = (response) async {
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      await send(response, 8, const Duration(milliseconds: 100));
    };
    final sample = await DesktopTunnel.downloadSample(url(), 1500);
    expect(sample['bytes'], want);
    expect(StallWatch.downloadPassed(sample, want), isTrue);
  });

  test('ms counts from the headers, so the speed is the bytes\' own', () async {
    answer = (response) async {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await send(response, 1, Duration.zero);
    };
    final sample = await DesktopTunnel.downloadSample(url(), 2000);
    expect(sample['bytes'], want);
    expect(sample['ms'], lessThan(400));
  });

  // Android's read times out with no byte for capMs, and iOS's too. Before
  // clients #781 the desktop answered with the bytes that had come as its
  // reading, so a path that stopped each download after some KB gave a rate
  // here, and the stall watch did not check the tunnel at once
  // (StallWatch.sampleFailed). They go in failed_bytes, which is no reading
  // (#591).
  test(
    'a body that stops coming is no sample, as on Android and iOS',
    () async {
      answer = (response) async {
        response.contentLength = want;
        response.add(List<int>.filled(want ~/ 4, 0));
        await response.flush();
        await release.future;
        try {
          await response.close();
        } catch (_) {}
      };
      final took = Stopwatch()..start();
      final sample = await DesktopTunnel.downloadSample(
        url(),
        500,
      ).timeout(const Duration(seconds: 3));
      expect(sample, {'failed_bytes': want ~/ 4});
      expect(took.elapsedMilliseconds, greaterThanOrEqualTo(500));
      expect(StallWatch.downloadPassed(sample, want), isFalse);
    },
  );

  test('a body that still comes after capMs ends at its next byte, with '
      'what it brought', () async {
    // A piece every 300 ms, past the 1 s limit: the download ends at the
    // first piece after it, with the bytes that came.
    answer = (response) =>
        send(response, 16, const Duration(milliseconds: 300));
    final sample = await DesktopTunnel.downloadSample(
      url(),
      1000,
    ).timeout(const Duration(seconds: 4));
    expect(sample.containsKey('failed_bytes'), isFalse);
    expect(sample['bytes'], greaterThan(0));
    expect(sample['bytes'], lessThan(want));
    expect(sample['ms'], greaterThanOrEqualTo(1000));
    expect(sample.containsKey('status'), isFalse);
    expect(StallWatch.downloadPassed(sample, want), isFalse);
  });

  // A connection that broke part way, before the length the page named.
  test('a body cut off part way is no sample, and says what came', () async {
    answer = (response) async {
      final socket = await response.detachSocket(writeHeaders: false);
      socket.write('HTTP/1.1 200 OK\r\nContent-Length: $want\r\n\r\n');
      socket.add(List<int>.filled(want ~/ 8, 0));
      await socket.flush();
      await socket.close();
    };
    final sample = await DesktopTunnel.downloadSample(url(), 2000);
    expect(sample, {'failed_bytes': want ~/ 8});
    expect(StallWatch.downloadPassed(sample, want), isFalse);
  });

  test('no answer, or a page with nothing in it, is no sample', () async {
    answer = (response) async {
      response.contentLength = 0;
      await response.close();
    };
    final empty = await DesktopTunnel.downloadSample(url(), 2000);
    expect(empty, {'failed_bytes': 0});
    expect(StallWatch.downloadPassed(empty, want), isFalse);
    final gone = url();
    await page.close(force: true);
    final none = await DesktopTunnel.downloadSample(gone, 2000);
    expect(none, {'failed_bytes': 0});
    expect(StallWatch.downloadPassed(none, want), isFalse);
  });
}
