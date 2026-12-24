import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../core/desktop_core.dart';
import '../core/update_check.dart';
import '../data/models/connection_info.dart';
import 'desktop_window.dart';
import 'tunnel_pipe.dart';

/// Automatic updates on Windows and macOS: the app downloads the new
/// version itself, checks it, and installs it, with nobody clicking
/// anything (README, "Automatic updates on Windows and macOS").
///
/// - An update the backend offers ([UpdateNeed.optional]) is downloaded in
///   the background as soon as it is offered, and installed once the
///   tunnel is down: at once when it is, or when the person disconnects.
///   A tunnel that is up is never taken down for it (decided 2026-12-09).
/// - A required update ([UpdateNeed.required]) is installed as soon as it
///   is downloaded, from the dialog that cannot be closed.
///
/// How each platform installs:
///
/// - **Windows.** The installer needs an administrator, so the tunnel
///   service, which runs as SYSTEM, installs it. The app hands it the
///   downloaded file and its signed manifest (the .sig file of the release
///   page) and closes. The service checks the signature with the key it
///   pins, that the version is newer, and the file, on a copy only
///   administrators can write; runs the installer silently; and the new
///   service opens the app again (windows/core/cmd/fortiva-core/
///   update_windows.go). The app checks the same before it asks.
/// - **macOS.** The disk image is opened read-only and the app in it must
///   be signed by Fortiva's Apple team ([macTeam]) for this app's bundle
///   id, pass Gatekeeper (notarized), and be the version offered. It is
///   copied next to the running app, checked again, and swapped in; the
///   app opens the new copy and quits. The tunnel daemon moves to the new
///   core once no tunnel is up (macos/README.md, "Updates"). This needs
///   the app's folder to be writable by the person, as it is when they
///   dragged it to Applications themselves; when it is not, the update
///   dialog sends them to the website as before.
///
/// Anything that fails leaves the app as it was and returns false; the
/// caller then shows the update dialog with its link, as before this
/// existed.
class DesktopUpdate extends ChangeNotifier {
  DesktopUpdate({
    required this.platform,
    DesktopUpdateIo? io,
    @visibleForTesting Map<int, String>? keys,
  }) : io = io ?? DesktopUpdateIo(platform),
       _keys = keys ?? DesktopUpdate.keys;

  /// The updater for the platform the app runs on, or null where there is
  /// none (phones, TVs, tests).
  static DesktopUpdate? get forThisPlatform {
    if (_instance != null) return _instance;
    final platform = Platform.isWindows
        ? windows
        : DesktopCore.isMacOS
        ? macos
        : null;
    if (platform == null || kIsWeb) return null;
    return _instance = DesktopUpdate(platform: platform);
  }

  static DesktopUpdate? _instance;

  static const windows = 'windows';
  static const macos = 'macos';

  /// The public keys that sign an update, by id, as
  /// windows/core/internal/update/keys.go pins them. Change both together.
  static const keys = <int, String>{
    1: 'ilnwyco4tWzjDPxIsNnrcmESqzJRfQRtezSLtMvNLYs=',
  };

  /// The Apple team that signs the Mac app (macos/build.sh, TEAM).
  static const macTeam = '4KWYXWA46X';

  /// The Mac app's bundle id (macos/Runner/Configs/AppInfo.xcconfig).
  static const macBundleId = 'com.vpn.fortivavpn';

  /// The website, where the newest file of each platform is, and the
  /// public copy's release pages, which
  /// hold every release's files and the .sig of each Windows installer.
  static const site = 'https://fortivavpn.com';
  static const releases = 'https://github.com/SynAdam/fortivavpn/releases';

  final String platform;
  final DesktopUpdateIo io;
  final Map<int, String> _keys;

  DesktopUpdateStep _step = DesktopUpdateStep.idle;
  DesktopUpdateStep get step => _step;

  /// The version being downloaded or ready, or null.
  String? get version => _version;
  String? _version;

  /// How much of the file is here, 0 to 1, or null when the size is not
  /// known.
  double? get progress => _progress;
  double? _progress;

