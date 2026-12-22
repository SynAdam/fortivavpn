import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/api_routes.dart';
import 'package:fortiva_vpn/api/bootstrap.dart';
import 'package:fortiva_vpn/api/built_in.dart';
import 'package:fortiva_vpn/api/peer_code.dart';
import 'package:fortiva_vpn/core/state/app_config_state.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_config_state_test.dart' show configWith;
import 'bootstrap_file_test.dart' show payload, seal;

/// Version 2 of the fallback file: Ed25519 and ML-DSA-65, both needed
/// (openSealedV2 in lib/api/bootstrap.dart).
///
/// The lines are the backend's (test/fixtures/fallback_v2/vector.json, a
/// copy of the backend's tests/fixtures/fallback_v2/vector.json, made by its
/// tests/test_bootstrap_file_v2.py with throwaway keys). The app cannot sign
/// ML-DSA-65, so every version 2 line here is one of those.
final _vector =
    jsonDecode(File('test/fixtures/fallback_v2/vector.json').readAsStringSync())
        as Map<String, dynamic>;
final _lines = (_vector['lines'] as Map).cast<String, String>();
final _issuedAt = _vector['issued_at'] as int;
final _sealKey = base64.decode(_vector['seal_key'] as String);

FallbackKeyPair _pair(String id) {
  final p = (_vector['pairs'] as Map)[id] as Map;
  return FallbackKeyPair.tryParse(
    p['ed25519'] as String,
    p['mldsa65'] as String,
  )!;
}

final _pair1 = _pair('1');
final _pair2 = _pair('2');
final _one = {1: _pair1};
final _v1Key = _pair1.ed25519;

