import 'billing.dart';

/// What the backend says about the Google Play rating card for this device,
/// in the `review_prompt` block of the register answer. See ReviewPrompt.
///
/// Every field is optional. A block that is missing, or a number that is
/// missing or out of range, leaves the app's own default in place, so an
/// older backend asks exactly as the app would without it.
class ReviewPromptRules {
  const ReviewPromptRules({
    this.hold = false,
    this.minDays,
    this.everyDays,
    this.maxAsks,
  });

  /// Do not ask on this device now. The backend sets it while the phone's
  /// carrier is having a bad day, when a rating would most likely be low.
  final bool hold;

  /// Different days with a verified connect before the first ask.
  final int? minDays;

  /// The shortest gap between two asks, in days.
  final int? everyDays;

  /// Asks per install, ever.
  final int? maxAsks;

  /// Null when [json] is not a block at all.
  static ReviewPromptRules? fromJson(Object? json) {
    if (json is! Map) return null;
    return ReviewPromptRules(
      hold: json['hold'] == true,
      minDays: readPositiveInt(json['min_days']),
      everyDays: readPositiveInt(json['every_days']),
      maxAsks: readPositiveInt(json['max_asks']),
    );
  }

  Map<String, dynamic> toJson() => {
    'hold': hold,
    'min_days': minDays,
    'every_days': everyDays,
    'max_asks': maxAsks,
  };
}
