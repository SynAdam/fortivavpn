import 'package:flutter_test/flutter_test.dart';
import 'package:fortiva_vpn/services/play_prices.dart';

/// The sums the Premium screen works out from Google Play's prices: the
/// price per month, the saving against the monthly plan and the plan with
/// the lowest price per month. Every one uses Play's micros and is written
/// the way Play wrote a price of the same currency.
void main() {
  group('the price per month', () {
    test('is rounded up to the cent, never down', () {
      // 19.99 / 12 = 1.6658...
      expect(playPricePerMonth(r'$19.99', 19990000, 12), r'$1.67');
      // 22.99 / 12 = 1.9158...
      expect(playPricePerMonth(r'$22.99', 22990000, 12), r'$1.92');
      // 14.99 / 6 = 2.4983...
      expect(playPricePerMonth(r'$14.99', 14990000, 6), r'$2.50');
      // An exact division stays exact.
      expect(playPricePerMonth(r'$12.00', 12000000, 12), r'$1.00');
      expect(playPricePerMonth(r'$7.98', 7980000, 3), r'$2.66');
    });

    test('keeps the currency\'s symbol, side and separators', () {
      expect(playPricePerMonth('22,99\u00A0€', 22990000, 12), '1,92\u00A0€');
      expect(playPricePerMonth('US\$149.99', 149990000, 12), r'US$12.50');
      expect(playPricePerMonth('CHF 1\'234.50', 1234500000, 12), 'CHF 102.88');
    });

    test('a currency with no decimals rounds up to a whole unit', () {
      // 2,000 / 3 = 666.66...
      expect(playPricePerMonth('¥2,000', 2000000000, 3), '¥667');
      expect(playPricePerMonth('Rp 150.000', 150000000000, 12), 'Rp 12.500');
      expect(playPricePerMonth('Rp 149.999', 149999000000, 12), 'Rp 12.500');
    });

    test('keeps the digits Play wrote', () {
      expect(playPricePerMonth('١٩٫٩٩ US\$', 19990000, 12), '١٫٦٧ US\$');
      expect(
        playPricePerMonth('۲۹٬۹۹۹٫۰۰ ریال', 29999000000, 12),
        // 29,999 / 12 = 2,499.916...
        '۲٬۴۹۹٫۹۲ ریال',
      );
    });

    test('keeps groups of two after the first three', () {
      final format = PlayPriceFormat.read('₹12,34,567.00', 1234567000000)!;
      expect(format.format(12345678000000), '₹1,23,45,678.00');
      expect(format.format(999000000), '₹999.00');
    });

    test('gives nothing when Play\'s text and micros disagree, or there is '
        'no number', () {
      expect(playPricePerMonth(r'$19.99', 18990000, 12), isNull);
      expect(playPricePerMonth(r'$19.99', null, 12), isNull);
      expect(playPricePerMonth('X', null, 12), isNull);
      expect(playPricePerMonth('Free', 0, 12), isNull);
      expect(playPricePerMonth(r'$19.99', 19990000, 0), isNull);
      // Two kinds of digits in one price.
      expect(PlayPriceFormat.read('1٢.00', 12000000), isNull);
    });
  });

  group('less than paying monthly', () {
    test('is the saving in whole percent, rounded down', () {
      // 6 x 4.99 = 29.94; (29.94 - 23.99) / 29.94 = 19.87%.
      expect(
        playLessThanMonthly(
          planMicros: 23990000,
          months: 6,
          monthlyMicros: 4990000,
        ),
        19,
      );
    });

    test('says nothing for a small or no saving, or a missing price', () {
      expect(
        playLessThanMonthly(
          planMicros: 29000000,
          months: 6,
          monthlyMicros: 4990000,
        ),
        isNull,
      );
      expect(
        playLessThanMonthly(
          planMicros: 31000000,
          months: 6,
          monthlyMicros: 4990000,
        ),
        isNull,
      );
      expect(
        playLessThanMonthly(planMicros: null, months: 6, monthlyMicros: 1),
        isNull,
      );
      expect(
        playLessThanMonthly(planMicros: 1, months: 1, monthlyMicros: 2),
        isNull,
      );
    });
  });

  group('the lowest price per month', () {
    PlanPrice price(String key, int micros, int months, [String c = 'USD']) =>
        (key: key, micros: micros, currency: c, months: months);

    test('is the plan whose own price is strictly the lowest a month', () {
      expect(
        lowestPerMonth([
          price('m1', 19990000, 1),
          price('m3', 49990000, 3),
          price('m6', 89990000, 6),
          price('m12', 149990000, 12),
        ]),
        'm12',
      );
    });

    test('is no plan on a tie', () {
      // 23.94 / 6 = 47.88 / 12 = 3.99 a month.
      expect(
        lowestPerMonth([
          price('m1', 4990000, 1),
          price('m6', 23940000, 6),
          price('m12', 47880000, 12),
        ]),
        isNull,
      );
    });

    test('is no plan when the monthly plan is the lowest, a price is '
        'missing, or the currencies differ', () {
      expect(
        lowestPerMonth([price('m1', 1000000, 1), price('m3', 9000000, 3)]),
        isNull,
      );
      expect(
        lowestPerMonth([
          price('m1', 4990000, 1),
          (key: 'm12', micros: null, currency: 'USD', months: 12),
        ]),
        isNull,
      );
      expect(
        lowestPerMonth([
          price('m1', 4990000, 1),
          price('m12', 39990000, 12, 'EUR'),
        ]),
        isNull,
      );
      expect(lowestPerMonth([price('m12', 39990000, 12)]), isNull);
    });
  });
}