DateTime _at(int seconds) =>
    DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<RouteAttempt> observed;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiRelays.resetForTest();
    observed = [];
    ApiClient.onRouteAttempt = observed.add;
  });

  tearDown(() => ApiClient.onRouteAttempt = null);

  Future<BootstrapFile?> open(String text, {Map<int, FallbackKeyPair>? keys}) =>
      BootstrapFile.open(
        text,
        publicKey: _v1Key,
        sealKey: _sealKey,
        keysV2: keys ?? _one,
      );

  group('opening a version 2 line', () {
    test('the line the backend sealed opens here to what went in', () async {
      final file = await open(_lines['valid']!);
      expect(file, isNotNull);
      expect(file!.version, 2);
      expect(file.issuedAt, _at(_issuedAt));
      final expected = _vector['payload'] as Map<String, dynamic>;
      expect(file.links, expected['links']);
      expect(file.relays, [
        ApiRelay(
          url: 'https://203.0.113.5:443',
          pin: List.filled(32, 'ab').join(),
        ),
      ]);
      expect(file.mirrors, expected['mirrors']);
      expect(file.text, _lines['valid']);
    });

    test('each signature alone is not enough', () async {
      expect(await open(_lines['ed25519_wrong']!), isNull);
      expect(await open(_lines['mldsa65_wrong']!), isNull);
    });

    test('the key id picks the pair, and an unknown one fails', () async {
      expect(await open(_lines['key_id_2']!), isNull);
      final both = {1: _pair1, 2: _pair2};
      final two = await open(_lines['key_id_2']!, keys: both);
      expect(two?.issuedAt, _at(_issuedAt + 600));
      expect(await open(_lines['unknown_key_id']!, keys: both), isNull);
      // Pair 2 under id 1 does not open pair 1's line.
      expect(await open(_lines['valid']!, keys: {1: _pair2}), isNull);
    });

    test('without a pair, no version 2 line opens', () async {
      expect(await open(_lines['valid']!, keys: const {}), isNull);
    });

    test('one changed character in any part and it is refused', () async {
      final parts = _lines['valid']!.split('.');
      for (var which = 0; which < 3; which++) {
        final changed = [...parts];
        final text = changed[which];
        final i = text.length ~/ 2;
        changed[which] =
            text.substring(0, i) +
            (text[i] == 'A' ? 'B' : 'A') +
            text.substring(i + 1);
        expect(await open(changed.join('.')), isNull, reason: 'part $which');
      }
    });

    test(
      'a version 1 line is read as version 1 only, and the reverse',
      () async {
        final v1 = await open(_lines['v1_newer']!);
        expect(v1?.version, 1);
        expect(v1?.issuedAt, _at(_issuedAt + 7200));
        expect(
          await openSealedV2(
            _lines['v1_newer']!,
            context: BootstrapFile.contextV2,
            keys: _one,
            sealKey: _sealKey,
          ),
          isNull,
        );
        expect(
          await openSealed(
            _lines['valid']!,
            context: BootstrapFile.context,
            publicKey: _v1Key,
            sealKey: _sealKey,
          ),
          isNull,
        );
      },
    );

    test('another context, such as the notices file\'s, fails', () async {
      for (final context in ['fortiva-notices/2', BootstrapFile.context]) {
        expect(
          await openSealedV2(
            _lines['valid']!,
            context: context,
            keys: _one,
            sealKey: _sealKey,
          ),
          isNull,
        );
      }
    });

    test('a pair with the placeholder is no pair', () {
      final ed = base64.encode(_pair1.ed25519);
      expect(
        FallbackKeyPair.tryParse(ed, BuiltIn.fallbackMlDsa65Placeholder),
        isNull,
      );
      expect(FallbackKeyPair.tryParse(ed, ''), isNull);
      expect(
        FallbackKeyPair.parseAll({
          1: (ed25519: ed, mlDsa65: BuiltIn.fallbackMlDsa65Placeholder),
          2: (ed25519: ed, mlDsa65: base64.encode(_pair2.mlDsa65)),
          256: (ed25519: ed, mlDsa65: base64.encode(_pair2.mlDsa65)),
        }).keys,
        [2],
      );
    });

    test(
      'the app reads version 2 exactly when its built-in pairs are keys',
      () {
        expect(Bootstrap().readsV2, Bootstrap.v2KeysCompiledIn);
      },
    );
  });

  group('reading from the hosts', () {
    late List<String> asked;

    /// Hosts that answer each path with what [answers] says, a path with no
    /// answer being a 404, and [silent] hosts that do not answer at all.
    Bootstrap bootstrap(
      Map<String, Map<String, String?>> answers, {
      List<String> silent = const [],
      Map<int, FallbackKeyPair>? keys,
      String? built,
      DateTime? now,
    }) => Bootstrap(
      client: () => MockClient((request) async {
        asked.add('${request.url.host}${request.url.path}');
        final host = answers[request.url.host];
        if (host == null) throw const SocketException('no route');
        final body = host[request.url.path];
        return body == null ? http.Response('', 404) : http.Response(body, 200);
      }),
      builtIn: [
        for (final h in [...answers.keys, ...silent])
          'https://$h/data/index.txt',
      ],
      publicKey: _v1Key,
      sealKey: _sealKey,
      keysV2: keys ?? _one,
      grace: const Duration(milliseconds: 20),
      now: () => now ?? _at(_issuedAt + 86400),
      seed: () async => built,
    );

    setUp(() => asked = []);

    test('version 2 is read first, and version 1 is then not read', () async {
      final b = bootstrap({
        'a.example': {
          '/data/index2.txt': _lines['valid'],
          '/data/index.txt': _lines['v1_newer'],
        },
      });
      final file = await b.read();
      expect(file?.version, 2);
      expect(asked, ['a.example/data/index2.txt']);
      expect(b.v2Only, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(Bootstrap.v2OnlyKey), isTrue);
      expect(prefs.getString(Bootstrap.savedKey), _lines['valid']);
      expect(observed.single.endpoint, Bootstrap.endpointV2);
      expect(observed.single.route, 'mirror:a.example');
    });

    test('without version 2 anywhere, version 1 is read as before', () async {
      final b = bootstrap({
        'a.example': {'/data/index.txt': _lines['v1_newer']},
      });
      final file = await b.read();
      expect(file?.version, 1);
      expect(asked, ['a.example/data/index2.txt', 'a.example/data/index.txt']);
      expect(b.v2Only, isFalse);
      expect(
        [for (final o in observed) o.endpoint],
        [Bootstrap.endpointV2, Bootstrap.endpoint],
      );
    });

    test(
      'a host that did not answer for version 2 is not asked for 1',
      () async {
        final b = bootstrap(
          {
            'a.example': {'/data/index.txt': _lines['v1_newer']},
          },
          silent: ['b.example'],
        );
        expect((await b.read())?.version, 1);
        expect(asked.where((u) => u.endsWith('/index2.txt')).toSet(), {
          'a.example/data/index2.txt',
          'b.example/data/index2.txt',
        });
        expect(asked.where((u) => u.endsWith('/index.txt')), [
          'a.example/data/index.txt',
        ]);
      },
    );

    test('a place with no index.txt is asked for version 1 only', () async {
      final b = Bootstrap(
        client: () => MockClient((request) async {
          asked.add('${request.url.host}${request.url.path}');
          return http.Response(_lines['v1_newer']!, 200);
        }),
        builtIn: const ['https://files.example/fallback.txt'],
        publicKey: _v1Key,
        sealKey: _sealKey,
        keysV2: _one,
        grace: const Duration(milliseconds: 20),
        now: () => _at(_issuedAt + 86400),
        seed: () async => null,
      );
      expect((await b.read())?.version, 1);
      expect(asked, ['files.example/fallback.txt']);
    });

    test('a newer version 1 file never replaces a version 2 one', () async {
      final b = bootstrap({
        'a.example': {'/data/index2.txt': _lines['valid']},
      });
      await b.read();
      expect(b.file?.version, 2);

      // Later the hosts have only version 1, two hours newer.
      asked = [];
      final later = bootstrap({
        'a.example': {'/data/index.txt': _lines['v1_newer']},
      });
      await later.read();
      expect(later.v2Only, isTrue);
      expect(later.file?.version, 2);
      expect(later.file?.text, _lines['valid']);
      // Version 1 is not even asked for, here or at the place the saved
      // file names.
      expect(asked.toSet(), {
        'a.example/data/index2.txt',
        'example.org/data/index2.txt',
      });
    });

    test('a version 2 file replaces a newer version 1 file', () async {
      final b = bootstrap({
        'a.example': {'/data/index.txt': _lines['v1_newer']},
      });
      await b.read();
      expect(b.file?.version, 1);
      final again = bootstrap({
        'a.example': {'/data/index2.txt': _lines['valid']},
      }, now: _at(_issuedAt + 86400 + 3600));
      await again.read();
      expect(again.file?.version, 2);
      expect(again.file!.issuedAt.isBefore(_at(_issuedAt + 7200)), isTrue);
    });

    test('the copy built into the app counts only until the first version 2 '
        'file', () async {
      final fresh = bootstrap({}, built: _lines['v1_newer']);
      await fresh.restore();
      expect(fresh.file?.version, 1);

      final b = bootstrap({
        'a.example': {'/data/index2.txt': _lines['valid']},
      }, built: _lines['v1_newer']);
      await b.read();
      expect(b.file?.version, 2);

      // The next launch: the built-in copy is newer, and still not taken.
      final next = bootstrap({}, built: _lines['v1_newer']);
      await next.restore();
      expect(next.file?.text, _lines['valid']);
    });

    test('a saved version 1 file is not taken once version 2 was', () async {
      SharedPreferences.setMockInitialValues({
        Bootstrap.savedKey: _lines['v1_newer']!,
        Bootstrap.v2OnlyKey: true,
      });
      final b = bootstrap({}, built: _lines['v1_newer']);
      await b.restore();
      expect(b.file, isNull);
      expect(b.v2Only, isTrue);
    });

    test('an app without version 2 keys reads version 1 only', () async {
      final b = bootstrap({
        'a.example': {
          '/data/index2.txt': _lines['valid'],
          '/data/index.txt': _lines['v1_newer'],
        },
      }, keys: const {});
      expect(b.readsV2, isFalse);
      final file = await b.read();
      expect(file?.version, 1);
      expect(asked, ['a.example/data/index.txt']);
    });

    test('version 2 sits beside every index.txt, and nowhere else', () {
      expect(
        Bootstrap.v2Url('https://cdn.example/gh/a/b@main/data/index.txt'),
        'https://cdn.example/gh/a/b@main/data/index2.txt',
      );
      expect(
        Bootstrap.v2Url(
          'https://api.github.com/repos/a/b/contents/data/index.txt',
        ),
        'https://api.github.com/repos/a/b/contents/data/index2.txt',
      );
      expect(Bootstrap.v2Url('https://files.example/fallback.txt'), isNull);
    });
  });

  group('from another phone', () {
    Bootstrap bootstrap() => Bootstrap(
      tunnel: () async => null,
      builtIn: const [],
      publicKey: _v1Key,
      sealKey: _sealKey,
      keysV2: _one,
      now: () => _at(_issuedAt + 3600),
      seed: () async => null,
    );

    test('a version 2 file is taken, then no version 1 file is', () async {
      final b = bootstrap();
      expect(await b.takeFromPeer(_lines['valid']!), PeerTake.taken);
      expect(await b.takeFromPeer(_lines['v1_newer']!), PeerTake.refused);
      expect(await b.takeFromPeer(_lines['newer']!), PeerTake.taken);
      expect(await b.takeFromPeer(_lines['valid']!), PeerTake.notNewer);
      expect(await b.takeFromPeer(_lines['mldsa65_wrong']!), PeerTake.refused);
    });

    test('before any version 2 file, a version 1 file is taken', () async {
      final b = bootstrap();
      expect(await b.takeFromPeer(_lines['v1_newer']!), PeerTake.taken);
      expect(b.file?.version, 1);
      // And a version 2 file after it, though older.
      expect(await b.takeFromPeer(_lines['valid']!), PeerTake.taken);
      expect(b.file?.version, 2);
    });

    test('the codes carry a version 2 line whole', () async {
      final line = _lines['newer']!;
      final codes = PeerCode.split(line);
      expect(codes, hasLength((line.length / PeerCode.maxPiece).ceil()));
      final reader = PeerCodeReader();
      for (final code in codes.reversed) {
        reader.add(code);
      }
      expect(reader.line, line);
      final b = bootstrap();
      expect(await b.takeFromPeer(reader.line!), PeerTake.taken);
    });

    test('a file at the size of the live one needs seven codes', () {
      // 8,712 characters: the live version 1 payload of 2026-12-07 in
      // version 2.
      final body = 'A' * 4212;
      final line = '$body.${'B' * 86}.${'C' * 4412}';
      expect(line.length, 8712);
      final codes = PeerCode.split(line);
      expect(codes, hasLength(7));
      expect(
        codes.every((c) => c.split(':').last.length <= PeerCode.maxPiece),
        isTrue,
      );
      expect(codes.length, lessThanOrEqualTo(PeerCode.maxPieces));
    });

    test('a pasted text yields the version 2 line before a version 1 one', () {
      final text =
          'From a friend:\n${_lines['v1_newer']}\nand\n${_lines['valid']}.';
      expect(PeerCode.linesIn(text), [_lines['valid'], _lines['v1_newer']]);
      // A version 2 line broken across lines by a messenger.
      final v2 = _lines['valid']!;
      final broken = [
        for (var i = 0; i < v2.length; i += 900)
          v2.substring(i, (i + 900).clamp(0, v2.length)),
      ].join('\n');
      expect(PeerCode.lineIn(broken), v2);
      // A third part of the wrong length is no line.
      expect(PeerCode.lineIn(v2.substring(0, v2.length - 4)), isNull);
    });
  });

  group('from the backend', () {
    late int asksV1;
    late int asksV2;

    Bootstrap bootstrap({String? built, DateTime? now}) => Bootstrap(
      tunnel: () async => null,
      builtIn: const [],
      publicKey: _v1Key,
      sealKey: _sealKey,
      keysV2: _one,
      now: () => now ?? _at(_issuedAt + 86400),
      seed: () async => built,
    );

    setUp(() {
      asksV1 = 0;
      asksV2 = 0;
    });

    Future<String?> Function() v1(String? text) => () async {
      asksV1++;
      return text;
    };
    Future<String?> Function() v2(String? text) => () async {
      asksV2++;
      if (text == null) throw StateError('404');
      return text;
    };

    test('version 2 is asked first, and version 1 is then not', () async {
      final b = bootstrap();
      expect(
        await b.refreshFromBackend(
          v1(_lines['v1_newer']),
          fetchV2: v2(_lines['valid']),
        ),
        isTrue,
      );
      expect((asksV2, asksV1), (1, 0));
      expect(b.file?.version, 2);
      expect(b.v2Only, isTrue);
    });

    test('a backend without version 2 hands out version 1', () async {
      final b = bootstrap();
      expect(
        await b.refreshFromBackend(v1(_lines['v1_newer']), fetchV2: v2(null)),
        isTrue,
      );
      expect((asksV2, asksV1), (1, 1));
      expect(b.file?.version, 1);
      expect(b.v2Only, isFalse);
    });

    test('once version 2 was taken, version 1 is not asked for', () async {
      final b = bootstrap();
      await b.refreshFromBackend(v1(null), fetchV2: v2(_lines['valid']));
      final later = bootstrap(now: _at(_issuedAt + 3 * 86400));
      expect(
        await later.refreshFromBackend(
          v1(_lines['v1_newer']),
          fetchV2: v2(null),
        ),
        isFalse,
      );
      expect((asksV2, asksV1), (2, 0));
      expect(later.file?.text, _lines['valid']);
    });

    test('a fresh version 1 file does not keep version 2 waiting', () async {
      // The built-in copy was made a minute ago: version 1 alone would wait
      // twelve hours before asking.
      final b = bootstrap(
        built: _lines['v1_newer'],
        now: _at(_issuedAt + 7200 + 60),
      );
      expect(
        await b.refreshFromBackend(v1(null), fetchV2: v2(_lines['valid'])),
        isTrue,
      );
      expect(b.file?.version, 2);
    });

    test('a config that loads asks the backend for version 2', () async {
      final b = bootstrap();
      final state = AppConfigState(
        fetch: () async => configWith(''),
        fallbackFile: v1(await seal(payload(issuedAt: 1))),
        fallbackFileV2: v2(_lines['valid']),
        bootstrap: b,
        retryGaps: const [],
      );
      await state.load();
      // The refresh is not awaited, and its signature checks run on an
      // isolate of their own (SealSignatures): a few turns of the event
      // loop are not enough for them.
      for (var i = 0; i < 1000 && b.file == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect((asksV2, asksV1), (1, 0));
      expect(b.file?.text, _lines['valid']);
    });
  });
}
