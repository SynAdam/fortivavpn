import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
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

    // On the direct route, a lost transfer counts wherever it falls.
    test('on the direct route, a first transfer with no answer still counts '
        'as lost', () {
      for (final rows in [
        [lost(), arrived(), arrived()],
        [lost(), arrived(), arrived(), arrived(), arrived()],
      ]) {
        expect(SizeCut.readingsShowCut(rows), isTrue);
        expect(SizeCut.readingsShowCut(rows, route: SizeCut.direct), isTrue);
      }
    });
  });

  // A relay's rows are read in the order they were made. The probe starts
  // each route on a new connection, so a transfer counts as lost only once
  // an earlier one on that route came back whole.
  group('what the readings of a relay say', () {
    const relay = 'relay:203.0.113.5';

    bool cut(List<Map<String, dynamic>> rows) =>
        SizeCut.readingsShowCut(rows, route: relay);

    test('a relay whose only failure is its first transfer is not cut', () {
      expect(cut([lost(), arrived(), arrived()]), isFalse);
      expect(
        cut([lost(), arrived(), arrived(), arrived(), arrived()]),
        isFalse,
      );
    });

    test('a transfer with no answer after one that arrived is the cut', () {
      expect(cut([arrived(), lost(), arrived()]), isTrue);
      expect(cut([lost(), arrived(), lost()]), isTrue);
    });

    // The pattern a kept connection to a relay shows when it is cut: the
    // downloads came back whole and the small upload after them got no
    // answer.
    test('an upload with no answer after the downloads arrived is the cut', () {
      expect(cut([arrived(), arrived(), arrived(), lost(), arrived()]), isTrue);
      expect(cut([arrived(), arrived(), arrived(), lost(), lost()]), isTrue);
    });

    test('every transfer arriving, or none, is no cut', () {
      expect(cut([arrived(), arrived()]), isFalse);
      expect(cut([lost(), lost()]), isFalse);
      expect(cut(const []), isFalse);
    });

    test('only a transfer with no answer in time counts as lost', () {
      for (final error in ['status 429', 'status 502', 'reset', 'tls']) {
        expect(cut([arrived(), failed(error)]), isFalse, reason: error);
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

  // A kept connection to one relay can stop answering after a few calls on
  // a network whose direct route shows nothing. Each relay's own finding is
  // kept apart, for that relay on that network.
  group('what is kept for each relay on each network', () {
    final now = DateTime.utc(2026, 12, 14, 6);
    const relay = 'relay:203.0.113.5';
    const other = 'relay:198.51.100.7';

    setUp(() => SharedPreferences.setMockInitialValues({}));

    test(
      'a relay found cut is cut on that network, and nowhere else',
      () async {
        await SizeCut.note('mobile:Carrier', route: relay, cut: true, now: now);
        expect(await SizeCut.relaysOn('mobile:Carrier', now: now), {relay});
        expect(
          await SizeCut.on('mobile:Carrier', route: relay, now: now),
          isTrue,
        );
        expect(
          await SizeCut.on('mobile:Carrier', route: other, now: now),
          isFalse,
        );
        expect(await SizeCut.relaysOn('wifi', now: now), isEmpty);
        // The direct route of that network is not cut by it.
        expect(await SizeCut.on('mobile:Carrier', now: now), isFalse);
        expect(await SizeCut.any(now: now), isTrue);
      },
    );

    test('every relay found cut on a network is cut there', () async {
      const third = 'relay:192.0.2.9';
      await SizeCut.note('mobile:Carrier', route: relay, cut: true, now: now);
      await SizeCut.note('wifi', route: third, cut: true, now: now);
      await SizeCut.note('mobile:Carrier', route: other, cut: true, now: now);
      expect(await SizeCut.relaysOn('mobile:Carrier', now: now), {
        relay,
        other,
      });
      expect(await SizeCut.relaysOn('wifi', now: now), {third});
    });

    test('a relay found not cut is kept as nothing', () async {
      await SizeCut.note('mobile:Carrier', route: relay, cut: false, now: now);
      expect(await SizeCut.relaysOn('mobile:Carrier', now: now), isEmpty);
      expect(await SizeCut.any(now: now), isFalse);
    });

    // One reading that showed the cut by chance holds only until the
    // relay's next run on that network, at most the keep time.
    test('a later run on that relay that finds no cut clears it, and only '
        'it', () async {
      await SizeCut.note('mobile:Carrier', route: relay, cut: true, now: now);
      await SizeCut.note('mobile:Carrier', route: other, cut: true, now: now);
      await SizeCut.note('mobile:Carrier', route: relay, cut: false, now: now);
      expect(await SizeCut.relaysOn('mobile:Carrier', now: now), {other});
    });

    test('a relay finding older than the keep time no longer counts', () async {
      await SizeCut.note('mobile:Carrier', route: relay, cut: true, now: now);
      final sooner = now.add(SizeCut.keepFor - const Duration(minutes: 1));
      expect(await SizeCut.relaysOn('mobile:Carrier', now: sooner), {relay});
      final later = now.add(SizeCut.keepFor + const Duration(minutes: 1));
      expect(await SizeCut.relaysOn('mobile:Carrier', now: later), isEmpty);
      expect(
        await SizeCut.on('mobile:Carrier', route: relay, now: later),
        isFalse,
      );
      expect(await SizeCut.any(now: later), isFalse);
    });

    test('the direct route and a relay do not clear each other', () async {
      await SizeCut.note('wifi', cut: true, now: now);
      await SizeCut.note('wifi', route: relay, cut: false, now: now);
      expect(await SizeCut.on('wifi', now: now), isTrue);

      await SizeCut.note('wifi', route: relay, cut: true, now: now);
      await SizeCut.note('wifi', cut: false, now: now);
      expect(await SizeCut.on('wifi', now: now), isFalse);
      expect(await SizeCut.relaysOn('wifi', now: now), {relay});
    });

    test('kept under its own key, relay then network', () async {
      await SizeCut.note('mobile:Carrier', route: relay, cut: true, now: now);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(SizeCut.relaysKey), [
        'relay:203.0.113.5|mobile:Carrier@2026-12-14T06:00:00.000Z',
      ]);
      expect(prefs.getStringList(SizeCut.prefsKey), isNull);
    });

    test('a route the size probe does not name is not kept', () async {
      for (final route in ['tunnel', 'relay:203.0.113.5|wifi', '']) {
        await SizeCut.note('wifi', route: route, cut: true, now: now);
        expect(await SizeCut.on('wifi', route: route, now: now), isFalse);
      }
      expect(await SizeCut.any(now: now), isFalse);
    });

    test('the relays list is bounded, oldest finding first out', () async {
      for (var i = 0; i <= SizeCut.maxNetworks; i++) {
        await SizeCut.note('wifi:$i', route: relay, cut: true, now: now);
      }
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getStringList(SizeCut.relaysKey),
        hasLength(SizeCut.maxNetworks),
      );
      expect(await SizeCut.relaysOn('wifi:0', now: now), isEmpty);
      expect(await SizeCut.relaysOn('wifi:${SizeCut.maxNetworks}', now: now), {
        relay,
      });
    });
  });

  // What ApiClient is told (ApiClient.freshConnections), as main.dart wires
  // it: the backend's switch, then the findings for the network the phone
  // is on.
  group('which calls go on a connection of their own', () {
    final now = DateTime.utc(2026, 12, 14, 6);
    const relay = 'relay:203.0.113.5';
    late List<String> reads;
    late String network;

    Future<String> readNetwork() async {
      reads.add(network);
      return network;
    }

    Future<FreshConnections> fresh({bool allowed = true}) =>
        SizeCut.freshConnections(
          allowed: allowed,
          network: readNetwork,
          now: now,
        );

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      reads = [];
      network = 'mobile:Carrier';
    });

    test('with nothing found anywhere, none, and no network is read', () async {
      final answer = await fresh();
      expect(answer.all, isFalse);
      expect(answer.relays, isEmpty);
      expect(reads, isEmpty);
    });

    test('where the direct route showed the cut, every call', () async {
      await SizeCut.note('mobile:Carrier', cut: true, now: now);
      final answer = await fresh();
      expect(answer.all, isTrue);
      expect(reads, ['mobile:Carrier']);
    });

    test('where only a relay showed it, only that relay', () async {
      await SizeCut.note('mobile:Carrier', route: relay, cut: true, now: now);
      final answer = await fresh();
      expect(answer.all, isFalse);
      expect(answer.relays, {relay});
    });

    test('where two relays showed it, both', () async {
      const other = 'relay:198.51.100.7';
      const third = 'relay:192.0.2.9';
      await SizeCut.note('mobile:Carrier', route: relay, cut: true, now: now);
      await SizeCut.note('wifi', route: third, cut: true, now: now);
      await SizeCut.note('mobile:Carrier', route: other, cut: true, now: now);
      final answer = await fresh();
      expect(answer.all, isFalse);
      expect(answer.relays, {relay, other});
    });

    test('on another network, none', () async {
      await SizeCut.note('mobile:Carrier', route: relay, cut: true, now: now);
      network = 'wifi';
      final answer = await fresh();
      expect(answer.all, isFalse);
      expect(answer.relays, isEmpty);
    });

    test('with the backend switch off, none, and no network is read', () async {
      await SizeCut.note('mobile:Carrier', cut: true, now: now);
      await SizeCut.note('mobile:Carrier', route: relay, cut: true, now: now);
      final answer = await fresh(allowed: false);
      expect(answer.all, isFalse);
      expect(answer.relays, isEmpty);
      expect(reads, isEmpty);
    });
  });
}
