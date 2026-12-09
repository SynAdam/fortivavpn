/// ML-DSA-65 signature verification, as FIPS 204 defines it. Verification
/// only, in plain Dart.
///
/// Version 2 of the fallback file carries an ML-DSA-65 signature next to the
/// Ed25519 one (openSealedV2 in lib/api/bootstrap.dart), and the app needs
/// both to pass. No package on pub.dev that does this was independently
/// reviewed, and a verifier is small, so this one is ours.
///
/// Written for Fortiva from FIPS 204, "Module-Lattice-Based Digital Signature
/// Standard" (NIST, August 2024), and SHA-3 from FIPS 202. The algorithm
/// numbers below are FIPS 204's. Both standards are works of the United
/// States government and not subject to copyright there. No code was copied
/// from another implementation, so this file is the Fortiva authors' own,
/// under the licence of the rest of lib/ (LICENSING.md, "Each folder").
///
/// It handles no secret, so nothing here needs to run in constant time. It
/// uses 64-bit integers, so it runs on the Dart VM and in compiled apps
/// (Android, iOS, Windows, macOS, Linux), not compiled to JavaScript;
/// bootstrap.dart, which uses it, needs dart:io anyway.
///
/// test/ml_dsa65_test.dart checks it against NIST's ACVP test vectors for
/// ML-DSA-65 signature verification, against lines the backend signed with
/// OpenSSL, and SHAKE against Python's hashlib.
library;

import 'dart:typed_data';

abstract final class MlDsa65 {
  /// The sizes FIPS 204 gives ML-DSA-65 (Table 2).
  static const publicKeyBytes = 1952;
  static const signatureBytes = 3309;

  /// Whether [signature] is ML-DSA-65's signature of [message] under
  /// [publicKey], with the context string [context]: ML-DSA.Verify
  /// (Algorithm 3), pure, not the pre-hash variant. False for anything
  /// that is not, including keys and signatures of the wrong size.
  static bool verify(
    List<int> publicKey,
    List<int> message,
    List<int> signature, {
    List<int> context = const [],
  }) {
    if (context.length > 255) return false;
    final prime = Uint8List(2 + context.length + message.length);
    prime[0] = 0;
    prime[1] = context.length;
    prime.setRange(2, 2 + context.length, context);
    prime.setRange(2 + context.length, prime.length, message);
    return verifyInternal(publicKey, prime, signature);
  }

  /// ML-DSA.Verify_internal (Algorithm 8): [prime] is the message as
  /// Algorithm 3 frames it, M′. For the tests' vectors of that interface.
  static bool verifyInternal(
    List<int> publicKey,
    List<int> prime,
    List<int> signature,
  ) {
    if (publicKey.length != publicKeyBytes) return false;
    final tr = _shake256([publicKey], 64);
    return verifyMu(publicKey, _shake256([tr, prime], 64), signature);
  }

