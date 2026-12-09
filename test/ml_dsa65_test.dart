import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/utils/ml_dsa65.dart';

/// The ML-DSA-65 verifier (lib/utils/ml_dsa65.dart).
///
/// test/fixtures/ml_dsa65/acvp_sigver.json holds 12 of NIST's ACVP cases
/// for ML-DSA-65 signature verification (its "source" names the file and
/// commit they come from): valid signatures, and signatures with a changed
/// message, commitment, hint or z, through each of the three interfaces
/// FIPS 204 has. test/fixtures/fallback_v2/vector.json holds lines the
/// backend signed with OpenSSL's ML-DSA-65 (a copy of the backend's
/// tests/fixtures/fallback_v2/vector.json).
void main() {
  Uint8List b64(String s) => base64.decode(s);
  String toHex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

  group('SHAKE, against Python\'s hashlib', () {
    // The first 32 bytes and bytes 568 to 600 of 600, so a squeeze across
    // several blocks of both rates is checked too.
    final inputs = <String, List<int>>{
      'empty': const [],
      'abc': utf8.encode('abc'),
      '200 bytes': [for (var i = 0; i < 200; i++) i % 251],
      '1000 bytes': [for (var i = 0; i < 1000; i++) (i * 7 + 3) % 256],
    };
    const expected = {
      'empty 168': [
        '7f9c2ba4e88f827d616045507605853ed73b8093f6efbc88eb1a6eacfa66ef26',
        'fae7afdc6292988dc9acae03f8634486c1abe2781aae4c02f3460d2cd4e6a463',
      ],
      'empty 136': [
        '46b9dd2b0ba88d13233b3feb743eeb243fcd52ea62b81b82b50c27646ed5762f',
        '6acbefab2c4e85e1918990ff93e0656b5f75b08729c60e6a9d7352b9efd2e33e',
      ],
      'abc 168': [
        '5881092dd818bf5cf8a3ddb793fbcba74097d5c526a6d35f97b83351940f2cc8',
        'da3fca753353cdb7053c02e11ac787fc575314ce37661adaef6b7e4419dcfef9',
      ],
      'abc 136': [
        '483366601360a8771c6863080cc4114d8db44530f8f1e1ee4f94ea37e78b5739',
        'a5fe635d3ed1f8d61a91fa78e680d7effa2cfc73a676520e97795e45b66bb624',
      ],
      '200 bytes 168': [
        '0c4234ca1e31801ae606f8b8d8e0665c66f42a21d601c2681858a92c79ad5d69',
        '9be02ad62d0ee55f799d26a6c40538b5e7b012742bb3198b2efc96db188bad82',
      ],
      '200 bytes 136': [
        '4ee1ca03272b05d3bfb1e1c79a967f823b9fc5e4bb3987b1ba9e9cb5afb07a5e',
        'fd2460f182dd5a58269c2e5d0b0d1c513014a1cdf8f677d7430b7a6f9c7a8d9c',
      ],
      '1000 bytes 168': [
        'e666e4224e1a10753e9267e04c93764c4380baad17313529724720d9fca679af',
        'd9e3ba4d758ca68d65474b2b6cdf62d2b75426f1db8bbf195dc35dad38227470',
      ],
      '1000 bytes 136': [
        '980bf59987a720e516297296f92a27bba960e48a40bd01a0415b2e5dee26313d',
        '9c39d637a06de67cb91dc59c417b80829d876eb829f08a9a0c88eb4c7f81c4c2',
      ],
    };
    for (final input in inputs.entries) {
      for (final rate in const [168, 136]) {
        final name = '${input.key} $rate';
        test(name, () {
          final out = MlDsa65.shakeForTest(rate, input.value, 600);
          expect(toHex(out.sublist(0, 32)), expected[name]![0]);
          expect(toHex(out.sublist(568, 600)), expected[name]![1]);
        });
      }
    }
  });

  group('NIST ACVP sigVer cases', () {
    final fixture =
        jsonDecode(
              File(
                'test/fixtures/ml_dsa65/acvp_sigver.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();

    test('the fixture has passing and failing cases of every interface', () {
      expect(cases.where((c) => c['testPassed'] == true), hasLength(4));
      expect(cases.where((c) => c['testPassed'] == false), hasLength(8));
      expect(cases.map((c) => c['interface']).toSet(), {
        'external',
        'internal',
        'external_mu',
      });
      for (final reason in ['message', 'commitment', 'hint', 'z']) {
        expect(
          cases.where((c) => (c['reason'] as String).endsWith(reason)),
          isNotEmpty,
          reason: reason,
        );
      }
    });

    for (final c in cases) {
      test('tcId ${c['tcId']}, ${c['interface']}: ${c['reason']}', () {
        final pk = b64(c['pk'] as String);
        final sig = b64(c['signature'] as String);
        final got = switch (c['interface']) {
          'external' => MlDsa65.verify(
            pk,
            b64(c['message'] as String),
            sig,
            context: b64(c['context'] as String),
          ),
          'internal' => MlDsa65.verifyInternal(
            pk,
            b64(c['message'] as String),
            sig,
          ),
          _ => MlDsa65.verifyMu(pk, b64(c['mu'] as String), sig),
        };
        expect(got, c['testPassed']);
      });
    }
  });

  group('lines the backend signed', () {
    final vector =
        jsonDecode(
              File('test/fixtures/fallback_v2/vector.json').readAsStringSync(),
            )
            as Map<String, dynamic>;
    final pairs = vector['pairs'] as Map<String, dynamic>;
    final key1 = b64((pairs['1'] as Map)['mldsa65'] as String);
    final key2 = b64((pairs['2'] as Map)['mldsa65'] as String);
    final lines = (vector['lines'] as Map).cast<String, String>();
    final context = utf8.encode(vector['context'] as String);

    ({Uint8List signed, Uint8List signature}) partsOf(String line) {
      final parts = line.split('.');
      final body = base64Url.decode(base64Url.normalize(parts[0]));
      return (
        signed: Uint8List.fromList([...context, ...body]),
        signature: base64Url.decode(base64Url.normalize(parts[2])),
      );
    }

    test('their signatures verify under their own key only', () {
      for (final name in [
        'valid',
        'newer',
        'ed25519_wrong',
        'unknown_key_id',
      ]) {
        final p = partsOf(lines[name]!);
        expect(
          MlDsa65.verify(key1, p.signed, p.signature),
          isTrue,
          reason: name,
        );
        expect(MlDsa65.verify(key2, p.signed, p.signature), isFalse);
      }
      final two = partsOf(lines['key_id_2']!);
      expect(MlDsa65.verify(key2, two.signed, two.signature), isTrue);
      expect(MlDsa65.verify(key1, two.signed, two.signature), isFalse);
      final wrong = partsOf(lines['mldsa65_wrong']!);
      expect(MlDsa65.verify(key1, wrong.signed, wrong.signature), isFalse);
    });

    test('a changed bit of the message, signature or key fails', () {
      final p = partsOf(lines['valid']!);
      for (final i in [0, 19, 100, p.signed.length - 1]) {
        final m = Uint8List.fromList(p.signed)..[i] ^= 1;
        expect(MlDsa65.verify(key1, m, p.signature), isFalse, reason: 'm $i');
      }
      for (final i in [0, 47, 48, 1000, 3247, 3248, 3300, 3308]) {
        final s = Uint8List.fromList(p.signature)..[i] ^= 1;
        expect(MlDsa65.verify(key1, p.signed, s), isFalse, reason: 's $i');
      }
      for (final i in [0, 31, 32, 1951]) {
        final k = Uint8List.fromList(key1)..[i] ^= 1;
        expect(
          MlDsa65.verify(k, p.signed, p.signature),
          isFalse,
          reason: 'k $i',
        );
      }
    });

    test('a context string the signer did not use fails', () {
      final p = partsOf(lines['valid']!);
      expect(
        MlDsa65.verify(key1, p.signed, p.signature, context: [0]),
        isFalse,
      );
      expect(
        MlDsa65.verify(
          key1,
          p.signed,
          p.signature,
          context: List.filled(256, 0),
        ),
        isFalse,
      );
    });

    test('a key or signature of the wrong size is no key or signature', () {
      final p = partsOf(lines['valid']!);
      expect(MlDsa65.verify(key1.sublist(1), p.signed, p.signature), isFalse);
      expect(MlDsa65.verify(key1, p.signed, p.signature.sublist(1)), isFalse);
      expect(MlDsa65.verify(key1, p.signed, [...p.signature, 0]), isFalse);
      expect(MlDsa65.verify(const [], p.signed, const []), isFalse);
    });

    test('hints out of order or past their end are refused', () {
      final p = partsOf(lines['valid']!);
      // The hints are the last 61 bytes: 55 positions, then where each of
      // the six polynomials' positions end.
      final s = Uint8List.fromList(p.signature);
      final ends = s.sublist(3248 + 55);
      expect(ends.last, lessThanOrEqualTo(55));
      // An end beyond 55.
      final far = Uint8List.fromList(s)..[3308] = 56;
      expect(MlDsa65.verify(key1, p.signed, far), isFalse);
      // A stray byte after the last position used.
      if (ends.last < 55) {
        final stray = Uint8List.fromList(s)..[3248 + 54] = 1;
        expect(MlDsa65.verify(key1, p.signed, stray), isFalse);
      }
      // Two positions in the wrong order inside the first polynomial.
      if (ends.first >= 2) {
        final swapped = Uint8List.fromList(s);
        final a = swapped[3248];
        swapped[3248] = swapped[3249];
        swapped[3249] = a;
        expect(MlDsa65.verify(key1, p.signed, swapped), isFalse);
      }
    });
  });
}
