import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/data/models/connection_info.dart';
import 'package:fortiva_vpn/services/desktop_update.dart';

/// The manifest the Go tests sign with their test key
/// (windows/core/internal/update, TestAppFixture), so the two sides agree
/// on what is signed.
const _fixtures = 'test/fixtures/desktop_update';

String _fixture(String name) => File('$_fixtures/$name').readAsStringSync();

Map<int, String> get _testKeys => {9: _fixture('public_key.txt').trim()};

UpdateManifest _manifest([Map<String, Object?> change = const {}]) {
  final json = jsonDecode(_fixture('manifest.json')) as Map<String, Object?>;
  return UpdateManifest.parse(jsonEncode({...json, ...change}))!;
}

/// Stands in for the network, the tunnel service and the Mac's tools.
class _FakeIo extends DesktopUpdateIo {
  _FakeIo(
    super.platform, {
    this.file,
    this.signature,
    this.failInstall = false,
  });

  final File? file;
  final String? signature;
  final bool failInstall;
  final installs = <String>[];
  var downloads = 0;
  var quits = 0;

  @override
  Future<File> download(
    List<Uri> sources,
    String name,
    void Function(int got, int? total) progress,
  ) async {
    downloads++;
    progress(6, 12);
    progress(12, 12);
    if (file == null) throw StateError('offline');
    return file!;
  }

  @override
  Future<String> fetchText(List<Uri> sources) async {
    if (signature == null) throw StateError('offline');
    return signature!;
  }

  @override
  Future<void> askService(Map<String, Object?> manifest, String path) async {
    if (failInstall) throw StateError('refused');
    installs.add('windows ${manifest['version']} $path');
  }

  @override
  Future<void> replaceMacApp(File dmg, String version) async {
    if (failInstall) throw StateError('refused');
    installs.add('macos $version ${dmg.path}');
  }

  @override
  Future<void> quit() async => quits++;
}

