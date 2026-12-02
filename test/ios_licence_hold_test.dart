import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// ios/core/licence_hold.sh, which ios/build.sh and the FortivaCore build
/// phase run before a build that could become an iOS release. No iOS
/// release may include FortivaCore until LICENSING.md puts the windows/core
/// packages it is built from under the iOS terms.
void main() {
  const packages = [
    'apple',
    'internal/binding',
    'internal/calls',
    'internal/config',
    'internal/control',
    'internal/engine',
    'internal/link',
    'internal/nat64',
    'internal/xray',
  ];

  /// The section as it read while the packages were held back.
  const held = '''
FortivaCore, the tunnel core the iOS app moves to, is built from these
parts of `windows/core/`: `apple`, `internal/binding`, `internal/calls`,
`internal/config`, `internal/control`, `internal/engine`, `internal/link`,
`internal/nat64` and `internal/xray`. They are not under the iOS terms
yet, so no iOS release includes FortivaCore yet. When they are, this
section will name each of them.
''';

  /// The section once it names each package under the iOS terms.
  String granted(Iterable<String> names) =>
      'FortivaCore is built from these packages of `windows/core/`. The '
      'Fortiva authors license their own code in each of them under '
      'GPL-3.0-or-later and under the iOS terms as part of the iOS build:\n\n'
      '${names.map((p) => '- `windows/core/$p`').join('\n')}\n';

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('licence_hold'));
  tearDown(() => dir.deleteSync(recursive: true));

  ProcessResult check(String section, {String folders = ''}) {
    final file = File('${dir.path}/LICENSING.md')
      ..writeAsStringSync(
        '# Licensing\n\n## The shared code\n\n$section\n'
        '## Each folder\n\n$folders\n',
      );
    return Process.runSync('bash', ['ios/core/licence_hold.sh', file.path]);
  }

  test('holds while the section says the packages are held back', () {
    final result = check(held);
    expect(result.exitCode, 1);
    expect(result.stderr, contains('licence hold'));
    expect(result.stderr, contains('not under the iOS terms'));
    expect(result.stderr, contains('Debug and simulator builds are allowed'));
  });

  test('passes once the section names each package', () {
    final result = check(granted(packages));
    expect(result.exitCode, 0, reason: '${result.stderr}');
  });

  test('holds while one package is not named', () {
    final result = check(granted(packages.where((p) => p != 'internal/nat64')));
    expect(result.exitCode, 1);
    expect(result.stderr, contains('windows/core/internal/nat64'));
  });

  test('a package named outside the section does not count', () {
    final result = check(
      held,
      folders: packages.map((p) => '`windows/core/$p`').join(', '),
    );
    expect(result.exitCode, 1);
  });

  test('holds while the section also still says they are held back', () {
    final result = check('${granted(packages)}\n$held');
    expect(result.exitCode, 1);
  });

  test('lists the packages FortivaCore is built from', () {
    final result = Process.runSync('bash', [
      'ios/core/licence_hold.sh',
      '--packages',
    ]);
    expect(result.exitCode, 0);
    expect((result.stdout as String).trim().split('\n'), packages);
  });
}
