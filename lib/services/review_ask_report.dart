import 'package:flutter/services.dart' show MissingPluginException;

import 'report_queue.dart';

/// Tells the backend each time the app asked Google Play for its rating
/// card, and what Play answered, for POST /devices/{id}/review-asks.
///
/// Play never says whether the card appeared or what the user chose. Its
/// answer only says whether it took the request. So a row counts an ask,
/// never a rating.
///
/// Each ask makes two rows with the same `client_ts`. The first, with
/// `ok: null`, is queued before Play is called and written moments later,
/// while Play prepares the card, so an app that dies while the card is up
/// still reports the ask on a later flush. The second holds
/// Play's answer and is sent at once. The backend keeps one row per ask:
/// the answer fills in the waiting row, and a waiting row that arrives
/// after the answer never clears it.
///
/// A row holds four things: which ask of this install it was, when the app
/// asked, whether Play took the request, and a short code when it did not
/// ([answerOf]). It never holds the text of an error. The rows wait in a
/// [ReportQueue], so nothing is stored or sent while Share connection
/// diagnostics is off.
class ReviewAskReport {
  ReviewAskReport({ReportQueue? queue})
    : _queue = queue ?? ReportQueue.reviewAsks();

  final ReportQueue _queue;

  /// Queue the row of an ask before Play is called. It takes its place in
  /// the queue's line of writes during this call, before anything is
  /// awaited, is written once the writes ahead of it are done, and waits
  /// there for a flush. Never throws.
  Future<void> asked({required int ask, required DateTime at}) =>
      _queue.addLater(() async => [item(ask: ask, at: at)]);

  /// Store Play's [answer] to the ask made at [at], or the error the
  /// request [thrown], and send it at once. Never throws.
  Future<void> answered({
    required int ask,
    required DateTime at,
    Object? answer,
    Object? thrown,
  }) async {
    final folded = answerOf(answer, thrown);
    await _queue.addAndSend(
      () async => [item(ask: ask, at: at, ok: folded.ok, error: folded.error)],
    );
  }

  /// One row as it is sent. [ok] is null while no answer has come.
  static Map<String, dynamic> item({
    required int ask,
    required DateTime at,
    bool? ok,
    String? error,
  }) => {
    'ask': ask,
    'client_ts': at.toUtc().toIso8601String(),
    'ok': ok,
    'error': ?error,
  };

  /// Play's answer as a row carries it.
  ///
  /// Android answers `{ok: true}` once Play has taken the request, and
  /// otherwise `{ok: false, error: X}`, where X is Play's number for the
  /// error, the word `activity_gone`, or the text of an exception. That
  /// text is never sent: it becomes `exception`. A platform without the
  /// call (`no_plugin`), an error the call threw (`exception`) and any
  /// other answer (`other`) get a word of their own.
  static ({bool ok, String? error}) answerOf(Object? answer, Object? thrown) {
    if (thrown is MissingPluginException) {
      return (ok: false, error: 'no_plugin');
    }
    if (thrown != null) return (ok: false, error: 'exception');
    if (answer is Map) {
      if (answer['ok'] == true) return (ok: true, error: null);
      final error = answer['error'];
      if (error is int && error.abs() <= 9999) {
        return (ok: false, error: '$error');
      }
      if (error == 'activity_gone') return (ok: false, error: 'activity_gone');
      if (error is String) return (ok: false, error: 'exception');
    }
    return (ok: false, error: 'other');
  }
}
