import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/api/api_client.dart';
import 'package:fortiva_vpn/api/config_service.dart';
import 'package:fortiva_vpn/api/event_gift_service.dart';
import 'package:fortiva_vpn/data/models/gift_event.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// An event's gift reaches the app in the answer for its servers
/// (`gift_event`, and the gift's part of the allowance in
/// `quota.event_gift_bytes`), and the tap goes to its own call. A missing
/// or malformed key never costs the rest of the answer.

Map<String, dynamic> _answer({Object? gift, Object? giftBytes}) => {
  'configs': ['vless://u@192.0.2.10:443?security=reality#DE'],
  'quota': {
    'unlimited': false,
    'limit_bytes': 6 << 30,
    'used_bytes': 1 << 30,
    'remaining_bytes': 5 << 30,
    'blocked': false,
    'event_gift_bytes': ?giftBytes,
  },
  'gift_event': ?gift,
};

const _gift = {
  'id': 7,
  'picture': 'tree',
  'ends_at': '2027-01-02T20:30:00Z',
  'bytes_per_day': 3221225472,
  'claimed': false,
  'text': {
    'language': 'fa',
    'title': 'هدیهٔ یلدا',
    'body': 'تا {date} هر روز {amount}',
    'button': 'بگیرید',
    'added': '',
  },
};

/// The card a device with Premium gets: Premium days, no data.
const _premiumGift = {
  'id': 7,
  'picture': 'tree',
  'ends_at': '2027-01-02T20:30:00Z',
  'bytes_per_day': 0,
  'premium_days': 7,
  'claimed': false,
};

