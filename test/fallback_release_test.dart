import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/bootstrap.dart';
import 'package:fortiva_vpn/api/built_in.dart';

/// Run by tool/release.sh with FORTIVA_RELEASE_CHECK=1, and skipped in a
/// plain `flutter test`: a release may not go out while a built-in version 2
/// key of the fallback file is the placeholder
/// ([BuiltIn.fallbackMlDsa65Placeholder]). Such a release reads version 1
/// only, so it would get none of the second signature's protection.
///
/// To pass: generate the backend's version 2 key (README.md of the backend,
/// "Set up version 2"), and put the public key its
/// `python -m src.services.bootstrap_file --public-key-v2` prints into
/// [BuiltIn.fallbackKeysV2].
void main() {
  final Object skip = BuiltIn.isPublicCopy
      ? 'the public copy has no built-in keys'
      : Platform.environment['FORTIVA_RELEASE_CHECK'] == '1'
      ? false
      : 'only tool/release.sh checks the release keys';

  test(
    'every built-in version 2 key is a key, not the placeholder',
    skip: skip,
    () {
      expect(
        BuiltIn.fallbackKeysV2.values.where(
          (p) => p.mlDsa65 == BuiltIn.fallbackMlDsa65Placeholder,
        ),
        isEmpty,
        reason:
            'lib/api/built_in.dart still has the placeholder for the ML-DSA-65 '
            'key of the fallback file',
      );
      expect(Bootstrap.v2KeysCompiledIn, isTrue);
      expect(Bootstrap().readsV2, isTrue);
    },
  );
}