  Future<_Ready?>? _preparing;
  _Ready? _ready;
  VoidCallback? _waitingOn;

  /// The file's name for [version], as the release page and the website
  /// name it.
  static String fileName(String platform, String version) =>
      'FortivaVPN-$version${platform == windows ? '-windows-setup.exe' : '-macos.dmg'}';

  /// Where the file of [version] is downloaded from, in order: the website,
  /// then the release page.
  static List<Uri> fileSources(String platform, String version) {
    final name = fileName(platform, version);
    return [
      Uri.parse('$site/$platform/$name'),
      Uri.parse('$releases/download/v$version/$name'),
    ];
  }

  /// Where the .sig of the Windows installer of [version] is.
  static List<Uri> signatureSources(String version) {
    final name = fileName(windows, version);
    return [Uri.parse('$releases/download/v$version/$name.sig')];
  }

  /// Download and check [version]. True once it is ready to install. A
  /// second call for the same version while the first runs waits for it.
  Future<bool> prepare(String version, {required String? current}) async {
    final newer = UpdateCheck.compare(version, current);
    if (newer == null || newer <= 0) return false;
    if (_ready?.version == version) return true;
    if (_version != version) {
      _preparing = null;
      _ready = null;
    }
    _version = version;
    final preparing = _preparing ??= _prepare(version);
    final ready = await preparing;
    if (!identical(preparing, _preparing)) return false;
    _ready = ready;
    _set(ready == null ? DesktopUpdateStep.failed : DesktopUpdateStep.ready);
    if (ready == null) _preparing = null;
    return ready != null;
  }

  Future<_Ready?> _prepare(String version) async {
    _progress = null;
    _set(DesktopUpdateStep.downloading);
    try {
      final file = await io.download(
        fileSources(platform, version),
        fileName(platform, version),
        (got, total) {
          _progress = total == null || total <= 0 ? null : got / total;
          notifyListeners();
        },
      );
      if (platform == windows) {
        final text = await io.fetchText(signatureSources(version));
        final manifest = UpdateManifest.parse(text);
        if (manifest == null) throw StateError('the manifest is not JSON');
        final problem = await manifest.check(
          platform: windows,
          version: version,
          keys: _keys,
        );
        if (problem != null) throw StateError(problem);
        if (!await manifest.matches(file)) {
          throw StateError('the file is not the one the manifest signs');
        }
        return _Ready(version, file, manifest);
      }
      return _Ready(version, file, null);
    } catch (e) {
      debugPrint('DesktopUpdate: could not get $version: $e');
      return null;
    }
  }

  /// Install what [prepare] got, at once. True once the installer has
  /// taken over; the app then closes, and opens again in the new version.
  /// False when it could not, with the app as it was.
  Future<bool> install() async {
    final ready = _ready;
    if (ready == null || _step == DesktopUpdateStep.installing) return false;
    _set(DesktopUpdateStep.installing);
    try {
      if (platform == windows) {
        await io.askService(ready.manifest!.json, ready.file.path);
      } else {
        await io.replaceMacApp(ready.file, ready.version);
      }
      await io.quit();
      return true;
    } catch (e) {
      debugPrint('DesktopUpdate: could not install ${ready.version}: $e');
      _set(DesktopUpdateStep.failed);
      // A failed install is tried again only from a fresh download.
      _ready = null;
      _preparing = null;
      return false;
    }
  }

  /// Whether [version] is being downloaded, is ready, or is installing, so
  /// a second offer of it starts nothing.
  bool busyWith(String version) =>
      _version == version &&
      (_preparing != null ||
          _ready != null ||
          _step == DesktopUpdateStep.installing);

  /// Install once [status] says the tunnel is down: at once when it is,
  /// otherwise the first time [changes] fires with it down. [installing]
  /// runs just before, to say so on screen. Returns whether it installed.
  Future<bool> installWhenIdle(
    Listenable changes,
    VpnStatus Function() status, {
    VoidCallback? installing,
  }) {
    final done = Completer<bool>();
    Future<void> go() async {
      installing?.call();
      done.complete(await install());
    }

    if (_idle(status())) {
      unawaited(go());
      return done.future;
    }
    if (_waitingOn != null) {
      // Already waiting: the earlier wait installs.
      return Future.value(false);
    }
    void listener() {
      if (!_idle(status())) return;
      changes.removeListener(listener);
      _waitingOn = null;
      unawaited(go());
    }

    _waitingOn = listener;
    changes.addListener(listener);
    return done.future;
  }

