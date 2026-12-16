import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The App Store modes of ios/build.sh: --archive (not signed) and --ipa
/// (signed manually, exported with ios/ExportOptions.plist). The script runs
/// in a temporary copy of the files it reads, with stand-ins for flutter,
/// xcrun, xcodebuild, go, git, security, codesign and ios/scan_build.sh that
/// write down how they were called, and a home folder of its own for the
/// profiles. So these tests build nothing, sign nothing and reach no one.
void main() {
  late Directory dir;
  late File calls;

  /// The Flutter version every build workflow pins.
  final pinnedFlutter = RegExp(
    r'flutter-version: *([0-9.]+)',
  ).firstMatch(File('.github/workflows/ci.yml').readAsStringSync())!.group(1)!;

  /// The lowest Xcode a release is built with (ios/xcode_pin.sh).
  final lowestXcode =
      (Process.runSync('bash', ['ios/xcode_pin.sh']).stdout as String).trim();

  /// The stand-in flutter's answer to the release's version check
  /// (tool/flutter_pin.sh): the pinned version unless FAKE_FLUTTER_VERSION
  /// names another. The check is not a step of the build, so it is not
  /// written down with the calls.
  final flutterVersionAnswer =
      'if [[ "\$1" == --version ]]; then\n'
      '  echo "{\\"frameworkVersion\\": \\"\${FAKE_FLUTTER_VERSION:-$pinnedFlutter}\\"}"\n'
      '  exit 0\n'
      'fi\n';

  /// ios/ExportOptions.plist as JSON.
  final options =
      jsonDecode(
            Process.runSync('python3', [
                  '-I',
                  '-c',
                  'import json, plistlib, sys; '
                      'print(json.dumps(plistlib.load(open(sys.argv[1], "rb"))))',
                  'ios/ExportOptions.plist',
                ]).stdout
                as String,
          )
          as Map<String, dynamic>;
  final team = options['teamID'] as String;
  final profiles = (options['provisioningProfiles'] as Map<String, dynamic>)
      .cast<String, String>();
  final appBundle = profiles.keys.reduce((a, b) => a.length < b.length ? a : b);
  final extBundle = profiles.keys.firstWhere((b) => b != appBundle);
  final project = File(
    'ios/Runner.xcodeproj/project.pbxproj',
  ).readAsStringSync();
  final appGroup = RegExp(
    r'FORTIVA_APP_GROUP = ([^;]+);',
  ).firstMatch(project)![1]!;

  /// LICENSING.md with the section that puts every package FortivaCore is
  /// built from under the iOS terms (test/ios_licence_hold_test.dart).
  String licensing({required bool granted}) {
    final packages =
        (Process.runSync('bash', [
                  'ios/core/licence_hold.sh',
                  '--packages',
                ]).stdout
                as String)
            .trim()
            .split('\n');
    final section = granted
        ? 'FortivaCore is built from these packages of `windows/core/`, '
              'under the iOS terms as part of the iOS build:\n\n'
              '${packages.map((p) => '- `windows/core/$p`').join('\n')}\n'
        : 'The packages of `windows/core/` are not under the iOS terms yet.\n';
    return '# Licensing\n\n## The shared code\n\n$section\n## Next\n';
  }

  void write(String path, String content, {bool executable = false}) {
    final file = File('${dir.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
    if (executable) Process.runSync('chmod', ['+x', file.path]);
  }

  /// An installed provisioning profile, as `security cms -D` prints it.
  void profile(
    String file, {
    required String name,
    required String bundle,
    String? ofTeam,
    String expires = '2099-01-01T00:00:00Z',
    bool development = false,
  }) {
    final owner = ofTeam ?? team;
    write(
      'home/Library/MobileDevice/Provisioning Profiles/$file.mobileprovision',
      '''<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>Name</key><string>$name</string>
<key>TeamIdentifier</key><array><string>$owner</string></array>
<key>ExpirationDate</key><date>$expires</date>
<key>Entitlements</key><dict>
<key>application-identifier</key><string>$owner.$bundle</string>
${development ? '<key>get-task-allow</key><true/>' : ''}
</dict>
</dict></plist>
''',
    );
  }

  void installProfiles() {
    var n = 0;
    profiles.forEach(
      (bundle, name) => profile('p${n++}', name: name, bundle: bundle),
    );
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ios_build_modes');
    calls = File('${dir.path}/calls')..writeAsStringSync('');
    for (final path in [
      'ios/build.sh',
      'ios/signing.py',
      'ios/core/licence_hold.sh',
      'ios/ExportOptions.plist',
      'ios/Runner.xcodeproj/project.pbxproj',
      'ios/Runner/Runner.entitlements',
      'ios/tunnel-ext/tunnel_ext.entitlements',
      'tool/flutter_pin.sh',
      'ios/xcode_pin.sh',
      '.github/workflows/ci.yml',
    ]) {
      File('${dir.path}/$path').createSync(recursive: true);
      File(path).copySync('${dir.path}/$path');
    }
    write('LICENSING.md', licensing(granted: true));
    write('pubspec.yaml', 'name: fortiva_test\nversion: 1.2.3+45\n');
    write('ios/scan_build.sh', 'echo "scan \$1" >> "\$CALLS"\n');
    installProfiles();
    for (final tool in ['flutter', 'go', 'git']) {
      write(
        'bin/$tool',
        '#!/usr/bin/env bash\n'
            '${tool == 'flutter' ? flutterVersionAnswer : ''}'
            'echo "$tool \$* PUB_CACHE=\${PUB_CACHE:-}" >> "\$CALLS"\n',
        executable: true,
      );
    }
    // xcodebuild -version, which the release's Xcode check reads
    // (ios/xcode_pin.sh): Xcode 27.2 unless FAKE_XCODE_VERSION names
    // another, and nothing at all when it is "none". Like the flutter
    // version check, it is not a step of the build, so it is not written
    // down with the calls. The build itself goes through xcrun.
    write('bin/xcodebuild', r'''#!/usr/bin/env bash
[[ "${FAKE_XCODE_VERSION:-}" == none ]] && exit 1
echo "Xcode ${FAKE_XCODE_VERSION:-27.2}"
echo "Build version 27B52"
''', executable: true);
    // The keychain: FAKE_IDENTITY is the name of its one identity, if any,
    // and FAKE_KEYCHAINS the search list. A profile decodes to itself.
    write('bin/security', r'''#!/usr/bin/env bash
echo "security $*" >> "$CALLS"
case "$1" in
  find-identity)
    if [[ -n "${FAKE_IDENTITY:-}" ]]; then
      echo "  1) 0123456789ABCDEF0123456789ABCDEF01234567 \"$FAKE_IDENTITY\""
      echo "     1 valid identities found"
    else
      echo "     0 valid identities found"
    fi ;;
  cms) cat "$4" ;;
  list-keychains) echo "    \"${FAKE_KEYCHAINS:-/nowhere}\"" ;;
esac
''', executable: true);
    // codesign -d --entitlements - --xml BUNDLE: what the target's
    // .entitlements asks for, signed for SIGNED_TEAM, without FAKE_DROP.
    write('bin/codesign', r'''#!/usr/bin/env python3
import os, plistlib, sys
with open(os.environ["CALLS"], "a") as f:
    f.write("codesign " + " ".join(sys.argv[1:]) + "\n")
bundle = sys.argv[-1]
path = "ios/tunnel-ext/tunnel_ext.entitlements" if bundle.endswith(".appex") else "ios/Runner/Runner.entitlements"
team = os.environ["SIGNED_TEAM"]
with open(path, "rb") as f:
    ent = plistlib.load(f)
def expand(v):
    if isinstance(v, str): return v.replace("$(AppIdentifierPrefix)", team + ".").replace("$(FORTIVA_APP_GROUP)", os.environ["SIGNED_GROUP"])
    if isinstance(v, list): return [expand(x) for x in v]
    return v
ent = {k: expand(v) for k, v in ent.items() if k != os.environ.get("FAKE_DROP")}
ent["com.apple.developer.team-identifier"] = team
sys.stdout.buffer.write(plistlib.dumps(ent))
''', executable: true);
    // xcodebuild: an archive holds an app and an extension with
    // ARCHIVE_VERSION ("name number"), built with Xcode ARCHIVE_DTXCODE
    // (2720, which is 27.2, unless set; "none" leaves it out), and the
    // project as it was during the archive is kept next to the calls; an
    // export writes one IPA.
    write('bin/xcrun', r'''#!/usr/bin/env python3
import os, plistlib, shutil, sys, zipfile
args = sys.argv[1:]
with open(os.environ["CALLS"], "a") as f:
    f.write("xcrun " + " ".join(args) + "\n")
def value(flag):
    return args[args.index(flag) + 1]
name, number = os.environ.get("ARCHIVE_VERSION", "1.2.3 45").split()
def info(bundle_id):
    d = {"CFBundleIdentifier": bundle_id,
         "CFBundleShortVersionString": name, "CFBundleVersion": number}
    built_with = os.environ.get("ARCHIVE_DTXCODE", "2720")
    if built_with != "none":
        d.update({"DTXcode": built_with, "DTSDKName": "iphoneos" + built_with[:2] + "." + built_with[2]})
    return plistlib.dumps(d)
if args[-1] == "archive":
    shutil.copy("ios/Runner.xcodeproj/project.pbxproj", os.environ["CALLS"] + ".pbxproj")
    app = value("-archivePath") + "/Products/Applications/Runner.app"
    for d, b in ((app, os.environ["APP_BUNDLE"]), (app + "/PlugIns/tunnel-ext.appex", os.environ["EXT_BUNDLE"])):
        os.makedirs(d)
        open(d + "/Info.plist", "wb").write(info(b))
elif args[:2] == ["xcodebuild", "-exportArchive"]:
    out = value("-exportPath")
    os.makedirs(out)
    with zipfile.ZipFile(out + "/Fortiva.ipa", "w") as z:
        z.writestr("Payload/Runner.app/Info.plist", info(os.environ["APP_BUNDLE"]))
        z.writestr("Payload/Runner.app/PlugIns/tunnel-ext.appex/Info.plist", info(os.environ["EXT_BUNDLE"]))
''', executable: true);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  final distribution = {'FAKE_IDENTITY': 'Apple Distribution: Example ($team)'};

  ProcessResult build(List<String> args, {Map<String, String> env = const {}}) {
    return Process.runSync(
      'bash',
      ['ios/build.sh', ...args],
      workingDirectory: dir.path,
      environment: {
        'PATH': '${dir.path}/bin:${Platform.environment['PATH']}',
        'HOME': '${dir.path}/home',
        'CALLS': calls.path,
        'APP_BUNDLE': appBundle,
        'EXT_BUNDLE': extBundle,
        'SIGNED_TEAM': team,
        'SIGNED_GROUP': appGroup,
        ...env,
      },
    );
  }

  List<String> called() =>
      calls.readAsLinesSync().where((l) => l.isNotEmpty).toList();
  List<String> xcodebuild() =>
      called().where((l) => l.startsWith('xcrun xcodebuild')).toList();
  String? archiveCall() =>
      xcodebuild().where((l) => l.endsWith(' archive')).firstOrNull;
  String? exportCall() =>
      xcodebuild().where((l) => l.contains('-exportArchive')).firstOrNull;
  List<String> scans() => called().where((l) => l.startsWith('scan ')).toList();
  bool built() =>
      called().any((l) => l.startsWith('flutter') || l.startsWith('xcrun'));

  test('the help names both modes and the provisioning flag', () {
    final result = build(['--help']);
    expect(result.exitCode, 0);
    final help = result.stdout as String;
    expect(help, contains('--archive'));
    expect(help, contains('--ipa'));
    expect(help, contains('--allow-provisioning-updates'));
    expect(help, contains('-allowProvisioningUpdates'));
    expect(help, contains('write to the account'));
    expect(help, contains('never passes it'));
    expect(help, contains('never uploads'));
    expect(called(), isEmpty);
  });

  for (final args in [
    ['--archive', '--ipa'],
    ['--ipa', '--archive'],
    ['--ipa', '--no-codesign'],
    ['--archive', '--debug'],
    ['--archive', '--profile'],
    ['--ipa', '--simulator'],
    ['--archive', '--build-number=90'],
    ['--ipa', '--build-name', '9.9.9'],
    ['--archive', '--dart-define=FORTIVA_TV=true'],
    // Copy link on iOS is for test builds only (StoreRules.exportsLinks).
    ['--ipa', '--dart-define=FORTIVA_TEST_COPY_LINK=true'],
    ['--archive', '--dart-define', 'FORTIVA_TEST_COPY_LINK=true'],
    ['--ipa', '--export-options-plist=other.plist'],
    ['--ipa', '-allowProvisioningUpdates'],
    ['--allow-provisioning-updates'],
    ['--no-codesign', '--allow-provisioning-updates'],
    ['--archive', '--allow-provisioning-updates'],
  ]) {
    test('refuses ${args.join(' ')} before anything runs', () {
      final result = build(args, env: distribution);
      expect(result.exitCode, 2, reason: '${result.stderr}');
      expect(result.stderr, contains('--help'));
      expect(called(), isEmpty);
    });
  }

  for (final args in [
    ['--archive'],
    ['--archive', '--no-codesign'],
  ]) {
    test('${args.join(' ')} archives without signing and exports nothing', () {
      final result = build(args);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(
        called().first,
        'flutter build ios --config-only --release --no-codesign '
        'PUB_CACHE=/Users/Shared/fortiva-ios-pub-cache',
      );
      final archive = archiveCall()!;
      expect(archive, contains('-workspace ios/Runner.xcworkspace'));
      expect(archive, contains('-configuration Release'));
      expect(archive, contains('-derivedDataPath build/ios/DerivedData'));
      expect(
        archive,
        contains('-archivePath build/ios/archive/Runner.xcarchive'),
      );
      expect(archive, contains('CODE_SIGNING_ALLOWED=NO'));
      expect(archive, isNot(contains('-allowProvisioning')));
      expect(exportCall(), isNull);
      expect(scans(), ['scan build/ios/archive/Runner.xcarchive']);
      expect(called().where((l) => l.startsWith('security')), isEmpty);
      expect(
        File(
          '${dir.path}/ios/Runner.xcodeproj/project.pbxproj',
        ).readAsStringSync(),
        project,
      );
      expect(result.stdout, contains('version 1.2.3 (45)'));
    });
  }

  test('--ipa signs manually, exports, checks entitlements and scans '
      'both', () {
    final result = build(['--ipa'], env: distribution);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final archive = archiveCall()!;
    expect(archive, isNot(contains('CODE_SIGNING_ALLOWED=NO')));
    expect(archive, isNot(contains('-allowProvisioning')));
    expect(archive, isNot(contains('OTHER_CODE_SIGN_FLAGS')));
    final export = exportCall()!;
    expect(export, contains('-archivePath build/ios/archive/Runner.xcarchive'));
    expect(export, contains('-exportPath build/ios/ipa'));
    expect(export, contains('-exportOptionsPlist ios/ExportOptions.plist'));
    expect(export, isNot(contains('-allowProvisioning')));
    expect(
      called()
          .where((l) => l.startsWith('codesign'))
          .map((l) => l.split('/').last),
      ['Runner.app', 'tunnel-ext.appex'],
    );
    expect(scans(), [
      'scan build/ios/archive/Runner.xcarchive',
      'scan build/ios/ipa/Fortiva.ipa',
    ]);
    expect(result.stdout, contains('build/ios/ipa/Fortiva.ipa'));
    expect(result.stdout, contains('Transporter'));
  });

  test('--ipa archives with manual signing in the Release settings of the '
      'app and the extension, then puts the project back', () {
    final result = build(['--ipa'], env: distribution);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final during = File('${calls.path}.pbxproj').readAsStringSync();
    for (final name in profiles.values) {
      expect(
        'PROVISIONING_PROFILE_SPECIFIER = "$name";'.allMatches(during),
        hasLength(1),
      );
    }
    expect('CODE_SIGN_STYLE = Manual;'.allMatches(during), hasLength(2));
    expect(
      '"CODE_SIGN_IDENTITY[sdk=iphoneos*]" = "${options['signingCertificate']}";'
          .allMatches(during),
      hasLength(2),
    );
    expect(
      'CODE_SIGN_STYLE = Automatic;'.allMatches(during).length,
      'CODE_SIGN_STYLE = Automatic;'.allMatches(project).length - 1,
    );
    expect(
      File(
        '${dir.path}/ios/Runner.xcodeproj/project.pbxproj',
      ).readAsStringSync(),
      project,
    );
  });

  test('--ipa puts the project back when the archive fails', () {
    write('bin/xcrun', '#!/usr/bin/env bash\nexit 65\n', executable: true);
    final result = build(['--ipa'], env: distribution);
    expect(result.exitCode, isNot(0));
    expect(
      File(
        '${dir.path}/ios/Runner.xcodeproj/project.pbxproj',
      ).readAsStringSync(),
      project,
    );
  });

  test('--allow-provisioning-updates reaches the archive and the export '
      'only', () {
    final result = build([
      '--ipa',
      '--allow-provisioning-updates',
    ], env: distribution);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(archiveCall(), contains(' -allowProvisioningUpdates '));
    expect(exportCall(), endsWith(' -allowProvisioningUpdates'));
    for (final line in called()) {
      expect(line, isNot(contains('-allowProvisioningDeviceRegistration')));
    }
  });

  test('no command uploads or names an upload tool', () {
    build(['--ipa', '--allow-provisioning-updates'], env: distribution);
    expect(exportCall(), isNotNull);
    for (final line in called()) {
      expect(line, isNot(matches(RegExp(r'altool|[Tt]ransporter|appstore'))));
      expect(line, isNot(contains('upload')));
    }
  });

  for (final args in [
    ['--archive'],
    ['--ipa'],
  ]) {
    test('${args.join(' ')} with another flutter stops before anything', () {
      // dart:io's TLS comes with Flutter, so a release built with an older
      // one would lose the post-quantum key exchange (tool/flutter_pin.sh).
      final result = build(
        args,
        env: {...distribution, 'FAKE_FLUTTER_VERSION': '3.38.7'},
      );
      expect(result.exitCode, 1);
      expect(
        result.stderr,
        contains(
          'flutter on PATH is 3.38.7; the app builds with $pinnedFlutter',
        ),
      );
      expect(called().where((l) => !l.startsWith('security')), isEmpty);
    });
  }

  test('a debug build may use another flutter', () {
    final result = build(['--debug'], env: {'FAKE_FLUTTER_VERSION': '3.38.7'});
    expect(result.stderr, isNot(contains('the app builds with')));
  });

  // A release is built with Xcode 27.1 or later, the iOS 27 SDK
  // (ios/xcode_pin.sh): never with whatever Xcode a Mac happens to have.
  for (final args in [
    ['--archive'],
    ['--ipa'],
    ['--no-codesign'],
  ]) {
    for (final xcode in ['26.6', '27.0', '27', '16.4']) {
      test('${args.join(' ')} with Xcode $xcode stops before anything', () {
        final result = build(
          args,
          env: {...distribution, 'FAKE_XCODE_VERSION': xcode},
        );
        expect(result.exitCode, 1);
        expect(
          result.stderr,
          contains(
            'the Xcode in use is $xcode; a release of the iOS app is built '
            'with Xcode $lowestXcode or later',
          ),
        );
        expect(called().where((l) => !l.startsWith('security')), isEmpty);
      });
    }
  }

  test('a release stops when the Xcode in use cannot be read', () {
    final result = build(
      ['--archive'],
      env: {...distribution, 'FAKE_XCODE_VERSION': 'none'},
    );
    expect(result.exitCode, 1);
    expect(result.stderr, contains('the Xcode in use cannot be read'));
    expect(called().where((l) => !l.startsWith('security')), isEmpty);
  });

  for (final xcode in ['27.1', '27.1.1', '27.2', '27.10', '28.0']) {
    test('a release is built with Xcode $xcode', () {
      final result = build(['--archive'], env: {'FAKE_XCODE_VERSION': xcode});
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(archiveCall(), isNotNull);
    });
  }

  test('a debug build may use an older Xcode', () {
    final result = build(['--debug'], env: {'FAKE_XCODE_VERSION': '26.6'});
    expect(result.stderr, isNot(contains('the Xcode in use')));
  });

  for (final (dtxcode, shown) in [
    ('2660', 'Xcode 2660'),
    ('2700', 'Xcode 2700'),
    ('none', 'Xcode unknown'),
  ]) {
    for (final mode in ['--archive', '--ipa']) {
      test('$mode refuses an archive built with $shown', () {
        // The archive says which Xcode made it, whatever the check before
        // the build read: an archive made with an older one has the older
        // SDK, and is not exported.
        final result = build(
          [mode],
          env: {...distribution, 'ARCHIVE_DTXCODE': dtxcode},
        );
        expect(result.exitCode, 1);
        expect(result.stderr, contains('was built with $shown (DTXcode)'));
        expect(
          result.stderr,
          contains('a release is built with Xcode $lowestXcode'),
        );
        expect(exportCall(), isNull);
        expect(scans(), isEmpty);
      });
    }
  }

  test('--ipa without a distribution identity stops before anything', () {
    final result = build(['--ipa']);
    expect(result.exitCode, 1);
    expect(result.stderr, contains('no Apple Distribution identity'));
    expect(result.stderr, contains('Nothing was built and nothing was sent'));
    expect(called(), ['security find-identity -v -p codesigning']);
  });

  for (final identity in [
    'Apple Distribution: Other (ZZZZZ99999)',
    'Apple Development: Example ($team)',
  ]) {
    test('the identity "$identity" does not count', () {
      final result = build(['--ipa'], env: {'FAKE_IDENTITY': identity});
      expect(result.exitCode, 1);
      expect(result.stderr, contains('no Apple Distribution identity'));
      expect(built(), isFalse);
    });
  }

  test('--allow-provisioning-updates does not stand in for the identity', () {
    final result = build(['--ipa', '--allow-provisioning-updates']);
    expect(result.exitCode, 1);
    expect(built(), isFalse);
  });

  group('--ipa stops before anything when a profile is', () {
    final (bundle, name) = (extBundle, profiles[extBundle]!);
    final cases = <String, void Function()>{
      'missing': () {},
      'expired': () => profile(
        'p1',
        name: name,
        bundle: bundle,
        expires: '2020-01-01T00:00:00Z',
      ),
      'for development': () =>
          profile('p1', name: name, bundle: bundle, development: true),
      'of another team': () =>
          profile('p1', name: name, bundle: bundle, ofTeam: 'ZZZZZ99999'),
      'for another bundle ID': () =>
          profile('p1', name: name, bundle: appBundle),
    };
    cases.forEach((what, install) {
      test(what, () {
        File(
          '${dir.path}/home/Library/MobileDevice/Provisioning Profiles/p1.mobileprovision',
        ).deleteSync();
        install();
        final result = build(['--ipa'], env: distribution);
        expect(result.exitCode, 1);
        expect(result.stderr, contains('no App Store profile named "$name"'));
        expect(result.stderr, contains('nothing was sent'));
        expect(built(), isFalse);
      });
    });
  });

  test('--ipa refuses an IPA without an entitlement its target asks for', () {
    final result = build(
      ['--ipa'],
      env: {
        ...distribution,
        'FAKE_DROP': 'com.apple.security.application-groups',
      },
    );
    expect(result.exitCode, 1);
    expect(result.stderr, contains('lacks entitlements'));
    expect(result.stderr, contains('com.apple.security.application-groups'));
    expect(scans(), ['scan build/ios/archive/Runner.xcarchive']);
  });

  test('--ipa refuses an IPA signed for another team', () {
    final result = build(
      ['--ipa'],
      env: {...distribution, 'SIGNED_TEAM': 'ZZZZZ99999'},
    );
    expect(result.exitCode, 1);
    expect(result.stderr, contains('is not signed for team'));
  });

  test('--ipa refuses an IPA signed with another app group', () {
    final result = build(
      ['--ipa'],
      env: {...distribution, 'SIGNED_GROUP': 'group.example.other'},
    );
    expect(result.exitCode, 1);
    expect(
      result.stderr,
      contains('com.apple.security.application-groups $appGroup'),
    );
  });

  group('FORTIVA_SIGNING_KEYCHAIN', () {
    String keychain() => '${dir.path}/signing.keychain-db';

    test('is searched for the identity and given to codesign', () {
      File(keychain()).writeAsStringSync('');
      final result = build(
        ['--ipa'],
        env: {
          ...distribution,
          'FORTIVA_SIGNING_KEYCHAIN': keychain(),
          'FAKE_KEYCHAINS': keychain(),
        },
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(
        called(),
        contains('security find-identity -v -p codesigning ${keychain()}'),
      );
      expect(
        archiveCall(),
        contains('OTHER_CODE_SIGN_FLAGS=--keychain ${keychain()}'),
      );
    });

    test('must be in the keychain search list', () {
      File(keychain()).writeAsStringSync('');
      final result = build(
        ['--ipa'],
        env: {...distribution, 'FORTIVA_SIGNING_KEYCHAIN': keychain()},
      );
      expect(result.exitCode, 1);
      expect(result.stderr, contains('search list'));
      expect(built(), isFalse);
    });

    test('must be a full path to a file', () {
      for (final path in ['signing.keychain-db', '/nowhere/x.keychain-db']) {
        final result = build(
          ['--ipa'],
          env: {
            ...distribution,
            'FORTIVA_SIGNING_KEYCHAIN': path,
            'FAKE_KEYCHAINS': path,
          },
        );
        expect(result.exitCode, 1, reason: path);
        expect(result.stderr, contains('full path'));
      }
      expect(built(), isFalse);
    });
  });

  for (final mode in ['--archive', '--ipa']) {
    test('$mode is refused while the licence hold applies', () {
      write('LICENSING.md', licensing(granted: false));
      final result = build([mode], env: distribution);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('licence hold'));
      expect(called(), isEmpty);
    });

    test('$mode refuses an archive without pubspec.yaml\'s version', () {
      final result = build(
        [mode],
        env: {...distribution, 'ARCHIVE_VERSION': '1.2.3 46'},
      );
      expect(result.exitCode, 1);
      expect(result.stderr, contains('pubspec.yaml 1.2.3 (45)'));
      expect(scans(), isEmpty);
      expect(exportCall(), isNull);
    });
  }

  for (final (key, from, to) in [
    ('destination', 'export', 'upload'),
    ('signingStyle', 'manual', 'automatic'),
    ('method', 'app-store-connect', 'release-testing'),
  ]) {
    test('--ipa refuses export options with $key $to', () {
      final plist = File('${dir.path}/ios/ExportOptions.plist');
      final text = plist.readAsStringSync();
      final pattern = '<key>$key</key>\n\t<string>$from</string>';
      expect(text, contains(pattern));
      plist.writeAsStringSync(
        text.replaceFirst(pattern, '<key>$key</key>\n\t<string>$to</string>'),
      );
      final result = build(['--ipa'], env: distribution);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('$key must be $from'));
      expect(called(), isEmpty);
    });
  }

  test('ios/ExportOptions.plist exports for App Store Connect with manual '
      'signing, never uploads', () {
    expect(options, {
      'destination': 'export',
      'manageAppVersionAndBuildNumber': false,
      'method': 'app-store-connect',
      'provisioningProfiles': profiles,
      'signingCertificate': 'Apple Distribution',
      'signingStyle': 'manual',
      'teamID': team,
      'uploadSymbols': true,
    });
    expect(team, matches(RegExp(r'^[A-Z0-9]{10}$')));
    expect(profiles, hasLength(2));
    expect(extBundle, '$appBundle.tunnel-ext');
  });
}
