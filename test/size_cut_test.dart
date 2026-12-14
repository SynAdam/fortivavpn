import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/size_cut.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Which networks freeze a connection to the backend once a few kilobytes
/// have crossed it, as the size probe found them, so ApiClient can give
/// each call a connection of its own there and nowhere else.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Rows as SizeProbeRunner writes them: no status, the failure named in
  // `error` the way DeliveryLog.errorClass names it.
  Map<String, dynamic> arrived() => {'ok': true, 'error': null};
  Map<String, dynamic> lost() => {'ok': false, 'error': 'timeout'};
  Map<String, dynamic> failed(String error) => {'ok': false, 'error': error};

  group('what the readings of one route say', () {
    test('a transfer that arrived and one that got no answer is the cut', () {
      expect(SizeCut.readingsShowCut([arrived(), lost(), arrived()]), isTrue);
    });

    test('every transfer arriving is no cut', () {
      expect(SizeCut.readingsShowCut([arrived(), arrived()]), isFalse);
    });

    // A route that carries nothing is down. A fresh connection would not
    // bring it back, and would only cost handshakes.
    test('nothing arriving at all is no cut', () {
      expect(SizeCut.readingsShowCut([lost(), lost()]), isFalse);
      expect(SizeCut.readingsShowCut(const []), isFalse);
    });

    // A rate limit or a deploy answered: the answer crossed the line.
    test('an answer other than the bytes is not a lost transfer', () {
      expect(
        SizeCut.readingsShowCut([arrived(), failed('status 429')]),
        isFalse,
      );
      expect(
        SizeCut.readingsShowCut([arrived(), failed('status 502')]),
        isFalse,
      );
    });

    // A frozen connection answers nothing. A refused, reset or unnamed
    // host, or a body cut short, is some other fault.
    test('only a transfer with no answer in time counts as lost', () {
      for (final error in [
        'dns',
        'refused',
        'reset',
        'tls',
        'received 0 of 3000',
      ]) {
        expect(
          SizeCut.readingsShowCut([arrived(), failed(error)]),
          isFalse,
          reason: error,
        );
      }
    });
  });

  group('what is kept for each network', () {
    final now = DateTime.utc(2026, 12, 14, 6);

    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('any is false until some network is found cut', () async {
      expect(await SizeCut.any(now: now), isFalse);
      await SizeCut.note('wifi', cut: false, now: now);
      expect(await SizeCut.any(now: now), isFalse);
      await SizeCut.note('mobile:Carrier', cut: true, now: now);
      expect(await SizeCut.any(now: now), isTrue);
      final later = now.add(SizeCut.keepFor + const Duration(minutes: 1));
      expect(await SizeCut.any(now: later), isFalse);
    });

    test('a network found cut is cut, and others are not', () async {
      await SizeCut.note('mobile:Carrier', cut: true, now: now);
      expect(await SizeCut.on('mobile:Carrier', now: now), isTrue);
      expect(await SizeCut.on('wifi', now: now), isFalse);
    });

    test('a later run that finds no cut clears the network', () async {
      await SizeCut.note('mobile:Carrier', cut: true, now: now);
      await SizeCut.note('mobile:Carrier', cut: false, now: now);
      expect(await SizeCut.on('mobile:Carrier', now: now), isFalse);
    });

    test('a finding older than the keep time no longer counts', () async {
      await SizeCut.note('mobile:Carrier', cut: true, now: now);
      final later = now.add(SizeCut.keepFor + const Duration(minutes: 1));
      expect(await SizeCut.on('mobile:Carrier', now: later), isFalse);
      final sooner = now.add(SizeCut.keepFor - const Duration(minutes: 1));
      expect(await SizeCut.on('mobile:Carrier', now: sooner), isTrue);
    });

    test('one finding is kept per network, the newest', () async {
      await SizeCut.note('mobile:Carrier', cut: true, now: now);
      await SizeCut.note(
        'mobile:Carrier',
        cut: true,
        now: now.add(const Duration(hours: 3)),
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(SizeCut.prefsKey), [
        'mobile:Carrier@2026-12-14T09:00:00.000Z',
      ]);
    });

    test('the list is bounded, oldest finding first out', () async {
      for (var i = 0; i <= SizeCut.maxNetworks; i++) {
        await SizeCut.note('wifi:$i', cut: true, now: now);
      }
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getStringList(SizeCut.prefsKey),
        hasLength(SizeCut.maxNetworks),
      );
      expect(await SizeCut.on('wifi:0', now: now), isFalse);
      expect(await SizeCut.on('wifi:${SizeCut.maxNetworks}', now: now), isTrue);
    });
  });
}
