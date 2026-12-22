/// The few sums the Premium screen works out from Google Play's prices,
/// and how it writes their results.
///
/// Play gives each price twice: as text for the user ("$19.99") and as
/// micros, millionths of a unit of the currency (19990000). Every sum here
/// uses the micros, and every result is written the way Play wrote a price
/// of the same currency for this user: the same symbol on the same side,
/// the same digits, separators and decimals. A price whose text and micros
/// do not agree, or that has no digits, gives no result, so the screen
/// shows no computed number for it.
library;

import 'dart:math' as math;

/// How Google Play writes prices in one currency for this user, read from
/// one of its own prices with the micros of that same price.
class PlayPriceFormat {
  const PlayPriceFormat._({
    required this.prefix,
    required this.suffix,
    required this.zero,
    required this.decimals,
    this.decimalMark,
    this.groupMark,
    this.group = 0,
    this.secondaryGroup = 0,
  });

  /// The text before the amount, such as "US$" or "Rp ".
  final String prefix;

  /// The text after the amount, such as " €".
  final String suffix;

  /// The code unit of the digit zero in the script Play used.
  final int zero;

  /// How many decimals Play shows: 2 for "$19.99", 0 for "¥2,000".
  final int decimals;
  final String? decimalMark;
  final String? groupMark;

  /// The size of the last group of the whole part, and of the groups
  /// before it ("1,99,999" is 3 then 2). Zero when Play wrote no group
  /// mark.
  final int group;
  final int secondaryGroup;

  /// The digits of a micro: an amount in micros has this many decimals.
  static const int _microDigits = 6;

  /// The zeros of the scripts Play may write digits in: Latin,
  /// Arabic-Indic, Persian, Devanagari, Bengali and full width.
  static const List<int> _zeros = [
    0x0030,
    0x0660,
    0x06F0,
    0x0966,
    0x09E6,
    0xFF10,
  ];

  /// A mark Play may put between groups of digits or before decimals:
  /// one punctuation mark or space, such as "," "." "'" or a narrow
  /// space, in the script Play used. The mark is copied from Play's own
  /// price, never chosen here.
  static final RegExp _mark = RegExp(r'^[\p{P}\p{Zs}]$', unicode: true);

  /// The smallest amount Play writes in this currency, in micros: a cent
  /// for "$19.99", a whole unit for "¥2,000".
  int get unitMicros => _pow10(_microDigits - decimals);

  static int _pow10(int n) {
    var out = 1;
    for (var i = 0; i < n; i++) {
      out *= 10;
    }
    return out;
  }

  static int? _zeroOf(int unit) {
    for (final zero in _zeros) {
      if (unit >= zero && unit <= zero + 9) return zero;
    }
    return null;
  }

  /// The format of [formatted], whose amount is [micros]. Null when either
  /// is missing, the text has no digits, or no reading of its separators
  /// gives [micros] back.
  static PlayPriceFormat? read(String formatted, int? micros) {
    if (micros == null || micros < 0) return null;
    final units = formatted.codeUnits;
    int? first;
    int? last;
    int? zero;
    for (var i = 0; i < units.length; i++) {
      final z = _zeroOf(units[i]);
      if (z == null) continue;
      if (zero != null && z != zero) return null;
      zero = z;
      first ??= i;
      last = i;
    }
    if (first == null || last == null || zero == null) return null;
    // The amount: runs of digits with one mark between each two.
    final runs = <String>[];
    final marks = <String>[];
    final run = StringBuffer();
    for (var i = first; i <= last; i++) {
      final c = units[i];
      if (_zeroOf(c) != null) {
        run.writeCharCode(c - zero + 0x30);
        continue;
      }
      final mark = String.fromCharCode(c);
      if (run.isEmpty || !_mark.hasMatch(mark)) return null;
      runs.add(run.toString());
      run.clear();
      marks.add(mark);
    }
    runs.add(run.toString());
    final prefix = formatted.substring(0, first);
    final suffix = formatted.substring(last + 1);

    PlayPriceFormat? reading(int decimals) {
      if (decimals > _microDigits) return null;
      final wholeRuns = decimals == 0 ? runs : runs.sublist(0, runs.length - 1);
      final groupMarks = decimals == 0
          ? marks
          : marks.sublist(0, marks.length - 1);
      final decimalMark = decimals == 0 ? null : marks.last;
      if (groupMarks.toSet().length > 1) return null;
      final groupMark = groupMarks.isEmpty ? null : groupMarks.first;
      if (groupMark != null && groupMark == decimalMark) return null;
      // Every group after the first is full.
      final group = wholeRuns.length > 1 ? wholeRuns.last.length : 0;
      final secondary = wholeRuns.length > 2
          ? wholeRuns[wholeRuns.length - 2].length
          : group;
      for (var i = 1; i < wholeRuns.length - 1; i++) {
        if (wholeRuns[i].length != secondary) return null;
      }
      final amount = int.tryParse(runs.join());
      if (amount == null) return null;
      if (amount * _pow10(_microDigits - decimals) != micros) return null;
      return PlayPriceFormat._(
        prefix: prefix,
        suffix: suffix,
        zero: zero!,
        decimals: decimals,
        decimalMark: decimalMark,
        groupMark: groupMark,
        group: group,
        secondaryGroup: secondary,
      );
    }

    return reading(0) ?? (runs.length > 1 ? reading(runs.last.length) : null);
  }