  static bool _idle(VpnStatus status) =>
      status == VpnStatus.disconnected || status == VpnStatus.error;

  void _set(DesktopUpdateStep step) {
    _step = step;
    notifyListeners();
  }

  /// Forget the one updater, for tests.
  @visibleForTesting
  static set instanceForTest(DesktopUpdate? value) => _instance = value;
}

enum DesktopUpdateStep { idle, downloading, ready, installing, failed }

class _Ready {
  _Ready(this.version, this.file, this.manifest);

  final String version;
  final File file;
  final UpdateManifest? manifest;
}

/// A Windows update's manifest: the .sig file next to the installer on the
/// release page (windows/core/internal/update). Its signature covers
/// [message], which must stay the same as the Go code's Message.
class UpdateManifest {
  UpdateManifest._(this.json);

  static const context = 'fortiva-update/1';
  static const maxSize = 150 << 20;

  final Map<String, Object?> json;

  static UpdateManifest? parse(String text) {
    try {
      final decoded = jsonDecode(text);
      return decoded is Map<String, Object?> ? UpdateManifest._(decoded) : null;
    } on FormatException {
      return null;
    }
  }

  int? get format => _int('format');
  String? get platform => _string('platform');
  String? get version => _string('version');
  String? get file => _string('file');
  int? get size => _int('size');
  String? get sha256 => _string('sha256');
  int? get key => _int('key');
  String? get signature => _string('ed25519');

  String? _string(String name) {
    final v = json[name];
    return v is String ? v : null;
  }

  int? _int(String name) {
    final v = json[name];
    return v is int ? v : null;
  }

  /// What the signature covers, as windows/core/internal/update Message.
  List<int> get message => utf8.encode(
    '$context\n$platform\n$version\n$file\n$size\n$sha256\n$key\n',
  );

  /// Why this is not a signed manifest of [platform] [version], or null
  /// when it is. [keys] are the pinned keys, by id.
  Future<String?> check({
    required String platform,
    required String version,
    Map<int, String> keys = DesktopUpdate.keys,
  }) async {
    if (format != 1) return 'manifest format $format';
    if (this.platform != platform) return 'the update is for ${this.platform}';
    if (this.version != version) return 'the update is ${this.version}';
    if (file != DesktopUpdate.fileName(platform, version)) {
      return 'the file is $file';
    }
    final size = this.size;
    if (size == null || size <= 0 || size > maxSize) return 'size $size';
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256 ?? '')) {
      return 'the digest cannot be read';
    }
    final publicKey = keys[key];
    if (publicKey == null) return 'no key $key';
    final List<int> sig;
    try {
      sig = base64.decode(signature ?? '');
    } on FormatException {
      return 'the signature cannot be read';
    }
    if (sig.length != 64) return 'the signature cannot be read';
    final signed = await Ed25519().verify(
      message,
      signature: Signature(
        sig,
        publicKey: SimplePublicKey(
          base64.decode(publicKey),
          type: KeyPairType.ed25519,
        ),
      ),
    );
    return signed ? null : 'the signature does not match';
  }

  /// Whether [file] has this manifest's size and digest.
  Future<bool> matches(File file) async {
    if (await file.length() != size) return false;
    final digest = await crypto.sha256.bind(file.openRead()).first;
    return digest.toString() == sha256;
  }
}

/// What the updater does outside the app: downloads, the tunnel service,
/// the Mac's tools, and quitting. Tests replace it.
class DesktopUpdateIo {
  DesktopUpdateIo(this.platform);

  final String platform;

  /// How long one source may take. The installer is about 35 MB and the
  /// disk image about 65 MB; a slow line in Iran moves 1 to 2 Mbit/s.
  static const fileTimeout = Duration(minutes: 20);
  static const textTimeout = Duration(seconds: 30);

