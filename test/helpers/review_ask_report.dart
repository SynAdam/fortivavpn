import 'dart:async';

import 'package:fortiva_vpn/services/review_ask_report.dart';

/// One call the rating card made to its report.
typedef ReviewAskCall = ({
  String kind,
  int ask,
  DateTime at,
  Object? answer,
  Object? thrown,
});

/// A [ReviewAskReport] that only notes its calls, in the order they were
/// made, and never stores or sends anything. Every test that builds a
/// ReviewPrompt passes one, so an ask never reaches the network.
class FakeReviewAskReport implements ReviewAskReport {
  FakeReviewAskReport({
    this.throwNow = false,
    this.failLater = false,
    this.neverDone = false,
  });

  /// Throw from the call itself, before it returns a future.
  bool throwNow;

  /// Return a future that fails.
  bool failLater;

  /// Return a future that never finishes, like a write stuck behind a slow
  /// one.
  bool neverDone;

  final calls = <ReviewAskCall>[];

  /// The calls of one [kind], `asked` or `answered`.
  List<ReviewAskCall> of(String kind) => [
    for (final c in calls)
      if (c.kind == kind) c,
  ];

  Future<void> _done() {
    if (throwNow) throw StateError('report broke at once');
    if (failLater) return Future.error(StateError('report broke later'));
    if (neverDone) return Completer<void>().future;
    return Future.value();
  }

  @override
  Future<void> asked({required int ask, required DateTime at}) {
    calls.add((kind: 'asked', ask: ask, at: at, answer: null, thrown: null));
    return _done();
  }

  @override
  Future<void> answered({
    required int ask,
    required DateTime at,
    Object? answer,
    Object? thrown,
  }) {
    calls.add((
      kind: 'answered',
      ask: ask,
      at: at,
      answer: answer,
      thrown: thrown,
    ));
    return _done();
  }
}