  /// Algorithm 8 from line 7 on, given μ: for the tests' vectors of the
  /// external μ interface.
  static bool verifyMu(List<int> publicKey, List<int> mu, List<int> signature) {
    if (publicKey.length != publicKeyBytes ||
        signature.length != signatureBytes ||
        mu.length != 64) {
      return false;
    }
    // sigDecode (Algorithm 27): c̃, then z, then the hints.
    final cTilde = Uint8List.fromList(signature.sublist(0, _cTildeBytes));
    final z = <Int32List>[];
    for (var i = 0; i < _l; i++) {
      // BitUnpack(·, γ1 − 1, γ1): 20 bits each, z = γ1 − value.
      final zi = _unpack(signature, _cTildeBytes + _zBytes * i, 20);
      for (var j = 0; j < _n; j++) {
        final v = _gamma1 - zi[j];
        // ‖z‖∞ < γ1 − β (Algorithm 8, line 13).
        if (v.abs() >= _gamma1 - _beta) return false;
        zi[j] = v % _q;
      }
      _ntt(zi);
      z.add(zi);
    }
    final hints = _hintUnpack(signature, _cTildeBytes + _zBytes * _l);
    if (hints == null) return false;

    final rho = publicKey.sublist(0, 32);
    final c = _sampleInBall(cTilde);
    _ntt(c);
    final w1 = Uint8List(_k * 128);
    final acc = Int64List(_n);
    for (var i = 0; i < _k; i++) {
      // pkDecode (Algorithm 23): t1, 10 bits each, then t1·2^d in NTT form.
      final t1 = _unpack(publicKey, 32 + 320 * i, 10);
      for (var j = 0; j < _n; j++) {
        t1[j] = (t1[j] << _d) % _q;
      }
      _ntt(t1);
      acc.fillRange(0, _n, 0);
      for (var s = 0; s < _l; s++) {
        final a = _expandA(rho, i, s);
        final zs = z[s];
        for (var j = 0; j < _n; j++) {
          acc[j] += a[j] * zs[j] % _q;
        }
      }
      final w = Int32List(_n);
      for (var j = 0; j < _n; j++) {
        w[j] = (acc[j] - c[j] * t1[j]) % _q;
      }
      _invNtt(w);
      // UseHint, then w1Encode (Algorithm 28): 4 bits each.
      final h = hints[i];
      for (var j = 0; j < _n; j += 2) {
        w1[128 * i + j ~/ 2] =
            _useHint(h[j], w[j]) | (_useHint(h[j + 1], w[j + 1]) << 4);
      }
    }
    final again = _shake256([mu, w1], _cTildeBytes);
    var same = 0;
    for (var i = 0; i < _cTildeBytes; i++) {
      same |= cTilde[i] ^ again[i];
    }
    return same == 0;
  }

  // ML-DSA-65's parameters (FIPS 204, Table 1).
  static const _q = 8380417;
  static const _n = 256;
  static const _d = 13;
  static const _tau = 49;
  static const _gamma1 = 1 << 19;
  static const _gamma2 = (_q - 1) ~/ 32;
  static const _k = 6;
  static const _l = 5;
  static const _beta = 196;
  static const _omega = 55;
  static const _cTildeBytes = 48; // λ/4
  static const _zBytes = 32 * 20;

  /// 256 values of [bits] bits each, packed little-endian from [offset]
  /// (SimpleBitUnpack, Algorithm 18, and the unpacking of BitUnpack).
  static Int32List _unpack(List<int> bytes, int offset, int bits) {
    final out = Int32List(_n);
    final mask = (1 << bits) - 1;
    var acc = 0;
    var held = 0;
    var at = offset;
    for (var i = 0; i < _n; i++) {
      while (held < bits) {
        acc |= (bytes[at++] & 0xff) << held;
        held += 8;
      }
      out[i] = acc & mask;
      acc >>= bits;
      held -= bits;
    }
    return out;
  }

  /// HintBitUnpack (Algorithm 21): the ω + k bytes from [offset] as k
  /// polynomials of 0 and 1, or null when they are not a valid encoding.
  static List<Uint8List>? _hintUnpack(List<int> sig, int offset) {
    final h = List.generate(_k, (_) => Uint8List(_n));
    var index = 0;
    for (var i = 0; i < _k; i++) {
      final end = sig[offset + _omega + i];
      if (end < index || end > _omega) return null;
      final first = index;
      while (index < end) {
        if (index > first && sig[offset + index - 1] >= sig[offset + index]) {
          return null;
        }
        h[i][sig[offset + index]] = 1;
        index++;
      }
    }
    for (var i = index; i < _omega; i++) {
      if (sig[offset + i] != 0) return null;
    }
    return h;
  }