  /// [micros] written as Play writes this currency, rounded up to the
  /// smallest amount it shows ([unitMicros]): never less than the amount.
  String format(int micros) {
    final unit = unitMicros;
    final count = (math.max(micros, 0) + unit - 1) ~/ unit;
    final scale = _pow10(decimals);
    final whole = (count ~/ scale).toString();
    final fraction = (count % scale).toString().padLeft(decimals, '0');
    final grouped = StringBuffer();
    final mark = groupMark;
    if (mark == null || group <= 0 || whole.length <= group) {
      grouped.write(whole);
    } else {
      final head = whole.substring(0, whole.length - group);
      final parts = <String>[whole.substring(whole.length - group)];
      final size = secondaryGroup > 0 ? secondaryGroup : group;
      var end = head.length;
      while (end > 0) {
        final start = math.max(0, end - size);
        parts.insert(0, head.substring(start, end));
        end = start;
      }
      grouped.write(parts.join(mark));
    }
    if (decimals > 0) {
      grouped
        ..write(decimalMark)
        ..write(fraction);
    }
    final digits = String.fromCharCodes([
      for (final c in grouped.toString().codeUnits)
        c >= 0x30 && c <= 0x39 ? c - 0x30 + zero : c,
    ]);
    return '$prefix$digits$suffix';
  }
}

/// What [micros] comes to for each of [months] months, rounded up to the
/// smallest amount the currency shows, and written as [formatted] is.
/// [formatted] is Play's text for [micros] itself. Null when Play's text
/// and micros cannot be read, or [months] is under one.
String? playPricePerMonth(String formatted, int? micros, int months) {
  if (months < 1) return null;
  final format = PlayPriceFormat.read(formatted, micros);
  if (format == null || micros == null) return null;
  final unit = format.unitMicros;
  final per = months * unit;
  final count = (micros + per - 1) ~/ per;
  return format.format(count * unit);
}

/// How much less [months] months of a plan at [planMicros] cost than the
/// same months of the monthly plan at [monthlyMicros], in whole percent
/// rounded down. Null below [least] percent, and when either price is
/// missing or the plan is not dearer per month than nothing.
int? playLessThanMonthly({
  required int? planMicros,
  required int months,
  required int? monthlyMicros,
  int least = 5,
}) {
  if (planMicros == null || monthlyMicros == null || months < 2) return null;
  final total = monthlyMicros * months;
  if (total <= 0 || planMicros < 0 || planMicros >= total) return null;
  final percent = (total - planMicros) * 100 ~/ total;
  return percent >= least ? percent : null;
}

/// One plan's own price for [lowestPerMonth]: [micros] for [months] months
/// in [currency].
typedef PlanPrice = ({String key, int? micros, String? currency, int? months});

/// The key of the plan whose own price costs strictly the least for each
/// month, or null when two share the lowest, any price is missing, the
/// currencies differ, or the lowest is a plan of one month or less.
String? lowestPerMonth(List<PlanPrice> prices) {
  if (prices.length < 2) return null;
  final currency = prices.first.currency;
  if (currency == null) return null;
  PlanPrice? best;
  var tie = false;
  for (final p in prices) {
    final micros = p.micros;
    final months = p.months;
    if (micros == null || months == null || months < 1) return null;
    if (p.currency != currency) return null;
    final b = best;
    if (b == null) {
      best = p;
      continue;
    }
    // micros / months against b.micros / b.months, without division.
    final mine = micros * b.months!;
    final theirs = b.micros! * months;
    if (mine < theirs) {
      best = p;
      tie = false;
    } else if (mine == theirs) {
      tie = true;
    }
  }
  final b = best;
  if (b == null || tie || b.months! <= 1) return null;
  return b.key;
}
