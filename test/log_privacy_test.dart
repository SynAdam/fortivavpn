import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/services/log_privacy.dart';

/// No line that names a site or an address may leave the phone in the
/// technical log. Until 1.6.21 every connected and dropped event carried
/// the core's `sniffed domain: <host>` line for each connection, with its
/// time, and the backend kept it with no time limit (issue #244).
///
/// The sample lines are shared with the native filter's test
/// (android/.../handler/LogPrivacyTest.kt), so both are held to the same
/// lines.
void main() {
  final samples = [
    for (final line in File(
      'test/fixtures/log_privacy_lines.txt',
    ).readAsLinesSync())
      if (line.trim().isNotEmpty && !line.startsWith('#'))
        if (line.startsWith('drop '))
          (drop: true, line: line.substring(5))
        else if (line.startsWith('keep '))
          (drop: false, line: line.substring(5))
        else
          throw StateError('a sample line must start with drop or keep: $line'),
  ];
  final dropped = [
    for (final s in samples)
      if (s.drop) s.line,
  ];
  final kept = [
    for (final s in samples)
      if (!s.drop) s.line,
  ];

  test('the samples have both kinds', () {
    expect(dropped.length, greaterThan(30));
    expect(kept.length, greaterThan(5));
  });

  test('every line that names a site or an address is found', () {
    for (final line in dropped) {
      expect(LogPrivacy.namesDestination(line), isTrue, reason: line);
    }
  });

  test('lines without a site or an address are not found', () {
    for (final line in kept) {
      expect(LogPrivacy.namesDestination(line), isFalse, reason: line);
    }
  });

  test('a scrubbed log holds only the kept lines and a summary', () {
    final log = '${[for (final s in samples) s.line].join('\n')}\n';
    final out = LogPrivacy.scrub(log).split('\n');
    expect(out.sublist(0, out.length - 1), kept);
    expect(out.last, LogPrivacy.summary(dropped.length));
  });

  test('no site name or address survives a scrub', () {
    final out = LogPrivacy.scrub([for (final s in samples) s.line].join('\n'));
    for (final name in [
      'example.com',
      'example.org',
      'example.ir',
      'example.net',
      'xn--mgbh0fb',
      'مثال',
      '203.0.113.',
      '198.51.100.',
      '2001:db8',
      '10.10.34.35',
      '2001:4188',
      'Example VPN',
      'com.example.app',
    ]) {
      expect(out, isNot(contains(name)), reason: name);
    }
  });

  // The native side ends a scrubbed log with its own summary line. This
  // filter must keep that line, or the counts in it are lost.
  test('the native summary lines pass this filter', () {
    for (final summary in [
      '[privacy] 1 line that names a site or an address was left out.',
      '[privacy] 41 lines that name a site or an address were left out. '
          'Of these, 2 named a 10.10.34.x sinkhole address and 5 used port '
          '853.',
      LogPrivacy.summary(1),
      LogPrivacy.summary(7),
    ]) {
      expect(LogPrivacy.namesDestination(summary), isFalse, reason: summary);
    }
  });

  test('a log with nothing to leave out is unchanged', () {
    final log = '${kept.join('\n')}\n';
    expect(LogPrivacy.scrub(log), log);
  });

  test('scrubbing twice changes nothing more', () {
    final once = LogPrivacy.scrub([for (final s in samples) s.line].join('\n'));
    expect(LogPrivacy.scrub(once), once);
  });

  test('the phrase list is the native one', () {
    final kotlin = File(
      'android/app/src/main/java/com/vpn/fortivavpn/handler/LogPrivacy.kt',
    ).readAsStringSync();
    final start = kotlin.indexOf('DESTINATION_PHRASES = listOf(');
    final end = kotlin.indexOf('\n    )', start);
    expect(start, greaterThan(0));
    final native = [
      for (final m in RegExp(
        r'^\s*"([^"]+)",',
        multiLine: true,
      ).allMatches(kotlin.substring(start, end)))
        m[1]!,
    ];
    expect(LogPrivacy.destinationPhrases, native);
  });

  group('the app\'s own lines in the phone\'s log', () {
    test('the lines of the iPhone test of 2026-12-06 keep no link or id', () {
      expect(
        LogPrivacy.maskLine(
          'ApiClient: GET /api/v1/devices/123e4567-e89b-12d3-a456-426614174000'
          '/messages?lang=en went through relay https://203.0.113.5:443',
        ),
        'ApiClient: GET /api/v1/devices/<id>/messages?lang=en went through '
        'relay <link>',
      );
      expect(
        LogPrivacy.maskLine(
          'ApiClient: GET /api/v1/app/fallback-file failed on relay '
          'https://198.51.100.7:8443 through the tunnel (TimeoutException '
          'after 0:00:10.000000: Future not completed)',
        ),
        'ApiClient: GET /api/v1/app/fallback-file failed on relay <link> '
        'through the tunnel (TimeoutException after 0:00:10.000000: Future '
        'not completed)',
      );
    });

    test('addresses, host names and keys are masked', () {
      expect(
        LogPrivacy.maskLine('dial 203.0.113.9:443 and [2001:db8::1]:443'),
        'dial <address>:443 and [<address>]:443',
      );
      expect(
        LogPrivacy.maskLine('Failed host lookup: \'relay.example.com\''),
        'Failed host lookup: \'<host>\'',
      );
      expect(
        LogPrivacy.maskLine('peer ::ffff:203.0.113.9 port 443'),
        'peer <address>:<address> port 443',
      );
      expect(
        LogPrivacy.maskLine(
          '[::ffff:192.0.2.1]:443 and 2001:db8::198.51.100.9',
        ),
        '[<address>:<address>]:443 and <address><address>',
      );
      expect(LogPrivacy.maskLine('pin ${'ab' * 32}'), 'pin <key>');
      expect(
        LogPrivacy.maskLine('key Xk9pQ2vR7sT1uW3yZ5aB8cD0eF4gH6iJ2kL9mN1oP3q'),
        'key <key>',
      );
    });

    test('lines with nothing private stay as they are', () {
      for (final line in [
        'VpnService: door checks go around the tunnel: false',
        'ApiClient: POST /api/v1/configs/dedicated went through the tunnel',
        'version 2.5.0 (85) at 12:34:56',
        'socks on 127.0.0.1:1080 and ::1',
        'could not read lib/api/api_client.dart or state.json',
        'GET /api/v1/devices/register-and-check-the-very-long-path-name',
        'kept geoip.dat, store.db, country.mmdb and core.part',
      ]) {
        expect(LogPrivacy.maskLine(line), line);
      }
    });

    test('a run of 512 characters with no space is masked whole and fast', () {
      final watch = Stopwatch()..start();
      expect(
        LogPrivacy.maskLine('body ${'ab-' * 7000} end'),
        'body <long> end',
      );
      expect(LogPrivacy.maskLine('x ${'a.' * 10000}'), 'x <long>');
      expect(LogPrivacy.maskLine('y ${'a+' * 10000}'), 'y <long>');
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
      // Just under the limit the run is read as usual.
      final short = 'x' * 511;
      expect(LogPrivacy.maskLine(short), short);
    });

    test('every background entry point masks its lines', () {
      // Each Dart entry point runs in an isolate with its own debugPrint,
      // so each one has to call maskAppLines, as main() does.
      final entry = RegExp(
        r"@pragma\('vm:entry-point'\)\s*(?:Future<void>|void)\s+(\w+)\(\)"
        r'\s*(?:async\s*)?\{([^}]*)',
      );
      final found = <String>[];
      for (final file in Directory('lib').listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) continue;
        for (final m in entry.allMatches(file.readAsStringSync())) {
          found.add(m[1]!);
          expect(
            m[2]!.contains('LogPrivacy.maskAppLines()'),
            isTrue,
            reason: '${m[1]} in ${file.path} does not call maskAppLines first',
          );
        }
      }
      expect(found, containsAll(['keeperMain', 'noticePullMain']));
      expect(
        File('lib/main.dart').readAsStringSync(),
        contains('LogPrivacy.maskAppLines();'),
      );
    });

    test('a second call does not mask twice', () {
      var calls = 0;
      final before = debugPrint;
      addTearDown(() => debugPrint = before);
      debugPrint = (String? message, {int? wrapWidth}) => calls++;
      LogPrivacy.maskAppLines(release: true);
      final first = debugPrint;
      LogPrivacy.maskAppLines(release: true);
      expect(identical(debugPrint, first), isTrue);
      debugPrint('one line');
      expect(calls, 1);
    });

    test('a release build masks every line it prints', () {
      final printed = <String?>[];
      final before = debugPrint;
      addTearDown(() => debugPrint = before);
      debugPrint = (String? message, {int? wrapWidth}) => printed.add(message);
      LogPrivacy.maskAppLines(release: true);
      debugPrint('went through relay https://203.0.113.5:443');
      expect(printed, ['went through relay <link>']);
    });

    test('a debug build prints lines as they are', () {
      final printed = <String?>[];
      final before = debugPrint;
      addTearDown(() => debugPrint = before);
      debugPrint = (String? message, {int? wrapWidth}) => printed.add(message);
      LogPrivacy.maskAppLines(release: false);
      debugPrint('went through relay https://203.0.113.5:443');
      expect(printed, ['went through relay https://203.0.113.5:443']);
    });
  });
}