  /// Â[r][s] of ExpandA (Algorithm 32): RejNTTPoly (Algorithm 30) of
  /// ρ ‖ s ‖ r.
  static Int32List _expandA(List<int> rho, int r, int s) {
    final xof = _Keccak(168)
      ..absorb(rho)
      ..absorb([s, r]);
    final out = Int32List(_n);
    var j = 0;
    while (j < _n) {
      // CoeffFromThreeBytes (Algorithm 14).
      final b0 = xof.byte();
      final b1 = xof.byte();
      final b2 = xof.byte() & 0x7f;
      final v = (b2 << 16) | (b1 << 8) | b0;
      if (v < _q) out[j++] = v;
    }
    return out;
  }

  /// SampleInBall (Algorithm 29), modulo q.
  static Int32List _sampleInBall(List<int> seed) {
    final xof = _Keccak(136)..absorb(seed);
    var signs = 0;
    for (var i = 0; i < 8; i++) {
      signs |= xof.byte() << (8 * i);
    }
    final c = Int32List(_n);
    for (var i = _n - _tau; i < _n; i++) {
      var j = xof.byte();
      while (j > i) {
        j = xof.byte();
      }
      c[i] = c[j];
      c[j] = (signs >> (i + _tau - _n)) & 1 == 1 ? _q - 1 : 1;
    }
    return c;
  }

  /// UseHint (Algorithm 40) with Decompose (Algorithm 36), for r in [0, q).
  static int _useHint(int h, int r) {
    var r0 = r % (2 * _gamma2);
    if (r0 > _gamma2) r0 -= 2 * _gamma2;
    int r1;
    if (r - r0 == _q - 1) {
      r1 = 0;
      r0 -= 1;
    } else {
      r1 = (r - r0) ~/ (2 * _gamma2);
    }
    if (h == 0) return r1;
    // m = (q − 1) / (2γ2) = 16.
    return r0 > 0 ? (r1 + 1) % 16 : (r1 - 1) % 16;
  }

  /// ζ^BitRev8(k) mod q for ζ = 1753 (FIPS 204, Appendix B).
  static final Int32List _zetas = () {
    final out = Int32List(_n);
    for (var k = 0; k < _n; k++) {
      var e = 0;
      for (var i = 0; i < 8; i++) {
        e = (e << 1) | ((k >> i) & 1);
      }
      var result = 1;
      var base = 1753;
      while (e > 0) {
        if (e & 1 == 1) result = result * base % _q;
        base = base * base % _q;
        e >>= 1;
      }
      out[k] = result;
    }
    return out;
  }();

  /// NTT (Algorithm 41), in place, coefficients in [0, q).
  static void _ntt(Int32List w) {
    var m = 0;
    for (var len = 128; len >= 1; len >>= 1) {
      for (var start = 0; start < _n; start += 2 * len) {
        final z = _zetas[++m];
        for (var j = start; j < start + len; j++) {
          final t = z * w[j + len] % _q;
          w[j + len] = (w[j] - t) % _q;
          w[j] = (w[j] + t) % _q;
        }
      }
    }
  }

  /// NTT⁻¹ (Algorithm 42), in place.
  static void _invNtt(Int32List w) {
    var m = _n;
    for (var len = 1; len < _n; len <<= 1) {
      for (var start = 0; start < _n; start += 2 * len) {
        final z = _q - _zetas[--m];
        for (var j = start; j < start + len; j++) {
          final t = w[j];
          w[j] = (t + w[j + len]) % _q;
          w[j + len] = z * ((t - w[j + len]) % _q) % _q;
        }
      }
    }
    // 256⁻¹ mod q.
    for (var j = 0; j < _n; j++) {
      w[j] = 8347681 * w[j] % _q;
    }
  }

  static Uint8List _shake256(List<List<int>> parts, int length) {
    final xof = _Keccak(136);
    for (final p in parts) {
      xof.absorb(p);
    }
    return xof.read(length);
  }

  /// SHAKE128 (rate 168) and SHAKE256 (rate 136) for the tests of [_Keccak].
  static Uint8List shakeForTest(int rate, List<int> data, int length) =>
      (_Keccak(rate)..absorb(data)).read(length);
}