void main() {
  group('the manifest', () {
    test('the Go side signed it, and it checks here', () async {
      expect(
        await _manifest().check(
          platform: 'windows',
          version: '2.6.0',
          keys: _testKeys,
        ),
        isNull,
      );
      expect(
        await _manifest().matches(
          File('$_fixtures/FortivaVPN-2.6.0-windows-setup.exe'),
        ),
        isTrue,
      );
    });

    test('any changed field fails', () async {
      final changes = <Map<String, Object?>>[
        {'size': 13},
        {'sha256': '0' * 64},
        {'key': 1},
        {'format': 2},
        {'ed25519': 'AAAA${(_manifest().signature!).substring(4)}'},
      ];
      for (final change in changes) {
        expect(
          await _manifest(
            change,
          ).check(platform: 'windows', version: '2.6.0', keys: _testKeys),
          isNotNull,
          reason: '$change',
        );
      }
    });

    test('another version, platform or key is refused', () async {
      expect(
        await _manifest().check(
          platform: 'windows',
          version: '2.6.1',
          keys: _testKeys,
        ),
        isNotNull,
      );
      expect(
        await _manifest().check(
          platform: 'macos',
          version: '2.6.0',
          keys: _testKeys,
        ),
        isNotNull,
      );
      // The production key did not sign the test manifest.
      expect(
        await _manifest().check(platform: 'windows', version: '2.6.0'),
        isNotNull,
      );
    });

    test('a changed file does not match', () async {
      final dir = Directory.systemTemp.createTempSync('fortiva-update-test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final changed = File('${dir.path}/f')..writeAsStringSync('MZ installeR');
      expect(await _manifest().matches(changed), isFalse);
    });

    test('text that is not a manifest is none', () {
      expect(UpdateManifest.parse('not json'), isNull);
      expect(UpdateManifest.parse('[1]'), isNull);
    });

    test('the app pins the same key as the service', () {
      final go = File(
        'windows/core/internal/update/keys.go',
      ).readAsStringSync();
      for (final entry in DesktopUpdate.keys.entries) {
        expect(go, contains('${entry.key}: "${entry.value}"'));
      }
    });
  });

  group('where the files are', () {
    test('the website first, then the release page', () {
      expect(DesktopUpdate.fileSources('windows', '2.6.0'), [
        Uri.parse(
          'https://fortivavpn.com/windows/FortivaVPN-2.6.0-windows-setup.exe',
        ),
        Uri.parse(
          'https://github.com/SynAdam/fortivavpn/releases/download/v2.6.0/FortivaVPN-2.6.0-windows-setup.exe',
        ),
      ]);
      expect(
        DesktopUpdate.fileSources('macos', '2.6.0').first,
        Uri.parse('https://fortivavpn.com/macos/FortivaVPN-2.6.0-macos.dmg'),
      );
      expect(DesktopUpdate.signatureSources('2.6.0'), [
        Uri.parse(
          'https://github.com/SynAdam/fortivavpn/releases/download/v2.6.0/FortivaVPN-2.6.0-windows-setup.exe.sig',
        ),
      ]);
    });

    test('the app bundle of the running executable', () {
      expect(
        macBundleOf('/Applications/Fortiva VPN.app/Contents/MacOS/Fortiva VPN'),
        '/Applications/Fortiva VPN.app',
      );
      expect(macBundleOf('/usr/local/bin/fortiva'), isNull);
    });
  });

  group('the Mac app signature', () {
    const good = '''
Executable=/Volumes/Fortiva/Fortiva VPN.app/Contents/MacOS/Fortiva VPN
Identifier=com.vpn.fortivavpn
Format=app bundle with Mach-O universal (x86_64 arm64)
Authority=Developer ID Application: NimusAI (4KWYXWA46X)
Authority=Developer ID Certification Authority
Authority=Apple Root CA
TeamIdentifier=4KWYXWA46X
''';

    test('Fortiva by its team with Developer ID passes', () {
      expect(macSignatureProblem(good), isNull);
    });

    test('another team, app or certificate fails', () {
      expect(
        macSignatureProblem(
          good.replaceAll('TeamIdentifier=4KWYXWA46X', 'TeamIdentifier=ABC'),
        ),
        isNotNull,
      );
      expect(
        macSignatureProblem(
          good.replaceAll('com.vpn.fortivavpn', 'com.example.app'),
        ),
        isNotNull,
      );
      expect(
        macSignatureProblem(
          good.replaceAll(
            'Developer ID Application: NimusAI',
            'Apple Development: someone',
          ),
        ),
        isNotNull,
      );
      expect(macSignatureProblem(''), isNotNull);
    });
  });

  group('the updater', () {
    File installer() => File('$_fixtures/FortivaVPN-2.6.0-windows-setup.exe');

    test('Windows: downloads, checks the signature, and installs', () async {
      final io = _FakeIo(
        'windows',
        file: installer(),
        signature: _fixture('manifest.json'),
      );
      final updater = _TestKeysUpdate('windows', io);
      expect(await updater.prepare('2.6.0', current: '2.5.0'), isTrue);
      expect(updater.step, DesktopUpdateStep.ready);
      expect(updater.progress, 1.0);
      expect(await updater.install(), isTrue);
      expect(io.installs.single, startsWith('windows 2.6.0 '));
      expect(io.quits, 1);
    });

    test(
      'Windows: a file the manifest does not sign is not installed',
      () async {
        final dir = Directory.systemTemp.createTempSync('fortiva-update-test');
        addTearDown(() => dir.deleteSync(recursive: true));
        final changed = File('${dir.path}/FortivaVPN-2.6.0-windows-setup.exe')
          ..writeAsStringSync('MZ installeR');
        final io = _FakeIo(
          'windows',
          file: changed,
          signature: _fixture('manifest.json'),
        );
        final updater = _TestKeysUpdate('windows', io);
        expect(await updater.prepare('2.6.0', current: '2.5.0'), isFalse);
        expect(updater.step, DesktopUpdateStep.failed);
        expect(await updater.install(), isFalse);
        expect(io.installs, isEmpty);
      },
    );

    test('Windows: no signature, no update', () async {
      final io = _FakeIo('windows', file: installer());
      final updater = _TestKeysUpdate('windows', io);
      expect(await updater.prepare('2.6.0', current: '2.5.0'), isFalse);
    });

    test('nothing for a version that is not newer', () async {
      final io = _FakeIo(
        'windows',
        file: installer(),
        signature: _fixture('manifest.json'),
      );
      final updater = _TestKeysUpdate('windows', io);
      expect(await updater.prepare('2.6.0', current: '2.6.0'), isFalse);
      expect(await updater.prepare('2.6.0', current: null), isFalse);
      expect(io.downloads, 0);
    });

    test('macOS: downloads and hands the disk image over', () async {
      final io = _FakeIo('macos', file: installer());
      final updater = DesktopUpdate(platform: 'macos', io: io);
      expect(await updater.prepare('2.6.0', current: '2.5.0'), isTrue);
      expect(await updater.install(), isTrue);
      expect(io.installs.single, startsWith('macos 2.6.0 '));
    });

    test(
      'a failed install leaves the app and asks for a new download',
      () async {
        final io = _FakeIo('macos', file: installer(), failInstall: true);
        final updater = DesktopUpdate(platform: 'macos', io: io);
        expect(await updater.prepare('2.6.0', current: '2.5.0'), isTrue);
        expect(await updater.install(), isFalse);
        expect(io.quits, 0);
        expect(updater.busyWith('2.6.0'), isFalse);
      },
    );

    test('a second offer of the same version starts nothing', () async {
      final io = _FakeIo('macos', file: installer());
      final updater = DesktopUpdate(platform: 'macos', io: io);
      final first = updater.prepare('2.6.0', current: '2.5.0');
      expect(updater.busyWith('2.6.0'), isTrue);
      expect(await updater.prepare('2.6.0', current: '2.5.0'), isTrue);
      expect(await first, isTrue);
      expect(io.downloads, 1);
    });

    test('installs only once the tunnel is down', () async {
      final io = _FakeIo('macos', file: installer());
      final updater = DesktopUpdate(platform: 'macos', io: io);
      expect(await updater.prepare('2.6.0', current: '2.5.0'), isTrue);
      final status = ValueNotifier(VpnStatus.connected);
      var said = 0;
      final installed = updater.installWhenIdle(
        status,
        () => status.value,
        installing: () => said++,
      );
      await Future<void>.delayed(Duration.zero);
      expect(io.installs, isEmpty);
      status.value = VpnStatus.disconnecting;
      await Future<void>.delayed(Duration.zero);
      expect(io.installs, isEmpty);
      status.value = VpnStatus.disconnected;
      expect(await installed, isTrue);
      expect(io.installs, hasLength(1));
      expect(said, 1);
    });

    test('installs at once when the tunnel is already down', () async {
      final io = _FakeIo('macos', file: installer());
      final updater = DesktopUpdate(platform: 'macos', io: io);
      expect(await updater.prepare('2.6.0', current: '2.5.0'), isTrue);
      final status = ValueNotifier(VpnStatus.disconnected);
      expect(await updater.installWhenIdle(status, () => status.value), isTrue);
    });
  });
}

/// The updater with the test key in place of the production one.
class _TestKeysUpdate extends DesktopUpdate {
  _TestKeysUpdate(String platform, DesktopUpdateIo io)
    : super(platform: platform, io: io, keys: _testKeys);
}
