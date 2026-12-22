import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/bootstrap.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bootstrap_file_test.dart' show backendPublicKey, backendVector, sealKey;

/// The signature checks of the fallback file run on an isolate of their own
/// (SealSignatures in lib/api/bootstrap.dart): on Android the app's Dart runs
/// on the main thread, and ML-DSA-65 and Ed25519 in plain Dart held it up at
/// every launch.
///
/// The version 2 lines are the backend's (test/fixtures/fallback_v2), as in
/// test/fallback_v2_test.dart.
final _vector =
    jsonDecode(File('test/fixtures/fallback_v2/vector.json').readAsStringSync())
        as Map<String, dynamic>;
final _lines = (_vector['lines'] as Map).cast<String, String>();
final _sealKeyV2 = base64.decode(_vector['seal_key'] as String);
final _pairData = (_vector['pairs'] as Map)['1'] as Map;
final _pair = FallbackKeyPair.tryParse(
  _pairData['ed25519'] as String,
  _pairData['mldsa65'] as String,
)!;

Future<Map<String, dynamic>?> _openV2(String text, {FallbackKeyPair? pair}) =>
    openSealedV2(
      text,
      context: BootstrapFile.contextV2,
      keys: {1: pair ?? _pair},
      sealKey: _sealKeyV2,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SealSignatures.lastRanOn = null;
  });

  test('a version 2 line is checked on the signatures\' isolate, not the '
      'caller\'s', () async {
    expect(await _openV2(_lines['valid']!), isNotNull);
    expect(SealSignatures.lastRanOn, SealSignatures.isolateName);
    expect(SealSignatures.lastRanOn, isNot(Isolate.current.debugName));
  });

  test('a version 1 line is checked there too', () async {
    final opened = await openSealed(
      backendVector,
      context: BootstrapFile.context,
      publicKey: backendPublicKey,
      sealKey: sealKey,
    );
    expect(opened, isNotNull);
    expect(SealSignatures.lastRanOn, SealSignatures.isolateName);
  });

  test('a broken ML-DSA-65 signature still opens to nothing', () async {
    expect(await _openV2(_lines['mldsa65_wrong']!), isNull);
    expect(SealSignatures.lastRanOn, SealSignatures.isolateName);
    final file = await BootstrapFile.open(
      _lines['mldsa65_wrong']!,
      publicKey: _pair.ed25519,
      sealKey: _sealKeyV2,
      keysV2: {1: _pair},
    );
    expect(file, isNull);
  });

  test('a broken Ed25519 signature opens to nothing', () async {
    expect(await _openV2(_lines['ed25519_wrong']!), isNull);
    expect(SealSignatures.lastRanOn, SealSignatures.isolateName);
  });

  test('a check that throws on the isolate opens to nothing', () async {
    // An Ed25519 key of the wrong size: the cryptography package throws.
    final bad = FallbackKeyPair(
      ed25519: const [1, 2, 3],
      mlDsa65: _pair.mlDsa65,
    );
    expect(await _openV2(_lines['valid']!, pair: bad), isNull);
  });

  group('a phone that takes version 2 only', () {
    Bootstrap bootstrap() => Bootstrap(
      tunnel: () async => null,
      builtIn: const [],
      publicKey: _pair.ed25519,
      sealKey: _sealKeyV2,
      keysV2: {1: _pair},
      now: () => DateTime.utc(2026, 12, 22),
      seed: () async => _lines['v1_newer'],
    );

    test('does not check the version 1 copy built into the app', () async {
      SharedPreferences.setMockInitialValues({Bootstrap.v2OnlyKey: true});
      final b = bootstrap();
      await b.restore();
      expect(b.file, isNull);
      expect(SealSignatures.lastRanOn, isNull);
    });

    test('still takes its saved version 2 file over that copy', () async {
      SharedPreferences.setMockInitialValues({
        Bootstrap.savedKey: _lines['valid']!,
      });
      final b = bootstrap();
      await b.restore();
      expect(b.file?.text, _lines['valid']);
      expect(b.v2Only, isTrue);
      expect(await b.takeFromPeer(_lines['v1_newer']!), PeerTake.refused);
    });
  });

  test('the checks answer as the checks themselves do', () async {
    final parts = _lines['valid']!.split('.');
    final body = base64Url.decode(base64Url.normalize(parts[0]));
    final ed = base64Url.decode(base64Url.normalize(parts[1]));
    final ml = base64Url.decode(base64Url.normalize(parts[2]));
    final signed = [...utf8.encode(BootstrapFile.contextV2), ...body];
    Future<bool> match({List<int>? edSig, List<int>? mlSig}) =>
        SealSignatures.match(
          signed,
          ed25519: edSig ?? ed,
          ed25519Key: _pair.ed25519,
          mlDsa65: mlSig ?? ml,
          mlDsa65Key: _pair.mlDsa65,
        );
    expect(await match(), isTrue);
    expect(await match(mlSig: [...ml]..[100] ^= 1), isFalse);
    expect(await match(edSig: [...ed]..[10] ^= 1), isFalse);
    // Ed25519 alone, as version 1 checks.
    expect(
      await SealSignatures.match(
        signed,
        ed25519: ed,
        ed25519Key: _pair.ed25519,
      ),
      isTrue,
    );
  });
}