void main() {
  group('the answer', () {
    test('reads the event, its picture, its end and its words', () {
      final a = DedicatedConfigs.fromJson(_answer(gift: _gift));
      final g = a.giftEvent!;
      expect(g.id, 7);
      expect(g.picture, GiftPicture.tree);
      expect(g.endsAt, DateTime.utc(2027, 1, 2, 20, 30));
      expect(g.endsAt.isUtc, isTrue);
      expect(g.bytesPerDay, 3 << 30);
      expect(g.claimed, isFalse);
      expect(g.text!.language, 'fa');
      expect(g.text!.title, 'هدیهٔ یلدا');
      expect(g.text!.added, '');
      expect(a.configs, hasLength(1));
    });

    test('a claimed event is marked so', () {
      final a = DedicatedConfigs.fromJson(
        _answer(gift: {..._gift, 'claimed': true}),
      );
      expect(a.giftEvent!.claimed, isTrue);
    });

    test('a card with Premium days and no data is read', () {
      final g = DedicatedConfigs.fromJson(
        _answer(gift: _premiumGift),
      ).giftEvent!;
      expect(g.premiumDays, 7);
      expect(g.givesPremium, isTrue);
      expect(g.bytesPerDay, 0);
      expect(g.endsAt, DateTime.utc(2027, 1, 2, 20, 30));
      expect(g.claimed, isFalse);
      expect(g.text, isNull);
      // Taken, it still says how many days it gave.
      expect(g.asClaimed.claimed, isTrue);
      expect(g.asClaimed.premiumDays, 7);
      final taken = DedicatedConfigs.fromJson(
        _answer(gift: {..._premiumGift, 'claimed': true}),
      ).giftEvent!;
      expect(taken.claimed, isTrue);
      expect(taken.givesPremium, isTrue);
      // The amount is not needed beside the days.
      final bare = DedicatedConfigs.fromJson(
        _answer(gift: Map.of(_premiumGift)..remove('bytes_per_day')),
      ).giftEvent!;
      expect(bare.premiumDays, 7);
      expect(bare.bytesPerDay, 0);
    });

    test('a card without Premium days is a gift of data, as before', () {
      for (final days in <Object?>[null, 0, -7, '7', 7.5, true]) {
        final g = DedicatedConfigs.fromJson(
          _answer(gift: {..._gift, 'premium_days': days}),
        ).giftEvent!;
        expect(g.givesPremium, isFalse, reason: '$days');
        expect(g.premiumDays, 0, reason: '$days');
        expect(g.bytesPerDay, 3 << 30, reason: '$days');
      }
    });

    test('no key, no event: the answer is as before', () {
      final a = DedicatedConfigs.fromJson(_answer());
      expect(a.giftEvent, isNull);
      expect(a.quota.eventGiftBytes, 0);
      expect(a.quota.hasEventGift, isFalse);
      expect(a.configs, hasLength(1));
    });

    test('a malformed event is none, and the rest of the answer stays', () {
      final odd = <Object>[
        'soon',
        3,
        true,
        const <Object>[],
        {..._gift, 'id': '7'},
        {..._gift, 'id': 0},
        {..._gift, 'bytes_per_day': 0},
        {..._gift, 'bytes_per_day': -5},
        {..._gift, 'bytes_per_day': '3 GB'},
        {..._gift, 'ends_at': 'tomorrow'},
        {..._gift, 'ends_at': 1798920000},
        Map.of(_gift)..remove('ends_at'),
        // Neither data nor Premium days.
        {..._premiumGift, 'premium_days': 0},
        {..._premiumGift, 'premium_days': -7},
        {..._premiumGift, 'premium_days': '7'},
        Map.of(_premiumGift)..remove('premium_days'),
        // Premium days are no way around the rest.
        {..._premiumGift, 'id': 0},
        {..._premiumGift, 'ends_at': 'tomorrow'},
      ];
      for (final value in odd) {
        final a = DedicatedConfigs.fromJson(_answer(gift: value));
        expect(a.giftEvent, isNull, reason: '$value');
        expect(a.configs, hasLength(1), reason: '$value');
        expect(a.quota.limitBytes, 6 << 30, reason: '$value');
      }
    });

    test('a picture this build does not know is drawn as the gift', () {
      for (final name in ['rocket', '', 7, null]) {
        final a = DedicatedConfigs.fromJson(
          _answer(gift: {..._gift, 'picture': name}),
        );
        expect(a.giftEvent!.picture, GiftPicture.gift, reason: '$name');
      }
    });

    test('words without a language are none, and the app uses its own', () {
      for (final text in [
        'hello',
        {'title': 'Hi'},
        {'language': '', 'title': 'Hi'},
        {'language': 3, 'title': 'Hi'},
      ]) {
        final a = DedicatedConfigs.fromJson(
          _answer(gift: {..._gift, 'text': text}),
        );
        expect(a.giftEvent, isNotNull, reason: '$text');
        expect(a.giftEvent!.text, isNull, reason: '$text');
      }
    });

    test('a part of the words that is not a string is empty', () {
      final a = DedicatedConfigs.fromJson(
        _answer(
          gift: {
            ..._gift,
            'text': {'language': 'en', 'title': 5, 'body': 'Body'},
          },
        ),
      );
      expect(a.giftEvent!.text!.title, '');
      expect(a.giftEvent!.text!.body, 'Body');
      expect(a.giftEvent!.text!.button, '');
    });

    test('reads the gift part of the allowance', () {
      final a = DedicatedConfigs.fromJson(_answer(giftBytes: 3 << 30));
      expect(a.quota.eventGiftBytes, 3 << 30);
      expect(a.quota.hasEventGift, isTrue);
      for (final odd in ['3', -1, 0, true]) {
        final b = DedicatedConfigs.fromJson(_answer(giftBytes: odd));
        expect(b.quota.eventGiftBytes, 0, reason: '$odd');
      }
    });

    test('an unlimited allowance has no gift part to show', () {
      final q = QuotaStatus.fromJson({
        'unlimited': true,
        'limit_bytes': 0,
        'used_bytes': 0,
        'remaining_bytes': 0,
        'blocked': false,
        'event_gift_bytes': 3 << 30,
      });
      expect(q.hasEventGift, isFalse);
    });
  });

  group('the call for the servers', () {
    late List<Map<String, dynamic>> bodies;

    ConfigService service({String? Function()? language}) {
      bodies = [];
      return ConfigService.forTest(
        deviceId: () => 'DEV-1',
        language: language,
        client: ApiClient.forTest(
          direct: MockClient((request) async {
            bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
            return http.Response(
              jsonEncode(_answer(gift: _gift)),
              200,
              headers: {'content-type': 'application/json'},
            );
          }),
        ),
      );
    }

    test('says this build shows gift cards, in the app\'s language', () async {
      final answer = await service(
        language: () => 'fa',
      ).getDedicatedConfigs('DEV-1');
      expect(bodies.single['event_gifts'], isTrue);
      expect(bodies.single['event_gifts_premium'], isTrue);
      expect(bodies.single['lang'], 'fa');
      expect(answer.giftEvent!.id, 7);
    });

    test('leaves the language out while the app has none', () async {
      await service().getDedicatedConfigs('DEV-1');
      expect(bodies.single['event_gifts'], isTrue);
      expect(bodies.single, isNot(contains('lang')));
      await service(language: () => '  ').getDedicatedConfigs('DEV-1');
      expect(bodies.single, isNot(contains('lang')));
    });
  });

  group('the claim', () {
    late List<http.Request> requests;

    EventGiftService answering(int status, Object? body) {
      requests = [];
      return EventGiftService(
        client: ApiClient.forTest(
          direct: MockClient((request) async {
            requests.add(request);
            return http.Response(
              jsonEncode(body),
              status,
              headers: {'content-type': 'application/json'},
            );
          }),
        ),
      );
    }

    test('names the event under the device\'s own path', () async {
      await answering(200, {'claimed': true}).claim('DEV-1', 7);
      expect(requests.single.method, 'POST');
      expect(
        requests.single.url.path,
        '/api/v1/devices/DEV-1/event-gift/claim',
      );
      expect(jsonDecode(requests.single.body), {'event_id': 7});
    });

    test('added: with the allowance the gift is in and its end', () async {
      final result = await answering(200, {
        'claimed': true,
        'event_id': 7,
        'bytes_per_day': 3 << 30,
        'until': '2027-01-02T20:30:00Z',
        'quota': {
          'unlimited': false,
          'limit_bytes': 6 << 30,
          'used_bytes': 0,
          'remaining_bytes': 6 << 30,
          'blocked': false,
          'event_gift_bytes': 3 << 30,
        },
      }).claim('DEV-1', 7);
      expect(result.outcome, GiftClaimOutcome.added);
      expect(result.quota!.eventGiftBytes, 3 << 30);
      expect(result.quota!.limitBytes, 6 << 30);
      expect(result.until, DateTime.utc(2027, 1, 2, 20, 30));
    });

    test('Premium days are claimed by name, and the answer says when '
        'Premium ends', () async {
      final result = await answering(200, {
        'claimed': true,
        'event_id': 7,
        'bytes_per_day': 0,
        'until': '2027-01-02T20:30:00Z',
        'premium_days': 7,
        'premium_until': '2027-02-14T09:00:00Z',
        'quota': {
          'unlimited': true,
          'limit_bytes': 0,
          'used_bytes': 0,
          'remaining_bytes': 0,
          'blocked': false,
        },
      }).claim('DEV-1', 7, premiumDays: true);
      expect(jsonDecode(requests.single.body), {
        'event_id': 7,
        'gift': 'premium_days',
      });
      expect(result.outcome, GiftClaimOutcome.added);
      expect(result.premiumUntil, DateTime.utc(2027, 2, 14, 9));

      // An answer without the end, or with one that cannot be read.
      for (final until in <Object?>[null, 'later', 7]) {
        final bare = await answering(200, {
          'claimed': true,
          'premium_until': until,
        }).claim('DEV-1', 7, premiumDays: true);
        expect(bare.outcome, GiftClaimOutcome.added, reason: '$until');
        expect(bare.premiumUntil, isNull, reason: '$until');
      }
    });

    test('every refusal the backend names', () async {
      final cases = <(int, Object?, GiftClaimOutcome)>[
        (
          409,
          {
            'detail': {
              'reason': 'already_claimed',
              'message': 'Already claimed',
              'until': '2027-01-02T20:30:00Z',
            },
          },
          GiftClaimOutcome.already,
        ),
        (
          422,
          {
            'detail': {'reason': 'ended', 'message': 'Ended'},
          },
          GiftClaimOutcome.ended,
        ),
        (
          422,
          {
            'detail': {'reason': 'not_eligible', 'message': 'No'},
          },
          GiftClaimOutcome.notEligible,
        ),
        (
          404,
          {
            'detail': {'reason': 'off', 'message': 'Off'},
          },
          GiftClaimOutcome.off,
        ),
        (404, {'detail': 'Device not found'}, GiftClaimOutcome.off),
        (409, {'detail': 'Conflict'}, GiftClaimOutcome.already),
        (
          422,
          {
            'detail': [
              {'msg': 'field required'},
            ],
          },
          GiftClaimOutcome.notEligible,
        ),
        (429, {'detail': 'Too many requests'}, GiftClaimOutcome.failed),
        (500, null, GiftClaimOutcome.failed),
        (503, 'busy', GiftClaimOutcome.failed),
        (200, {'claimed': false}, GiftClaimOutcome.failed),
        (200, 'yes', GiftClaimOutcome.failed),
      ];
      for (final (status, body, outcome) in cases) {
        final result = await answering(status, body).claim('DEV-1', 7);
        expect(result.outcome, outcome, reason: '$status $body');
      }
      final already = await answering(409, {
        'detail': {
          'reason': 'already_claimed',
          'until': '2027-01-02T20:30:00Z',
        },
      }).claim('DEV-1', 7);
      expect(already.until, DateTime.utc(2027, 1, 2, 20, 30));
    });

    test('no answer at all is a failure to try again, never a throw', () async {
      final service = EventGiftService(
        client: ApiClient.forTest(
          direct: MockClient((_) async => throw http.ClientException('down')),
          relays: () async => const [],
        ),
      );
      final result = await service.claim('DEV-1', 7);
      expect(result.outcome, GiftClaimOutcome.failed);
    });

    test('the seen report names the event', () async {
      await answering(200, {'accepted': true}).seen('DEV-1', 7);
      expect(requests.single.url.path, '/api/v1/devices/DEV-1/event-gift/seen');
      expect(jsonDecode(requests.single.body), {'event_id': 7});
    });

    test('the seen report of a card with Premium days says so', () async {
      await answering(200, {
        'accepted': true,
      }).seen('DEV-1', 7, premiumDays: true);
      expect(jsonDecode(requests.single.body), {
        'event_id': 7,
        'gift': 'premium_days',
      });
    });
  });
}