  Future<Directory> _dir() async {
    final dir = Directory(
      '${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}updates',
    );
    await dir.create(recursive: true);
    return dir;
  }

  /// Download the first of [sources] that answers into the updates folder
  /// as [name], and return it. A file that is there whole already, from an
  /// earlier run, is returned as it is; the caller checks it either way.
  Future<File> download(
    List<Uri> sources,
    String name,
    void Function(int got, int? total) progress,
  ) async {
    final dir = await _dir();
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    // Another version's files are of no use any more.
    await for (final entry in dir.list()) {
      if (entry is File &&
          !entry.path.endsWith(name) &&
          !entry.path.endsWith('$name.part')) {
        try {
          await entry.delete();
        } catch (_) {}
      }
    }
    if (await file.exists()) return file;
    final part = File('${file.path}.part');
    Object? last;
    for (final source in sources) {
      try {
        await _fetchTo(source, part, progress).timeout(fileTimeout);
        return await part.rename(file.path);
      } catch (e) {
        last = e;
        debugPrint('DesktopUpdate: $source: $e');
      }
    }
    throw StateError('no source gave the file: $last');
  }

  Future<void> _fetchTo(
    Uri source,
    File to,
    void Function(int got, int? total) progress,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(source);
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        throw HttpException('HTTP ${response.statusCode}', uri: source);
      }
      final total = response.contentLength > 0 ? response.contentLength : null;
      if (total != null && total > UpdateManifest.maxSize) {
        throw HttpException('$total bytes is too large', uri: source);
      }
      final sink = to.openWrite();
      var got = 0;
      try {
        await for (final chunk in response) {
          got += chunk.length;
          if (got > UpdateManifest.maxSize) {
            throw HttpException('too large', uri: source);
          }
          sink.add(chunk);
          progress(got, total);
        }
      } finally {
        await sink.close();
      }
      if (total != null && got != total) {
        throw HttpException('$got of $total bytes', uri: source);
      }
    } finally {
      client.close(force: true);
    }
  }

  /// The first of [sources] that answers, as text.
  Future<String> fetchText(List<Uri> sources) async {
    Object? last;
    for (final source in sources) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 20);
      try {
        final request = await client.getUrl(source);
        final response = await request.close().timeout(textTimeout);
        if (response.statusCode != HttpStatus.ok) {
          await response.drain<void>();
          throw HttpException('HTTP ${response.statusCode}', uri: source);
        }
        final bytes = await response
            .fold<List<int>>([], (all, chunk) {
              if (all.length + chunk.length > 64 << 10) {
                throw HttpException('too large', uri: source);
              }
              return all..addAll(chunk);
            })
            .timeout(textTimeout);
        return utf8.decode(bytes);
      } catch (e) {
        last = e;
      } finally {
        client.close(force: true);
      }
    }
    throw StateError('no source gave the text: $last');
  }

  /// Windows: hand the installer to the tunnel service, which checks it and
  /// runs it once this app has closed.
  Future<void> askService(Map<String, Object?> manifest, String path) async {
    await TunnelClient(const NamedPipe()).call(
      'update',
      params: {'manifest': manifest, 'path': path, 'pid': pid},
      timeout: const Duration(seconds: 60),
    );
  }

  /// macOS: check the app in [dmg] and swap it in for the running one, then
  /// arrange for the new one to open once this one has quit.
  Future<void> replaceMacApp(File dmg, String version) async {
    final bundle = macBundleOf(Platform.resolvedExecutable);
    if (bundle == null) throw StateError('not running from an app bundle');
    final parent = Directory(bundle).parent.path;
    if (!await _writable(parent) || !await _writable(bundle)) {
      throw StateError('$parent is not writable by this user');
    }
    final mount = await Directory.systemTemp.createTemp('fortiva-update');
    var attached = false;
    final staged = '$parent/.Fortiva VPN.app.update-$pid';
    final old = '$parent/.Fortiva VPN.app.old-$pid';
    try {
      await _run('/usr/bin/hdiutil', [
        'attach',
        '-nobrowse',
        '-readonly',
        '-noautoopen',
        '-mountpoint',
        mount.path,
        dmg.path,
      ]);
      attached = true;
      final inImage = '${mount.path}/Fortiva VPN.app';
      await _checkMacApp(inImage, version);
      await _run('/bin/rm', ['-rf', staged]);
      await _run('/usr/bin/ditto', [inImage, staged]);
      await _checkMacApp(staged, version);
      await Directory(bundle).rename(old);
      try {
        await Directory(staged).rename(bundle);
      } catch (_) {
        await Directory(old).rename(bundle);
        rethrow;
      }
    } catch (_) {
      await Process.run('/bin/rm', ['-rf', staged]);
      rethrow;
    } finally {
      if (attached) {
        await Process.run('/usr/bin/hdiutil', ['detach', '-force', mount.path]);
      }
      try {
        await mount.delete();
      } catch (_) {}
    }
    // Open the new copy once this process has ended, and remove the old.
    await Process.start('/bin/sh', [
      '-c',
      r'while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; '
          r'/usr/bin/open "$2"; /bin/rm -rf "$3"',
      'fortiva-update',
      '$pid',
      bundle,
      old,
    ], mode: ProcessStartMode.detached);
  }

  /// Why the app at [app] is not Fortiva [version] as Fortiva's team
  /// signed it, thrown; nothing when it is.
  Future<void> _checkMacApp(String app, String version) async {
    await _run('/usr/bin/codesign', ['--verify', '--deep', '--strict', app]);
    final shown = await Process.run('/usr/bin/codesign', [
      '--display',
      '--verbose=2',
      app,
    ]);
    final problem = macSignatureProblem('${shown.stdout}\n${shown.stderr}');
    if (problem != null) throw StateError(problem);
    await _run('/usr/sbin/spctl', ['--assess', '--type', 'execute', app]);
    final plist = await _run('/usr/bin/plutil', [
      '-extract',
      'CFBundleShortVersionString',
      'raw',
      '-o',
      '-',
      '$app/Contents/Info.plist',
    ]);
    if (plist.trim() != version) {
      throw StateError('the app in the image is ${plist.trim()}');
    }
  }

  static Future<bool> _writable(String path) async {
    final result = await Process.run('/bin/test', ['-w', path]);
    return result.exitCode == 0;
  }

  static Future<String> _run(String program, List<String> args) async {
    final result = await Process.run(program, args);
    if (result.exitCode != 0) {
      throw ProcessException(
        program,
        args,
        '${result.stderr}'.trim(),
        result.exitCode,
      );
    }
    return '${result.stdout}';
  }

  /// End the app, so the installer can replace it.
  Future<void> quit() async {
    // The tray icon goes first: an app that ends this way leaves it in the
    // notification area until the pointer passes over it.
    await DesktopWindow.instance.removeTray();
    // A moment for the "updating" line to be seen and for logs to flush.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    exit(0);
  }
}

/// The app bundle that holds [executable], such as "/Applications/Fortiva
/// VPN.app" for its Contents/MacOS/Fortiva VPN, or null.
String? macBundleOf(String executable) {
  final marker = '.app/Contents/MacOS/';
  final at = executable.lastIndexOf(marker);
  if (at < 0) return null;
  return executable.substring(0, at + '.app'.length);
}

/// Why `codesign --display --verbose=2` output [shown] is not of Fortiva's
/// Mac app as Fortiva's team signed it with Developer ID, or null when it
/// is.
String? macSignatureProblem(String shown) {
  String? field(String name) {
    final m = RegExp('^$name=(.*)\$', multiLine: true).firstMatch(shown);
    return m?.group(1)?.trim();
  }

  if (field('Identifier') != DesktopUpdate.macBundleId) {
    return 'the app is ${field('Identifier')}';
  }
  if (field('TeamIdentifier') != DesktopUpdate.macTeam) {
    return 'the app is signed by team ${field('TeamIdentifier')}';
  }
  final authority = field('Authority') ?? '';
  if (!authority.startsWith('Developer ID Application:')) {
    return 'the app is signed with $authority';
  }
  return null;
}