/// A SHAKE sponge (FIPS 202): absorb everything, then squeeze any number of
/// bytes. [rate] is 168 for SHAKE128, 136 for SHAKE256.
class _Keccak {
  _Keccak(this.rate);

  final int rate;
  final _state = List<int>.filled(25, 0);
  int _at = 0;
  bool _squeezing = false;

  void absorb(List<int> data) {
    assert(!_squeezing);
    for (final b in data) {
      _state[_at >> 3] ^= (b & 0xff) << ((_at & 7) << 3);
      if (++_at == rate) {
        _permute(_state);
        _at = 0;
      }
    }
  }

  int byte() {
    if (!_squeezing) {
      // SHAKE's padding: the suffix 1111, then pad10*1.
      _state[_at >> 3] ^= 0x1f << ((_at & 7) << 3);
      final last = rate - 1;
      _state[last >> 3] ^= 0x80 << ((last & 7) << 3);
      _permute(_state);
      _at = 0;
      _squeezing = true;
    } else if (_at == rate) {
      _permute(_state);
      _at = 0;
    }
    final v = (_state[_at >> 3] >>> ((_at & 7) << 3)) & 0xff;
    _at++;
    return v;
  }

  Uint8List read(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = byte();
    }
    return out;
  }

  /// The round constants of Keccak-f[1600], from its LFSR.
  static final List<int> _roundConstants = () {
    final out = List<int>.filled(24, 0);
    var r = 1;
    for (var i = 0; i < 24; i++) {
      var c = 0;
      for (var j = 0; j < 7; j++) {
        if (r & 1 == 1) c ^= 1 << ((1 << j) - 1);
        r = (r & 0x80) != 0 ? ((r << 1) ^ 0x71) & 0xff : (r << 1) & 0xff;
      }
      out[i] = c;
    }
    return out;
  }();

  /// π's lane and ρ's rotation for each of the 24 steps of their walk.
  static final List<int> _lanes = () {
    final out = List<int>.filled(24, 0);
    var x = 1;
    var y = 0;
    for (var t = 0; t < 24; t++) {
      final nx = y;
      y = (2 * x + 3 * y) % 5;
      x = nx;
      out[t] = x + 5 * y;
    }
    return out;
  }();
  static final List<int> _rotations = [
    for (var t = 0; t < 24; t++) ((t + 1) * (t + 2) ~/ 2) % 64,
  ];

  static int _rotl(int v, int n) => n == 0 ? v : (v << n) | (v >>> (64 - n));

  /// Keccak-f[1600] on 25 lanes of 64 bits, lane x + 5y.
  static void _permute(List<int> a) {
    final lanes = _lanes;
    final rotations = _rotations;
    final c = List<int>.filled(5, 0);
    for (var round = 0; round < 24; round++) {
      // θ
      for (var x = 0; x < 5; x++) {
        c[x] = a[x] ^ a[x + 5] ^ a[x + 10] ^ a[x + 15] ^ a[x + 20];
      }
      for (var x = 0; x < 5; x++) {
        final d = c[(x + 4) % 5] ^ _rotl(c[(x + 1) % 5], 1);
        for (var y = 0; y < 25; y += 5) {
          a[y + x] ^= d;
        }
      }
      // ρ and π
      var current = a[1];
      for (var t = 0; t < 24; t++) {
        final i = lanes[t];
        final next = a[i];
        a[i] = _rotl(current, rotations[t]);
        current = next;
      }
      // χ
      for (var y = 0; y < 25; y += 5) {
        final t0 = a[y], t1 = a[y + 1], t2 = a[y + 2];
        final t3 = a[y + 3], t4 = a[y + 4];
        a[y] = t0 ^ (~t1 & t2);
        a[y + 1] = t1 ^ (~t2 & t3);
        a[y + 2] = t2 ^ (~t3 & t4);
        a[y + 3] = t3 ^ (~t4 & t0);
        a[y + 4] = t4 ^ (~t0 & t1);
      }
      // ι
      a[0] ^= _roundConstants[round];
    }
  }
}
